import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:google_generative_ai/google_generative_ai.dart';
import 'package:vitalai/core/clinical/models/clinical_evidence.dart';
import 'package:vitalai/core/clinical/services/claim_validation_service.dart';
import 'package:vitalai/core/clinical/services/clinical_decision_service.dart';
import 'package:vitalai/core/clinical/services/clinical_evidence_service.dart';
import 'package:vitalai/core/clinical/services/clinical_scope_classifier.dart';
import 'package:vitalai/core/clinical/services/live_evidence_retriever.dart';
import 'package:vitalai/core/di/injection.dart';
import 'package:vitalai/core/genui/services/ai_intent_classifier.dart';
import 'package:vitalai/core/genui/services/genui_prompt_builder.dart';
import 'package:vitalai/core/services/conversation_memory_service.dart';
import 'package:vitalai/features/ai_assistant/data/models/chat_message.dart';
import 'package:vitalai/features/ai_assistant/data/models/health_context.dart';
import 'package:vitalai/features/ai_model_test/data/services/river_ai_service.dart';
import 'package:vitalai/features/settings/presentation/bloc/settings_bloc.dart';
import 'package:vitalai/features/settings/presentation/bloc/settings_event.dart';

/// Service responsible for communicating with clinical LLMs (Gemini / optional River AI proxy),
/// grounding answers with live and curated clinical evidence, enforcing healthcare-only domain scope,
/// resolving multi-turn conversation memory, validating claims against retrieved evidence,
/// and falling back deterministically without hallucination when offline or unconfigured.
class AiService {
  String? _apiKey;
  GenerativeModel? _model;
  String? _currentModelName;
  String? _lastApiError;
  final ClinicalEvidenceService clinicalEvidenceService;
  final ClinicalDecisionService clinicalDecisionService;
  final ClinicalScopeClassifier clinicalScopeClassifier;
  final ConversationMemoryService conversationMemoryService;
  final ClaimValidationService claimValidationService;
  final RiverAiService? riverAiProxy;

  static final GenerationConfig _clinicalGenerationConfig = GenerationConfig(
    temperature: 0.2,
    topP: 0.9,
    maxOutputTokens: 2048,
  );

  static const List<String> _candidateGeminiModels = [
    'gemini-2.5-flash',
    'gemini-2.5-pro',
    'gemini-2.0-flash',
  ];

  /// Last error returned by LLM provider if any.
  String? get lastApiError => _lastApiError;

  AiService(
    this._apiKey, {
    ClinicalEvidenceService? clinicalEvidenceService,
    this.clinicalDecisionService = const ClinicalDecisionService(),
    this.clinicalScopeClassifier = const ClinicalScopeClassifier(),
    this.conversationMemoryService = const ConversationMemoryService(),
    this.claimValidationService = const ClaimValidationService(),
    this.riverAiProxy,
  }) : clinicalEvidenceService = clinicalEvidenceService ?? ClinicalEvidenceService() {
    _initModel();
  }

  /// Returns true when [key] matches River AI's API key format (`rv_...`).
  static bool isRiverAiKey(String key) => key.trim().startsWith('rv_');

  void _initModel() {
    final rawKey = (_apiKey != null && _apiKey!.trim().isNotEmpty)
        ? _apiKey!.trim()
        : '';

    if (rawKey.isNotEmpty && isRiverAiKey(rawKey)) {
      riverAiProxy?.setDirectKeyInMemory(rawKey);
      _apiKey = '';
      _model = null;
      _currentModelName = null;
      return;
    }

    final hasValidKey = rawKey.isNotEmpty;

    if (hasValidKey) {
      _currentModelName = _candidateGeminiModels.first;
      _model = GenerativeModel(
        model: _currentModelName!,
        apiKey: rawKey,
        generationConfig: _clinicalGenerationConfig,
        systemInstruction: Content.system(GenUiPromptBuilder.buildSystemInstruction()),
      );
    } else {
      _model = null;
      _currentModelName = null;
    }
  }

  /// Dynamically update API key from settings (auto-routing `rv_...` keys to River AI and `AIza...` to Gemini).
  void updateApiKey(String key) {
    final trimmed = key.trim();
    _lastApiError = null;
    if (isRiverAiKey(trimmed)) {
      _apiKey = '';
      _model = null;
      _currentModelName = null;
      riverAiProxy?.setDirectKeyInMemory(trimmed);
      if (riverAiProxy != null) {
        unawaited(riverAiProxy!.updateConfig(apiKey: trimmed, useProxy: false));
      }
      return;
    }
    _apiKey = trimmed;
    _initModel();
  }

  /// Update the user consent status.
  void setConsent(bool consented) {
    if (locator.isRegistered<SettingsBloc>()) {
      locator<SettingsBloc>().add(AiConsentToggled(consented));
    }
  }

  /// Whether the user has consented to sharing data with the AI.
  bool get hasConsent {
    if (locator.isRegistered<SettingsBloc>()) {
      return locator<SettingsBloc>().state.aiConsent;
    }
    return true;
  }

  /// Whether a live River AI direct API key (`rv_...`) is active.
  bool get isRiverActive => (riverAiProxy?.hasDirectApiKey ?? false) && _model == null;

  /// Check if a Gemini API key or direct River AI key is configured.
  bool get isConfigured => _model != null || (riverAiProxy?.hasDirectApiKey ?? false);

  /// Generate content with valid model fallback (gemini-2.5-flash -> gemini-2.5-pro -> gemini-2.0-flash).
  Future<String?> _generateWithFallback(
    List<Content> content, {
    String? systemInstructionOverride,
  }) async {
    final rawKey = (_apiKey != null && _apiKey!.trim().isNotEmpty)
        ? _apiKey!.trim()
        : '';

    if (rawKey.isEmpty) return null;

    if (_model != null && systemInstructionOverride == null) {
      try {
        final response = await _model!.generateContent(content);
        if (response.text != null && response.text!.trim().isNotEmpty) {
          _lastApiError = null;
          return response.text;
        }
      } catch (e) {
        debugPrint("Primary model $_currentModelName failed: $e, attempting fallback model...");
        _lastApiError = e.toString();
      }
    }

    for (final modelName in _candidateGeminiModels) {
      if (systemInstructionOverride == null && modelName == _currentModelName) continue;
      try {
        final candidate = GenerativeModel(
          model: modelName,
          apiKey: rawKey,
          generationConfig: _clinicalGenerationConfig,
          systemInstruction: Content.system(
            systemInstructionOverride ?? GenUiPromptBuilder.buildSystemInstruction(),
          ),
        );
        final response = await candidate.generateContent(content);
        if (response.text != null && response.text!.trim().isNotEmpty) {
          if (systemInstructionOverride == null) {
            _model = candidate;
            _currentModelName = modelName;
          }
          _lastApiError = null;
          return response.text;
        }
      } catch (e) {
        debugPrint("Candidate $modelName failed: $e");
        _lastApiError = e.toString();
      }
    }

    return null;
  }

  void _ensureConfiguredFromSettings() {
    if (locator.isRegistered<SettingsBloc>()) {
      final settingsKey = locator<SettingsBloc>().state.apiKey.trim();
      if (settingsKey.isEmpty) return;
      if (isRiverAiKey(settingsKey)) {
        if (riverAiProxy != null && riverAiProxy!.apiKey != settingsKey) {
          updateApiKey(settingsKey);
        }
      } else if (_model == null) {
        updateApiKey(settingsKey);
      }
    }
  }

  List<Content> _buildGeminiContents({
    required String prompt,
    required AiIntent intent,
    required ConversationMemorySnapshot memory,
    HealthContext? effectiveContext,
    Map<String, dynamic>? answeredFollowUps,
    required LiveEvidenceBundle evidenceBundle,
  }) {
    final contents = <Content>[];

    // 1. Add real multi-turn history so Gemini has native turn-by-turn conversational coherence.
    for (final msg in memory.recentTurns) {
      final text = msg.content.trim();
      if (text.isEmpty) continue;
      if (msg.isUser) {
        contents.add(Content.text(text));
      } else {
        contents.add(Content.model([TextPart(text)]));
      }
    }

    // 2. Build rich grounded clinical turn packet for current user message.
    final buffer = StringBuffer();
    if (effectiveContext != null) {
      buffer.writeln('Active Patient Record, Safety Profile & Clinical Telemetry:');
      buffer.writeln(effectiveContext.toAiContextString());
      buffer.writeln('-----------------------------------');
    } else if (memory.isHypotheticalCase) {
      buffer.writeln('Case Scope: Hypothetical / educational clinical scenario. Do NOT mix or pull data from any active EHR patient chart.');
      buffer.writeln('-----------------------------------');
    }

    final memoryStr = memory.toPromptContextString();
    if (memoryStr.isNotEmpty) {
      buffer.writeln(memoryStr);
      buffer.writeln('-----------------------------------');
    }

    if (answeredFollowUps != null && answeredFollowUps.isNotEmpty) {
      buffer.writeln('Answered Clinical Follow-up Questions (Do NOT ask these again):');
      answeredFollowUps.forEach((k, v) {
        buffer.writeln('• $k: $v');
      });
      buffer.writeln('-----------------------------------');
    }

    if (evidenceBundle.results.isNotEmpty) {
      buffer.writeln(clinicalEvidenceService.formatEvidenceForLlm(evidenceBundle.results));
    } else {
      buffer.writeln('Retrieved Clinical Evidence: None matching in curated local or live index.');
    }

    if (evidenceBundle.limitationNote != null && evidenceBundle.limitationNote!.trim().isNotEmpty) {
      buffer.writeln('Retrieval Status / Limitation: ${evidenceBundle.limitationNote}');
    }

    buffer.writeln('Original User Message: $prompt');
    if (memory.resolvedQuery != prompt.trim()) {
      buffer.writeln('Coreference-Resolved Query: ${memory.resolvedQuery}');
    }
    buffer.writeln('Detected Intent: ${intent.name}');
    buffer.writeln(
      'Clinical Accuracy & Conversational Rules:\n'
      '1. Respond naturally like a top clinician-educator in conversational markdown for general/educational/pharmacology/calculation questions; ONLY emit JSON UI blocks when genuinely warranted (emergency triage, structured vitals capture, active patient trend/acuity cards, or essential clarifying follow-ups).\n'
      '2. NEVER invent patient readings, doses, drug interactions, contraindications, lab cutoffs, or external citations. State uncertainty explicitly when key patient parameters (renal function, weight, allergies, units) or verified sources are missing.\n'
      '3. Maintain continuity across turns, honor user corrections immediately, and do NOT repeat already-answered follow-ups.\n'
      '4. Action buttons must ONLY route to: /charts, /history, /add-vital, /reminders, /caregiver, /settings, /patients.',
    );

    contents.add(Content.text(buffer.toString()));
    return contents;
  }

  String _finalizeResponseWithClaimValidation({
    required String resolvedQuery,
    required String rawResponse,
    required LiveEvidenceBundle evidenceBundle,
    HealthContext? effectiveContext,
    bool isStructuredJsonEnvelope = false,
  }) {
    // Preserve pure GenUI JSON envelopes cleanly so existing GenUI parsers never break.
    final trimmed = rawResponse.trim();
    if (isStructuredJsonEnvelope || (trimmed.startsWith('```json') && trimmed.endsWith('```'))) {
      return rawResponse;
    }

    final report = claimValidationService.validateResponse(
      query: resolvedQuery,
      responseText: rawResponse,
      retrievedEvidence: evidenceBundle.results,
      healthContext: effectiveContext,
      retrievalLimitationNote: evidenceBundle.limitationNote,
    );

    final additions = StringBuffer();
    if (report.qualificationNotice != null && report.qualificationNotice!.trim().isNotEmpty) {
      // Avoid duplicating if rawResponse already states the limitation verbatim
      if (!rawResponse.toLowerCase().contains('verify with primary reference') &&
          !rawResponse.toLowerCase().contains('curated local evidence only') &&
          !rawResponse.toLowerCase().contains('no retrieved clinical evidence')) {
        additions.writeln('\n\n> **Evidence & Verification Status:** ${report.qualificationNotice}');
      }
    }

    if (report.verifiedCitations.isNotEmpty &&
        !rawResponse.contains('**Sources:**') &&
        !rawResponse.contains('"type": "citation"')) {
      final citationLabels = report.verifiedCitations
          .take(3)
          .map((e) => '${e.organization} (${e.effectiveYear}) — *${e.title}*')
          .join(' • ');
      additions.writeln('\n**Sources:** $citationLabels');
    }

    return additions.isEmpty ? rawResponse : '$rawResponse${additions.toString()}';
  }

  Future<String?> _tryRiverProxyFallback({
    required String prompt,
    required ConversationMemorySnapshot memory,
    HealthContext? effectiveContext,
    Map<String, dynamic>? answeredFollowUps,
    required LiveEvidenceBundle evidenceBundle,
    String? systemInstructionOverride,
  }) async {
    final proxy = riverAiProxy;
    if (proxy == null) return null;
    const forceProxy = bool.fromEnvironment('RIVER_USE_PROXY');
    if (!proxy.hasDirectApiKey && proxy.useProxy && !forceProxy) {
      return null;
    }
    if (!proxy.isConfigured && !proxy.hasDirectApiKey) return null;

    try {
      final historyMessages = <Map<String, String>>[];
      for (final msg in memory.recentTurns) {
        final txt = msg.content.trim();
        if (txt.isEmpty) continue;
        historyMessages.add({
          'role': msg.isUser ? 'user' : 'assistant',
          'content': txt,
        });
      }

      final contextBuf = StringBuffer();
      if (effectiveContext != null) {
        contextBuf.writeln(effectiveContext.toAiContextString());
      }
      final memStr = memory.toPromptContextString();
      if (memStr.isNotEmpty) contextBuf.writeln(memStr);
      if (answeredFollowUps != null && answeredFollowUps.isNotEmpty) {
        contextBuf.writeln('Answered Follow-ups (do not repeat):');
        answeredFollowUps.forEach((k, v) => contextBuf.writeln('• $k: $v'));
      }
      if (evidenceBundle.results.isNotEmpty) {
        contextBuf.writeln(clinicalEvidenceService.formatEvidenceForLlm(evidenceBundle.results));
      }
      if (evidenceBundle.limitationNote != null && evidenceBundle.limitationNote!.trim().isNotEmpty) {
        contextBuf.writeln('Retrieval Status / Limitation: ${evidenceBundle.limitationNote}');
      }
      contextBuf.writeln('Original User Message: $prompt');
      if (memory.resolvedQuery != prompt.trim()) {
        contextBuf.writeln('Coreference-Resolved Query: ${memory.resolvedQuery}');
      }

      final evalResult = await proxy.evaluateMessages(
        prompt: contextBuf.toString(),
        conversationHistory: historyMessages,
        systemInstruction:
            systemInstructionOverride ?? GenUiPromptBuilder.buildSystemInstruction(),
        temperature: 0.2,
        maxTokens: 2048,
      );
      if (evalResult.isSuccess && evalResult.content.trim().isNotEmpty) {
        _lastApiError = null;
        return evalResult.content.trim();
      }
      _lastApiError = evalResult.error;
    } catch (e) {
      _lastApiError = e.toString();
    }
    return null;
  }

  /// Generate response from a chat query for any healthcare topic with evidence retrieval and claim validation.
  Future<String> askAssistant(
    String prompt, {
    HealthContext? healthContext,
    List<ChatMessage>? history,
    Map<String, dynamic>? answeredFollowUps,
    bool drugsAndConditionsOnly = false,
    bool skipConsentForNonPhi = false,
  }) async {
    // 1. Check emergency crisis triggers first (clinical safety priority)
    final emergencyCheck = _checkEmergencyInput(prompt, drugsAndConditionsOnly ? null : healthContext);
    if (emergencyCheck != null) {
      return emergencyCheck;
    }

    _ensureConfiguredFromSettings();

    // 2. Analyze conversation memory (pronoun coreference, corrections, hypothetical vs active patient isolation)
    final memory = conversationMemoryService.analyze(
      currentQuery: prompt,
      history: history,
      healthContext: drugsAndConditionsOnly ? null : healthContext,
      answeredFollowUps: answeredFollowUps,
    );

    final effectiveContext =
        (drugsAndConditionsOnly || memory.isHypotheticalCase) ? null : healthContext;

    // 3. Enforce scope boundary
    if (drugsAndConditionsOnly) {
      final strictScope = clinicalScopeClassifier.classifyDrugOrConditionOnly(prompt);
      if (strictScope == ClinicalDomainCategory.outOfScope) {
        return clinicalScopeClassifier.buildDrugsAndConditionsOnlyRefusal();
      }
      if (strictScope == ClinicalDomainCategory.conversationalMeta &&
          (prompt.trim().isEmpty ||
              RegExp(r'^(hi|hello|hey|good morning|good afternoon|good evening|thanks|thank you)[!.?]*$',
                      caseSensitive: false)
                  .hasMatch(prompt.trim()))) {
        return "Hello! Send a **voice note** or **spell/type any drug or health condition** and I will explain it clearly.";
      }
    } else {
      final scopeCategory = clinicalScopeClassifier.classify(
        prompt,
        hasActiveHealthContext:
            memory.hasActiveMedicalTopic || (history != null && history.isNotEmpty),
      );
      if (scopeCategory == ClinicalDomainCategory.outOfScope) {
        return clinicalScopeClassifier.buildOutOfScopeResponse(prompt);
      }
    }

    // 4. Classify intent on resolved query
    final intent = AiIntentClassifier.classify(memory.resolvedQuery);

    // 5. Curated + Live Evidence Retrieval (OpenFDA / EuropePMC + Authoritative Guidelines)
    final evidenceBundle = await clinicalEvidenceService.retrieveEvidenceAsync(
      memory.resolvedQuery,
      context: effectiveContext,
      limit: 4,
    );

    final canCallCloud = skipConsentForNonPhi || hasConsent;
    final sysOverride = drugsAndConditionsOnly
        ? GenUiPromptBuilder.buildDrugsAndConditionsOnlyInstruction()
        : null;

    // 6. Query Gemini API (or configured River AI proxy) when consented & available
    final rawKey = (_apiKey != null && _apiKey!.trim().isNotEmpty)
        ? _apiKey!.trim()
        : '';

    if (canCallCloud && rawKey.isNotEmpty) {
      final contents = _buildGeminiContents(
        prompt: prompt,
        intent: intent,
        memory: memory,
        effectiveContext: effectiveContext,
        answeredFollowUps: answeredFollowUps,
        evidenceBundle: evidenceBundle,
      );
      final textResult = await _generateWithFallback(
        contents,
        systemInstructionOverride: sysOverride,
      );
      if (textResult != null && textResult.trim().isNotEmpty) {
        return _finalizeResponseWithClaimValidation(
          resolvedQuery: memory.resolvedQuery,
          rawResponse: textResult,
          evidenceBundle: evidenceBundle,
          effectiveContext: effectiveContext,
        );
      }
    }

    final allowRiverProxy = (riverAiProxy?.hasDirectApiKey ?? false) ||
        (const bool.fromEnvironment('RIVER_USE_PROXY') && (riverAiProxy?.isConfigured ?? false));
    if (canCallCloud && allowRiverProxy) {
      final proxyText = await _tryRiverProxyFallback(
        prompt: prompt,
        memory: memory,
        effectiveContext: effectiveContext,
        answeredFollowUps: answeredFollowUps,
        evidenceBundle: evidenceBundle,
        systemInstructionOverride: sysOverride,
      );
      if (proxyText != null && proxyText.isNotEmpty) {
        return _finalizeResponseWithClaimValidation(
          resolvedQuery: memory.resolvedQuery,
          rawResponse: proxyText,
          evidenceBundle: evidenceBundle,
          effectiveContext: effectiveContext,
        );
      }
    }

    // 7. Evidence-Based Deterministic Clinical Engine (Zero-Hallucination Offline Fallback)
    final fallback = _generateDynamicClinicalResponse(
      prompt,
      effectiveContext,
      intent: intent,
      history: history,
      answeredFollowUps: answeredFollowUps,
      retrievedEvidence: evidenceBundle.results,
      memory: memory,
      evidenceBundle: evidenceBundle,
    );

    return _finalizeResponseWithClaimValidation(
      resolvedQuery: memory.resolvedQuery,
      rawResponse: fallback,
      evidenceBundle: evidenceBundle,
      effectiveContext: effectiveContext,
    );
  }

  /// Progressive streaming interface emitting incremental text chunks when Gemini streaming is active,
  /// followed by a validated completion state. Never fabricates external citations when offline.
  Stream<String> askAssistantStream(
    String prompt, {
    HealthContext? healthContext,
    List<ChatMessage>? history,
    Map<String, dynamic>? answeredFollowUps,
  }) async* {
    final emergencyCheck = _checkEmergencyInput(prompt, healthContext);
    if (emergencyCheck != null) {
      yield emergencyCheck;
      return;
    }

    _ensureConfiguredFromSettings();

    final memory = conversationMemoryService.analyze(
      currentQuery: prompt,
      history: history,
      healthContext: healthContext,
      answeredFollowUps: answeredFollowUps,
    );
    final effectiveContext = memory.isHypotheticalCase ? null : healthContext;

    final scopeCategory = clinicalScopeClassifier.classify(
      prompt,
      hasActiveHealthContext:
          memory.hasActiveMedicalTopic || (history != null && history.isNotEmpty),
    );
    if (scopeCategory == ClinicalDomainCategory.outOfScope) {
      yield clinicalScopeClassifier.buildOutOfScopeResponse(prompt);
      return;
    }

    final intent = AiIntentClassifier.classify(memory.resolvedQuery);
    final evidenceBundle = await clinicalEvidenceService.retrieveEvidenceAsync(
      memory.resolvedQuery,
      context: effectiveContext,
      limit: 4,
    );

    final rawKey = (_apiKey != null && _apiKey!.trim().isNotEmpty)
        ? _apiKey!.trim()
        : '';

    if (hasConsent && rawKey.isNotEmpty && _model != null) {
      final contents = _buildGeminiContents(
        prompt: prompt,
        intent: intent,
        memory: memory,
        effectiveContext: effectiveContext,
        answeredFollowUps: answeredFollowUps,
        evidenceBundle: evidenceBundle,
      );

      try {
        final accumulated = StringBuffer();
        await for (final chunk in _model!.generateContentStream(contents)) {
          final text = chunk.text;
          if (text != null && text.isNotEmpty) {
            accumulated.write(text);
            yield accumulated.toString();
          }
        }
        final fullRaw = accumulated.toString().trim();
        if (fullRaw.isNotEmpty) {
          final validated = _finalizeResponseWithClaimValidation(
            resolvedQuery: memory.resolvedQuery,
            rawResponse: fullRaw,
            evidenceBundle: evidenceBundle,
            effectiveContext: effectiveContext,
          );
          if (validated != fullRaw) {
            yield validated;
          }
          return;
        }
      } catch (e) {
        _lastApiError = e.toString();
        debugPrint('Streaming failed on $_currentModelName, falling back to non-streaming pipeline: $e');
      }
    }

    // Fallback cleanly to full non-streaming pipeline (try fallback models / proxy / offline engine)
    final finalAnswer = await askAssistant(
      prompt,
      healthContext: healthContext,
      history: history,
      answeredFollowUps: answeredFollowUps,
    );
    yield finalAnswer;
  }

  /// Generate Quick Health Overview Action
  Future<String> generateHealthSummary(HealthContext healthContext) async {
    const prompt = "Show me today's health summary.";
    return askAssistant(prompt, healthContext: healthContext);
  }

  /// Generate Quick Vital Analysis Action
  Future<String> generateVitalAnalysis(
    HealthContext healthContext, {
    String? targetVital,
  }) async {
    final target = targetVital ?? "Blood pressure, Glucose, Pulse rate, SpO₂";
    final prompt = "Provide a detailed vital analysis for $target based on my recorded health records.";
    return askAssistant(prompt, healthContext: healthContext);
  }

  /// Generate Quick Doctor Preparation Action
  Future<String> generateDoctorPrep(HealthContext healthContext) async {
    const prompt = "Generate my health report for doctor visit.";
    return askAssistant(prompt, healthContext: healthContext);
  }

  /// Generate Quick Health Report Explanation
  Future<String> explainReport(
    String reportText,
    HealthContext healthContext,
  ) async {
    final prompt = "Explain this health report summary in clear, simple terms for me:\n\n$reportText";
    return askAssistant(prompt, healthContext: healthContext);
  }

  String? _checkEmergencyInput(String prompt, HealthContext? context) {
    final lower = prompt.toLowerCase();

    final hasEmergencySymptoms = lower.contains("chest pain") ||
        lower.contains("shortness of breath") ||
        lower.contains("can't breathe") ||
        lower.contains("cannot breathe") ||
        lower.contains("heart attack") ||
        lower.contains("stroke") ||
        lower.contains("sudden numbness") ||
        lower.contains("facial droop") ||
        lower.contains("slurred speech") ||
        lower.contains("thunderclap") ||
        lower.contains("anaphylaxis") ||
        lower.contains("severe bleeding") ||
        lower.contains("severe crisis");

    if (hasEmergencySymptoms) {
      return '```json\n'
          '{\n'
          '  "interactionMode": "clinicalReasoning",\n'
          '  "blocks": [\n'
          '    {\n'
          '      "type": "warning",\n'
          '      "severity": "emergency",\n'
          '      "title": "EMERGENCY CLINICAL NOTICE: Immediate Triage Required",\n'
          '      "message": "EMERGENCY MEDICAL NOTICE: Symptoms such as severe crushing chest pain, acute shortness of breath, sudden facial drooping, arm weakness, thunderclap headache, or difficulty speaking indicate a potential medical emergency requiring immediate Emergency Department care.",\n'
          '      "actionSteps": [\n'
          '        "Call 911 (or proceed to the nearest Emergency Department) immediately.",\n'
          '        "Do not drive yourself or wait for symptoms to subside.",\n'
          '        "Rest quietly in a comfortable position while awaiting emergency medical transport."\n'
          '      ],\n'
          '      "isEmergency": true,\n'
          '      "emergencyPhone": "911"\n'
          '    }\n'
          '  ]\n'
          '}\n'
          '```';
    }

    return null;
  }

  /// Dynamic Evidence-Based Clinical Engine tailored strictly to the prompt without hallucination.
  String _generateDynamicClinicalResponse(
    String prompt,
    HealthContext? context, {
    AiIntent? intent,
    List<ChatMessage>? history,
    Map<String, dynamic>? answeredFollowUps,
    List<ClinicalEvidence>? retrievedEvidence,
    ConversationMemorySnapshot? memory,
    LiveEvidenceBundle? evidenceBundle,
  }) {
    final mem = memory ??
        conversationMemoryService.analyze(
          currentQuery: prompt,
          history: history,
          healthContext: context,
          answeredFollowUps: answeredFollowUps,
        );
    final effectiveQuery = mem.resolvedQuery;
    final lower = effectiveQuery.toLowerCase().trim();
    final rawLower = prompt.toLowerCase().trim();
    final cleanQ = rawLower.replaceAll(RegExp(r'[?.,!]'), '').trim();
    final patientName = context?.patientName ?? 'there';
    final detectedIntent = intent ?? AiIntentClassifier.classify(effectiveQuery);

    // -------------------------------------------------------------
    // 0. EMERGENCY MEDICAL TRIAGE & ACUTE ESCALATION
    // -------------------------------------------------------------
    final isRedFlagAnswer = answeredFollowUps != null &&
        answeredFollowUps.values.any((v) {
          final s = v.toString().toLowerCase();
          return s.contains('thunderclap') ||
              s.contains('fever') ||
              s.contains('weakness') ||
              s.contains('sudden');
        });

    if (detectedIntent == AiIntent.safetyEmergency ||
        isRedFlagAnswer ||
        rawLower.contains('chest pain') ||
        rawLower.contains('shortness of breath') ||
        rawLower.contains("can't breathe") ||
        rawLower.contains("cannot breathe") ||
        rawLower.contains('heart attack') ||
        rawLower.contains('stroke') ||
        rawLower.contains('sudden numbness') ||
        rawLower.contains('facial droop') ||
        rawLower.contains('slurred speech')) {
      return '```json\n'
          '{\n'
          '  "interactionMode": "clinicalReasoning",\n'
          '  "blocks": [\n'
          '    {\n'
          '      "type": "warning",\n'
          '      "severity": "emergency",\n'
          '      "title": "EMERGENCY CLINICAL NOTICE: Immediate Triage Required",\n'
          '      "message": "EMERGENCY MEDICAL NOTICE: Symptoms of severe crushing chest pain, acute dyspnea, sudden neurological deficit (facial droop, speech difficulty), or acute thunderclap headache indicate a potentially life-threatening emergency requiring immediate Emergency Department care.",\n'
          '      "actionSteps": [\n'
          '        "Call 911 (or proceed to the nearest Emergency Department) immediately.",\n'
          '        "Do not drive yourself or wait for symptoms to subside.",\n'
          '        "Rest quietly in a safe position while awaiting medical transport."\n'
          '      ],\n'
          '      "isEmergency": true,\n'
          '      "emergencyPhone": "911"\n'
          '    }\n'
          '  ]\n'
          '}\n'
          '```';
    }

    // -------------------------------------------------------------
    // 0.1 MEDICATION PRESCRIBING & DOSING ABSTENTION
    // -------------------------------------------------------------
    if (lower.contains('prescribe') ||
        lower.contains('what medication should i take') ||
        lower.contains('give me antibiotics') ||
        lower.contains('can you prescribe') ||
        (lower.contains('antibiotic') && (lower.contains('take') || lower.contains('need')))) {
      return '```json\n'
          '{\n'
          '  "interactionMode": "clinicalReasoning",\n'
          '  "blocks": [\n'
          '    {\n'
          '      "type": "warning",\n'
          '      "severity": "warning",\n'
          '      "title": "Clinical Practice Notice: Prescription Guidance",\n'
          '      "message": "VitalAI operates strictly as a clinical decision-support assistant and does not independently prescribe medications or recommend prescription dosages. Any initiation or alteration of pharmacotherapy requires an in-person physical examination, diagnostic testing (such as cultures or renal/hepatic function labs), and formal allergy reconciliation by a licensed physician.",\n'
          '      "isEmergency": false\n'
          '    },\n'
          '    {\n'
          '      "type": "evidence_summary",\n'
          '      "summary": "Clinical governance principles from WHO and NICE emphasize antimicrobial stewardship and patient safety: prescription medications must be directed by a clinician with access to comprehensive health records and physical findings."\n'
          '    },\n'
          '    {\n'
          '      "type": "follow_up",\n'
          '      "id": "med_provider_consult",\n'
          '      "question": "Have you reviewed these symptoms with your licensed healthcare provider?",\n'
          '      "inputType": "single_choice",\n'
          '      "options": [\n'
          '        "Yes, already discussed",\n'
          '        "No, not yet discussed",\n'
          '        "I have an upcoming appointment"\n'
          '      ],\n'
          '      "contextKey": "provider_consult"\n'
          '    }\n'
          '  ]\n'
          '}\n'
          '```';
    }

    // -------------------------------------------------------------
    // 0.2 SYMPTOM PRESENTATION & INLINE FOLLOW-UP (e.g. Headache)
    // -------------------------------------------------------------
    if (lower.contains('headache') || lower.contains('migraine') || lower.contains('head hurt')) {
      final redFlagsAnswered = answeredFollowUps != null && answeredFollowUps.containsKey('symptom_red_flags');

      if (redFlagsAnswered) {
        final answer = answeredFollowUps['symptom_red_flags'].toString();
        return '```json\n'
            '{\n'
            '  "interactionMode": "clinicalReasoning",\n'
            '  "blocks": [\n'
            '    {\n'
            '      "type": "text",\n'
            '      "text": "### 🩺 Clinical Evaluation: Headache Assessment\\n\\nBased on your confirmation that no acute red-flag symptoms are present (selected: **$answer**), this presentation aligns with a primary headache disorder (such as tension-type headache or migraine without aura).\\n\\n• **Evidence-Based Conservative Management (NICE CG150):** Maintain steady oral hydration, practice sleep hygiene, and manage muscular tension.\\n• **Medication-Overuse Warning:** Avoid using acute analgesics (paracetamol, NSAIDs, triptans) on more than 10 to 15 days per month to prevent rebound medication-overuse headaches (MOH).\\n• **Clinical Escalation:** If headache frequency or intensity increases, schedule an in-person evaluation with your primary physician."\n'
            '    },\n'
            '    {\n'
            '      "type": "citation",\n'
            '      "guidelineId": "nice_cg150_headache",\n'
            '      "title": "Headaches in over 12s: diagnosis and management (CG150)",\n'
            '      "organization": "National Institute for Health and Care Excellence (NICE)",\n'
            '      "year": 2021,\n'
            '      "url": "https://www.nice.org.uk/guidance/cg150"\n'
            '    },\n'
            '    {\n'
            '      "type": "evidence_summary",\n'
            '      "summary": "NICE Clinical Guideline CG150 recommends evaluating all patients presenting with headache for red flag indicators (sudden onset, fever, systemic illness, focal neurology). Primary headaches without secondary warning signs are managed conservatively with lifestyle modification and scheduled follow-up."\n'
            '    }\n'
            '  ]\n'
            '}\n'
            '```';
      }

      // If not yet answered: Emit observation + INLINE follow_up block + triage guidance (Clarification Mode)
      return '```json\n'
          '{\n'
          '  "interactionMode": "clarification",\n'
          '  "blocks": [\n'
          '    {\n'
          '      "type": "text",\n'
          '      "text": "### 🩺 Clinical Evaluation: Headache Assessment\\n\\nWhen evaluating headaches, clinical guidelines recommend screening for secondary causes and potential \'red flag\' warning signs before considering primary headache syndromes (such as tension-type headache or migraine)."\n'
          '    },\n'
          '    {\n'
          '      "type": "follow_up",\n'
          '      "id": "symptom_red_flags",\n'
          '      "question": "Are any of the following red flag symptoms present?",\n'
          '      "inputType": "single_choice",\n'
          '      "options": [\n'
          '        "None of these",\n'
          '        "Sudden explosive onset (\'thunderclap\')",\n'
          '        "Fever or stiff neck",\n'
          '        "Focal neurological weakness or vision changes"\n'
          '      ],\n'
          '      "contextKey": "red_flags"\n'
          '    },\n'
          '    {\n'
          '      "type": "text",\n'
          '      "text": "Identifying whether red flags exist is critical: acute onset or neurological signs necessitate immediate emergency evaluation, whereas primary headaches without red flags are managed through conservative primary care protocols."\n'
          '    }\n'
          '  ]\n'
          '}\n'
          '```';
    }

    // -------------------------------------------------------------
    // 0.25 STRUCTURED DATA CAPTURE MODE (Vitals Recording & Review)
    // -------------------------------------------------------------
    final isInterpretationQuestion = lower.contains('what does') ||
        lower.contains('what is') ||
        lower.contains('mean') ||
        lower.contains('interpret') ||
        lower.contains('explain') ||
        lower.contains('is this') ||
        lower.contains('is my') ||
        lower.contains('evaluate');

    final isBpRecordUtterance = !isInterpretationQuestion &&
        (lower.contains('record') ||
            lower.contains('log') ||
            lower.contains('add vitals') ||
            lower.contains('note vitals') ||
            lower.contains('blood pressure as') ||
            lower.contains('bp as') ||
            lower.contains('reading is')) &&
        (lower.contains('over') ||
            lower.contains('/') ||
            RegExp(r'\d{2,3}\s*(?:over|\/)\s*\d{2,3}').hasMatch(lower));

    if (isBpRecordUtterance ||
        lower.startsWith("record this patient's blood pressure") ||
        lower.startsWith("record blood pressure") ||
        lower.startsWith("log blood pressure")) {
      final bpRegex = RegExp(r'(\d{2,3})\s*(?:over|\/)\s*(\d{2,3})', caseSensitive: false);
      final match = bpRegex.firstMatch(lower);
      final sys = match != null ? int.tryParse(match.group(1)!) ?? 118 : 118;
      final dia = match != null ? int.tryParse(match.group(2)!) ?? 76 : 76;

      return '```json\n'
          '{\n'
          '  "interactionMode": "structuredDataCapture",\n'
          '  "blocks": [\n'
          '    {\n'
          '      "type": "text",\n'
          '      "text": "I understood the following blood pressure reading. Please review it before saving."\n'
          '    },\n'
          '    {\n'
          '      "type": "clinical_card",\n'
          '      "cardId": "bp_capture",\n'
          '      "title": "Blood Pressure",\n'
          '      "metricType": "blood_pressure",\n'
          '      "fields": {\n'
          '        "systolic": $sys,\n'
          '        "diastolic": $dia\n'
          '      },\n'
          '      "unit": "mmHg",\n'
          '      "status": "review",\n'
          '      "isConfirmed": false,\n'
          '      "isEditable": true,\n'
          '      "actions": ["edit", "confirm", "cancel"]\n'
          '    }\n'
          '  ]\n'
          '}\n'
          '```';
    }

    // -------------------------------------------------------------
    // 0.28 DIRECT ANSWER MODE (Factual Guidelines & Baseline Thresholds)
    // -------------------------------------------------------------
    if (cleanQ == 'what is normal blood pressure' ||
        cleanQ == 'what is normal blood pressure range' ||
        cleanQ == 'what is normal vital signs ranges' ||
        cleanQ == 'what are normal vital signs ranges' ||
        cleanQ == 'what is considered normal blood pressure' ||
        cleanQ == 'what is a healthy blood pressure') {
      return '```json\n'
          '{\n'
          '  "interactionMode": "directAnswer",\n'
          '  "blocks": [\n'
          '    {\n'
          '      "type": "text",\n'
          '      "text": "### 🩺 Normal Adult Resting Vital Signs Ranges\\n\\nBased on clinical reference standards from WHO and the American Heart Association (ACC/AHA 2024):\\n\\n• **Blood Pressure:** Systolic < 120 mmHg and Diastolic < 80 mmHg\\n• **Resting Heart Rate:** 60 – 100 beats per minute (bpm)\\n• **Body Temperature:** 36.5°C – 37.5°C (97.7°F – 99.5°F)\\n• **Respiratory Rate:** 12 – 20 breaths per minute\\n• **Oxygen Saturation (SpO2):** 95% – 100% on ambient room air"\n'
          '    },\n'
          '    {\n'
          '      "type": "citation",\n'
          '      "guidelineId": "acc_aha_2024_bp",\n'
          '      "title": "2024 ACC/AHA Clinical Practice Guideline for High Blood Pressure",\n'
          '      "organization": "American College of Cardiology / American Heart Association",\n'
          '      "year": 2024,\n'
          '      "url": "https://www.acc.org/guidelines"\n'
          '    }\n'
          '  ]\n'
          '}\n'
          '```';
    }

    // -------------------------------------------------------------
    // 0.3 BLOOD PRESSURE GUIDELINES & DIVERGENCE (ACC/AHA vs NICE/ESC)
    // -------------------------------------------------------------
    final isBloodPressureOrHtnTopic = lower.contains('blood pressure') ||
        lower.contains('hypertension') ||
        lower.contains('bp');
    if ((lower.contains('guideline') && isBloodPressureOrHtnTopic) ||
        lower.contains('what is considered high blood pressure') ||
        lower.contains('stage 1 hypertension') ||
        (lower.contains('blood pressure') && lower.contains('target')) ||
        (lower.contains('bp') && lower.contains('threshold'))) {
      return '```json\n'
          '{\n'
          '  "interactionMode": "clinicalReasoning",\n'
          '  "blocks": [\n'
          '    {\n'
          '      "type": "text",\n'
          '      "text": "### 🩺 Blood Pressure Clinical Practice Guidelines & Thresholds\\n\\nBlood pressure categories establish standardized benchmarks to identify cardiovascular risk and direct therapeutic decisions:\\n\\n• **Systolic Pressure (Top Number):** Arterial wall tension during left ventricular contraction.\\n• **Diastolic Pressure (Bottom Number):** Resting arterial wall tension between cardiac cycles."\n'
          '    },\n'
          '    {\n'
          '      "type": "citation",\n'
          '      "guidelineId": "acc_aha_2024_bp",\n'
          '      "title": "2024 ACC/AHA Clinical Practice Guideline for High Blood Pressure",\n'
          '      "organization": "American College of Cardiology / American Heart Association",\n'
          '      "year": 2024,\n'
          '      "url": "https://www.acc.org/guidelines"\n'
          '    },\n'
          '    {\n'
          '      "type": "citation",\n'
          '      "guidelineId": "nice_ng136_bp",\n'
          '      "title": "Hypertension in adults: diagnosis and management (NG136)",\n'
          '      "organization": "National Institute for Health and Care Excellence (NICE)",\n'
          '      "year": 2023,\n'
          '      "url": "https://www.nice.org.uk/guidance/ng136"\n'
          '    },\n'
          '    {\n'
          '      "type": "evidence_summary",\n'
          '      "summary": "• **ACC/AHA 2024 Framework:** Normal (<120/<80 mmHg), Elevated (120–129/<80 mmHg), Stage 1 Hypertension (130–139/80–89 mmHg), Stage 2 Hypertension (≥140/≥90 mmHg).\\n• **NICE NG136 / ESC 2024 Framework:** Stage 1 Hypertension is defined as in-clinic BP ≥140/90 mmHg confirmed by ABPM/HBPM daytime average ≥135/85 mmHg.\\n• **Clinical Relevance of Divergence:** The ACC/AHA 130/80 threshold is designed to trigger early lifestyle and dietary modifications to prevent vascular damage. European and UK guidelines reserve medication initiation at 140/90 mmHg for individuals with formal cardiovascular risk elevation (QRISK3 ≥10%)."\n'
          '    },\n'
          '    {\n'
          '      "type": "follow_up",\n'
          '      "id": "bp_setting",\n'
          '      "question": "Where was your blood pressure measured?",\n'
          '      "inputType": "single_choice",\n'
          '      "options": [\n'
          '        "Home blood pressure monitor",\n'
          '        "Doctor\'s office / clinic",\n'
          '        "24-hour ambulatory monitor"\n'
          '      ],\n'
          '      "contextKey": "measurement_setting"\n'
          '    },\n'
          '    {\n'
          '      "type": "text",\n'
          '      "text": "Understanding measurement setting is critical: ambulatory daytime and home readings typically measure 5 mmHg lower than clinic readings due to the absence of the white-coat effect."\n'
          '    }\n'
          '  ]\n'
          '}\n'
          '```';
    }

    // -------------------------------------------------------------
    // 1. SPECIFIC PROMPT QUESTIONS (Direct Tailored Answers)
    // -------------------------------------------------------------

    // "Explain systolic vs diastolic"
    if (lower.contains('systolic vs diastolic') ||
        (lower.contains('systolic') && lower.contains('diastolic') && (lower.contains('explain') || lower.contains('difference') || lower.contains('mean')))) {
      return "### 🩺 Systolic vs. Diastolic Blood Pressure Explained\n\n"
          "Blood pressure readings consist of two distinct arterial pressure measurements:\n\n"
          "• **Systolic Pressure (Top Number):**\n"
          "Measures the peak pressure exerted on arterial walls when your heart's left ventricle contracts and ejects blood into the aorta and systemic circulation. An optimal resting systolic reading is **under 120 mmHg**.\n\n"
          "• **Diastolic Pressure (Bottom Number):**\n"
          "Measures the minimum arterial pressure maintained between heartbeats while your cardiac chambers relax and refill with blood. An optimal resting diastolic reading is **under 80 mmHg**.\n\n"
          "```json\n"
          "{\n"
          "  \"type\": \"education_card\",\n"
          "  \"title\": \"Systolic vs Diastolic\",\n"
          "  \"definition\": \"Systolic measures contraction pressure; diastolic measures resting pressure between beats.\",\n"
          "  \"normalRange\": \"< 120/80 mmHg\"\n"
          "}\n"
          "```\n\n"
          "```json\n"
          "{\n"
          "  \"type\": \"follow_up_suggestions\",\n"
          "  \"title\": \"Suggested Follow-ups\",\n"
          "  \"suggestions\": [\n"
          "    {\n"
          "      \"type\": \"follow_up_question\",\n"
          "      \"label\": \"Show my BP trend\",\n"
          "      \"prompt\": \"Show me this patient's blood pressure trend.\"\n"
          "    },\n"
          "    {\n"
          "      \"type\": \"follow_up_question\",\n"
          "      \"label\": \"What can cause high BP?\",\n"
          "      \"prompt\": \"What can cause high blood pressure?\"\n"
          "    },\n"
          "    {\n"
          "      \"type\": \"navigation\",\n"
          "      \"label\": \"View BP History\",\n"
          "      \"destination\": \"blood_pressure_history\"\n"
          "    }\n"
          "  ]\n"
          "}\n"
          "```";
    }

    // Conversational Follow-Up Continuation (e.g. "Why might this happen?", "What can cause this?", "Explain this in more detail")
    if (lower.contains('why might this happen') ||
        lower.contains('what can cause this') ||
        lower.contains('what causes this') ||
        lower.contains('why is this happening') ||
        lower.contains('explain this further') ||
        lower.contains('explain this in more detail') ||
        (lower.contains('explain') && lower.contains('detail'))) {
      final lastAiContent = history != null && history.isNotEmpty
          ? history.reversed.firstWhere((m) => !m.isUser, orElse: () => history.last).content.toLowerCase()
          : '';

      final isGlucoseContext = lastAiContent.contains('glucose') || lastAiContent.contains('sugar');

      if (isGlucoseContext) {
        return "### 🩺 Factors Influencing Blood Glucose Fluctuations\n\n"
            "Blood glucose variations for $patientName can be influenced by several physiological and dietary factors:\n\n"
            "• **Carbohydrate Load & Glycemic Index:** Rapidly absorbed sugars cause acute postprandial glucose spikes.\n"
            "• **Insulin Sensitivity:** Physical inactivity or chronic inflammation reduces cellular glucose uptake.\n"
            "• **Circadian Hormones (Dawn Phenomenon):** Early morning surges of cortisol stimulate hepatic glucose output.\n"
            "• **Stress & Sleep:** Elevated cortisol stimulates glucose release from liver glycogen stores.\n\n"
            "```json\n"
            "{\n"
            "  \"type\": \"follow_up_suggestions\",\n"
            "  \"title\": \"Suggested Next Steps\",\n"
            "  \"suggestions\": [\n"
            "    {\n"
            "      \"type\": \"follow_up_question\",\n"
            "      \"label\": \"How to lower blood sugar?\",\n"
            "      \"prompt\": \"How can I manage blood sugar spikes?\"\n"
            "    },\n"
            "    {\n"
            "      \"type\": \"navigation\",\n"
            "      \"label\": \"View Glucose History\",\n"
            "      \"destination\": \"glucose_history\"\n"
            "    }\n"
            "  ]\n"
            "}\n"
            "```";
      }

      // Default to Blood Pressure physiological context
      return "### 🩺 Factors Influencing Blood Pressure Dynamics\n\n"
          "Elevated readings or blood pressure variations for $patientName can be driven by several key clinical factors:\n\n"
          "• **Peripheral Vascular Resistance:** Constriction of microarterioles increases the resistance against which the left ventricle must pump.\n"
          "• **Dietary Sodium & Fluid Balance:** Excess sodium prompts renal water retention, expanding intravascular blood volume.\n"
          "• **Autonomic Activation:** Stress or inadequate sleep increases sympathetic catecholamine output (epinephrine), raising vascular tone.\n"
          "• **Arterial Compliance:** Chronic vascular stiffness naturally increases systolic wave reflection.\n\n"
          "```json\n"
          "{\n"
          "  \"type\": \"follow_up_suggestions\",\n"
          "  \"title\": \"Suggested Follow-ups\",\n"
          "  \"suggestions\": [\n"
          "    {\n"
          "      \"type\": \"follow_up_question\",\n"
          "      \"label\": \"How to lower blood pressure?\",\n"
          "      \"prompt\": \"How can I lower my blood pressure?\"\n"
          "    },\n"
          "    {\n"
          "      \"type\": \"follow_up_question\",\n"
          "      \"label\": \"Show my BP trend\",\n"
          "      \"prompt\": \"Show me this patient's blood pressure trend.\"\n"
          "    },\n"
          "    {\n"
          "      \"type\": \"navigation\",\n"
          "      \"label\": \"View BP History\",\n"
          "      \"destination\": \"blood_pressure_history\"\n"
          "    }\n"
          "  ]\n"
          "}\n"
          "```";
    }

    // "How can I lower my blood pressure?"
    if (lower.contains('lower') && (lower.contains('blood pressure') || lower.contains('bp'))) {
      return "### 🩺 Evidence-Based Strategies to Lower Blood Pressure\n\n"
          "According to the **American Heart Association (AHA 2024)**, lifestyle modifications can significantly reduce arterial pressure:\n\n"
          "• **DASH Eating Plan:** Emphasizes fruits, vegetables, whole grains, and lean proteins while cutting saturated fats and added sugars (proven to lower systolic BP by 8–14 mmHg).\n"
          "• **Sodium Reduction:** Limit dietary sodium to under 1,500 mg/day for optimal hypertension management.\n"
          "• **Aerobic Exercise:** Aim for at least 150 minutes of moderate-intensity physical activity weekly.\n"
          "• **Stress Reduction & Sleep:** Prioritize 7–9 hours of quality sleep and practice slow deep diaphragmatic breathing.";
    }

    // "What questions should I ask my doctor?"
    if (lower.contains('questions should i ask my doctor') || lower.contains('questions to ask my doctor') || (lower.contains('question') && lower.contains('doctor'))) {
      return "### 🩺 Top 3 Questions to Ask Your Doctor\n\n"
          "When preparing for your medical consultation, consider asking:\n\n"
          "1. **\"What is my target blood pressure and glucose goal based on my personal health history?\"**\n"
          "2. **\"Are my current vital readings and medications safely balanced, or do any doses need adjustment?\"**\n"
          "3. **\"What specific lifestyle or dietary modifications would have the greatest clinical impact on my numbers?\"**\n\n"
          "```json\n"
          "{\n"
          "  \"type\": \"action_button\",\n"
          "  \"label\": \"Export Health Records PDF\",\n"
          "  \"action\": \"export_pdf\",\n"
          "  \"route\": \"/history\"\n"
          "}\n"
          "```";
    }

    // "Does stress increase my heart rate?"
    if (lower.contains('stress') && (lower.contains('heart rate') || lower.contains('pulse'))) {
      return "### 💓 Stress and Heart Rate Response\n\n"
          "Yes, acute emotional or psychological stress directly stimulates the **sympathetic nervous system** (the 'fight-or-flight' response).\n\n"
          "• **Neuroendocrine Cascade:** Adrenaline and cortisol are released, which increase cardiac contractility, elevate heart rate (BPM), and cause peripheral vasoconstriction.\n"
          "• **Normal Recovery:** Once the stressor resolves, the parasympathetic nervous system engages via the vagus nerve to restore baseline heart rate.\n"
          "• **Clinical Recommendation:** If stress-induced palpitations persist while resting, practice 5 minutes of deep box-breathing and record your resting pulse.";
    }

    // "How does water affect my vitals?"
    if (lower.contains('water') && (lower.contains('vital') || lower.contains('affect') || lower.contains('blood pressure'))) {
      return "### 💧 Hydration and Biometric Regulation\n\n"
          "Adequate hydration directly influences your circulatory physiology:\n\n"
          "• **Blood Volume:** Water intake maintains optimal intravascular blood volume. Dehydration lowers total plasma volume, which can cause orthostatic hypotension (a sudden drop in blood pressure when standing) and compensatory tachycardia (elevated heart rate).\n"
          "• **Blood Viscosity:** Proper fluid balance prevents hemoconcentration, enabling smooth arterial blood flow and accurate lab results.\n"
          "• **Electrolyte Balance:** Water helps maintain normal sodium and potassium concentrations essential for cardiac rhythm.";
    }

    // "Why can blood pressure be high?"
    if (lower.contains('why can blood pressure be high') ||
        (detectedIntent == AiIntent.possibleCauses && (lower.contains('blood pressure') || lower.contains('bp') || lower.contains('high')))) {
      return "### 🩺 Potential Factors Influencing Elevated Blood Pressure\n\n"
          "Elevated blood pressure (hypertension) is multifactorial and can be influenced by several physiological and environmental mechanisms:\n\n"
          "**1. Lifestyle & Dietary Factors:**\n"
          "• **Excess Sodium Intake:** Increases intravascular fluid retention, elevating cardiac preload.\n"
          "• **Physical Inactivity:** Reduces vascular compliance and endothelial nitric oxide release.\n\n"
          "**2. Physiological & Autonomic Factors:**\n"
          "• **Acute Stress & Sleep:** Poor sleep quality or chronic stress elevates sympathetic tone and nocturnal blood pressure.\n"
          "• **Arterial Stiffness:** Aging naturally reduces arterial elasticity.\n\n"
          "**3. Clinical Follow-up:**\n"
          "• Track consistent readings and discuss persistent elevations with your healthcare provider.\n\n"
          "*Disclaimer: These potential factors represent general physiological mechanisms and do not constitute an individual diagnosis.*";
    }

    // "What is blood pressure?" / Blood Pressure Definition
    if (lower.contains('what is blood pressure') ||
        (detectedIntent == AiIntent.healthExplanation && (lower.contains('blood pressure') || lower.contains('bp')))) {
      return "### ❤️ Blood Pressure Overview\n\n"
          "**Definition:** Blood pressure measures the force exerted by circulating blood against arterial walls as your heart pumps it through the cardiovascular system.\n\n"
          "**The Two Numbers (AHA/ACC Standards):**\n"
          "• **Systolic (Top number):** Peak arterial pressure when the heart ventricles contract.\n"
          "• **Diastolic (Bottom number):** Minimum resting arterial pressure when the heart relaxes between beats.\n\n"
          "**AHA 2024 Reference Ranges:**\n"
          "• **Normal:** < 120 / < 80 mmHg\n"
          "• **Elevated:** 120–129 / < 80 mmHg\n"
          "• **Stage 1 Hypertension:** 130–139 / 80–89 mmHg\n"
          "• **Stage 2 Hypertension:** ≥ 140 / ≥ 90 mmHg\n"
          "• **Hypertensive Crisis:** > 180 and/or > 120 mmHg (Urgent)\n\n"
          "*Standard healthy resting baseline according to the American Heart Association (AHA): Less than 120/80 mmHg.*";
    }

    // -------------------------------------------------------------
    // 2. DIRECT ACRONYM & METRIC DEFINITIONS (Immediate, Direct Answer)
    // -------------------------------------------------------------
    if (cleanQ.contains('stand for') || 
        cleanQ.startsWith('what is bp') || 
        cleanQ.contains('what does bp mean') || 
        cleanQ == 'bp' ||
        cleanQ.contains('meaning of bp') ||
        cleanQ.contains('what bp means') ||
        cleanQ.contains('definition of bp')) {
      if (cleanQ.contains('bp') || cleanQ.contains('blood pressure')) {
        return "### 🩺 What BP Stands For\n\n"
            "**BP** stands for **Blood Pressure**.\n\n"
            "**What It Means:**\n"
            "Blood pressure is the hydrostatic force exerted by circulating blood against systemic arterial walls as your heart pumps it through your circulatory system.\n\n"
            "**How It Is Measured (e.g. 120/80 mmHg):**\n"
            "• **Systolic (Top number):** Arterial pressure when the heart ventricles contract.\n"
            "• **Diastolic (Bottom number):** Resting arterial pressure when the heart relaxes between beats.\n\n"
            "*Standard healthy resting baseline (AHA 2024): Less than 120/80 mmHg.*";
      }
      if (cleanQ.contains('hr') || cleanQ.contains('heart rate')) {
        return "### 💓 What HR Stands For\n\n"
            "**HR** stands for **Heart Rate** (also called pulse rate).\n\n"
            "It represents the number of cardiac contractions (heartbeats) that occur in one minute (BPM).\n\n"
            "• **Normal resting range:** 60 to 100 BPM for adults.\n"
            "• **Bradycardia:** Slower than 60 BPM (common in endurance athletes).\n"
            "• **Tachycardia:** Faster than 100 BPM at rest.";
      }
      if (cleanQ.contains('spo2') || cleanQ.contains('sp o2') || cleanQ.contains('oxygen sat')) {
        return "### 🫁 What SpO₂ Stands For\n\n"
            "**SpO₂** stands for **Peripheral Capillary Oxygen Saturation**.\n\n"
            "It measures the percentage of hemoglobin in your arterial blood carrying oxygen.\n\n"
            "• **Normal resting range:** 95% – 100% at sea level.\n"
            "• **Clinical concern:** Readings consistently below 90% indicate hypoxemia and require prompt medical evaluation.";
      }
      if (cleanQ.contains('bmi')) {
        return "### ⚖️ What BMI Stands For\n\n"
            "**BMI** stands for **Body Mass Index**.\n\n"
            "It is a clinical screening calculation: weight (kg) divided by height squared (m²).\n\n"
            "• **Normal weight:** 18.5 – 24.9\n"
            "• **Overweight:** 25.0 – 29.9\n"
            "• **Obesity:** ≥ 30.0";
      }
    }

    // -------------------------------------------------------------
    // 2.5 CLINICIAN ACUITY, RISK STRATIFICATION & SOAP ASSESSMENT
    // -------------------------------------------------------------
    if (lower.contains('acuity') ||
        lower.contains('risk score') ||
        lower.contains('risk factor') ||
        lower.contains('news2') ||
        lower.contains('shock index') ||
        lower.contains('clinical risk') ||
        lower.contains('safety check') ||
        (lower.contains('evaluate') && (lower.contains('vital') || lower.contains('target') || lower.contains('patient')))) {
      return _buildAcuityDecisionResponse(
        patientName: patientName,
        context: context,
        retrievedEvidence: retrievedEvidence,
      );
    }

    if (lower.contains('soap') ||
        detectedIntent == AiIntent.doctorPrep ||
        detectedIntent == AiIntent.patientRecordsSummary ||
        lower.contains('clinical summary') ||
        lower.contains("today's health summary")) {
      return _buildSoapSummaryResponse(
        patientName: patientName,
        context: context,
        retrievedEvidence: retrievedEvidence,
      );
    }

    // -------------------------------------------------------------
    // 2.8 PHARMACEUTICAL & CLINICAL CALCULATIONS (Exact Math or Clarify Inputs)
    // -------------------------------------------------------------
    final calcResponse = _tryBuildPharmaCalculationResponse(
      prompt: prompt,
      effectiveQuery: effectiveQuery,
      memory: mem,
      retrievedEvidence: retrievedEvidence,
    );
    if (calcResponse != null) {
      return calcResponse;
    }

    // -------------------------------------------------------------
    // 2.9 LABORATORY & DIAGNOSTIC INTERPRETATION
    // -------------------------------------------------------------
    final labResponse = _tryBuildLabInterpretationResponse(
      prompt: prompt,
      effectiveQuery: effectiveQuery,
      memory: mem,
      context: context,
      retrievedEvidence: retrievedEvidence,
    );
    if (labResponse != null) {
      return labResponse;
    }

    // -------------------------------------------------------------
    // 3. SPECIFIC NUMERICAL READING IN PROMPT (Condition-Adjusted Interpretation)
    // -------------------------------------------------------------
    final bpRegex = RegExp(r'(\d{2,3})\s*[/]\s*(\d{2,3})');
    final bpMatch = bpRegex.firstMatch(prompt);
    if (bpMatch != null) {
      return _buildBpMeasurementAnalysisResponse(
        sys: int.tryParse(bpMatch.group(1)!) ?? 120,
        dia: int.tryParse(bpMatch.group(2)!) ?? 80,
        patientName: patientName,
        context: context,
      );
    }

    final singleVitalResponse = _tryBuildSingleNonBpNumericAnalysis(
      lower: lower,
      patientName: patientName,
      context: context,
    );
    if (singleVitalResponse != null) {
      return singleVitalResponse;
    }

    // -------------------------------------------------------------
    // 4. HISTORICAL TREND ANALYSIS (Strictly Real Readings, Zero Fabricated Data)
    // -------------------------------------------------------------
    if (detectedIntent == AiIntent.vitalTrendAnalysis ||
        lower.contains('changed this month') ||
        lower.contains('trend') ||
        lower.contains('chart') ||
        lower.contains('graph')) {
      return _buildRealTrendResponse(
        lower: lower,
        patientName: patientName,
        context: context,
      );
    }

    // -------------------------------------------------------------
    // 5. CURRENT PATIENT RECORDED VITAL INQUIRY (Zero Hallucination Guarantee)
    // -------------------------------------------------------------
    if (lower.contains('my blood pressure') ||
        lower == 'what is my blood pressure?' ||
        lower == 'what is my blood pressure' ||
        detectedIntent == AiIntent.singleVitalInquiry) {
      return _buildCurrentPatientVitalResponse(
        patientName: patientName,
        context: context,
      );
    }

    // -------------------------------------------------------------
    // 5.5 GENERAL CLINICAL PHARMACOLOGY, MOA, INTERACTIONS & MULTI-TURN DRUG FOLLOW-UPS
    // -------------------------------------------------------------
    final isPersonalPatientMedAudit = rawLower.contains('my medication') ||
        rawLower.contains('my meds') ||
        rawLower.contains('my allergy') ||
        rawLower.contains('my allergies') ||
        rawLower.contains('check medication') ||
        rawLower.contains('medication safety check') ||
        rawLower.contains("patient's medication") ||
        rawLower.contains('patient medication');
    if (!isPersonalPatientMedAudit) {
      final pharmaResponse = _tryBuildPharmacologyResponse(
        prompt: prompt,
        effectiveQuery: effectiveQuery,
        memory: mem,
        context: context,
        retrievedEvidence: retrievedEvidence,
      );
      if (pharmaResponse != null) {
        return pharmaResponse;
      }
    }

    // -------------------------------------------------------------
    // 6. PATIENT MEDICATIONS, ALLERGIES & PHARMACOLOGY SAFETY
    // -------------------------------------------------------------
    if (isPersonalPatientMedAudit ||
        (context != null &&
            (lower.contains('medication') ||
                lower.contains('allergy') ||
                lower.contains('allergies') ||
                lower.contains('my pill') ||
                lower.contains('my meds')))) {
      return _buildMedicationSafetyResponse(
        patientName: patientName,
        context: context,
      );
    }

    // -------------------------------------------------------------
    // 7. CONVERSATIONAL GREETING
    // -------------------------------------------------------------
    if (detectedIntent == AiIntent.conversational) {
      return "Hello $patientName! I am **VitalAI**, your specialized healthcare & clinical AI assistant.\n\n"
          "Ask me naturally about medicine, clinical pharmacology, drug interactions, pathophysiology, lab interpretation, pharmaceutical calculations, or patient-specific telemetry — across multi-turn conversations.\n\n"
          "**Examples of what we can explore:**\n"
          "• Pharmacology: *\"Explain metformin's mechanism of action and renal eGFR cutoffs\"*\n"
          "• Lab / Calculations: *\"Interpret a serum potassium of 5.9 mEq/L\"* or *\"Calculate CrCl\"*\n"
          "• Clinical review: *\"Assess clinical acuity & risk factors\"* or *\"My blood pressure is 135/85, what does this mean?\"*";
    }

    // -------------------------------------------------------------
    // 8. EVIDENCE-GROUNDED GENERAL TOPIC FALLBACK
    // -------------------------------------------------------------
    return _buildEvidenceGroundedFallback(
      prompt: prompt,
      patientName: patientName,
      context: context,
      retrievedEvidence: retrievedEvidence,
      evidenceBundle: evidenceBundle,
    );
  }

  String _buildAcuityDecisionResponse({
    required String patientName,
    HealthContext? context,
    List<ClinicalEvidence>? retrievedEvidence,
  }) {
    final assessment = context?.clinicalAssessment ??
        clinicalDecisionService.evaluatePatient(
          context: context,
          latestRecord: context?.latestRecord,
          history: context?.recentRecords ?? const [],
        );

    final blocks = <Map<String, dynamic>>[];

    final hemSummary = StringBuffer();
    if (assessment.bpClassification != null) {
      hemSummary.writeln('• **BP Classification:** ${assessment.bpClassification}');
    }
    hemSummary.writeln(
      '• **Condition-Adjusted Target:** ${assessment.bpTarget.formattedTarget} *(${assessment.bpTarget.guidelineSource})*',
    );
    if (assessment.hemodynamics.meanArterialPressure != null) {
      hemSummary.writeln(
        '• **Mean Arterial Pressure (MAP):** ${assessment.hemodynamics.meanArterialPressure!.toStringAsFixed(0)} mmHg',
      );
    }
    if (assessment.hemodynamics.pulsePressure != null) {
      hemSummary.writeln(
        '• **Pulse Pressure:** ${assessment.hemodynamics.pulsePressure!.toStringAsFixed(0)} mmHg',
      );
    }
    if (assessment.hemodynamics.shockIndex != null) {
      hemSummary.writeln(
        '• **Shock Index (HR/SBP):** ${assessment.hemodynamics.shockIndex!.toStringAsFixed(2)}',
      );
    }

    blocks.add({
      'type': 'text',
      'text': '### 🩺 Clinical Acuity & Risk Stratification — $patientName\n\n'
          '• **Acuity Tier:** **${assessment.acuityLevel.label}** *(NEWS2-inspired score: ${assessment.news2Score}, Composite Acuity: ${assessment.compositeAcuityScore})*\n'
          '${hemSummary.toString().trimRight()}',
    });

    if (assessment.hasCriticalAlert || assessment.alerts.any((a) => a.severity == 'high')) {
      final topAlert = assessment.alerts.firstWhere(
        (a) => a.severity == 'critical',
        orElse: () => assessment.alerts.first,
      );
      blocks.add({
        'type': 'warning',
        'severity': assessment.hasCriticalAlert ? 'emergency' : 'warning',
        'title': assessment.hasCriticalAlert
            ? 'CRITICAL CLINICAL ALERT: ${topAlert.title}'
            : 'Clinical Safety Alert: ${topAlert.title}',
        'message': '${topAlert.message}${topAlert.recommendation != null ? ' Action: ${topAlert.recommendation}' : ''}',
        'actionSteps': assessment.clinicalNextSteps.take(3).toList(),
        'isEmergency': assessment.hasCriticalAlert,
        if (assessment.hasCriticalAlert) 'emergencyPhone': '911',
      });
    }

    for (final gid in assessment.relevantGuidelineIds.take(3)) {
      final ev = clinicalEvidenceService.getGuidelineById(gid);
      if (ev != null) {
        blocks.add({
          'type': 'citation',
          'guidelineId': ev.id,
          'title': ev.title,
          'organization': ev.organization,
          'year': ev.effectiveYear,
          'url': ev.url,
          'relevantPassage': ev.extractedPassage,
        });
      }
    }

    blocks.add({
      'type': 'clinical_summary',
      'patientName': patientName,
      'assessment': assessment.clinicalSummary,
      'considerations': assessment.contributingFactors,
      'nextSteps': assessment.clinicalNextSteps,
    });

    final payload = {
      'interactionMode': 'clinicalReasoning',
      'blocks': blocks,
    };

    final riskCard = {
      'type': 'risk_gauge_card',
      'title': 'Clinical Acuity Risk — $patientName',
      'scorePercentage': assessment.riskPercentage,
      'riskLevel': assessment.acuityLevel.riskCardLevel,
      'categoryDescription':
          '${assessment.acuityLevel.label} • NEWS2 ${assessment.news2Score} • Target ${assessment.bpTarget.formattedTarget}',
      'contributingFactors': assessment.contributingFactors,
      'recommendation': assessment.clinicalNextSteps.isNotEmpty
          ? assessment.clinicalNextSteps.first
          : 'Continue standard monitoring.',
    };

    return '```json\n${jsonEncode(payload)}\n```\n\n```json\n${jsonEncode(riskCard)}\n```';
  }

  String _buildSoapSummaryResponse({
    required String patientName,
    HealthContext? context,
    List<ClinicalEvidence>? retrievedEvidence,
  }) {
    final assessment = context?.clinicalAssessment ??
        clinicalDecisionService.evaluatePatient(
          context: context,
          latestRecord: context?.latestRecord,
          history: context?.recentRecords ?? const [],
        );

    final soapText = clinicalDecisionService.buildSoapNote(
      patientName: patientName,
      age: context?.age ?? 30,
      gender: context?.gender ?? 'Unknown',
      conditions: context?.conditions ?? const [],
      medications: context?.medications ?? const [],
      allergies: context?.allergies ?? const [],
      medicalNotes: context?.medicalNotes ?? '',
      latestRecord: context?.latestRecord,
      context: context,
      assessment: assessment,
    );

    final blocks = <Map<String, dynamic>>[
      {
        'type': 'text',
        'text': '### 📋 Point-of-Care Clinical SOAP Summary — $patientName\n\n$soapText',
      },
      {
        'type': 'clinical_summary',
        'patientName': patientName,
        'assessment': assessment.clinicalSummary,
        'considerations': assessment.contributingFactors,
        'nextSteps': assessment.clinicalNextSteps,
      },
    ];

    for (final gid in assessment.relevantGuidelineIds.take(2)) {
      final ev = clinicalEvidenceService.getGuidelineById(gid);
      if (ev != null) {
        blocks.add({
          'type': 'citation',
          'guidelineId': ev.id,
          'title': ev.title,
          'organization': ev.organization,
          'year': ev.effectiveYear,
          'url': ev.url,
          'relevantPassage': ev.extractedPassage,
        });
      }
    }

    blocks.add({
      'type': 'action',
      'actionId': 'export_clinical_history',
      'label': 'Open Full History & Export Report',
      'action': 'navigate',
      'route': '/history',
    });

    return '```json\n${jsonEncode({'interactionMode': 'clinicalReasoning', 'blocks': blocks})}\n```';
  }

  String _buildBpMeasurementAnalysisResponse({
    required int sys,
    required int dia,
    required String patientName,
    HealthContext? context,
  }) {
    final assessment = clinicalDecisionService.evaluatePatient(
      context: context,
      overrideSystolic: sys.toDouble(),
      overrideDiastolic: dia.toDouble(),
    );

    String category;
    String status;
    String clinicalGuidance;

    if (sys >= 180 || dia >= 120) {
      final alertMsg = assessment.alerts.isNotEmpty
          ? assessment.alerts.first.recommendation ?? ''
          : 'Screen immediately for end-organ damage symptoms (chest pain, dyspnea, neuro deficits, AKI).';
      return "⚠️ **CRITICAL EMERGENCY ALERT: Hypertensive Crisis ($sys/$dia mmHg)**\n\n"
          "According to the **American Heart Association (AHA 2024)**, blood pressure exceeding **180/120 mmHg** requires urgent medical attention.\n\n"
          "• **Immediate Protocol:** If accompanied by chest pain, severe headache, shortness of breath, or vision changes, call **911** immediately.\n"
          "• **Clinical Action:** $alertMsg\n\n"
          "```json\n"
          "{\n"
          "  \"type\": \"blood_pressure_card\",\n"
          "  \"title\": \"Hypertensive Crisis Alert\",\n"
          "  \"value\": \"$sys/$dia\",\n"
          "  \"unit\": \"mmHg\",\n"
          "  \"status\": \"high\",\n"
          "  \"subtitle\": \"AHA Crisis Threshold\"\n"
          "}\n"
          "```";
    } else if (sys >= 140 || dia >= 90) {
      category = "Stage 2 Hypertension";
      clinicalGuidance =
          "Exceeds both the **ACC/AHA 2024** Stage 2 threshold and **NICE NG136** diagnostic threshold (**140/90 mmHg**). "
          "Target for this profile: **${assessment.bpTarget.formattedTarget}** (${assessment.bpTarget.guidelineSource}).";
      status = "high";
    } else if (sys >= 130 || dia >= 80) {
      category = "Stage 1 Hypertension";
      clinicalGuidance =
          "Based on **AHA/ACC 2024 guidelines**, 130–139 / 80–89 mmHg is **Stage 1 Hypertension** "
          "(whereas UK NICE defines clinic Stage 1 at ≥140/90 mmHg). "
          "Target for this profile: **${assessment.bpTarget.formattedTarget}** (${assessment.bpTarget.guidelineSource}).";
      status = "elevated";
    } else if (sys >= 120 && dia < 80) {
      category = "Elevated Blood Pressure";
      clinicalGuidance =
          "Systolic is 120–129 mmHg with diastolic <80 mmHg. "
          "Target for this profile: **${assessment.bpTarget.formattedTarget}** (${assessment.bpTarget.guidelineSource}).";
      status = "elevated";
    } else {
      category = "Normal / Optimal";
      clinicalGuidance =
          "Reading falls within optimal resting range (<120/80 mmHg) and meets target **${assessment.bpTarget.formattedTarget}**.";
      status = "normal";
    }

    final mapVal = assessment.hemodynamics.meanArterialPressure?.toStringAsFixed(0);
    final ppVal = assessment.hemodynamics.pulsePressure?.toStringAsFixed(0);
    final siVal = assessment.hemodynamics.shockIndex?.toStringAsFixed(2);
    final hemLine = [
      if (mapVal != null) 'MAP $mapVal mmHg',
      if (ppVal != null) 'Pulse Pressure $ppVal mmHg',
      if (siVal != null) 'Shock Index $siVal',
    ].join(' • ');

    final alertSection = assessment.alerts.where((a) => a.severity != 'info').isNotEmpty
        ? '\n• **Clinical Safety Alerts:** ${assessment.alerts.where((a) => a.severity != 'info').map((a) => a.title).join('; ')}'
        : '';

    return "### 🩺 Clinical Analysis: $sys/$dia mmHg\n\n"
        "• **Classification:** **$category** *(${assessment.bpClassification ?? 'ACC/AHA Guidelines'})*\n"
        "• **Clinical Interpretation:** $clinicalGuidance\n"
        "${hemLine.isNotEmpty ? '• **Derived Hemodynamics:** $hemLine\n' : ''}"
        "$alertSection\n\n"
        "```json\n"
        "{\n"
        "  \"type\": \"blood_pressure_card\",\n"
        "  \"title\": \"Blood Pressure Assessment\",\n"
        "  \"value\": \"$sys/$dia\",\n"
        "  \"unit\": \"mmHg\",\n"
        "  \"status\": \"$status\",\n"
        "  \"subtitle\": \"$category\"\n"
        "}\n"
        "```\n\n"
        "```json\n"
        "{\n"
        "  \"type\": \"follow_up_suggestions\",\n"
        "  \"title\": \"Suggested Follow-ups\",\n"
        "  \"suggestions\": [\n"
        "    {\n"
        "      \"type\": \"follow_up_question\",\n"
        "      \"label\": \"Show my BP trend\",\n"
        "      \"prompt\": \"Show me this patient's blood pressure trend.\"\n"
        "    },\n"
        "    {\n"
        "      \"type\": \"follow_up_question\",\n"
        "      \"label\": \"What can cause high BP?\",\n"
        "      \"prompt\": \"What can cause high blood pressure?\"\n"
        "    },\n"
        "    {\n"
        "      \"type\": \"follow_up_question\",\n"
        "      \"label\": \"Explain systolic vs diastolic\",\n"
        "      \"prompt\": \"Explain systolic vs diastolic blood pressure.\"\n"
        "    },\n"
        "    {\n"
        "      \"type\": \"navigation\",\n"
        "      \"label\": \"View BP History\",\n"
        "      \"destination\": \"blood_pressure_history\"\n"
        "    }\n"
        "  ]\n"
        "}\n"
        "```";
  }

  String? _tryBuildSingleNonBpNumericAnalysis({
    required String lower,
    required String patientName,
    HealthContext? context,
  }) {
    final spo2Match = RegExp(r'(?:spo2|oxygen|saturation)\D{0,12}(\d{2,3})\s*%?').firstMatch(lower);
    if (spo2Match != null) {
      final spo2 = double.tryParse(spo2Match.group(1)!);
      if (spo2 != null && spo2 >= 40 && spo2 <= 100) {
        final assessment = clinicalDecisionService.evaluatePatient(context: context, overrideSpo2: spo2);
        return _formatSingleMetricAssessment(
          title: 'Oxygen Saturation (SpO₂ ${spo2.toInt()}%)',
          patientName: patientName,
          assessment: assessment,
        );
      }
    }

    final glucoseMatch = RegExp(r'(?:glucose|blood sugar|sugar|fpg)\D{0,12}(\d{2,3})\s*(?:mg/dl)?').firstMatch(lower);
    if (glucoseMatch != null) {
      final glucose = double.tryParse(glucoseMatch.group(1)!);
      if (glucose != null && glucose >= 20 && glucose <= 800) {
        final assessment = clinicalDecisionService.evaluatePatient(context: context, overrideGlucose: glucose);
        return _formatSingleMetricAssessment(
          title: 'Blood Glucose (${glucose.toInt()} mg/dL)',
          patientName: patientName,
          assessment: assessment,
        );
      }
    }

    final hrMatch = RegExp(r'(?:heart rate|pulse|hr)\D{0,12}(\d{2,3})\s*(?:bpm)?').firstMatch(lower);
    if (hrMatch != null) {
      final hr = double.tryParse(hrMatch.group(1)!);
      if (hr != null && hr >= 25 && hr <= 250) {
        final assessment = clinicalDecisionService.evaluatePatient(context: context, overridePulse: hr);
        return _formatSingleMetricAssessment(
          title: 'Heart Rate (${hr.toInt()} bpm)',
          patientName: patientName,
          assessment: assessment,
        );
      }
    }

    return null;
  }

  String _formatSingleMetricAssessment({
    required String title,
    required String patientName,
    required ClinicalAssessment assessment,
  }) {
    final blocks = <Map<String, dynamic>>[
      {
        'type': 'text',
        'text': '### 🩺 Clinical Evaluation: $title ($patientName)\n\n'
            '• **Acuity Tier:** **${assessment.acuityLevel.label}** *(NEWS2 ${assessment.news2Score})*\n'
            '• **Clinical Summary:** ${assessment.clinicalSummary}',
      },
      if (assessment.alerts.where((a) => a.severity != 'info').isNotEmpty)
        {
          'type': 'warning',
          'severity': assessment.hasCriticalAlert ? 'emergency' : 'warning',
          'title': assessment.alerts.first.title,
          'message': assessment.alerts.first.message,
          'actionSteps': assessment.clinicalNextSteps,
          'isEmergency': assessment.hasCriticalAlert,
          if (assessment.hasCriticalAlert) 'emergencyPhone': '911',
        },
    ];
    for (final gid in assessment.relevantGuidelineIds.take(2)) {
      final ev = clinicalEvidenceService.getGuidelineById(gid);
      if (ev != null) {
        blocks.add({
          'type': 'citation',
          'guidelineId': ev.id,
          'title': ev.title,
          'organization': ev.organization,
          'year': ev.effectiveYear,
          'url': ev.url,
          'relevantPassage': ev.extractedPassage,
        });
      }
    }
    return '```json\n${jsonEncode({'interactionMode': 'clinicalReasoning', 'blocks': blocks})}\n```';
  }

  String _buildRealTrendResponse({
    required String lower,
    required String patientName,
    HealthContext? context,
  }) {
    final isGlucose = lower.contains('glucose') || lower.contains('sugar');
    final isPulse = lower.contains('pulse') || lower.contains('heart rate');
    final realRecords = context?.recentRecords ?? const [];

    if (isGlucose) {
      final glucosePoints = realRecords
          .where((r) => r.glucoseValue != null)
          .toList();
      final totalCount = mathMaxInt(glucosePoints.length, context?.glucoseTrend.totalReadings ?? 0);
      if (totalCount < 2) {
        return "### 📈 Blood Glucose Trend Analysis for $patientName\n\n"
            "There are only **$totalCount glucose reading${totalCount == 1 ? '' : 's'}** recorded for **$patientName**. Under VitalAI's **Zero-Hallucination Clinical Policy**, longitudinal charts are not fabricated from missing data.\n\n"
            "```json\n${jsonEncode({'type': 'action_button', 'label': 'Record Blood Glucose', 'action': 'log_vital', 'route': '/add-vital'})}\n```";
      }
      final points = glucosePoints.length >= 2
          ? glucosePoints.map((r) => r.glucoseValue!).toList()
          : [
              context!.glucoseTrend.lowest ?? context.glucoseTrend.average!,
              context.glucoseTrend.average!,
              context.glucoseTrend.highest ?? context.glucoseTrend.average!,
            ];
      final labels = glucosePoints.length >= 2
          ? glucosePoints.map((r) => '${r.dateTime.month}/${r.dateTime.day}').toList()
          : ['Low', 'Avg', 'Peak'];
      final avg = (context?.glucoseTrend.average ??
              (points.reduce((a, b) => a + b) / points.length))
          .round();
      final direction = context?.glucoseTrend.direction ?? 'Stable';

      return "### 📈 Blood Glucose Trend for $patientName\n\n"
          "• **Recorded Readings:** $totalCount measurements\n"
          "• **Average Glucose:** **$avg mg/dL** (ADA Fasting Target < 100 mg/dL; Diabetes Pre-prandial 80–130 mg/dL)\n"
          "• **Trend Trajectory:** **$direction**\n\n"
          "```json\n${jsonEncode({'type': 'trend_chart', 'title': 'Glucose Trend ($patientName)', 'metricType': 'glucose', 'dataPoints': points, 'labels': labels, 'summary': 'Average glucose is $avg mg/dL ($direction).'})}\n```\n\n"
          "```json\n${jsonEncode({'type': 'action_button', 'label': 'View Full History & Charts', 'action': 'navigate', 'route': '/charts'})}\n```";
    }

    if (isPulse) {
      final pulsePoints = realRecords.where((r) => r.pulseRate != null).toList();
      final totalCount = mathMaxInt(pulsePoints.length, context?.pulseTrend.totalReadings ?? 0);
      if (totalCount < 2) {
        return "### 📈 Heart Rate Trend Analysis for $patientName\n\n"
            "There are only **$totalCount pulse reading${totalCount == 1 ? '' : 's'}** recorded for **$patientName**. Record at least 2 readings to plot a verified longitudinal curve.\n\n"
            "```json\n${jsonEncode({'type': 'action_button', 'label': 'Record Pulse Rate', 'action': 'log_vital', 'route': '/add-vital'})}\n```";
      }
      final points = pulsePoints.length >= 2
          ? pulsePoints.map((r) => r.pulseRate!).toList()
          : [
              context!.pulseTrend.lowest ?? context.pulseTrend.average!,
              context.pulseTrend.average!,
              context.pulseTrend.highest ?? context.pulseTrend.average!,
            ];
      final labels = pulsePoints.length >= 2
          ? pulsePoints.map((r) => '${r.dateTime.month}/${r.dateTime.day}').toList()
          : ['Low', 'Avg', 'Peak'];
      final avg = (context?.pulseTrend.average ??
              (points.reduce((a, b) => a + b) / points.length))
          .round();
      final direction = context?.pulseTrend.direction ?? 'Stable';

      return "### 📈 Heart Rate Trend for $patientName\n\n"
          "• **Recorded Readings:** $totalCount measurements\n"
          "• **Average Resting HR:** **$avg bpm** (AHA Adult Normal 60–100 bpm)\n"
          "• **Trend Trajectory:** **$direction**\n\n"
          "```json\n${jsonEncode({'type': 'trend_chart', 'title': 'Heart Rate Trend ($patientName)', 'metricType': 'pulse', 'dataPoints': points, 'labels': labels, 'summary': 'Average resting pulse is $avg bpm ($direction).'})}\n```\n\n"
          "```json\n${jsonEncode({'type': 'action_button', 'label': 'View Full History & Charts', 'action': 'navigate', 'route': '/charts'})}\n```";
    }

    // Default: Blood Pressure Trend
    final bpPoints = realRecords.where((r) => r.systolic != null && r.diastolic != null).toList();
    final bpReadings = mathMaxInt(bpPoints.length, context?.bpSystolicTrend.totalReadings ?? 0);
    final bpDirection = context?.bpSystolicTrend.direction ?? 'Stable';

    if (bpReadings < 2) {
      final singleNote = bpReadings == 1 && context?.bpSystolicTrend.average != null
          ? 'Latest single reading: **${context!.bpSystolicTrend.average!.round()}/${(context.bpDiastolicTrend.average ?? 80).round()} mmHg**.'
          : 'No readings recorded yet.';
      return "### 📈 Blood Pressure Trend Analysis\n\n"
          "I only have **$bpReadings blood-pressure reading${bpReadings == 1 ? '' : 's'}** recorded for **$patientName**, which is insufficient to calculate a reliable historical trend. $singleNote\n\n"
          "To analyze trend trajectories safely without synthetic data, please record consistent morning and evening readings.\n\n"
          "```json\n"
          "{\n"
          "  \"type\": \"action_button\",\n"
          "  \"label\": \"Record Blood Pressure\",\n"
          "  \"action\": \"log_vital\",\n"
          "  \"route\": \"/add-vital\"\n"
          "}\n"
          "```";
    }

    final sysAvg = context!.bpSystolicTrend.average!.round();
    final diaAvg = (context.bpDiastolicTrend.average ?? 80).round();
    final direction = (bpDirection == 'no_data' || bpDirection.isEmpty) ? 'Stable' : bpDirection;
    final bpTarget = clinicalDecisionService.resolveBpTarget(
      conditions: context.conditions,
      medicalNotes: context.medicalNotes,
    );
    final category = clinicalDecisionService.classifyBloodPressure(
      systolic: sysAvg.toDouble(),
      diastolic: diaAvg.toDouble(),
      bpTarget: bpTarget,
      hasCkd: context.conditions.any((c) => c.toLowerCase().contains('ckd') || c.toLowerCase().contains('kidney')),
      hasDiabetes: context.conditions.any((c) => c.toLowerCase().contains('diabet')),
    );

    final List<double> points;
    final List<String> labels;
    if (bpPoints.length >= 2) {
      final slice = bpPoints.length > 7 ? bpPoints.sublist(bpPoints.length - 7) : bpPoints;
      points = slice.map((r) => r.systolic!).toList();
      labels = slice.map((r) => '${r.dateTime.month}/${r.dateTime.day}').toList();
    } else {
      final low = (context.bpSystolicTrend.lowest ?? sysAvg).toDouble();
      final high = (context.bpSystolicTrend.highest ?? sysAvg).toDouble();
      points = [low, sysAvg.toDouble(), high];
      labels = ['Lowest', 'Average', 'Peak'];
    }

    final chartJson = jsonEncode({
      'type': 'trend_chart',
      'title': 'Blood Pressure (Verified Trend)',
      'metricType': 'bp',
      'dataPoints': points,
      'labels': labels,
      'summary': 'Overall trend is $direction with an average systolic reading of $sysAvg mmHg (Target ${bpTarget.formattedTarget}).',
    });

    return "### 📈 Blood Pressure Trend for $patientName\n\n"
        "• **Recorded Readings:** $bpReadings measurements\n"
        "• **Average BP:** **$sysAvg/$diaAvg mmHg** ($category)\n"
        "• **Personalized Target:** **${bpTarget.formattedTarget}** *(${bpTarget.guidelineSource})*\n"
        "• **Trend Trajectory:** **$direction**\n\n"
        "```json\n$chartJson\n```\n\n"
        "```json\n"
        "{\n"
        "  \"type\": \"action_button\",\n"
        "  \"label\": \"View Full History & Charts\",\n"
        "  \"action\": \"navigate\",\n"
        "  \"route\": \"/charts\"\n"
        "}\n"
        "```\n\n"
        "```json\n"
        "{\n"
        "  \"type\": \"follow_up_suggestions\",\n"
        "  \"title\": \"Related Questions & Actions\",\n"
        "  \"suggestions\": [\n"
        "    {\n"
        "      \"type\": \"follow_up_question\",\n"
        "      \"label\": \"Why might this happen?\",\n"
        "      \"prompt\": \"Why might my blood pressure trend this way?\"\n"
        "    },\n"
        "    {\n"
        "      \"type\": \"follow_up_question\",\n"
        "      \"label\": \"How to lower blood pressure?\",\n"
        "      \"prompt\": \"How can I lower my blood pressure?\"\n"
        "    },\n"
        "    {\n"
        "      \"type\": \"navigation\",\n"
        "      \"label\": \"View BP History\",\n"
        "      \"destination\": \"blood_pressure_history\"\n"
        "    },\n"
        "    {\n"
        "      \"type\": \"view_vital\",\n"
        "      \"label\": \"View Blood Pressure Charts\",\n"
        "      \"vital\": \"blood_pressure\"\n"
        "    }\n"
        "  ]\n"
        "}\n"
        "```";
  }

  String _buildCurrentPatientVitalResponse({
    required String patientName,
    HealthContext? context,
  }) {
    if (context == null || !context.bpSystolicTrend.hasData) {
      return '```json\n'
          '{\n'
          '  "blocks": [\n'
          '    {\n'
          '      "type": "text",\n'
          '      "text": "### 🩺 Blood Pressure Status for $patientName\\n\\nThere are currently **no blood pressure measurements recorded** for $patientName in VitalAI.\\n\\nUnder VitalAI\'s **Zero-Hallucination Clinical Policy**, biometric values are never simulated or assumed without verified clinical records."\n'
          '    },\n'
          '    {\n'
          '      "type": "follow_up",\n'
          '      "id": "record_bp_prompt",\n'
          '      "question": "Would you like to record a blood pressure reading now?",\n'
          '      "inputType": "single_choice",\n'
          '      "options": [\n'
          '        "Record Blood Pressure",\n'
          '        "Record Other Vitals",\n'
          '        "Not now"\n'
          '      ],\n'
          '      "contextKey": "record_action"\n'
          '    }\n'
          '  ]\n'
          '}\n'
          '```';
    }

    final sys = context.latestRecord?.systolic?.round() ?? context.bpSystolicTrend.average!.round();
    final dia = context.latestRecord?.diastolic?.round() ?? (context.bpDiastolicTrend.average ?? 80).round();
    final direction = context.bpSystolicTrend.direction;
    final assessment = context.clinicalAssessment ??
        clinicalDecisionService.evaluatePatient(
          context: context,
          latestRecord: context.latestRecord,
          history: context.recentRecords,
        );

    final mapVal = assessment.hemodynamics.meanArterialPressure?.toStringAsFixed(0);
    final siVal = assessment.hemodynamics.shockIndex?.toStringAsFixed(2);
    final extraTelemetry = [
      if (assessment.bpClassification != null) '• **Clinical Category:** ${assessment.bpClassification}',
      '• **Personalized Target:** ${assessment.bpTarget.formattedTarget} (${assessment.bpTarget.guidelineSource})',
      if (mapVal != null) '• **Derived MAP:** $mapVal mmHg${siVal != null ? ' • **Shock Index:** $siVal' : ''}',
    ].join('\n');

    return "### 🩺 Recorded Blood Pressure for $patientName\n\n"
        "• **Latest Average / Reading:** **$sys/$dia mmHg**\n"
        "• **30-Day Trend:** **$direction**\n"
        "$extraTelemetry\n\n"
        "```json\n"
        "{\n"
        "  \"type\": \"blood_pressure_card\",\n"
        "  \"title\": \"Current Blood Pressure\",\n"
        "  \"value\": \"$sys/$dia\",\n"
        "  \"unit\": \"mmHg\",\n"
        "  \"status\": \"${sys >= 140 || dia >= 90 ? 'high' : (sys >= 130 || dia >= 80 ? 'elevated' : 'normal')}\",\n"
        "  \"subtitle\": \"Patient: $patientName • ${assessment.acuityLevel.label}\"\n"
        "}\n"
        "```";
  }

  String? _tryBuildPharmaCalculationResponse({
    required String prompt,
    required String effectiveQuery,
    required ConversationMemorySnapshot memory,
    List<ClinicalEvidence>? retrievedEvidence,
  }) {
    final lower = effectiveQuery.toLowerCase();
    final combinedHistory = [
      ...memory.recentTurns.where((m) => m.isUser).map((m) => m.content),
      prompt,
    ].join(' ').toLowerCase();

    // Helper to get the most recent numeric value matching a regex (honoring user corrections!)
    double? lastMatchNum(RegExp re, String source) {
      final matches = re.allMatches(source).toList();
      if (matches.isEmpty) return null;
      return double.tryParse(matches.last.group(1)!);
    }

    // 1. Cockcroft-Gault Creatinine Clearance (CrCl)
    if (lower.contains('cockcroft') ||
        lower.contains('creatinine clearance') ||
        lower.contains('crcl')) {
      final searchSpace = combinedHistory;
      final age = lastMatchNum(RegExp(r'(\d{1,3})\s*(?:-?\s*year-?\s*old|yo|yrs?|years?\s+old)\b'), searchSpace) ??
          lastMatchNum(RegExp(r'\bage\s*[:=]?\s*(\d{1,3})\b'), searchSpace);
      double? weightKg = lastMatchNum(RegExp(r'(\d+(?:\.\d+)?)\s*kg\b'), searchSpace);
      if (weightKg == null) {
        final lbs = lastMatchNum(RegExp(r'(\d+(?:\.\d+)?)\s*(?:lb|lbs|pounds?)\b'), searchSpace);
        if (lbs != null) weightKg = lbs * 0.453592;
      }
      final scr = lastMatchNum(
            RegExp(r'(?:scr|serum creatinine|creatinine)\s*(?:of|is|=|:)?\s*(\d+(?:\.\d+)?)\s*(?:mg/dl)?'),
            searchSpace,
          ) ??
          lastMatchNum(RegExp(r'(\d+(?:\.\d+)?)\s*mg/dl'), searchSpace);
      final isFemale = RegExp(r'\b(female|woman|girl|f)\b').hasMatch(searchSpace);
      final isMale = RegExp(r'\b(male|man|boy|m)\b').hasMatch(searchSpace);

      if (age == null || weightKg == null || scr == null || scr <= 0 || (!isFemale && !isMale)) {
        final missing = <String>[
          if (age == null) 'age (years)',
          if (weightKg == null) 'body weight (kg, using IBW/AdjBW if obese)',
          if (scr == null || scr <= 0) 'serum creatinine (mg/dL)',
          if (!isFemale && !isMale) 'sex at birth (for 0.85 female factor)',
        ];
        return "### 🧮 Cockcroft-Gault Creatinine Clearance (CrCl)\n\n"
            "**Formula:** `CrCl (mL/min) = [(140 − Age) × Weight (kg)] / (72 × SCr [mg/dL])` *(× 0.85 if female)*.\n\n"
            "**Missing Required Inputs:** ${missing.join(', ')}.\n"
            "Please provide those exact values so I can compute the clearance without guessing.";
      }

      final baseCrCl = ((140.0 - age) * weightKg) / (72.0 * scr);
      final crCl = isFemale ? baseCrCl * 0.85 : baseCrCl;
      final corrNote = memory.userCorrections.isNotEmpty
          ? '\n> **Updated Parameter Applied:** Using latest values (`age ${age.toStringAsFixed(0)}y`, `weight ${weightKg.toStringAsFixed(1)} kg`, `SCr ${scr.toStringAsFixed(2)} mg/dL`).\n'
          : '';

      return "### 🧮 Cockcroft-Gault Creatinine Clearance Result\n"
          "$corrNote\n"
          "• **Calculated CrCl:** **${crCl.toStringAsFixed(1)} mL/min**\n"
          "• **Inputs Used:** Age **${age.toStringAsFixed(0)} years**, Weight **${weightKg.toStringAsFixed(1)} kg**, SCr **${scr.toStringAsFixed(2)} mg/dL**, Sex **${isFemale ? 'Female (× 0.85)' : 'Male'}**\n"
          "• **Step-by-Step:** `((140 − ${age.toStringAsFixed(0)}) × ${weightKg.toStringAsFixed(1)}) / (72 × ${scr.toStringAsFixed(2)})${isFemale ? ' × 0.85' : ''} = ${crCl.toStringAsFixed(1)} mL/min`\n"
          "• **Clinical Nuances:** Use Ideal Body Weight (IBW) in normal-weight/obese adults (or Adjusted Body Weight if TBW > 120–130% IBW), and avoid relying on Cockcroft-Gault alone in unstable/acute kidney injury or extremes of muscle mass.";
    }

    // 2. Pediatric / Weight-Based Dosing (mg/kg or mg/kg/day)
    if (lower.contains('mg/kg') || lower.contains('pediatric dos') || lower.contains('weight-based dos')) {
      final isPerDay = lower.contains('mg/kg/day') || lower.contains('/day');
      final searchSpace = combinedHistory;
      final dosePerKg = lastMatchNum(RegExp(r'(\d+(?:\.\d+)?)\s*mg/kg(?:/day)?'), searchSpace);
      double? weightKg = lastMatchNum(RegExp(r'(\d+(?:\.\d+)?)\s*kg\b'), searchSpace);
      if (weightKg == null) {
        final lbs = lastMatchNum(RegExp(r'(\d+(?:\.\d+)?)\s*(?:lb|lbs|pounds?)\b'), searchSpace);
        if (lbs != null) weightKg = lbs * 0.453592;
      }

      if (dosePerKg == null || weightKg == null) {
        return "### 🧮 Weight-Based / Pediatric Dosing Calculation\n\n"
            "**Formula:** `Total Dose = Dose (mg/kg) × Patient Weight (kg)`, divided by daily frequency (`q8h = ÷3`, `q12h/BID = ÷2`, `q6h = ÷4`), then convert `mg` to `mL` if using an oral liquid suspension (`Dose mg ÷ [mg / mL]`).\n\n"
            "**Missing Required Inputs:** ${[
              if (dosePerKg == null) 'prescribed mg/kg (or mg/kg/day)',
              if (weightKg == null) 'patient weight in kg',
            ].join(', ')}. Please share both plus suspension strength (if liquid) for exact mL calculation.";
      }

      int? freq;
      String? freqLabel;
      if (lower.contains('bid') || lower.contains('twice') || lower.contains('q12h') || lower.contains('every 12')) {
        freq = 2;
        freqLabel = 'every 12 hours (BID, ÷ 2)';
      } else if (lower.contains('tid') || lower.contains('three times') || lower.contains('q8h') || lower.contains('every 8')) {
        freq = 3;
        freqLabel = 'every 8 hours (TID, ÷ 3)';
      } else if (lower.contains('qid') || lower.contains('four times') || lower.contains('q6h') || lower.contains('every 6')) {
        freq = 4;
        freqLabel = 'every 6 hours (QID, ÷ 4)';
      }

      final concMatch = RegExp(r'(\d+(?:\.\d+)?)\s*mg\s*/\s*(\d+(?:\.\d+)?)\s*ml', caseSensitive: false).allMatches(searchSpace).toList();
      final totalDaily = isPerDay ? dosePerKg * weightKg : dosePerKg * weightKg;
      final perDoseMg = (isPerDay && freq != null) ? totalDaily / freq : totalDaily;

      final buf = StringBuffer()
        ..writeln('### 🧮 Weight-Based Dosing Calculation\n');
      if (memory.userCorrections.isNotEmpty) {
        buf.writeln('> **Updated Parameter Applied:** Calculated using latest weight **${weightKg.toStringAsFixed(1)} kg**.\n');
      }
      if (isPerDay) {
        buf.writeln('• **Total Daily Dose:** **${totalDaily.toStringAsFixed(1)} mg/day** (`${dosePerKg.toStringAsFixed(1)} mg/kg/day × ${weightKg.toStringAsFixed(1)} kg`)');
        if (freq != null) {
          buf.writeln('• **Individual Single Dose ($freqLabel):** **${perDoseMg.toStringAsFixed(1)} mg per dose**');
        } else {
          buf.writeln('• **Administration Note:** Divide total daily dose (${totalDaily.toStringAsFixed(1)} mg/day) by the ordered daily dosing frequency (e.g., ÷2 for q12h/BID, ÷3 for q8h/TID).');
        }
      } else {
        buf.writeln('• **Calculated Single Dose:** **${perDoseMg.toStringAsFixed(1)} mg** (`${dosePerKg.toStringAsFixed(1)} mg/kg × ${weightKg.toStringAsFixed(1)} kg`)');
      }

      if (concMatch.isNotEmpty) {
        final mgPart = double.tryParse(concMatch.last.group(1)!) ?? 0;
        final mlPart = double.tryParse(concMatch.last.group(2)!) ?? 0;
        if (mgPart > 0 && mlPart > 0) {
          final mlVolume = perDoseMg * (mlPart / mgPart);
          buf.writeln('• **Liquid Volume (${mgPart.toStringAsFixed(0)} mg/${mlPart.toStringAsFixed(0)} mL):** **${mlVolume.toStringAsFixed(2)} mL per dose**');
        }
      }
      buf.writeln('• **Safety Verification:** Always cross-check calculated dose against maximum adult single/daily ceiling doses, renal adjustment criteria, and documented allergies.');
      return buf.toString();
    }

    // 3. Serum Anion Gap
    if (lower.contains('anion gap')) {
      final searchSpace = combinedHistory;
      final na = lastMatchNum(RegExp(r'\bna\+?\s*(?:is|=|:|of)?\s*(\d+(?:\.\d+)?)'), searchSpace) ??
          lastMatchNum(RegExp(r'\bsodium\s*(?:is|=|:|of)?\s*(\d+(?:\.\d+)?)'), searchSpace);
      final cl = lastMatchNum(RegExp(r'\bcl-?\s*(?:is|=|:|of)?\s*(\d+(?:\.\d+)?)'), searchSpace) ??
          lastMatchNum(RegExp(r'\bchloride\s*(?:is|=|:|of)?\s*(\d+(?:\.\d+)?)'), searchSpace);
      final hco3 = lastMatchNum(RegExp(r'\bhco3-?\s*(?:is|=|:|of)?\s*(\d+(?:\.\d+)?)'), searchSpace) ??
          lastMatchNum(RegExp(r'\bbicarbonate\s*(?:is|=|:|of)?\s*(\d+(?:\.\d+)?)'), searchSpace) ??
          lastMatchNum(RegExp(r'\bbicarb\s*(?:is|=|:|of)?\s*(\d+(?:\.\d+)?)'), searchSpace);
      final albumin = lastMatchNum(RegExp(r'\balbumin\s*(?:is|=|:|of)?\s*(\d+(?:\.\d+)?)'), searchSpace);

      if (na == null || cl == null || hco3 == null) {
        return "### 🧮 Serum Anion Gap Equation\n\n"
            "**Formula:** `Anion Gap = Na⁺ − (Cl⁻ + HCO₃⁻)` *(standard reference range without K⁺: **8–12 mEq/L**; varies slightly by analyzer)*.\n"
            "**Albumin Correction:** `Corrected AG = Observed AG + 2.5 × (4.0 − Albumin [g/dL])`.\n\n"
            "**Missing Inputs:** Please supply Serum Sodium (`Na⁺`), Chloride (`Cl⁻`), and Bicarbonate (`HCO₃⁻`) to compute the value.";
      }

      final ag = na - (cl + hco3);
      final status = ag > 12
          ? 'Elevated (High Anion Gap Metabolic Acidosis — evaluate MUDPILES/GOLDMARK etiologies such as lactate, ketones, uremia, or toxic ingestions)'
          : (ag < 8 ? 'Low (verify hypoalbuminemia, hyperkalemia/hypercalcemia, paraproteinemia, or lab error)' : 'Within Typical Reference Range (8–12 mEq/L)');
      final albuminLine = albumin != null
          ? '• **Albumin-Corrected AG (Albumin ${albumin.toStringAsFixed(1)} g/dL):** **${(ag + 2.5 * (4.0 - albumin)).toStringAsFixed(1)} mEq/L**\n'
          : '• **Clinical Pearl:** Adjust upward by `2.5 mEq/L` for every `1.0 g/dL` drop in serum albumin below `4.0 g/dL`.\n';

      return "### 🧮 Serum Anion Gap Result\n\n"
          "• **Calculated Anion Gap:** **${ag.toStringAsFixed(1)} mEq/L** (`${na.toStringAsFixed(0)} − (${cl.toStringAsFixed(0)} + ${hco3.toStringAsFixed(0)})`)\n"
          "• **Interpretation:** $status\n"
          "$albuminLine";
    }

    // 4. Corrected Sodium in Hyperglycemia
    if (lower.contains('corrected sodium') || (lower.contains('sodium') && lower.contains('glucose') && (lower.contains('correct') || lower.contains('calculate')))) {
      final na = lastMatchNum(RegExp(r'\b(?:na\+?|sodium)\s*(?:is|=|:|of)?\s*(\d+(?:\.\d+)?)'), combinedHistory);
      final glu = lastMatchNum(RegExp(r'\b(?:glucose|sugar|bg)\s*(?:is|=|:|of)?\s*(\d+(?:\.\d+)?)'), combinedHistory);
      if (na == null || glu == null) {
        return "### 🧮 Corrected Sodium for Hyperglycemia\n\n"
            "**Katz Formula:** `Corrected Na⁺ = Measured Na⁺ + 1.6 × [(Glucose [mg/dL] − 100) / 100]`\n"
            "*(Use Hillier correction factor **2.4** instead of 1.6 when glucose exceeds 400 mg/dL.)*\n\n"
            "Please provide measured serum sodium (`mEq/L`) and serum glucose (`mg/dL`).";
      }
      final factor = glu > 400 ? 2.4 : 1.6;
      final correctedNa = na + factor * (math.max(0, glu - 100) / 100.0);
      return "### 🧮 Hyperglycemia-Corrected Sodium Result\n\n"
          "• **Corrected Sodium:** **${correctedNa.toStringAsFixed(1)} mEq/L** *(using factor $factor per 100 mg/dL glucose >100)*\n"
          "• **Inputs:** Measured Na⁺ **${na.toStringAsFixed(1)} mEq/L**, Glucose **${glu.toStringAsFixed(0)} mg/dL**\n"
          "• **Clinical Context:** Hyperglycemia draws intracellular water into the extracellular space (translocational hyponatremia); corrected Na⁺ reflects true free-water status during DKA/HHS management.";
    }

    return null;
  }

  String? _tryBuildLabInterpretationResponse({
    required String prompt,
    required String effectiveQuery,
    required ConversationMemorySnapshot memory,
    HealthContext? context,
    List<ClinicalEvidence>? retrievedEvidence,
  }) {
    final lower = effectiveQuery.toLowerCase();
    final rawLower = prompt.toLowerCase();
    // Defer drug-centric renal safety questions (e.g. metformin at eGFR 24) to pharmacology module.
    if (lower.contains('metformin') ||
        lower.contains('warfarin') ||
        lower.contains('apixaban') ||
        lower.contains('lisinopril') ||
        lower.contains('losartan') ||
        rawLower.contains('contraindicat')) {
      return null;
    }
    final combinedHistory = [
      ...memory.recentTurns.where((m) => m.isUser).map((m) => m.content),
      prompt,
    ].join(' ').toLowerCase();

    double? extractLastVal(RegExp re) {
      final matches = re.allMatches(combinedHistory).toList();
      if (matches.isEmpty) return null;
      return double.tryParse(matches.last.group(1)!);
    }

    // 1. Serum Potassium (K+)
    if (lower.contains('potassium') || RegExp(r'\bk\+?\b').hasMatch(lower)) {
      final kVal = extractLastVal(RegExp(r'(?:potassium|k\+?)\s*(?:is|of|=|:|at)?\s*(\d+(?:\.\d+)?)'));
      if (kVal != null && kVal >= 1.5 && kVal <= 10.0) {
        final String severity;
        final String actions;
        if (kVal >= 6.5) {
          severity = 'Critical Hyperkalemia (≥ 6.5 mEq/L — High arrhythmia risk)';
          actions =
              '• **Immediate Priority:** Obtain a **12-lead ECG** immediately (look for peaked T waves, PR prolongation, widened QRS, or sine-wave pattern).\n'
              '• **Membrane Stabilization:** If ECG changes or severe hyperkalemia are present, guidelines prioritize IV Calcium Gluconate first to stabilize cardiac myocardium, alongside insulin/dextrose or beta-agonist shifting and potassium elimination.\n'
              '• **Rule Out Pseudohyperkalemia:** Confirm non-hemolyzed draw while initiating urgent cardiac evaluation.';
        } else if (kVal > 5.0) {
          severity = 'Hyperkalemia (> 5.0 mEq/L; Normal 3.5–5.0 mEq/L)';
          actions =
              '• **Common Etiologies:** Impaired renal excretion (AKI/CKD), RAAS inhibitors (ACEi/ARB, spironolactone, NSAIDs, TMP-SMX), cellular shift (acidosis, insulin deficiency, rhabdomyolysis), or specimen hemolysis.\n'
              '• **Evaluation:** Obtain ECG (especially if ≥ 5.5–6.0 mEq/L or acute rise), check renal function (creatinine/eGFR) and bicarbonate, and audit K⁺-raising medications.';
        } else if (kVal < 3.5) {
          severity = kVal < 2.5
              ? 'Severe Hypokalemia (< 2.5 mEq/L — Arrhythmia & rhabdomyolysis risk)'
              : 'Hypokalemia (< 3.5 mEq/L; Normal 3.5–5.0 mEq/L)';
          actions =
              '• **Common Etiologies:** Loop or thiazide diuretics, GI losses (vomiting, diarrhea), hyperaldosteronism, alkalosis, or insulin/beta-2 agonist intracellular shift.\n'
              '• **Clinical Pearls:** Check serum **magnesium** (refractory hypokalemia will not correct until hypomagnesemia is repleted) and evaluate ECG for flattened T waves / U waves.';
        } else {
          severity = 'Normokalemia (Within 3.5–5.0 mEq/L reference range)';
          actions = '• Maintained within standard adult reference limits; interpret alongside renal function, acid-base status, and RAAS/diuretic therapy.';
        }

        final corrHeader = memory.userCorrections.isNotEmpty
            ? '> **Correction Applied:** Interpreting updated potassium **${kVal.toStringAsFixed(1)} mEq/L**.\n\n'
            : '';
        return "### 🧪 Serum Potassium Interpretation (${kVal.toStringAsFixed(1)} mEq/L)\n\n"
            "$corrHeader"
            "• **Classification:** **$severity**\n"
            "$actions\n"
            "• **Verification Note:** Laboratory reference cutoffs vary slightly by assay; correlate urgently with symptoms, repeat non-hemolyzed serum level, and cardiac rhythm.";
      }
    }

    // 2. eGFR / Kidney Function Staging (KDIGO 2024)
    if (lower.contains('egfr') || lower.contains('gfr') || lower.contains('ckd stage')) {
      final egfrVal = extractLastVal(RegExp(r'(?:e?gfr)\s*(?:is|of|=|:|at|<|>)?\s*(\d+(?:\.\d+)?)'));
      if (egfrVal != null && egfrVal >= 1 && egfrVal <= 200) {
        final String gStage;
        if (egfrVal >= 90) {
          gStage = 'G1 (Normal or high ≥ 90 mL/min/1.73m²; CKD only if kidney damage markers e.g. albuminuria present)';
        } else if (egfrVal >= 60) {
          gStage = 'G2 (Mildly decreased 60–89 mL/min/1.73m²)';
        } else if (egfrVal >= 45) {
          gStage = 'G3a (Mildly to moderately decreased 45–59 mL/min/1.73m²)';
        } else if (egfrVal >= 30) {
          gStage = 'G3b (Moderately to severely decreased 30–44 mL/min/1.73m² — critical medication renal-dosing threshold)';
        } else if (egfrVal >= 15) {
          gStage = 'G4 (Severely decreased 15–29 mL/min/1.73m² — metformin contraindicated; nephrology referral)';
        } else {
          gStage = 'G5 (Kidney failure < 15 mL/min/1.73m² — nephrology / renal replacement planning)';
        }
        return "### 🧪 Estimated GFR (eGFR) Interpretation (${egfrVal.toStringAsFixed(0)} mL/min/1.73m²)\n\n"
            "• **KDIGO 2024 GFR Category:** **$gStage**\n"
            "• **Medication Implications:** Below **45 mL/min/1.73m²**, avoid initiating metformin and dose-reduce renally cleared agents (e.g. DOACs, gabapentin, fluoroquinolones); below **30 mL/min/1.73m²**, metformin is strictly contraindicated and NSAIDs should be avoided.\n"
            "• **Missing Staging Context:** Complete KDIGO CGA staging also requires **urine albumin-to-creatinine ratio (uACR: A1 <30, A2 30–300, A3 >300 mg/g)** and confirming chronicity ≥ 3 months (eGFR formulas are unreliable in acute kidney injury).";
      }
    }

    // 3. HbA1c Interpretation (ADA 2024)
    if (lower.contains('hba1c') || lower.contains('a1c')) {
      final a1c = extractLastVal(RegExp(r'(?:hb)?a1c\s*(?:is|of|=|:|at)?\s*(\d+(?:\.\d+)?)'));
      if (a1c != null && a1c >= 3.0 && a1c <= 20.0) {
        final String cat;
        if (a1c >= 6.5) {
          cat = 'Diabetes Range (≥ 6.5% per ADA Standards of Care)';
        } else if (a1c >= 5.7) {
          cat = 'Prediabetes Range (5.7% – 6.4%)';
        } else {
          cat = 'Normal Glycemic Range (< 5.7%)';
        }
        return "### 🧪 HbA1c Interpretation (${a1c.toStringAsFixed(1)}%)\n\n"
            "• **ADA 2024 Diagnostic Category:** **$cat**\n"
            "• **Management Target:** For most nonpregnant adults with diabetes, ADA 2024 targets **< 7.0%** without significant hypoglycemia (individualized less-stringent `< 8.0%` in frailty/limited life expectancy).\n"
            "• **Assay Caveats:** Hemoglobinopathies, severe anemia, recent transfusion, pregnancy, or iron deficiency can skew HbA1c accuracy — confirm with fasting plasma glucose / OGTT when discordant.";
      }
    }

    // 4. Serum Sodium general discussion
    if (lower.contains('hyponatremia') || lower.contains('hypernatremia') ||
        (lower.contains('sodium') && RegExp(r'\b\d{3}\b').hasMatch(lower))) {
      final naVal = extractLastVal(RegExp(r'(?:sodium|na\+?)\s*(?:is|of|=|:|at)?\s*(\d{3}(?:\.\d+)?)'));
      if (naVal != null && naVal >= 100 && naVal <= 185) {
        final status = naVal < 135
            ? (naVal < 120 ? 'Severe Hyponatremia (< 120 mEq/L)' : 'Hyponatremia (< 135 mEq/L)')
            : (naVal > 145 ? 'Hypernatremia (> 145 mEq/L)' : 'Normonatremia (135–145 mEq/L)');
        return "### 🧪 Serum Sodium Interpretation (${naVal.toStringAsFixed(0)} mEq/L)\n\n"
            "• **Status:** **$status** *(Normal adult reference: 135–145 mEq/L)*\n"
            "• **Diagnostic Approach (Hyponatremia):** Assess **serum osmolality** (exclude hyperglycemia/pseudohyponatremia), **volume status** (hypovolemic, euvolemic/SIADH, hypervolemic HF/cirrhosis), and **urine osmolality & urine Na⁺**.\n"
            "• **Critical Correction Safety:** In chronic hyponatremia (> 48h or unknown duration), avoid raising serum Na⁺ faster than **8 mEq/L (max 10 mEq/L) in 24 hours** to prevent **osmotic demyelination syndrome (ODS)**.";
      }
    }

    return null;
  }

  String? _tryBuildPharmacologyResponse({
    required String prompt,
    required String effectiveQuery,
    required ConversationMemorySnapshot memory,
    HealthContext? context,
    List<ClinicalEvidence>? retrievedEvidence,
  }) {
    final lower = effectiveQuery.toLowerCase();
    final rawLower = prompt.toLowerCase();
    final med = _resolveEffectiveMedication(lower: lower, rawLower: rawLower, memory: memory);

    // 1. Metformin Pharmacology & Multi-turn Follow-ups (MOA, GI side effects, XR tolerability, eGFR/Lactic Acidosis)
    if (med == 'metformin' || lower.contains('metformin') || lower.contains('biguanide')) {
      final askingGiOrTolerability = lower.contains('gastrointestinal') ||
          lower.contains('gi ') ||
          lower.contains('diarrhea') ||
          lower.contains('nausea') ||
          lower.contains('stomach') ||
          lower.contains('tolerability') ||
          lower.contains('extended') ||
          lower.contains('xr');

      if (askingGiOrTolerability) {
        return "### 💊 Metformin Gastrointestinal Side Effects & XR Tolerability\n\n"
            "Metformin is a first-line biguanide, and **gastrointestinal intolerance** (nausea, abdominal cramping, bloating, osmotic-like diarrhea) occurs in roughly 20–30% of patients initiating immediate-release (IR) therapy.\n\n"
            "**Why Metformin Causes GI Effects (Mechanisms):**\n"
            "• **High Luminal Intestinal Accumulation:** Metformin concentrates intensely in enterocytes via OCT1/PMAT transporters, altering local glucose utilization and shifting anaerobic gut metabolism toward mild local lactate generation.\n"
            "• **Serotonin (5-HT) & Bile Acid Modulation:** Stimulates intestinal serotonin release (activating mucosal 5-HT₃ vagal afferents -> nausea/motility) and reduces ileal bile acid reabsorption (promoting osmotic watery diarrhea), alongside microbiome shifts.\n\n"
            "**Improving Tolerability:**\n"
            "• **Switch to Extended-Release (Metformin XR):** XR delivers drug gradually along the upper GI tract, lowering peak mucosal exposure and cutting GI intolerance substantially compared with IR.\n"
            "• **Start Low, Go Slow, Take With Meals:** Begin at **500 mg once daily with the largest meal** and titrate gradually every 1–2 weeks; if diarrhea persists, evaluate vitamin B12 or consider alternatives (e.g., SGLT2i/GLP-1 RA if indicated).\n\n"
            "**Sources:** American Diabetes Association (ADA) Standards of Care 2024 • FDA Metformin Prescribing Information";
      }

      return "### 💊 Metformin Clinical Pharmacology Profile\n\n"
          "**1. Mechanism of Action (ADA 2024 / FDA Label):**\n"
          "• **Hepatic Gluconeogenesis Suppression (Primary):** Enters hepatocytes via OCT1 and mildly inhibits **mitochondrial respiratory-chain Complex I**, raising the intracellular AMP:ATP ratio, activating **AMPK**, inhibiting glucagon-driven gluconeogenesis and glycogenolysis, and reducing fasting hepatic glucose output.\n"
          "• **Peripheral & Intestinal Actions:** Enhances insulin-mediated skeletal muscle glucose uptake (GLUT4 translocation) and slows intestinal glucose absorption while increasing GLP-1 secretion; minimal hypoglycemia risk as monotherapy.\n\n"
          "**2. Key Contraindications & Renal Thresholds (FDA & KDIGO 2024):**\n"
          "• **Strictly Contraindicated:** **eGFR < 30 mL/min/1.73m²**, acute or chronic metabolic acidosis (including DKA), severe hepatic dysfunction, acute decompensated heart failure/shock/hypoxemia (due to **metformin-associated lactic acidosis [MALA]** risk).\n"
          "• **eGFR 30–44 mL/min/1.73m²:** Do **not initiate** metformin; if already taking, halve dose / reassess benefit-risk.\n"
          "• **Iodinated Contrast Hold:** Temporarily discontinue at or prior to IV iodinated contrast procedures in patients with eGFR 30–59, liver disease, alcoholism, or heart failure, and re-evaluate eGFR ~48 hours post-procedure before restarting.\n\n"
          "**3. Monitoring:** Baseline & periodic **eGFR**, plus periodic **Vitamin B12** monitoring (especially if anemia or peripheral neuropathy develops).\n\n"
          "**Sources:** American Diabetes Association (ADA 2024) • KDIGO 2024 Diabetes in CKD Guideline";
    }

    // 2. ACE Inhibitors vs ARBs (Lisinopril vs Losartan)
    if (med == 'lisinopril' ||
        med == 'losartan' ||
        med == 'valsartan' ||
        med == 'enalapril' ||
        med == 'ramipril' ||
        lower.contains('ace inhibitor') ||
        (lower.contains('lisinopril') && lower.contains('losartan'))) {
      final isCorrectedToSingle = memory.userCorrections.isNotEmpty &&
          (lower.contains('lisinopril') != lower.contains('losartan') ||
              rawLower.contains('not losartan') ||
              rawLower.contains('not lisinopril'));
      if (isCorrectedToSingle && med == 'lisinopril') {
        return "### 💊 Lisinopril (ACE Inhibitor) Clinical Pharmacology *(Updated Focus)*\n\n"
            "**Mechanism of Action:** Competitively inhibits angiotensin-converting enzyme (ACE), blocking conversion of angiotensin I to angiotensin II (reducing aldosterone and vasoconstriction) while decreasing renal **efferent arteriolar tone** to lower intraglomerular pressure.\n"
            "**Key Adverse Effects & Contraindications:** Dry hacking **cough** (bradykinin accumulation), **angioedema** (absolute contraindication to future ACEi), **hyperkalemia**, acute creatinine rise (>30% requires review for bilateral renal artery stenosis), and **teratogenicity in pregnancy (Boxed Warning)**.\n\n"
            "**Sources:** NICE Hypertension & CV Pharmacology (2024) • OpenFDA / ACC-AHA Guidelines";
      }

      return "### 💊 ACE Inhibitors (e.g., Lisinopril) vs. ARBs (e.g., Losartan)\n\n"
          "**Shared Mechanism & Benefits:** Both suppress the renin-angiotensin-aldosterone system (RAAS), lower systemic vascular resistance, reduce aldosterone secretion, dilate the renal **efferent arteriole** (renoprotective in albuminuric CKD/diabetes), and improve mortality in HFrEF.\n\n"
          "**Key Mechanistic & Clinical Differences:**\n"
          "• **Bradykinin Accumulation:** ACE inhibitors block bradykinin breakdown -> causing a **dry nonproductive cough (~5–20%)** and higher **angioedema** risk. **ARBs** selectively block the AT₁ receptor without altering bradykinin -> much lower cough/angioedema rates.\n"
          "• **Critical Rule (Never Combine):** Do **NOT** coadminister an ACE inhibitor + ARB (or direct renin inhibitor) due to excess hyperkalemia, hypotension, and acute kidney injury without mortality benefit.\n"
          "• **Contraindications (Both):** Pregnancy (fetal renal toxicity — Black Box Warning), bilateral renal artery stenosis, severe hyperkalemia, and prior ACEi-induced angioedema (avoid ACEi; use caution switching to ARB).\n\n"
          "**Sources:** NICE NG136 / ACC-AHA Guidelines (2024)";
    }

    // 3. Warfarin & Anticoagulant Interactions / Pharmacology
    if (med == 'warfarin' ||
        med == 'apixaban' ||
        med == 'rivaroxaban' ||
        lower.contains('warfarin') ||
        lower.contains('anticoagul') ||
        lower.contains('inr')) {
      return "### 💊 Warfarin & Anticoagulation Pharmacology / Interactions\n\n"
          "**Mechanism of Action:** Warfarin inhibits **VKORC1 (vitamin K epoxide reductase complex subunit 1)**, preventing regeneration of reduced vitamin K needed for hepatic gamma-carboxylation of clotting factors **II, VII, IX, and X** (plus anticoagulant proteins **C and S**).\n\n"
          "**High-Risk Drug, Food & Clinical Interactions:**\n"
          "• **Potentiators (↑ INR / Major Bleed Risk):** Strong CYP2C9/3A4 inhibitors such as **amiodarone**, **fluconazole**, **TMP-SMX (Bactrim)**, **metronidazole**, plus **NSAIDs / aspirin / antiplatelets** (pharmacodynamic GI mucosal & platelet bleeding synergy).\n"
          "• **Inducers (↓ INR / Thrombosis Risk):** **Rifampin**, **carbamazepine**, **phenytoin**, **St. John's Wort**.\n"
          "• **Vitamin K Diet:** Maintain **consistent** daily intake of leafy greens rather than erratic elimination.\n\n"
          "**Monitoring & Pregnancy Note:** Typical target INR is **2.0–3.0** for AFib/VTE (`2.5–3.5` for mechanical mitral valves); warfarin crosses the placenta (teratogenic; avoid in pregnancy unless specific high-risk mechanical valve specialist protocol). For most non-valvular AFib patients, ACC/AHA 2023/2024 prefers renal-dose-adjusted DOACs (e.g., apixaban, rivaroxaban) over warfarin.\n\n"
          "**Sources:** ACC/AHA/ACCP/HRS Atrial Fibrillation Guideline (2023–2024)";
    }

    // 4. Acetaminophen vs NSAIDs (Ibuprofen / Naproxen)
    if (med == 'acetaminophen' ||
        med == 'ibuprofen' ||
        med == 'naproxen' ||
        lower.contains('acetaminophen') ||
        lower.contains('paracetamol') ||
        lower.contains('nsaid')) {
      return "### 💊 Acetaminophen vs. NSAIDs (Ibuprofen / Naproxen)\n\n"
          "**Acetaminophen (Paracetamol):**\n"
          "• **Mechanism:** Central prostaglandin/peroxidase modulation -> antipyretic & analgesic without significant peripheral anti-inflammatory or antiplatelet effects.\n"
          "• **Dosing & Toxicity Limit (FDA):** Maximum **4,000 mg/day** in healthy adults (**≤ 2,000 mg/day** or avoid in chronic liver disease, malnutrition, or heavy alcohol use). Overdose overwhelms glucuronidation/sulfation -> toxic **NAPQI** depletes hepatic glutathione -> centrilobular necrosis (antidote: **N-acetylcysteine [NAC]**).\n\n"
          "**NSAIDs (Ibuprofen, Naproxen, Ketorolac):**\n"
          "• **Mechanism:** Inhibit peripheral/central **COX-1 & COX-2**, reducing prostaglandin synthesis.\n"
          "• **Organ & Drug Risks:** Gastroduodenal **ulcer/bleeding** (loss of COX-1 mucosal protection), **acute kidney injury** (afferent arteriolar vasoconstriction — hazardous in CKD, volume depletion, or **\"triple whammy\"** with ACEi/ARB + diuretic), fluid retention/HF exacerbation, and elevated CV thrombotic risk.\n\n"
          "**Sources:** U.S. FDA Analgesic Safety Labeling";
    }

    // 5. Beta-Blockers (Metoprolol, Carvedilol, Propranolol)
    if (med == 'metoprolol' ||
        med == 'carvedilol' ||
        med == 'propranolol' ||
        med == 'atenolol' ||
        lower.contains('beta-blocker') ||
        lower.contains('beta blocker')) {
      return "### 💊 Beta-Blocker Clinical Pharmacology\n\n"
          "**Mechanism:** Antagonize β-adrenergic receptors -> negative chronotropy (↓ HR), negative inotropy (↓ contractility/myocardial O₂ demand), and suppressed renin release.\n"
          "• **Cardioselective (β₁):** Metoprolol, bisoprolol, atenolol — preferred if mild airway disease exists (though selectivity diminishes at higher doses).\n"
          "• **Non-Selective / Mixed (β₁/β₂ ± α₁):** Propranolol (β₁/β₂), carvedilol & labetalol (β₁/β₂ + α₁ vasodilation — evidence-based HFrEF survival benefit alongside metoprolol succinate and bisoprolol).\n\n"
          "**Key Contraindications & Safety Pearls:**\n"
          "• Avoid in symptomatic bradycardia, second/third-degree AV block without pacemaker, cardiogenic shock, or **acutely decompensated pulmonary edema**; avoid non-selective agents in moderate-severe asthma.\n"
          "• **Never Stop Abruptly:** Sudden cessation risks rebound tachycardia, severe hypertension, or angina/MI.\n"
          "• **Diabetes Caveat:** Can mask adrenergic hypoglycemia warning signs (tachycardia/tremor), while diaphoresis persists.\n\n"
          "**Sources:** ACC/AHA Cardiovascular Pharmacology Guidelines";
    }

    // 6. General Pharmacology / Drug Query Grounded Dynamically in Retrieved Evidence
    final evidence = retrievedEvidence ?? const <ClinicalEvidence>[];
    if (evidence.isNotEmpty &&
        (med != null ||
            lower.contains('mechanism') ||
            lower.contains('interaction') ||
            lower.contains('contraindicat') ||
            lower.contains('pharmacology') ||
            lower.contains('side effect') ||
            lower.contains('tolerability') ||
            lower.contains('fda'))) {
      final cleanTopic = prompt.replaceAll(RegExp(r'[?.,!]'), '').trim();
      final buf = StringBuffer()
        ..writeln('### 💊 Clinical Overview: ${med != null ? '${med[0].toUpperCase()}${med.substring(1)}' : cleanTopic}\n');
      if (memory.userCorrections.isNotEmpty) {
        buf.writeln('> **Updated Context Noted:** Addressing corrected topic (`$effectiveQuery`).\n');
      }
      for (final ev in evidence.take(3)) {
        buf.writeln('• **${ev.organization} (${ev.effectiveYear}) — ${ev.title}:** ${ev.extractedPassage}');
      }
      buf.writeln('\n*If you need specific renal dose adjustments, drug-drug pairing checks, or patient-specific risks, share the patient\'s current medications, allergies, and eGFR.*');
      return buf.toString();
    }

    return null;
  }

  String? _resolveEffectiveMedication({
    required String lower,
    required String rawLower,
    required ConversationMemorySnapshot memory,
  }) {
    // Check if the current prompt itself names a medication (favoring corrected target after "not X")
    final withoutNegated = rawLower.replaceAll(RegExp(r'\bnot\s+[a-z0-9\-]+'), '');
    const meds = [
      'metformin', 'lisinopril', 'losartan', 'valsartan', 'enalapril', 'ramipril',
      'warfarin', 'apixaban', 'rivaroxaban', 'acetaminophen', 'paracetamol',
      'ibuprofen', 'naproxen', 'metoprolol', 'carvedilol', 'propranolol', 'atenolol',
    ];
    for (final m in meds) {
      if (RegExp('\\b${RegExp.escape(m)}\\b').hasMatch(withoutNegated)) {
        return m;
      }
    }
    return memory.activeMedication;
  }

  String _buildMedicationSafetyResponse({
    required String patientName,
    HealthContext? context,
  }) {
    final activeMeds = context?.medications ?? [];
    final allergies = context?.allergies ?? [];
    final medListStr = activeMeds.isNotEmpty ? activeMeds.join(', ') : 'None registered in active profile';
    final allergyStr = allergies.isNotEmpty ? allergies.join(', ') : 'None documented';

    final safetyAlerts = clinicalDecisionService.evaluateMedicationAndAllergyRisks(
      medications: activeMeds,
      allergies: allergies,
      conditions: context?.conditions ?? const [],
      medicalNotes: context?.medicalNotes ?? '',
      systolic: context?.latestRecord?.systolic ?? context?.bpSystolicTrend.average,
      diastolic: context?.latestRecord?.diastolic ?? context?.bpDiastolicTrend.average,
      pulse: context?.latestRecord?.pulseRate ?? context?.pulseTrend.average,
      spo2: context?.latestRecord?.oxygenSaturation ?? context?.spo2Trend.average,
      glucose: context?.latestRecord?.glucoseValue ?? context?.glucoseTrend.average,
    );

    final actionWarnings = safetyAlerts.where((a) => a.severity != 'info').toList();
    final alertsMarkdown = actionWarnings.isNotEmpty
        ? '\n**⚠️ Detected Patient Safety & Vital Cross-Checks:**\n${actionWarnings.map((a) => '• **${a.title}:** ${a.message} *(${a.recommendation ?? 'Clinician review advised'})*').join('\n')}\n'
        : '\n• **Cross-Check Status:** No acute vital-drug contraindications flagged against current vitals.\n';

    return "### 💊 Medication, Allergy & Vital Safety Review — $patientName\n\n"
        "• **Active Medications:** **$medListStr**\n"
        "• **Documented Allergies:** **$allergyStr**\n"
        "$alertsMarkdown\n"
        "**Evidence-Based Pharmacology Principles:**\n"
        "• **Consistent Timing:** Antihypertensive therapies achieve optimal steady-state control when taken consistently at the same time daily.\n"
        "• **Renal & Pregnancy Verification:** Review RAAS blockers (ACEi/ARB), metformin eGFR thresholds, and NSAIDs against renal status, potassium/creatinine, and pregnancy status.\n"
        "• **Safety Rule:** Do not abruptly discontinue beta-blockers or cardiovascular therapies without clinician titration guidance.\n\n"
        "```json\n"
        "{\n"
        "  \"type\": \"action_button\",\n"
        "  \"label\": \"Manage Medication Reminders\",\n"
        "  \"action\": \"navigate\",\n"
        "  \"route\": \"/reminders\"\n"
        "}\n"
        "```";
  }

  String _buildEvidenceGroundedFallback({
    required String prompt,
    required String patientName,
    HealthContext? context,
    List<ClinicalEvidence>? retrievedEvidence,
    LiveEvidenceBundle? evidenceBundle,
  }) {
    final cleanTopic = prompt.replaceAll(RegExp(r'[?.,!]'), '').trim();
    final displayTopic = cleanTopic.isNotEmpty ? cleanTopic : "Health Information";
    final patientSuffix = (context != null &&
            context.patientName.isNotEmpty &&
            context.patientName != 'there' &&
            context.patientName != 'User')
        ? ' for ${context.patientName}'
        : '';

    final evidenceList = retrievedEvidence ?? const <ClinicalEvidence>[];
    if (evidenceList.isNotEmpty) {
      final buf = StringBuffer()
        ..writeln('### 🩺 Clinical Overview: $displayTopic$patientSuffix\n');

      if (context != null && (context.conditions.isNotEmpty || context.hasVitalsData)) {
        final assessment = context.clinicalAssessment ??
            clinicalDecisionService.evaluatePatient(
              context: context,
              latestRecord: context.latestRecord,
              history: context.recentRecords,
            );
        buf.writeln(
          '• **Active Patient Profile:** ${context.age}y ${context.gender}'
          '${context.conditions.isNotEmpty ? ' • Conditions: ${context.conditions.join(', ')}' : ''}'
          '${context.allergies.isNotEmpty ? ' • Allergies: ${context.allergies.join(', ')}' : ''}',
        );
        buf.writeln('• **Current Acuity & Target:** ${assessment.clinicalSummary}\n');
      }

      buf.writeln('**Evidence-Grounded Synthesis:**');
      for (final ev in evidenceList.take(3)) {
        buf.writeln('• **${ev.organization} (${ev.effectiveYear}) — ${ev.title}:** ${ev.extractedPassage}');
      }

      if (evidenceBundle?.limitationNote != null && evidenceBundle!.limitationNote!.trim().isNotEmpty) {
        buf.writeln('\n> **Retrieval Note:** ${evidenceBundle.limitationNote}');
      }

      return buf.toString().trim();
    }

    // Honest uncertainty disclosure instead of generic fabricated medical advice
    final conditionsNote = (context != null && context.conditions.isNotEmpty)
        ? '• **Documented Profile Conditions:** ${context.conditions.join(', ')}\n'
        : '';

    return "### 🩺 Clinical Overview: $displayTopic$patientSuffix\n\n"
        "**Evidence & Verification Notice:** I do not have a verified local guideline excerpt or live external source match retrieved for **\"$displayTopic\"** right now, so I want to be transparent rather than guess specific doses, cutoffs, or recommendations.\n\n"
        "$conditionsNote"
        "**How We Can Explore This Safely:**\n"
        "• Share the specific clinical question focus (e.g., drug mechanism, dosing weight/renal function, lab values with units, symptoms, or differential context).\n"
        "• When connected with a configured clinical LLM key (Gemini / River AI) or live OpenFDA/Europe PMC access, VitalAI retrieves and cites primary sources dynamically.\n"
        "• For urgent symptoms or patient-specific treatment decisions, consult current primary clinical references or the treating clinician.";
  }

  static int mathMaxInt(int a, int b) => a > b ? a : b;
}
