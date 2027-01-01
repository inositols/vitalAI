import 'package:equatable/equatable.dart';
import '../../../../features/ai_assistant/data/models/chat_message.dart';
import '../../../../features/patients/data/models/patient_model.dart';
import 'conversation_intent.dart';
import 'follow_up_question.dart';
import 'workflow_definition.dart';
import 'workflow_status.dart';

/// Immutable state machine model governing all conversational clinical workflows.
class ConversationWorkflowState extends Equatable {
  final WorkflowStatus status;
  final ConversationIntent intent;
  final Map<String, dynamic> parameters;
  final PatientModel? activePatient;
  final List<PatientModel> candidatePatients;
  final FollowUpQuestion? currentQuestion;
  final Map<String, String> validationErrors;
  final List<FollowUpOption> availableOptions;
  final String lastUserUtterance;
  final List<Map<String, dynamic>> history;
  final List<ChatMessage> chatHistory;
  final bool isExecuting;
  final bool isConfirmed;
  final dynamic executionResult;
  final String? executionSummary;
  final Map<String, dynamic> executionMetadata;
  final String? errorMessage;
  final DateTime updatedAt;

  ConversationWorkflowState({
    this.status = WorkflowStatus.idle,
    this.intent = ConversationIntent.generalQuery,
    this.parameters = const {},
    this.activePatient,
    this.candidatePatients = const [],
    this.currentQuestion,
    this.validationErrors = const {},
    this.availableOptions = const [],
    this.lastUserUtterance = '',
    this.history = const [],
    this.chatHistory = const [],
    this.isExecuting = false,
    this.isConfirmed = false,
    this.executionResult,
    this.executionSummary,
    this.executionMetadata = const {},
    this.errorMessage,
    DateTime? updatedAt,
  }) : updatedAt = updatedAt ?? DateTime.now();

  /// Initial idle state.
  factory ConversationWorkflowState.idle() => ConversationWorkflowState();

  ConversationWorkflowState copyWith({
    WorkflowStatus? status,
    ConversationIntent? intent,
    Map<String, dynamic>? parameters,
    PatientModel? activePatient,
    bool clearActivePatient = false,
    List<PatientModel>? candidatePatients,
    FollowUpQuestion? currentQuestion,
    bool clearCurrentQuestion = false,
    Map<String, String>? validationErrors,
    List<FollowUpOption>? availableOptions,
    String? lastUserUtterance,
    List<Map<String, dynamic>>? history,
    List<ChatMessage>? chatHistory,
    bool? isExecuting,
    bool? isConfirmed,
    dynamic executionResult,
    String? executionSummary,
    Map<String, dynamic>? executionMetadata,
    String? errorMessage,
    bool clearErrorMessage = false,
  }) {
    return ConversationWorkflowState(
      status: status ?? this.status,
      intent: intent ?? this.intent,
      parameters: parameters ?? this.parameters,
      activePatient: clearActivePatient ? null : (activePatient ?? this.activePatient),
      candidatePatients: candidatePatients ?? this.candidatePatients,
      currentQuestion: clearCurrentQuestion ? null : (currentQuestion ?? this.currentQuestion),
      validationErrors: validationErrors ?? this.validationErrors,
      availableOptions: availableOptions ?? this.availableOptions,
      lastUserUtterance: lastUserUtterance ?? this.lastUserUtterance,
      history: history ?? this.history,
      chatHistory: chatHistory ?? this.chatHistory,
      isExecuting: isExecuting ?? this.isExecuting,
      isConfirmed: isConfirmed ?? this.isConfirmed,
      executionResult: executionResult ?? this.executionResult,
      executionSummary: executionSummary ?? this.executionSummary,
      executionMetadata: executionMetadata ?? this.executionMetadata,
      errorMessage: clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
      updatedAt: DateTime.now(),
    );
  }

  /// Whether all required fields for the active intent have been collected without validation errors.
  bool get hasAllRequiredParameters {
    final def = WorkflowDefinition.registry[intent];
    if (def == null) return false;
    for (final field in def.requiredFields) {
      final val = parameters[field];
      if (val == null) return false;
      if (val is String && val.trim().isEmpty) return false;
    }
    if (intent == ConversationIntent.recordVitals) {
      final hasSys = parameters['systolic'] != null;
      final hasDia = parameters['diastolic'] != null;
      if (hasSys != hasDia) return false;
      final hasAnyVital = (hasSys && hasDia) ||
          parameters['pulseRate'] != null ||
          parameters['bodyTemperature'] != null ||
          parameters['oxygenSaturation'] != null ||
          parameters['glucoseValue'] != null ||
          parameters['weight'] != null;
      if (!hasAnyVital) return false;
    }
    return validationErrors.isEmpty;
  }

  /// Active workflow definition.
  WorkflowDefinition? get definition => WorkflowDefinition.registry[intent];

  /// Get parameter by key.
  T? getParam<T>(String key) => parameters[key] as T?;

  @override
  List<Object?> get props => [
        status,
        intent,
        parameters,
        activePatient,
        candidatePatients,
        currentQuestion,
        validationErrors,
        availableOptions,
        lastUserUtterance,
        history,
        chatHistory,
        isExecuting,
        isConfirmed,
        executionResult,
        executionSummary,
        executionMetadata,
        errorMessage,
      ];
}
