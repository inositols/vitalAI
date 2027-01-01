import '../../features/ai_assistant/data/models/chat_message.dart';
import '../../features/ai_assistant/data/models/health_context.dart';

/// Structured summary of conversational state derived across multi-turn turns.
class ConversationMemorySnapshot {
  final String? activeMedication;
  final String? activeConditionOrTopic;
  final String? activeMetric;
  final bool isHypotheticalCase;
  final List<String> userCorrections;
  final String? olderTurnsSummary;
  final List<ChatMessage> recentTurns;
  final String resolvedQuery;

  const ConversationMemorySnapshot({
    this.activeMedication,
    this.activeConditionOrTopic,
    this.activeMetric,
    this.isHypotheticalCase = false,
    this.userCorrections = const [],
    this.olderTurnsSummary,
    this.recentTurns = const [],
    required this.resolvedQuery,
  });

  bool get hasActiveMedicalTopic =>
      activeMedication != null || activeConditionOrTopic != null || activeMetric != null;

  /// Concise structured context injected alongside prompt history so pronouns and
  /// older-turn facts persist without bloating tokens or turning guesses into patient records.
  String toPromptContextString() {
    final buf = StringBuffer();
    if (hasActiveMedicalTopic || isHypotheticalCase || userCorrections.isNotEmpty) {
      buf.writeln('=== CONVERSATION MEMORY & ENTITY TRACKING ===');
      if (activeMedication != null) {
        buf.writeln('• Active Medication in Discussion: $activeMedication');
      }
      if (activeConditionOrTopic != null) {
        buf.writeln('• Active Clinical Condition/Topic: $activeConditionOrTopic');
      }
      if (activeMetric != null) {
        buf.writeln('• Active Lab/Vital Metric: $activeMetric');
      }
      buf.writeln(
        isHypotheticalCase
            ? '• Case Provenance: HYPOTHETICAL / EDUCATIONAL SCENARIO (Do NOT treat as active patient EHR record).'
            : '• Case Provenance: General clinical inquiry or active selected patient record (use ONLY verified HealthContext facts for patient specifics).',
      );
      if (userCorrections.isNotEmpty) {
        buf.writeln('• User Corrections Noted: ${userCorrections.join(' | ')}');
      }
    }
    if (olderTurnsSummary != null && olderTurnsSummary!.isNotEmpty) {
      buf.writeln('• Earlier Conversation Summary: $olderTurnsSummary');
    }
    return buf.toString();
  }
}

/// Manages structured conversation memory, pronoun/coreference resolution, correction tracking,
/// long-thread summarization, and separation between hypothetical scenarios and patient records.
class ConversationMemoryService {
  const ConversationMemoryService();

  static const List<String> _knownMedications = [
    'metformin',
    'lisinopril',
    'losartan',
    'valsartan',
    'amlodipine',
    'nifedipine',
    'metoprolol',
    'atenolol',
    'propranolol',
    'carvedilol',
    'labetalol',
    'hydrochlorothiazide',
    'furosemide',
    'spironolactone',
    'warfarin',
    'apixaban',
    'rivaroxaban',
    'dabigatran',
    'clopidogrel',
    'aspirin',
    'atorvastatin',
    'rosuvastatin',
    'simvastatin',
    'ibuprofen',
    'naproxen',
    'diclofenac',
    'acetaminophen',
    'paracetamol',
    'amoxicillin',
    'azithromycin',
    'ciprofloxacin',
    'insulin',
    'glipizide',
    'glyburide',
    'empagliflozin',
    'semaglutide',
    'omeprazole',
    'prednisone',
    'albuterol',
    'levothyroxine',
  ];

  static const List<String> _knownTopics = [
    'gastrointestinal side effects',
    'lactic acidosis',
    'hypertension',
    'hypotension',
    'hypertensive crisis',
    'gestational hypertension',
    'preeclampsia',
    'type 2 diabetes',
    'type 1 diabetes',
    'diabetes',
    'hypoglycemia',
    'hyperglycemia',
    'diabetic ketoacidosis',
    'hyperkalemia',
    'hypokalemia',
    'hyponatremia',
    'chronic kidney disease',
    'heart failure',
    'atrial fibrillation',
    'acute coronary syndrome',
    'myocardial infarction',
    'stroke',
    'headache',
    'migraine',
    'tension headache',
    'hypoxemia',
    'sepsis',
    'asthma',
    'anaphylaxis',
    'renal clearance',
    'cockcroft-gault',
    'anion gap',
  ];

  static const List<String> _knownMetrics = [
    'blood pressure',
    'potassium',
    'sodium',
    'creatinine',
    'egfr',
    'hba1c',
    'glucose',
    'spo2',
    'heart rate',
    'troponin',
    'd-dimer',
    'hemoglobin',
    'platelet',
    'tsh',
    'ldl',
    'hdl',
  ];

  /// Builds a structured memory snapshot from chat history and resolves coreference pronouns in [currentQuery].
  ConversationMemorySnapshot analyze({
    required String currentQuery,
    List<ChatMessage>? history,
    HealthContext? healthContext,
    Map<String, dynamic>? answeredFollowUps,
  }) {
    final turns = history ?? const <ChatMessage>[];
    String? activeMed;
    String? activeTopic;
    String? activeMetric;
    bool hypothetical = _looksHypothetical(currentQuery.toLowerCase());
    final corrections = <String>[];

    // Walk chronologically so later mentions and user corrections cleanly supersede earlier topics
    for (final msg in turns) {
      final lower = msg.content.toLowerCase();

      if (msg.isUser && _isCorrection(lower)) {
        corrections.add(msg.content.trim());
      }
      if (msg.isUser && _looksHypothetical(lower)) {
        hypothetical = true;
      } else if (msg.isUser &&
          healthContext != null &&
          healthContext.patientName.isNotEmpty &&
          (lower.contains(healthContext.patientName.toLowerCase()) ||
              lower.contains('my patient') ||
              lower.contains('this patient'))) {
        hypothetical = false;
      }

      for (final med in _knownMedications) {
        if (RegExp('\\b${RegExp.escape(med)}\\b').hasMatch(lower)) {
          activeMed = med;
        }
      }
      for (final topic in _knownTopics) {
        if (lower.contains(topic)) {
          activeTopic = topic;
        }
      }
      for (final metric in _knownMetrics) {
        if (lower.contains(metric)) {
          activeMetric = metric;
        }
      }
    }

    // Also inspect currentQuery for any newly named entity or explicit correction
    final curLower = currentQuery.toLowerCase();
    if (_isCorrection(curLower)) {
      corrections.add(currentQuery.trim());
    }
    String? curMed;
    String? curTopic;
    String? curMetric;
    for (final med in _knownMedications) {
      if (RegExp('\\b${RegExp.escape(med)}\\b').hasMatch(curLower)) {
        curMed = med;
      }
    }
    for (final topic in _knownTopics) {
      if (curLower.contains(topic)) {
        curTopic = topic;
      }
    }
    for (final metric in _knownMetrics) {
      if (curLower.contains(metric)) {
        curMetric = metric;
      }
    }

    final resolvedMed = curMed ?? activeMed;
    final resolvedTopic = curTopic ?? activeTopic;
    final resolvedMetric = curMetric ?? activeMetric;

    // Resolve pronouns / elliptical follow-ups into an unambiguous retrieval/reasoning string
    String resolvedQuery = currentQuery.trim();
    final needsPronounResolution = curMed == null &&
        curTopic == null &&
        (RegExp(r'\b(it|its|this|that|they|them|their|those)\b').hasMatch(curLower) ||
            curLower.contains('side effect') ||
            curLower.contains('tolerability') ||
            curLower.contains('contraindication') ||
            curLower.contains('interaction') ||
            curLower.contains('mechanism') ||
            curLower.startsWith('why') ||
            curLower.startsWith('how does') ||
            curLower.startsWith('what about'));

    if (needsPronounResolution) {
      final anchorParts = <String>[];
      if (resolvedMed != null) anchorParts.add(resolvedMed);
      if (resolvedTopic != null) anchorParts.add(resolvedTopic);
      if (resolvedMetric != null && resolvedMetric != resolvedTopic) {
        anchorParts.add(resolvedMetric);
      }
      if (anchorParts.isNotEmpty) {
        resolvedQuery = '$currentQuery [Context: ${anchorParts.join(', ')}]';
      }
    }

    // Condense older messages when thread grows beyond recent window (last 8 messages)
    const recentWindow = 8;
    String? summary;
    final List<ChatMessage> recentTurns;
    if (turns.length > recentWindow) {
      final older = turns.sublist(0, turns.length - recentWindow);
      recentTurns = turns.sublist(turns.length - recentWindow);
      summary = _summarizeOlderTurns(older);
    } else {
      recentTurns = turns;
    }

    return ConversationMemorySnapshot(
      activeMedication: resolvedMed,
      activeConditionOrTopic: resolvedTopic,
      activeMetric: resolvedMetric,
      isHypotheticalCase: hypothetical,
      userCorrections: corrections,
      olderTurnsSummary: summary,
      recentTurns: recentTurns,
      resolvedQuery: resolvedQuery,
    );
  }

  bool _looksHypothetical(String lower) {
    return lower.contains('hypothetical') ||
        lower.contains('suppose a') ||
        lower.contains('imagine a') ||
        lower.contains('what if a') ||
        lower.contains('case study') ||
        lower.contains('exam question') ||
        lower.contains('sample patient');
  }

  bool _isCorrection(String lower) {
    return lower.startsWith('actually') ||
        lower.startsWith('sorry, i meant') ||
        lower.startsWith('i meant') ||
        lower.startsWith('correction:') ||
        lower.contains('not ') && lower.contains('instead') ||
        lower.contains('i made a mistake');
  }

  String _summarizeOlderTurns(List<ChatMessage> older) {
    final userPrompts = older
        .where((m) => m.isUser)
        .map((m) => m.content.trim().replaceAll('\n', ' '))
        .where((s) => s.isNotEmpty)
        .toList();
    if (userPrompts.isEmpty) return '';
    final capped = userPrompts.length > 4 ? userPrompts.sublist(userPrompts.length - 4) : userPrompts;
    return 'Earlier topics asked by clinician: ${capped.map((q) => q.length > 70 ? '${q.substring(0, 67)}...' : q).join('; ')}';
  }
}

