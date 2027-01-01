import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import '../../../ai_assistant/data/models/chat_message.dart';
import '../../../../core/theme/design_tokens.dart';
import '../../../../core/widgets/voice_vitals_top_bar.dart';
import '../../../../core/services/ai_audio_service.dart';
import '../../../../core/clinical/models/clinical_response_block.dart';
import '../../../../core/clinical/services/clinical_decision_service.dart';
import '../../../../core/clinical/widgets/clinical_warning_banner.dart';
import '../../../../core/di/injection.dart';
import '../../../auth/domain/repositories/auth_repository.dart';
import '../../../patients/presentation/bloc/patient_bloc.dart';
import '../../../patients/presentation/bloc/patient_event.dart';
import '../../../patients/presentation/bloc/patient_state.dart';
import '../../../patients/data/models/patient_model.dart';
import '../../../patients/data/models/clinical_note.dart';
import '../../../patients/domain/models/patient_draft.dart';
import '../../../patients/domain/services/patient_creation_service.dart';
import '../../../patients/presentation/widgets/conversational_patient_creation_card.dart';
import '../../../patients/domain/repositories/patient_repository.dart';
import '../../../patients/presentation/pages/patient_details_page.dart';
import '../../../vitals/presentation/pages/confirm_vital_page.dart';
import '../../../activity/data/models/activity_item.dart';
import '../../../activity/presentation/bloc/activity_bloc.dart';
import '../../../activity/presentation/bloc/activity_event.dart';
import '../../../activity/presentation/bloc/activity_state.dart';
import 'dart:async';
import '../widgets/voice_listening_view.dart';
import '../widgets/clinical_comparison_chart_card.dart';
import '../../../../core/conversation/bloc/conversation_workflow_bloc.dart';
import '../../../../core/conversation/bloc/conversation_workflow_event.dart';
import '../../../../core/conversation/models/conversation_intent.dart';
import '../../../../core/conversation/models/conversation_workflow_state.dart';
import '../../../../core/conversation/models/workflow_status.dart';
import '../../../../core/conversation/widgets/adaptive_genui_follow_up_card.dart';
import '../../../vitals/data/models/vital_record.dart';
import '../../../vitals/domain/repositories/vitals_repository.dart';
import '../../../../core/genui/models/genui_action.dart';
import '../../../../core/genui/models/genui_component.dart';
import '../../../../core/genui/models/genui_component_model.dart' show GenUiValidRoutes;
import '../../../../core/genui/genui_renderer.dart';
import '../../../../core/genui/components/suggestion_card.dart';
import '../../../../core/genui/services/suggestion_service.dart';
import '../../../settings/presentation/bloc/settings_bloc.dart';
import '../../../settings/presentation/bloc/settings_event.dart';

enum AssistantUiState {
  idle,
  listening,
  stopping,
  transcribing,
  processing,
  awaitingInteraction,
  responding,
  completed,
  error,
  permissionRequired,
}

class AssistantPage extends StatefulWidget {
  const AssistantPage({super.key});

  @override
  State<AssistantPage> createState() => _AssistantPageState();
}

class _AssistantPageState extends State<AssistantPage>
    with SingleTickerProviderStateMixin {
  AssistantUiState _uiState = AssistantUiState.idle;
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  // Speech-to-text
  stt.SpeechToText? _speech;
  bool _speechAvailable = false;
  String _currentTranscript = '';
  String? _voiceErrorMessage;
  Timer? _silenceTimer;

  // Conversational state per patient
  final Map<int, List<Map<String, dynamic>>> _patientConversations = {};
  final List<Map<String, dynamic>> _generalConversations = [];

  List<Map<String, dynamic>> get _messages {
    final patient = _getActivePatient();
    if (patient != null) {
      return _patientConversations.putIfAbsent(patient.id, () => []);
    }
    return _generalConversations;
  }

  bool _isTtsPlaying = false;

  // Universal Conversational Workflow BLoC
  late final ConversationWorkflowBloc _workflowBloc;
  StreamSubscription<ConversationWorkflowState>? _workflowSubscription;

  // Conversational patient creation
  final PatientCreationService _patientCreationService =
      PatientCreationService();
  PatientDraft? _activePatientDraft;

  List<String> get _suggestedPrompts {
    final patient = _getActivePatient();
    if (patient != null && patient.name.trim().isNotEmpty) {
      final name = patient.name.trim();
      return [
        "Open $name's latest vitals.",
        "Compare $name's blood pressure from last week to this week.",
        "Record new vitals for $name.",
        'Show me my patients with high blood pressure.',
        'Create a new patient.',
      ];
    }
    return [
      'Create a new patient.',
      'Show my patients.',
      'What are normal vital signs ranges?',
      'Show patients with high blood pressure.',
      'Draft a note for my current visit.',
    ];
  }

  PatientModel? _getActivePatient() {
    try {
      final patientBloc = context.read<PatientBloc>();
      if (patientBloc.state is PatientLoadSuccess) {
        return (patientBloc.state as PatientLoadSuccess).activePatient;
      }
    } catch (_) {}
    return null;
  }

  @override
  void initState() {
    super.initState();
    _workflowBloc = locator<ConversationWorkflowBloc>();
    _workflowSubscription = _workflowBloc.stream.listen(
      _handleWorkflowStateChange,
    );
    _initSpeech();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final initialPatient = _getActivePatient();
      if (initialPatient != null) {
        _workflowBloc.add(
          ConversationPatientSelected(
            initialPatient,
            existingPatients: _getExistingPatients(),
          ),
        );
      }
    });
  }

  Future<void> _initSpeech() async {
    try {
      _speech = stt.SpeechToText();
      bool available = await _speech!.initialize(
        onStatus: (status) {
          if (status == 'done' || status == 'notListening') {
            if (_uiState == AssistantUiState.listening &&
                _currentTranscript.trim().isNotEmpty) {
              _stopVoiceListening();
            }
          }
        },
        onError: (err) {
          debugPrint('Speech engine error: $err');
          if (mounted) {
            setState(() {
              _voiceErrorMessage =
                  'Speech recognition error (${err.errorMsg}). Check your microphone permission or edit/type your query below.';
            });
          }
        },
      );
      if (mounted) {
        setState(() {
          _speechAvailable = available;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _speechAvailable = false;
          _voiceErrorMessage =
              'Speech recognition could not be initialized on this device. Please type your request or check microphone permissions.';
        });
      }
    }
  }

  @override
  void dispose() {
    _silenceTimer?.cancel();
    _speech?.stop();
    _workflowSubscription?.cancel();
    _workflowBloc.close();
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Widget _buildActivePatientPill(bool isDark) {
    final activePatient = _getActivePatient();
    return GestureDetector(
      onTap: () => _showPatientSwitchModal(context),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: activePatient != null
              ? AppColors.primary.withValues(alpha: isDark ? 0.25 : 0.08)
              : (isDark ? AppColors.darkSurface : const Color(0xFFF1F5F9)),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: activePatient != null
                ? AppColors.primary.withValues(alpha: 0.4)
                : (isDark ? AppColors.darkBorder : const Color(0xFFCBD5E1)),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              activePatient != null ? Icons.person_rounded : Icons.person_outline_rounded,
              size: 15,
              color: activePatient != null ? AppColors.primary : const Color(0xFF94A3B8),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                activePatient != null
                    ? 'Active: ${activePatient.name}'
                    : 'No active patient • Tap to switch',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: activePatient != null
                      ? (isDark ? Colors.white : AppColors.secondary)
                      : const Color(0xFF64748B),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              Icons.swap_horiz_rounded,
              size: 15,
              color: activePatient != null ? AppColors.primary : const Color(0xFF94A3B8),
            ),
          ],
        ),
      ),
    );
  }

  void _showPatientSwitchModal(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final patients = _getExistingPatients();
    final activePatient = _getActivePatient();

    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? AppColors.darkSurface : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Switch Active Patient Context',
                      style: AppTypography.titleMedium(
                        color: isDark ? Colors.white : AppColors.secondary,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () => Navigator.pop(sheetContext),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (patients.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20.0),
                    child: Center(
                      child: Column(
                        children: [
                          Icon(
                            Icons.person_off_rounded,
                            size: 36,
                            color: isDark ? AppColors.darkTextSecondary : const Color(0xFF94A3B8),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'No patients registered yet.',
                            style: TextStyle(
                              color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: patients.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (ctx, index) {
                        final p = patients[index];
                        final isSelected = activePatient?.id == p.id;
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(vertical: 2, horizontal: 8),
                          leading: CircleAvatar(
                            backgroundColor: isSelected
                                ? AppColors.primary
                                : (isDark ? AppColors.darkBackground : const Color(0xFFE2E8F0)),
                            child: Icon(
                              Icons.person_rounded,
                              color: isSelected
                                  ? Colors.white
                                  : (isDark ? Colors.white70 : const Color(0xFF475569)),
                              size: 18,
                            ),
                          ),
                          title: Text(
                            p.name,
                            style: TextStyle(
                              fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                              color: isSelected ? AppColors.primary : (isDark ? Colors.white : AppColors.secondary),
                            ),
                          ),
                          subtitle: Text(
                            'Age: ${p.age} • ${p.gender} • ID: #${p.id}',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B),
                            ),
                          ),
                          trailing: isSelected
                              ? const Icon(Icons.check_circle_rounded, color: AppColors.primary)
                              : null,
                          onTap: () {
                            context.read<PatientBloc>().add(PatientSelected(p));
                            _workflowBloc.add(ConversationPatientSelected(p, existingPatients: patients));
                            Navigator.pop(sheetContext);
                            setState(() {});
                          },
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.person_add_rounded, size: 18),
                    label: const Text('Add New Patient via Voice/Text'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primary,
                      side: const BorderSide(color: AppColors.primary),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      _processTranscript('Create a new patient.');
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _getGreeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  void _startVoiceListening() async {
    _silenceTimer?.cancel();
    setState(() {
      _currentTranscript = '';
      _voiceErrorMessage = null;
      _uiState = AssistantUiState.listening;
    });

    if (!_speechAvailable) {
      await _initSpeech();
    }

    if (!_speechAvailable || _speech == null) {
      if (mounted) {
        setState(() {
          _voiceErrorMessage =
              'Microphone speech recognition is unavailable or permission was denied. Check microphone permission or type your question in chat.';
        });
      }
      return;
    }

    try {
      await _speech!.listen(
        onResult: (result) {
          if (!mounted) return;
          setState(() {
            _currentTranscript = result.recognizedWords;
          });

          // 1. If final result emitted by speech engine, stop cleanly
          if (result.finalResult) {
            _stopVoiceListening();
            return;
          }

          // 2. Silence detection: if user pauses after speaking, auto-stop and execute
          _silenceTimer?.cancel();
          _silenceTimer = Timer(const Duration(milliseconds: 1400), () {
            if (mounted &&
                _uiState == AssistantUiState.listening &&
                _currentTranscript.trim().isNotEmpty) {
              _stopVoiceListening();
            }
          });
        },
        listenOptions: stt.SpeechListenOptions(
          listenMode: stt.ListenMode.dictation,
          partialResults: true,
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _voiceErrorMessage =
              'Could not start voice capture ($e). Please verify microphone permission or edit below.';
        });
      }
    }
  }

  void _stopVoiceListening() {
    _silenceTimer?.cancel();
    try {
      _speech?.stop();
    } catch (_) {}

    if (_currentTranscript.trim().isNotEmpty) {
      final transcript = _currentTranscript.trim();
      _currentTranscript = '';
      _voiceErrorMessage = null;
      _processTranscript(transcript);
    } else {
      setState(() {
        _voiceErrorMessage = null;
        _uiState = _messages.isNotEmpty
            ? AssistantUiState.responding
            : AssistantUiState.idle;
      });
    }
  }

  void _reviewTranscriptInInput() {
    _silenceTimer?.cancel();
    try {
      _speech?.stop();
    } catch (_) {}

    final transcript = _currentTranscript.trim();
    if (transcript.isNotEmpty) {
      _textController.text = transcript;
      _textController.selection = TextSelection.collapsed(offset: transcript.length);
    }
    setState(() {
      _currentTranscript = '';
      _voiceErrorMessage = null;
      _uiState = _messages.isNotEmpty
          ? AssistantUiState.responding
          : AssistantUiState.idle;
    });
  }

  void _cancelVoiceListening() {
    _silenceTimer?.cancel();
    try {
      _speech?.stop();
    } catch (_) {}
    setState(() {
      _currentTranscript = '';
      _voiceErrorMessage = null;
      _uiState = _messages.isNotEmpty
          ? AssistantUiState.responding
          : AssistantUiState.idle;
    });
  }

  List<ChatMessage> _buildChatHistoryForBloc({required int excludeTrailing}) {
    final activePatientId = _getActivePatient()?.id;
    final convId = activePatientId != null ? 'patient_$activePatientId' : 'general';
    final end = _messages.length - excludeTrailing;
    if (end <= 0) return const [];

    final history = <ChatMessage>[];
    for (int i = 0; i < end; i++) {
      final raw = _messages[i];
      final text = (raw['text'] ?? '').toString().trim();
      if (text.isEmpty) continue;
      final sender = raw['sender'] == 'user' ? 'user' : 'ai';
      history.add(
        ChatMessage(
          id: 'hist_${convId}_$i',
          conversationId: convId,
          sender: sender,
          content: text,
          timestamp: DateTime.now(),
          status: 'synced',
        ),
      );
    }
    return history;
  }

  void _processTranscript(String prompt) async {
    final trimmed = prompt.trim();
    if (trimmed.isEmpty) return;

    // 0. If legacy patient draft is currently active, route the input to it
    if (_activePatientDraft != null &&
        _activePatientDraft!.currentStep != PatientCreationStep.completed &&
        _activePatientDraft!.currentStep != PatientCreationStep.cancelled) {
      _handlePatientCreationStep(trimmed);
      return;
    }

    setState(() {
      _uiState = AssistantUiState.processing;
      _messages.add({'sender': 'user', 'text': trimmed});
    });

    _scrollToBottom();

    final existingPatients = _getExistingPatients();
    final activePatient = _getActivePatient();
    final chatHistory = _buildChatHistoryForBloc(excludeTrailing: 1);
    _workflowBloc.add(
      ConversationUtteranceSubmitted(
        trimmed,
        existingPatients: existingPatients,
        activePatient: activePatient,
        chatHistory: chatHistory,
      ),
    );
  }

  void _handleFollowUpAnswered(String questionId, dynamic answer) {
    setState(() {
      _messages.add({
        'sender': 'user',
        'text': '$answer',
      });
      _uiState = AssistantUiState.processing;
    });
    _scrollToBottom();

    final patients = _getExistingPatients();
    final activePatient = _getActivePatient();
    final chatHistory = _buildChatHistoryForBloc(excludeTrailing: 1);
    _workflowBloc.add(
      ConversationOptionSelected(
        questionId,
        answer,
        existingPatients: patients,
        activePatient: activePatient,
        chatHistory: chatHistory,
      ),
    );
  }

  void _handleClinicalCardConfirmed(String cardId, Map<String, dynamic> fields) async {
    final patient = _getActivePatient();
    final sys = fields['systolic'] as num?;
    final dia = fields['diastolic'] as num?;
    final pulse = (fields['pulseRate'] ?? fields['pulse']) as num?;
    final temp = (fields['bodyTemperature'] ?? fields['temperature']) as num?;
    final spo2 = (fields['oxygenSaturation'] ?? fields['spo2']) as num?;
    final glucose = (fields['glucoseValue'] ?? fields['glucose']) as num?;
    final weight = fields['weight'] as num?;

    final hasCompleteBp = sys != null && dia != null;
    final hasAnyVital = hasCompleteBp || pulse != null || temp != null || spo2 != null || glucose != null || weight != null;

    if (!hasAnyVital || (sys != null) != (dia != null)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please provide complete blood pressure (systolic & diastolic) or at least one valid vital sign.')),
        );
      }
      return;
    }

    if (patient == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please select an active patient before saving vitals.')),
        );
      }
      return;
    }

    try {
      final record = VitalRecord()
        ..patientId = patient.id
        ..systolic = sys?.toDouble()
        ..diastolic = dia?.toDouble()
        ..pulseRate = pulse?.toDouble()
        ..bodyTemperature = temp?.toDouble()
        ..oxygenSaturation = spo2?.toDouble()
        ..glucoseValue = glucose?.toDouble()
        ..weight = weight?.toDouble()
        ..dateTime = DateTime.now()
        ..updatedAt = DateTime.now();

      await locator<VitalsRepository>().saveVitalRecord(record);

      final summaryParts = <String>[
        if (hasCompleteBp) 'BP ${sys.toInt()}/${dia.toInt()} mmHg',
        if (pulse != null) 'HR ${pulse.toInt()} bpm',
        if (temp != null) 'Temp ${temp.toStringAsFixed(1)} °C',
        if (spo2 != null) 'SpO₂ ${spo2.toInt()}%',
        if (glucose != null) 'Glucose ${glucose.toStringAsFixed(0)} mg/dL',
        if (weight != null) 'Weight ${weight.toStringAsFixed(1)} kg',
      ];

      setState(() {
        _messages.add({
          'sender': 'ai',
          'text': '✅ Confirmed and recorded ${summaryParts.join(', ')} for ${patient.name}.',
          'timestamp': DateTime.now(),
        });
      });
      _scrollToBottom();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save vitals: $e')),
        );
      }
    }
  }

  void _handleClinicalCardCancelled(String cardId) {
    setState(() {
      _messages.add({
        'sender': 'ai',
        'text': 'Measurement review cancelled. No records were written to the database.',
        'timestamp': DateTime.now(),
      });
    });
    _scrollToBottom();
  }

  void _handleWorkflowStateChange(ConversationWorkflowState state) {
    if (!mounted) return;

    if (state.status == WorkflowStatus.idle) {
      setState(() => _uiState = AssistantUiState.idle);
      return;
    }

    if (state.status == WorkflowStatus.interpretingRequest ||
        state.status == WorkflowStatus.executingAction) {
      setState(() => _uiState = AssistantUiState.processing);
      return;
    }

    if (state.status.isInteractive && state.currentQuestion != null) {
      final question = state.currentQuestion!;
      final questionText = question.promptText;

      final followUpWidget = AdaptiveGenUiFollowUpCard(
        question: question,
        state: state,
        onAnswer: (val) {
          final patients = _getExistingPatients();
          _workflowBloc.add(
            ConversationOptionSelected(
              question.targetField,
              val,
              existingPatients: patients,
            ),
          );
        },
        onConfirm: () {
          _workflowBloc.add(const ConversationWorkflowConfirmed());
        },
        onCancel: () {
          _workflowBloc.add(const ConversationWorkflowCancelled());
        },
        onSkip: () {
          final patients = _getExistingPatients();
          _workflowBloc.add(
            ConversationOptionSelected(
              'skip_${question.targetField}',
              true,
              existingPatients: patients,
            ),
          );
        },
        onBack: () {
          _workflowBloc.add(const ConversationStepBackRequested());
        },
      );

      setState(() {
        _updateOrAddAiMessage(questionText, followUpWidget);
        _uiState = AssistantUiState.awaitingInteraction;
      });

      _speakText(questionText);
      _scrollToBottom();
      return;
    }

    if (state.status == WorkflowStatus.completed) {
      String responseText = '';
      Widget? resultWidget;

      switch (state.intent) {
        case ConversationIntent.switchPatient:
          final p = state.executionResult as PatientModel?;
          if (p != null) {
            responseText = "Switched active context to ${p.name}.";
            try {
              context.read<PatientBloc>().add(PatientSelected(p));
            } catch (_) {}
          } else {
            responseText = state.parameters['patientName'] != null
                ? "Switched context to ${state.parameters['patientName']}."
                : "Active patient context updated.";
          }
          resultWidget = _buildGenUiPatientList();
          break;

        case ConversationIntent.recordVitals:
          final vitals = state.executionResult as VitalRecord?;
          final assessment = state.executionMetadata['assessment'] as ClinicalAssessment?;
          final sys = vitals?.systolic?.toInt() ??
              (state.parameters['systolic'] as num?)?.toInt();
          final dia = vitals?.diastolic?.toInt() ??
              (state.parameters['diastolic'] as num?)?.toInt();
          final name = state.activePatient?.name ??
              state.parameters['patientName']?.toString() ??
              'patient';
          responseText = state.executionSummary ??
              (sys != null && dia != null
                  ? "Blood pressure reading ($sys/$dia mmHg) recorded for $name."
                  : "Vital measurements recorded for $name.");
          resultWidget = _buildGenUiVitalSummary(
            patient: state.activePatient,
            latestRecord: vitals,
            assessment: assessment,
          );
          break;

        case ConversationIntent.createPatient:
          final p = state.executionResult as PatientModel?;
          final name = p?.name ?? state.parameters['name'] ?? 'new patient';
          final assessment = state.executionMetadata['assessment'] as ClinicalAssessment?;
          final initialRec = state.executionMetadata['latestRecord'] as VitalRecord?;
          responseText = state.executionSummary ??
              "Patient $name has been registered successfully.";
          if (p != null) {
            try {
              context.read<PatientBloc>().add(PatientSelected(p));
            } catch (_) {}
          }
          resultWidget = (p != null && (p.medicalConditions.isNotEmpty || p.medications.isNotEmpty || p.allergies.isNotEmpty || initialRec != null))
              ? _buildGenUiVitalSummary(
                  patient: p,
                  latestRecord: initialRec,
                  assessment: assessment,
                )
              : _buildGenUiPatientList();
          break;

        case ConversationIntent.updatePatientInfo:
          final p = state.executionResult as PatientModel?;
          final assessment = state.executionMetadata['assessment'] as ClinicalAssessment?;
          final latestRec = state.executionMetadata['latestRecord'] as VitalRecord?;
          responseText = state.executionSummary ?? "Patient record updated successfully.";
          if (p != null) {
            try {
              context.read<PatientBloc>().add(PatientSelected(p));
            } catch (_) {}
            resultWidget = _buildGenUiVitalSummary(
              patient: p,
              latestRecord: latestRec,
              assessment: assessment,
            );
          }
          break;

        case ConversationIntent.draftClinicalNote:
          final name = state.activePatient?.name ??
              state.parameters['patientName']?.toString() ??
              'patient';
          final soapDraft = state.executionMetadata['soapDraft'] as String?;
          responseText = state.executionSummary ??
              "Clinical note has been saved to $name's medical record.";
          resultWidget = _buildGenUiNoteDraft(
            patient: state.activePatient,
            initialNoteText: soapDraft,
          );
          break;

        case ConversationIntent.manageAppointments:
          final name = state.activePatient?.name ??
              state.parameters['patientName']?.toString() ??
              'patient';
          responseText = state.executionSummary ??
              "Follow-up appointment for $name has been scheduled.";
          break;

        case ConversationIntent.compareVitals:
          final name = state.activePatient?.name ??
              state.parameters['patientName']?.toString() ??
              'the patient';
          final comparison = state.executionMetadata['comparison'] as VitalComparisonSummary?;
          final assessment = state.executionMetadata['assessment'] as ClinicalAssessment?;
          responseText = state.executionSummary ??
              (comparison != null && comparison.hasEnoughData
                  ? "Blood pressure trend comparison for $name:"
                  : "Insufficient blood pressure history recorded for $name to compare trend windows.");
          resultWidget = ClinicalComparisonChartCard(
            patientName: name,
            latestReading: comparison?.latestReadingText ?? 'No readings recorded',
            latestTimestamp: comparison?.latestTimestampText ?? 'No data',
            currentWeekSystolic: comparison?.currentWindowSystolic ?? const [],
            previousWeekSystolic: comparison?.previousWindowSystolic ?? const [],
            dayLabels: comparison?.dayLabels ?? const [],
            clinicalStatusLabel: assessment?.acuityLevel.label,
            systolicDelta: comparison?.systolicDelta,
            hasEnoughData: comparison?.hasEnoughData ?? false,
          );
          break;

        case ConversationIntent.queryPatientHistory:
          final name = state.activePatient?.name ??
              state.parameters['patientName']?.toString() ??
              'the patient';
          final assessment = state.executionMetadata['assessment'] as ClinicalAssessment?;
          final latestRec = state.executionMetadata['latestRecord'] as VitalRecord?;
          responseText = state.executionSummary ??
              "Clinical history summary for $name:";
          resultWidget = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (state.activePatient != null)
                _buildGenUiVitalSummary(
                  patient: state.activePatient,
                  latestRecord: latestRec,
                  assessment: assessment,
                ),
              const SizedBox(height: 8),
              _buildGenUiRecentActivity(),
            ],
          );
          break;

        case ConversationIntent.openPatientDetails:
        case ConversationIntent.findPatient:
          final name = state.activePatient?.name ??
              state.parameters['patientName']?.toString() ??
              'the patient';
          responseText = "Opening clinical profile and chart for $name:";
          resultWidget = state.activePatient != null
              ? _buildGenUiVitalSummary(patient: state.activePatient)
              : _buildGenUiPatientList();
          break;

        case ConversationIntent.generalQuery:
          if (state.executionResult is List<PatientModel>) {
            final list = state.executionResult as List<PatientModel>;
            responseText = state.executionSummary ??
                "Found ${list.length} patient${list.length == 1 ? '' : 's'} matching clinical criteria:";
            resultWidget = _buildGenUiPatientList(filteredPatients: list);
          } else if (state.executionResult is String) {
            responseText = state.executionResult as String;
          } else {
            responseText = "I'm ready to assist with your clinical workflow.";
          }
          break;
      }

      // Refresh patients list in context
      try {
        context.read<PatientBloc>().add(PatientListRequested());
      } catch (_) {}

      final previousLabels = _messages
          .where((m) => m['suggestions'] is List<GenUiAction>)
          .expand((m) => (m['suggestions'] as List<GenUiAction>).map((a) => a.label))
          .toList();

      final suggestions = locator<SuggestionService>().resolveSuggestions(
        intent: state.intent.name,
        workflowStatus: state.status.name,
        patientId: state.activePatient?.id.toString(),
        patientName: state.activePatient?.name,
        hasCompletedAction: true,
        hasAiConsent: _hasAiConsent(),
        previousSuggestions: previousLabels,
      );

      setState(() {
        _updateOrAddAiMessage(
          responseText,
          resultWidget,
          suggestions: suggestions,
        );
        _uiState = AssistantUiState.completed;
      });

      _speakText(responseText);
      _scrollToBottom();
      return;
    }

    if (state.status == WorkflowStatus.failed) {
      final err =
          state.errorMessage ??
          'An error occurred while executing the request.';
      setState(() {
        _updateOrAddAiMessage('Unable to complete request: $err', null);
        _uiState = AssistantUiState.responding;
      });
      _speakText('Unable to complete request: $err');
      _scrollToBottom();
      return;
    }

    if (state.status == WorkflowStatus.cancelled) {
      setState(() {
        _updateOrAddAiMessage('Workflow was cancelled.', null);
        _uiState = AssistantUiState.responding;
      });
      _speakText('Workflow cancelled.');
      _scrollToBottom();
      return;
    }
  }

  void _updateOrAddAiMessage(
    String text,
    Widget? widget, {
    List<GenUiAction>? suggestions,
  }) {
    if (_messages.isNotEmpty &&
        _messages.last['sender'] == 'ai' &&
        _messages.last['isWorkflow'] == true) {
      _messages.last['text'] = text;
      _messages.last['widget'] = widget;
      _messages.last['suggestions'] = suggestions;
    } else {
      _messages.add({
        'sender': 'ai',
        'text': text,
        'widget': widget,
        'suggestions': suggestions,
        'isWorkflow': true,
      });
    }
  }

  void _handleGenUiAction(GenUiAction action) {
    switch (action.type) {
      case GenUiActionType.compareVitals:
        final name = action.payload['patientName'] ??
            _getActivePatient()?.name ??
            'the patient';
        _processTranscript(
          "Compare $name's blood pressure from last week to this week.",
        );
        break;
      case GenUiActionType.viewVitalHistory:
        final name = action.payload['patientName'] ??
            _getActivePatient()?.name ??
            'the patient';
        _processTranscript("Show $name's vital signs.");
        break;
      case GenUiActionType.generateSummary:
        final name = action.payload['patientName'] ??
            _getActivePatient()?.name ??
            'the patient';
        _processTranscript("Summarise $name's patient history.");
        break;
      case GenUiActionType.recordVitals:
        final name = action.payload['patientName'] ??
            _getActivePatient()?.name ??
            'the patient';
        _processTranscript("Record a new blood pressure reading for $name.");
        break;
      case GenUiActionType.viewPatient:
        final name = action.payload['patientName'] ??
            _getActivePatient()?.name ??
            'the patient';
        _processTranscript("Open $name's latest vitals.");
        break;
      case GenUiActionType.confirmSave:
        _workflowBloc.add(const ConversationWorkflowConfirmed());
        break;
      case GenUiActionType.cancelWorkflow:
        _workflowBloc.add(const ConversationWorkflowCancelled());
        break;
      case GenUiActionType.custom:
        if (action.id == 'enable_ai_sharing' ||
            action.id == 'enable_ai_consent' ||
            action.id == 'grant_consent') {
          try {
            if (locator.isRegistered<SettingsBloc>()) {
              locator<SettingsBloc>().add(const AiConsentToggled(true));
            } else {
              context.read<SettingsBloc>().add(const AiConsentToggled(true));
            }
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('✓ AI Data Sharing enabled. Live Gemini AI assistant is active.'),
                backgroundColor: AppColors.primary,
                duration: Duration(seconds: 3),
              ),
            );
            _updateOrAddAiMessage(
              '✓ AI Data Sharing has been successfully enabled! Live Gemini AI clinical analysis is now active.',
              null,
            );
          } catch (_) {}
          return;
        }
        _processTranscript(action.label);
        break;
      default:
        _processTranscript(action.label);
        break;
    }
  }

  bool _hasAiConsent() {
    try {
      if (locator.isRegistered<SettingsBloc>()) {
        return locator<SettingsBloc>().state.aiConsent;
      }
      return context.read<SettingsBloc>().state.aiConsent;
    } catch (_) {
      return true;
    }
  }

  List<PatientModel> _getExistingPatients() {
    try {
      final patientBloc = context.read<PatientBloc>();
      if (patientBloc.state is PatientLoadSuccess) {
        return (patientBloc.state as PatientLoadSuccess).patients;
      }
    } catch (_) {}
    return <PatientModel>[];
  }

  // ignore: unused_element
  void _startPatientCreationWorkflow(String prompt) {
    final patientBloc = context.read<PatientBloc>();
    final existingPatients = patientBloc.state is PatientLoadSuccess
        ? (patientBloc.state as PatientLoadSuccess).patients
        : <PatientModel>[];

    final draft = _patientCreationService.startPatientCreation(
      prompt,
      existingPatients,
    );
    _activePatientDraft = draft;

    setState(() {
      _messages.add({'sender': 'user', 'text': prompt});
      _messages.add({
        'sender': 'ai',
        'text': draft.questionForCurrentStep,
        'widget': _buildPatientCreationCard(draft),
      });
      _uiState = AssistantUiState.responding;
    });

    _speakText(draft.questionForCurrentStep);
    _scrollToBottom();
  }

  void _handlePatientCreationStep(String utterance) async {
    if (_activePatientDraft == null) return;
    final patientBloc = context.read<PatientBloc>();
    final existingPatients = patientBloc.state is PatientLoadSuccess
        ? (patientBloc.state as PatientLoadSuccess).patients
        : <PatientModel>[];

    final updatedDraft = _patientCreationService.processUtterance(
      utterance,
      _activePatientDraft!,
      existingPatients,
    );
    _activePatientDraft = updatedDraft;

    if (updatedDraft.isConfirmed &&
        !updatedDraft.isSaving &&
        updatedDraft.currentStep != PatientCreationStep.completed) {
      await _confirmAndSavePatient();
      return;
    }

    setState(() {
      _messages.add({'sender': 'user', 'text': utterance});
      _messages.add({
        'sender': 'ai',
        'text': updatedDraft.questionForCurrentStep,
        'widget': _buildPatientCreationCard(updatedDraft),
      });
      _uiState = AssistantUiState.responding;
    });

    _speakText(updatedDraft.questionForCurrentStep);
    _scrollToBottom();
  }

  Future<void> _confirmAndSavePatient() async {
    if (_activePatientDraft == null || _activePatientDraft!.isSaving) return;

    setState(() {
      _activePatientDraft = _activePatientDraft!.copyWith(isSaving: true);
      if (_messages.isNotEmpty && _messages.last['sender'] == 'ai') {
        _messages.last['widget'] = _buildPatientCreationCard(
          _activePatientDraft!,
        );
      }
    });

    final repo = locator<PatientRepository>();
    final activityBloc = context.read<ActivityBloc>();

    final savedDraft = await _patientCreationService.confirmAndSavePatient(
      _activePatientDraft!,
      repo,
      activityBloc: activityBloc,
    );

    if (!mounted) return;

    setState(() {
      _activePatientDraft = savedDraft;
      if (_messages.isNotEmpty && _messages.last['sender'] == 'ai') {
        _messages.last['widget'] = _buildPatientCreationCard(savedDraft);
        _messages.last['text'] = savedDraft.questionForCurrentStep;
      }
      _uiState = AssistantUiState.responding;
    });

    // Refresh patient list in PatientBloc
    context.read<PatientBloc>().add(PatientListRequested());

    if (savedDraft.createdPatient != null) {
      _speakText(
        "Patient ${savedDraft.createdPatient!.name} has been registered successfully.",
      );
    }
    _scrollToBottom();
  }

  Widget _buildPatientCreationCard(PatientDraft draft) {
    return ConversationalPatientCreationCard(
      draft: draft,
      onSubmitUtterance: (text) => _handlePatientCreationStep(text),
      onSkip: () => _handlePatientCreationStep('skip'),
      onCancel: () {
        setState(() {
          _activePatientDraft = draft.copyWith(
            currentStep: PatientCreationStep.cancelled,
          );
          if (_messages.isNotEmpty && _messages.last['sender'] == 'ai') {
            _messages.last['widget'] = _buildPatientCreationCard(
              _activePatientDraft!,
            );
            _messages.last['text'] = 'Patient registration cancelled.';
          }
        });
        _speakText('Registration cancelled.');
      },
      onEdit: () {
        setState(() {
          _activePatientDraft = draft.copyWith(
            currentStep: PatientCreationStep.name,
          );
          if (_messages.isNotEmpty && _messages.last['sender'] == 'ai') {
            _messages.last['widget'] = _buildPatientCreationCard(
              _activePatientDraft!,
            );
            _messages.last['text'] =
                _activePatientDraft!.questionForCurrentStep;
          }
        });
      },
      onConfirm: _confirmAndSavePatient,
      onProceedAnyway: () {
        setState(() {
          _activePatientDraft = draft.copyWith(
            currentStep: PatientCreationStep.review,
          );
          if (_messages.isNotEmpty && _messages.last['sender'] == 'ai') {
            _messages.last['widget'] = _buildPatientCreationCard(
              _activePatientDraft!,
            );
            _messages.last['text'] =
                _activePatientDraft!.questionForCurrentStep;
          }
        });
      },
      onOpenPatient: (patient) {
        context.read<PatientBloc>().add(PatientSelected(patient));
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PatientDetailsPage(patient: patient),
          ),
        );
      },
      onRecordVitals: (patient) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ConfirmVitalPage(
              initialSystolic: 120,
              initialDiastolic: 80,
              initialPatientId: patient.id,
              voiceTranscript: 'Record vitals for new patient ${patient.name}',
            ),
          ),
        );
      },
    );
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _speakText(String text) async {
    try {
      final audioService = locator<AiAudioService>();
      setState(() => _isTtsPlaying = true);
      await audioService.playMessage(
        messageId: DateTime.now().millisecondsSinceEpoch.toString(),
        rawText: text,
      );
      setState(() => _isTtsPlaying = false);
    } catch (_) {
      setState(() => _isTtsPlaying = false);
    }
  }

  void _stopSpeaking() async {
    try {
      final audioService = locator<AiAudioService>();
      await audioService.stop();
      setState(() => _isTtsPlaying = false);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // 1. Listening State (Screen 3)
    if (_uiState == AssistantUiState.listening) {
      return VoiceListeningView(
        transcript: _currentTranscript,
        isListening: _voiceErrorMessage == null,
        errorMessage: _voiceErrorMessage,
        onStop: _stopVoiceListening,
        onCancel: _cancelVoiceListening,
        onReviewInInput: _reviewTranscriptInInput,
        onRetryListening: _startVoiceListening,
        onTranscriptChanged: (newText) {
          setState(() => _currentTranscript = newText);
        },
      );
    }

    // 2. Initial empty Processing State
    if (_uiState == AssistantUiState.processing && _messages.isEmpty) {
      return Scaffold(
        backgroundColor: isDark
            ? AppColors.darkBackground
            : AppColors.lightBackground,
        appBar: const VoiceVitalsTopBar(),
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 54,
                height: 54,
                child: CircularProgressIndicator(
                  strokeWidth: 3,
                  color: AppColors.primary,
                  backgroundColor: AppColors.primary.withValues(alpha: 0.15),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Interpreting clinical request...',
                style: AppTypography.titleMedium(
                  color: isDark ? Colors.white : AppColors.secondary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Accessing authorized patient records',
                style: AppTypography.bodySmall(
                  color: isDark
                      ? AppColors.darkTextSecondary
                      : AppColors.lightTextSecondary,
                ),
              ),
            ],
          ),
        ),
      );
    }

    // 3. Conversational GenUI Mode (Responding / Processing Mid-Chat / Completed / Awaiting Interaction)
    if (_uiState == AssistantUiState.responding ||
        _uiState == AssistantUiState.processing ||
        _uiState == AssistantUiState.completed ||
        _uiState == AssistantUiState.awaitingInteraction) {
      return Scaffold(
        backgroundColor: isDark
            ? AppColors.darkBackground
            : AppColors.lightBackground,
        appBar: AppBar(
          backgroundColor: isDark
              ? AppColors.darkBackground
              : AppColors.lightBackground,
          elevation: 0,
          leading: IconButton(
            icon: Icon(
              Icons.arrow_back_rounded,
              color: isDark ? Colors.white : AppColors.secondary,
            ),
            onPressed: () => setState(() => _uiState = AssistantUiState.idle),
          ),
          title: _buildActivePatientPill(isDark),
          centerTitle: true,
          actions: [
            if (_isTtsPlaying)
              IconButton(
                icon: const Icon(
                  Icons.volume_off_rounded,
                  color: AppColors.primary,
                ),
                tooltip: 'Stop Audio',
                onPressed: _stopSpeaking,
              ),
            IconButton(
              icon: const Icon(Icons.restart_alt_rounded),
              tooltip: 'New Request',
              onPressed: () => setState(() => _uiState = AssistantUiState.idle),
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: ListView.builder(
                controller: _scrollController,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                itemCount: _messages.length + (_uiState == AssistantUiState.processing ? 1 : 0),
                itemBuilder: (ctx, idx) {
                  if (idx == _messages.length) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.primary,
                              backgroundColor: AppColors.primary.withValues(alpha: 0.15),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            'Reviewing clinical evidence...',
                            style: AppTypography.bodySmall(
                              color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                  final msg = _messages[idx];
                  final isUser = msg['sender'] == 'user';
                  final widgetComponent = msg['widget'] as Widget?;

                  if (isUser) {
                    return Align(
                      alignment: Alignment.centerRight,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 12, left: 40),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.subtleTealSurface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppColors.subtleTealBorder),
                        ),
                        child: Text(
                          msg['text'] as String,
                          style: AppTypography.bodyMedium(
                            color: AppColors.secondary,
                          ),
                        ),
                      ),
                    );
                  }

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 28,
                            height: 28,
                            margin: const EdgeInsets.only(top: 2),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: isDark
                                    ? AppColors.darkBorder
                                    : AppColors.subtleTealBorder,
                                width: 1.0,
                              ),
                            ),
                            child: ClipOval(
                              child: Image.asset(
                                'assets/images/vitalai_logo.png',
                                width: 28,
                                height: 28,
                                fit: BoxFit.cover,
                                errorBuilder: (context, error, stackTrace) => Container(
                                  color: AppColors.primary,
                                  child: const Icon(
                                    Icons.smart_toy_rounded,
                                    color: Colors.white,
                                    size: 14,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: GenUiRenderer(
                              content: msg['text'] as String,
                              textStyle: AppTypography.bodyMedium(
                                color: isDark
                                    ? Colors.white
                                    : AppColors.secondary,
                              ),
                              onFollowUpAnswered: _handleFollowUpAnswered,
                              onClinicalCardConfirmed: _handleClinicalCardConfirmed,
                              onClinicalCardCancelled: _handleClinicalCardCancelled,
                              onActionTriggered: (action, parameters) {
                                final rawRoute = parameters?['route']?.toString() ?? action;
                                if (GenUiValidRoutes.isSafeDestination(rawRoute)) {
                                  context.push(GenUiValidRoutes.resolveRoute(rawRoute));
                                } else if (action == 'log_vital') {
                                  context.push('/add-vital');
                                } else if (action == 'export_pdf') {
                                  context.push('/history');
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      if (widgetComponent != null) ...[
                        const SizedBox(height: 8),
                        Padding(
                          padding: const EdgeInsets.only(left: 38),
                          child: widgetComponent,
                        ),
                      ],
                      if (msg['suggestions'] is List<GenUiAction> &&
                          (msg['suggestions'] as List<GenUiAction>)
                              .isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Padding(
                          padding: const EdgeInsets.only(left: 38),
                          child: SuggestionCard(
                            component: const GenUiComponent(
                              id: 'msg_suggestions',
                              type: GenUiComponentTypes.suggestionCard,
                            ),
                            overrideActions:
                                msg['suggestions'] as List<GenUiAction>,
                            onActionSelected: _handleGenUiAction,
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                    ],
                  );
                },
              ),
            ),

            // Bottom Input Bar in Responding Mode (Screen 7 bottom)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkSurface : Colors.white,
                border: Border(
                  top: BorderSide(
                    color: isDark
                        ? AppColors.darkBorder
                        : AppColors.lightBorder,
                  ),
                ),
              ),
              child: SafeArea(
                child: Row(
                  children: [
                    // Mic button on left
                    GestureDetector(
                      onTap: _startVoiceListening,
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: const BoxDecoration(
                          color: AppColors.primary,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.mic_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    // TextField in center
                    Expanded(
                      child: TextField(
                        controller: _textController,
                        onSubmitted: (val) {
                          final text = val.trim();
                          if (text.isNotEmpty) {
                            _textController.clear();
                            _processTranscript(text);
                          }
                        },
                        decoration: const InputDecoration(
                          hintText: 'Ask another question...',
                          hintStyle: TextStyle(
                            fontSize: 14,
                            color: Color(0xFF94A3B8),
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.search_rounded,
                        color: AppColors.primary,
                      ),
                      onPressed: () {
                        final text = _textController.text.trim();
                        if (text.isNotEmpty) {
                          _textController.clear();
                          _processTranscript(text);
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    // 4. Hero Home Assistant Idle Screen (Screen 2)
    return Scaffold(
      backgroundColor: isDark
          ? AppColors.darkBackground
          : AppColors.lightBackground,
      appBar: const VoiceVitalsTopBar(),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 22.0,
                  vertical: 12.0,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Greeting & Doctor Title
                    Row(
                      children: [
                        Text(
                          '${_getGreeting()},',
                          style: AppTypography.headlineLarge(
                            color: isDark ? Colors.white : AppColors.secondary,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Dr. Adeyemi',
                          style: AppTypography.headlineLarge(
                            color: isDark ? Colors.white : AppColors.secondary,
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Text('☀️', style: TextStyle(fontSize: 22)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'What would you like to do today?',
                      style: AppTypography.bodyMedium(
                        color: isDark
                            ? AppColors.darkTextSecondary
                            : AppColors.lightTextSecondary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _buildActivePatientPill(isDark),
                    const SizedBox(height: 16),

                    if (!_hasAiConsent()) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        margin: const EdgeInsets.only(bottom: 20),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF0F2942) : const Color(0xFFE0F2FE),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isDark ? const Color(0xFF1E3A8A) : const Color(0xFFBAE6FD),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.verified_user_outlined,
                              size: 22,
                              color: Color(0xFF0284C7),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'AI Data Sharing is off. Enable it to unlock live Gemini clinical intelligence.',
                                style: AppTypography.bodySmall(
                                  color: isDark ? Colors.white70 : const Color(0xFF0369A1),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            TextButton(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                backgroundColor: const Color(0xFF0284C7),
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              onPressed: () {
                                if (locator.isRegistered<SettingsBloc>()) {
                                  locator<SettingsBloc>().add(const AiConsentToggled(true));
                                } else {
                                  context.read<SettingsBloc>().add(const AiConsentToggled(true));
                                }
                                setState(() {});
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('✓ AI Data Sharing enabled. Live Gemini AI assistant is active.'),
                                    backgroundColor: AppColors.primary,
                                  ),
                                );
                              },
                              child: const Text(
                                'Enable',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // "Try saying" Suggestions Container
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: isDark ? AppColors.darkSurface : Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isDark
                              ? AppColors.darkBorder
                              : AppColors.lightBorder,
                          width: 1,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.02),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Try saying',
                            style: AppTypography.labelMedium(
                              color: isDark
                                  ? AppColors.darkTextSecondary
                                  : AppColors.lightTextSecondary,
                            ),
                          ),
                          const SizedBox(height: 12),
                          ..._suggestedPrompts.map((prompt) {
                            return InkWell(
                              onTap: () => _processTranscript(prompt),
                              borderRadius: BorderRadius.circular(8),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8.0,
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.mic_none_rounded,
                                      size: 18,
                                      color: AppColors.primary,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        '"$prompt"',
                                        style: AppTypography.bodySmall(
                                          color: isDark
                                              ? Colors.white
                                              : AppColors.secondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }),
                        ],
                      ),
                    ),

                    const SizedBox(height: 36),

                    // Central Prominent Microphone Interaction Centerpiece
                    Center(
                      child: Column(
                        children: [
                          // Mic with Left and Right Soundwave Visualizer Bars
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              // Left Soundwave Lines
                              _buildStaticWaveLines(reversed: true),
                              const SizedBox(width: 16),

                              // Central Mic Circular Button (Teal Treatment)
                              GestureDetector(
                                onTap: _startVoiceListening,
                                child: Container(
                                  width: 86,
                                  height: 86,
                                  decoration: BoxDecoration(
                                    color: AppColors.primary,
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: AppColors.primary.withValues(
                                          alpha: 0.35,
                                        ),
                                        blurRadius: 18,
                                        offset: const Offset(0, 6),
                                      ),
                                    ],
                                  ),
                                  child: const Center(
                                    child: Icon(
                                      Icons.mic_rounded,
                                      color: Colors.white,
                                      size: 40,
                                    ),
                                  ),
                                ),
                              ),

                              const SizedBox(width: 16),
                              // Right Soundwave Lines
                              _buildStaticWaveLines(reversed: false),
                            ],
                          ),
                          const SizedBox(height: 16),

                          Text(
                            'Tap to speak',
                            style: AppTypography.titleMedium(
                              color: isDark
                                  ? Colors.white
                                  : AppColors.secondary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'or type a request',
                            style: AppTypography.bodySmall(
                              color: isDark
                                  ? AppColors.darkTextSecondary
                                  : AppColors.lightTextSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),

            // Subtle Text Input at the Bottom (Screen 2)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkSurface : Colors.white,
                border: Border(
                  top: BorderSide(
                    color: isDark
                        ? AppColors.darkBorder
                        : AppColors.lightBorder,
                  ),
                ),
              ),
              child: SafeArea(
                top: false,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.darkContainer
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: isDark
                          ? AppColors.darkBorder
                          : AppColors.lightBorder,
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.keyboard_outlined,
                        color: AppColors.lightTextSecondary,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _textController,
                          onSubmitted: (val) {
                            final text = val.trim();
                            if (text.isNotEmpty) {
                              _textController.clear();
                              _processTranscript(text);
                            }
                          },
                          decoration: const InputDecoration(
                            hintText: 'Type a message...',
                            hintStyle: TextStyle(
                              color: Color(0xFF94A3B8),
                              fontSize: 14,
                            ),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: () {
                          final text = _textController.text.trim();
                          if (text.isNotEmpty) {
                            _textController.clear();
                            _processTranscript(text);
                          }
                        },
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: const BoxDecoration(
                            color: AppColors.primary,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.send_rounded,
                            color: Colors.white,
                            size: 16,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStaticWaveLines({required bool reversed}) {
    final heights = [10.0, 18.0, 26.0, 14.0, 8.0];
    final list = reversed ? heights.reversed.toList() : heights;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: list.map((h) {
        return Container(
          margin: const EdgeInsets.symmetric(horizontal: 2),
          width: 3,
          height: h,
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(2),
          ),
        );
      }).toList(),
    );
  }

  // GenUI Component 1: Patient List Results
  Widget _buildGenUiPatientList({List<PatientModel>? filteredPatients}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return BlocBuilder<PatientBloc, PatientState>(
      builder: (context, state) {
        final patients = filteredPatients ??
            (state is PatientLoadSuccess ? state.patients : <PatientModel>[]);
        if (patients.isEmpty) return const SizedBox();

        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurface : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                filteredPatients != null ? 'Clinical Review Cohort' : 'Patients Requiring Review',
                style: AppTypography.titleSmall(
                  color: isDark ? Colors.white : AppColors.secondary,
                ),
              ),
              const SizedBox(height: 10),
              ...patients.take(4).map((p) {
                return InkWell(
                  onTap: () {
                    context.read<PatientBloc>().add(PatientSelected(p));
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => PatientDetailsPage(patient: p),
                      ),
                    );
                  },
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 8,
                      horizontal: 4,
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 16,
                          backgroundColor: AppColors.subtleTealSurface,
                          child: Text(
                            p.name.isNotEmpty ? p.name[0] : 'P',
                            style: const TextStyle(
                              color: AppColors.primary,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                p.name,
                                style: AppTypography.titleSmall(
                                  color: isDark
                                      ? Colors.white
                                      : AppColors.secondary,
                                ),
                              ),
                              Text(
                                p.medicalConditions.isNotEmpty
                                    ? p.medicalConditions.join(', ')
                                    : 'Age ${p.age} • ${p.gender}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.bodySmall(
                                  color: AppColors.lightTextSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(
                          Icons.chevron_right,
                          size: 18,
                          color: Color(0xFF94A3B8),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ],
          ),
        );
      },
    );
  }

  // GenUI Component 2: Live Patient Telemetry & Clinical Decision Card
  Widget _buildGenUiVitalSummary({
    PatientModel? patient,
    VitalRecord? latestRecord,
    ClinicalAssessment? assessment,
  }) {
    final targetPatient = patient ?? _getActivePatient();
    if (targetPatient == null) return const SizedBox.shrink();

    return FutureBuilder<List<VitalRecord>>(
      future: locator.isRegistered<VitalsRepository>()
          ? locator<VitalsRepository>().getVitals(targetPatient.id)
          : Future.value(latestRecord != null ? [latestRecord] : <VitalRecord>[]),
      builder: (context, snapshot) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final records = List<VitalRecord>.from(snapshot.data ?? const [])
          ..sort((a, b) => a.dateTime.compareTo(b.dateTime));
        final resolvedLatest = latestRecord ?? (records.isNotEmpty ? records.last : null);
        final resolvedAssessment = assessment ??
            const ClinicalDecisionService().evaluatePatient(
              patient: targetPatient,
              latestRecord: resolvedLatest,
              history: records,
            );

        final Color badgeBg;
        final Color badgeFg;
        switch (resolvedAssessment.acuityLevel) {
          case ClinicalAcuityLevel.critical:
          case ClinicalAcuityLevel.high:
            badgeBg = AppColors.errorContainer;
            badgeFg = AppColors.error;
            break;
          case ClinicalAcuityLevel.moderate:
            badgeBg = const Color(0xFFFEF3C7);
            badgeFg = const Color(0xFFB45309);
            break;
          case ClinicalAcuityLevel.low:
            badgeBg = AppColors.successContainer;
            badgeFg = AppColors.onSuccessContainer;
            break;
        }

        final bpStr = (resolvedLatest?.systolic != null && resolvedLatest?.diastolic != null)
            ? '${resolvedLatest!.systolic!.toInt()}/${resolvedLatest.diastolic!.toInt()}'
            : '--/--';
        final hrStr = resolvedLatest?.pulseRate != null
            ? '${resolvedLatest!.pulseRate!.toInt()}'
            : '--';
        final tempStr = resolvedLatest?.bodyTemperature != null
            ? resolvedLatest!.bodyTemperature!.toStringAsFixed(1)
            : '--';
        final spo2Str = resolvedLatest?.oxygenSaturation != null
            ? '${resolvedLatest!.oxygenSaturation!.toInt()}'
            : '--';

        final idTag = targetPatient.remoteId.length > 8
            ? '#${targetPatient.id}'
            : targetPatient.remoteId;
        final highAlerts = resolvedAssessment.alerts
            .where((a) => a.severity == 'critical' || a.severity == 'high')
            .toList();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (highAlerts.isNotEmpty)
              ClinicalWarningBanner(
                block: WarningBlock(
                  severity: resolvedAssessment.hasCriticalAlert ? 'emergency' : 'warning',
                  title: highAlerts.first.title,
                  message: highAlerts.first.message,
                  actionSteps: resolvedAssessment.clinicalNextSteps.take(2).toList(),
                  isEmergency: resolvedAssessment.hasCriticalAlert,
                  emergencyPhone: resolvedAssessment.hasCriticalAlert ? '911' : null,
                ),
              ),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkSurface : Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          '${targetPatient.name} ($idTag)',
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.titleSmall(
                            color: isDark ? Colors.white : AppColors.secondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: badgeBg,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '${resolvedAssessment.acuityLevel.label} • NEWS2 ${resolvedAssessment.news2Score}',
                          style: TextStyle(
                            color: badgeFg,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _buildMetricPill('BP', bpStr, 'mmHg'),
                      _buildMetricPill('HR', hrStr, 'bpm'),
                      _buildMetricPill('Temp', tempStr, '°C'),
                      _buildMetricPill('SpO₂', spo2Str, '%'),
                      if (resolvedLatest?.glucoseValue != null)
                        _buildMetricPill(
                          'Glucose',
                          resolvedLatest!.glucoseValue!.toStringAsFixed(0),
                          'mg/dL',
                        ),
                    ],
                  ),
                  if (targetPatient.medicalConditions.isNotEmpty ||
                      targetPatient.medications.isNotEmpty ||
                      targetPatient.allergies.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: isDark ? AppColors.darkContainer : const Color(0xFFF0FDF4),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (targetPatient.medicalConditions.isNotEmpty)
                            Text(
                              'Conditions: ${targetPatient.medicalConditions.join(', ')}',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.white : AppColors.secondary,
                              ),
                            ),
                          if (targetPatient.medications.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              'Medications: ${targetPatient.medications.join(', ')}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: isDark ? Colors.white70 : AppColors.secondaryDark,
                              ),
                            ),
                          ],
                          if (targetPatient.allergies.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              'Allergies: ${targetPatient.allergies.join(', ')}',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.error,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: isDark ? AppColors.darkContainer : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Target: ${resolvedAssessment.bpTarget.formattedTarget} (${resolvedAssessment.bpTarget.guidelineSource})',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: isDark ? Colors.white70 : AppColors.secondary,
                          ),
                        ),
                        if (resolvedAssessment.hemodynamics.hasAny) ...[
                          const SizedBox(height: 4),
                          Text(
                            [
                              if (resolvedAssessment.hemodynamics.meanArterialPressure != null)
                                'MAP ${resolvedAssessment.hemodynamics.meanArterialPressure!.toStringAsFixed(0)} mmHg',
                              if (resolvedAssessment.hemodynamics.pulsePressure != null)
                                'PP ${resolvedAssessment.hemodynamics.pulsePressure!.toStringAsFixed(0)} mmHg',
                              if (resolvedAssessment.hemodynamics.shockIndex != null)
                                'SI ${resolvedAssessment.hemodynamics.shockIndex!.toStringAsFixed(2)}',
                            ].join(' • '),
                            style: TextStyle(
                              fontSize: 11,
                              color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.primary,
                        side: const BorderSide(color: AppColors.primary),
                      ),
                      onPressed: () {
                        context.read<PatientBloc>().add(PatientSelected(targetPatient));
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PatientDetailsPage(patient: targetPatient),
                          ),
                        );
                      },
                      child: const Text('Open Patient Record'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildMetricPill(String label, String value, String unit) {
    return Column(
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            color: Color(0xFF64748B),
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        Text(
          unit,
          style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8)),
        ),
      ],
    );
  }

  // GenUI Component 3: Real Patient-Scoped Clinical SOAP Note Draft
  Widget _buildGenUiNoteDraft({
    PatientModel? patient,
    String? initialNoteText,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final targetPatient = patient ?? _getActivePatient();
    final patientName = targetPatient?.name ?? 'Active Patient';
    final patientId = targetPatient?.id ?? 0;

    final defaultSoap = initialNoteText ??
        (targetPatient != null
            ? const ClinicalDecisionService().buildSoapNote(
                patientName: targetPatient.name,
                age: targetPatient.age,
                gender: targetPatient.gender,
                conditions: targetPatient.medicalConditions,
                medications: targetPatient.medications,
                allergies: targetPatient.allergies,
                medicalNotes: targetPatient.notes ?? '',
              )
            : 'SOAP Encounter Note:\nSubjective: \nObjective: \nAssessment: \nPlan: ');

    final noteController = TextEditingController(text: defaultSoap);
    final providerName = locator.isRegistered<AuthRepository>()
        ? (locator<AuthRepository>().currentUser?.displayName ??
            locator<AuthRepository>().currentUser?.email ??
            'Attending Clinician')
        : 'Attending Clinician';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.edit_note_rounded,
                color: AppColors.primary,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Clinical SOAP Draft — $patientName',
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.titleSmall(
                    color: isDark ? Colors.white : AppColors.secondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: noteController,
            maxLines: 6,
            style: const TextStyle(fontSize: 13, height: 1.4),
            decoration: InputDecoration(
              filled: true,
              fillColor: isDark
                  ? AppColors.darkContainer
                  : const Color(0xFFF8FAFC),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              icon: const Icon(Icons.check, size: 16, color: Colors.white),
              label: const Text(
                'Save Clinical Note',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
              ),
              onPressed: patientId <= 0
                  ? null
                  : () async {
                      final repo = locator<PatientRepository>();
                      await repo.saveClinicalNote(
                        ClinicalNote(
                          patientId: patientId,
                          visitType: 'General Consultation',
                          content: noteController.text.trim(),
                          authorName: providerName,
                          date: DateTime.now(),
                        ),
                      );

                      if (mounted) {
                        context.read<ActivityBloc>().add(
                          ActivityLogged(
                            ActivityItem(
                              title: 'Note added',
                              subtitle: 'General Consultation • $patientName',
                              timestamp: DateTime.now(),
                              category: ActivityCategory.notes,
                              patientId: patientId,
                              patientName: patientName,
                            ),
                          ),
                        );
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Clinical note recorded for $patientName.',
                            ),
                          ),
                        );
                      }
                    },
            ),
          ),
        ],
      ),
    );
  }

  // GenUI Component 4: Recent Activity List
  Widget _buildGenUiRecentActivity() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activePatient = _getActivePatient();

    return BlocBuilder<ActivityBloc, ActivityState>(
      builder: (context, state) {
        final allItems = state is ActivityLoadSuccess
            ? state.activities
            : <ActivityItem>[];
        final items = activePatient != null
            ? allItems.where((a) => a.patientId == activePatient.id).toList()
            : allItems;
        final visibleItems = items.isNotEmpty ? items : allItems;

        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurface : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                activePatient != null
                    ? 'Recent Activity — ${activePatient.name}'
                    : 'Recent Clinical Activity',
                style: AppTypography.titleSmall(
                  color: isDark ? Colors.white : AppColors.secondary,
                ),
              ),
              const SizedBox(height: 8),
              if (visibleItems.isEmpty)
                Text(
                  'No recorded clinical actions yet.',
                  style: AppTypography.bodySmall(
                    color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                  ),
                )
              else
                ...visibleItems.take(4).map((item) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.check_circle_outline,
                          color: AppColors.primary,
                          size: 16,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${item.title}: ${item.subtitle}',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white70 : AppColors.secondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        );
      },
    );
  }
}
