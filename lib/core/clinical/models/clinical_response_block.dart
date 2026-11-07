import 'package:equatable/equatable.dart';
import 'clinical_evidence.dart';

/// Supported adaptive interaction modes tailored to the provider's intention.
enum AdaptiveInteractionMode {
  directAnswer,
  clarification,
  structuredDataCapture,
  clinicalReasoning,
  guidedWorkflow;

  String toJson() => name;

  static AdaptiveInteractionMode fromJson(String? val) {
    if (val == null) return AdaptiveInteractionMode.directAnswer;
    final normalized = val.toLowerCase().replaceAll('_', '');
    return AdaptiveInteractionMode.values.firstWhere(
      (m) => m.name.toLowerCase().replaceAll('_', '') == normalized,
      orElse: () => AdaptiveInteractionMode.directAnswer,
    );
  }
}

/// Supported types for structured clinical response blocks.
enum ClinicalBlockType {
  text,
  followUp,
  citation,
  warning,
  evidenceSummary,
  clinicalSummary,
  clinicalCard,
  action,
}

/// Base class for all structured response blocks that preserve exact presentation order.
abstract class ClinicalResponseBlock extends Equatable {
  final ClinicalBlockType type;

  const ClinicalResponseBlock({required this.type});

  Map<String, dynamic> toJson();

  factory ClinicalResponseBlock.fromJson(Map<String, dynamic> json) {
    final rawType = json['type']?.toString().toLowerCase() ?? 'text';
    switch (rawType) {
      case 'follow_up':
      case 'followup':
        return FollowUpBlock.fromJson(json);
      case 'citation':
        return CitationBlock.fromJson(json);
      case 'warning':
      case 'safety_alert':
        return WarningBlock.fromJson(json);
      case 'evidence_summary':
      case 'evidence':
        return EvidenceSummaryBlock.fromJson(json);
      case 'clinical_summary':
      case 'assessment_summary':
        return ClinicalSummaryBlock.fromJson(json);
      case 'clinical_card':
      case 'data_card':
      case 'vital_card':
      case 'measurement_card':
        return ClinicalCardBlock.fromJson(json);
      case 'action':
      case 'action_button':
        return ActionBlock.fromJson(json);
      case 'text':
      default:
        return TextBlock.fromJson(json);
    }
  }
}

/// 1. Markdown or plain clinical text block.
class TextBlock extends ClinicalResponseBlock {
  final String content;

  String get text => content;

  const TextBlock({
    String? content,
    String? text,
  })  : content = content ?? text ?? '',
        super(type: ClinicalBlockType.text);

  @override
  Map<String, dynamic> toJson() => {
        'type': 'text',
        'content': content,
      };

  factory TextBlock.fromJson(Map<String, dynamic> json) {
    return TextBlock(
      content: (json['content'] ?? json['text'] ?? '').toString(),
    );
  }

  @override
  List<Object?> get props => [type, content];
}

/// 2. Interactive inline follow-up question block embedded naturally within response text.
class FollowUpBlock extends ClinicalResponseBlock {
  static const String singleChoice = 'single_choice';
  static const String multiChoice = 'multi_choice';
  static const String freeText = 'free_text';
  static const String numeric = 'numeric';
  static const String date = 'date';

  final String id;
  final String question;
  final String? description;
  final String inputType; // 'single_choice', 'multi_choice', 'free_text', 'numeric', 'date'
  final List<String> options;
  final bool required;
  final dynamic answeredValue;
  final bool isAnswered;

  const FollowUpBlock({
    required this.id,
    required this.question,
    this.description,
    this.inputType = 'single_choice',
    this.options = const [],
    this.required = true,
    this.answeredValue,
    this.isAnswered = false,
  }) : super(type: ClinicalBlockType.followUp);

  FollowUpBlock copyWith({
    String? id,
    String? question,
    String? description,
    String? inputType,
    List<String>? options,
    bool? required,
    dynamic answeredValue,
    bool? isAnswered,
  }) {
    return FollowUpBlock(
      id: id ?? this.id,
      question: question ?? this.question,
      description: description ?? this.description,
      inputType: inputType ?? this.inputType,
      options: options ?? this.options,
      required: required ?? this.required,
      answeredValue: answeredValue ?? this.answeredValue,
      isAnswered: isAnswered ?? this.isAnswered,
    );
  }

  @override
  Map<String, dynamic> toJson() => {
        'type': 'follow_up',
        'id': id,
        'question': question,
        'description': description,
        'inputType': inputType,
        'options': options,
        'required': required,
        'answeredValue': answeredValue,
        'isAnswered': isAnswered,
      };

  factory FollowUpBlock.fromJson(Map<String, dynamic> json) {
    return FollowUpBlock(
      id: (json['id'] ?? json['field'] ?? 'question_${DateTime.now().millisecondsSinceEpoch}').toString(),
      question: (json['question'] ?? json['prompt'] ?? json['label'] ?? '').toString(),
      description: json['description']?.toString(),
      inputType: (json['inputType'] ?? json['input_type'] ?? 'single_choice').toString(),
      options: (json['options'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
      required: (json['required'] as bool?) ?? true,
      answeredValue: json['answeredValue'],
      isAnswered: (json['isAnswered'] as bool?) ?? (json['answeredValue'] != null),
    );
  }

  @override
  List<Object?> get props => [
        type,
        id,
        question,
        description,
        inputType,
        options,
        required,
        answeredValue,
        isAnswered,
      ];
}

/// 3. Verified clickable clinical citation block.
class CitationBlock extends ClinicalResponseBlock {
  final String id;
  final String sourceTitle;
  final String organization;
  final String url;
  final String? lastUpdated;
  final String? relevantPassage;

  String get guidelineId => id;
  String get title => sourceTitle;
  int? get year => lastUpdated != null ? int.tryParse(lastUpdated!.split('-').first) : null;

  const CitationBlock({
    String? id,
    String? guidelineId,
    String? sourceTitle,
    String? title,
    required this.organization,
    required this.url,
    String? lastUpdated,
    int? year,
    this.relevantPassage,
  })  : id = id ?? guidelineId ?? '',
        sourceTitle = sourceTitle ?? title ?? '',
        lastUpdated = lastUpdated ?? (year != null ? '$year' : null),
        super(type: ClinicalBlockType.citation);

  factory CitationBlock.fromEvidence(ClinicalEvidence evidence) {
    return CitationBlock(
      id: evidence.id,
      sourceTitle: evidence.title,
      organization: evidence.organization,
      url: evidence.url,
      lastUpdated: evidence.lastUpdatedDate != null
          ? '${evidence.lastUpdatedDate!.year}-${evidence.lastUpdatedDate!.month.toString().padLeft(2, '0')}'
          : evidence.publicationDate.year.toString(),
      relevantPassage: evidence.extractedPassage,
    );
  }

  @override
  Map<String, dynamic> toJson() => {
        'type': 'citation',
        'id': id,
        'sourceTitle': sourceTitle,
        'organization': organization,
        'url': url,
        'lastUpdated': lastUpdated,
        'relevantPassage': relevantPassage,
      };

  factory CitationBlock.fromJson(Map<String, dynamic> json) {
    return CitationBlock(
      id: (json['id'] ?? json['guidelineId'] ?? json['sourceId'] ?? '').toString(),
      sourceTitle: (json['sourceTitle'] ?? json['title'] ?? '').toString(),
      organization: (json['organization'] ?? json['publisher'] ?? '').toString(),
      url: (json['url'] ?? '').toString(),
      lastUpdated: (json['lastUpdated'] ?? json['year'])?.toString(),
      relevantPassage: json['relevantPassage']?.toString(),
    );
  }

  @override
  List<Object?> get props => [
        type,
        id,
        sourceTitle,
        organization,
        url,
        lastUpdated,
        relevantPassage,
      ];
}

/// 4. Urgent or clinical warning block.
class WarningBlock extends ClinicalResponseBlock {
  final String level; // 'emergency', 'warning', 'info'
  final String title;
  final String message;
  final String? actionRequired;
  final List<String> actionSteps;
  final String? emergencyPhone;

  const WarningBlock({
    String? level,
    String? severity,
    required this.title,
    required this.message,
    this.actionRequired,
    this.actionSteps = const [],
    this.emergencyPhone,
    bool? isEmergency,
  })  : level = (isEmergency == true)
            ? 'emergency'
            : (severity ?? level ?? 'warning'),
        super(type: ClinicalBlockType.warning);

  bool get isEmergency => level.toLowerCase() == 'emergency' || level.toLowerCase() == 'critical';

  @override
  Map<String, dynamic> toJson() => {
        'type': 'warning',
        'level': level,
        'title': title,
        'message': message,
        'actionRequired': actionRequired,
        'actionSteps': actionSteps,
        'emergencyPhone': emergencyPhone,
      };

  factory WarningBlock.fromJson(Map<String, dynamic> json) {
    return WarningBlock(
      level: (json['level'] ?? json['severity'] ?? 'warning').toString(),
      title: (json['title'] ?? 'Clinical Advisory').toString(),
      message: (json['message'] ?? json['content'] ?? '').toString(),
      actionRequired: json['actionRequired']?.toString(),
      actionSteps: (json['actionSteps'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
      emergencyPhone: json['emergencyPhone']?.toString(),
      isEmergency: json['isEmergency'] as bool?,
    );
  }

  @override
  List<Object?> get props => [type, level, title, message, actionRequired, actionSteps, emergencyPhone];
}

/// 5. Evidence summary block showing authoritative sources and guideline discrepancies.
class EvidenceSummaryBlock extends ClinicalResponseBlock {
  final String title;
  final List<String> sources;
  final String? discrepancyNote;
  final String? freshnessStatus;

  String get summary => discrepancyNote ?? (sources.isNotEmpty ? sources.join('; ') : title);

  const EvidenceSummaryBlock({
    String? title,
    String? summary,
    List<String>? sources,
    this.discrepancyNote,
    this.freshnessStatus,
  })  : title = title ?? 'Clinical Evidence Base',
        sources = sources ?? const [],
        super(type: ClinicalBlockType.evidenceSummary);

  @override
  Map<String, dynamic> toJson() => {
        'type': 'evidence_summary',
        'title': title,
        'sources': sources,
        'discrepancyNote': discrepancyNote ?? summary,
        'freshnessStatus': freshnessStatus,
      };

  factory EvidenceSummaryBlock.fromJson(Map<String, dynamic> json) {
    final note = json['discrepancyNote']?.toString() ?? json['summary']?.toString();
    return EvidenceSummaryBlock(
      title: (json['title'] ?? 'Clinical Evidence Base').toString(),
      sources: (json['sources'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
      discrepancyNote: note,
      freshnessStatus: json['freshnessStatus']?.toString(),
    );
  }

  @override
  List<Object?> get props => [type, title, sources, discrepancyNote, freshnessStatus];
}

/// 6. Structured clinical summary block.
class ClinicalSummaryBlock extends ClinicalResponseBlock {
  final String? patientName;
  final String assessment;
  final List<String> considerations;
  final List<String> nextSteps;

  const ClinicalSummaryBlock({
    this.patientName,
    required this.assessment,
    this.considerations = const [],
    this.nextSteps = const [],
  }) : super(type: ClinicalBlockType.clinicalSummary);

  @override
  Map<String, dynamic> toJson() => {
        'type': 'clinical_summary',
        'patientName': patientName,
        'assessment': assessment,
        'considerations': considerations,
        'nextSteps': nextSteps,
      };

  factory ClinicalSummaryBlock.fromJson(Map<String, dynamic> json) {
    return ClinicalSummaryBlock(
      patientName: json['patientName']?.toString(),
      assessment: (json['assessment'] ?? json['content'] ?? '').toString(),
      considerations: (json['considerations'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
      nextSteps: (json['nextSteps'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
    );
  }

  @override
  List<Object?> get props => [type, patientName, assessment, considerations, nextSteps];
}

/// 7. Editable and confirmable structured clinical data card (vital signs, measurements, medication data).
class ClinicalCardBlock extends ClinicalResponseBlock {
  final String cardId;
  final String title;
  final String metricType; // 'blood_pressure', 'glucose', 'pulse', 'temperature', 'spo2', 'respiratory_rate', 'weight', 'height', 'general'
  final Map<String, dynamic> fields; // e.g. {'systolic': 118, 'diastolic': 76}
  final String? unit; // e.g. 'mmHg'
  final bool isConfirmed;
  final bool isEditable;
  final String status; // 'draft', 'review', 'confirmed', 'cancelled'
  final int? patientId;
  final String? patientName;
  final List<String> actions; // ['edit', 'confirm', 'cancel']
  final Map<String, String> validationErrors;

  const ClinicalCardBlock({
    required this.cardId,
    required this.title,
    this.metricType = 'general',
    required this.fields,
    this.unit,
    this.isConfirmed = false,
    this.isEditable = true,
    this.status = 'review',
    this.patientId,
    this.patientName,
    this.actions = const ['edit', 'confirm', 'cancel'],
    this.validationErrors = const {},
  }) : super(type: ClinicalBlockType.clinicalCard);

  ClinicalCardBlock copyWith({
    String? cardId,
    String? title,
    String? metricType,
    Map<String, dynamic>? fields,
    String? unit,
    bool? isConfirmed,
    bool? isEditable,
    String? status,
    int? patientId,
    String? patientName,
    List<String>? actions,
    Map<String, String>? validationErrors,
  }) {
    return ClinicalCardBlock(
      cardId: cardId ?? this.cardId,
      title: title ?? this.title,
      metricType: metricType ?? this.metricType,
      fields: fields ?? this.fields,
      unit: unit ?? this.unit,
      isConfirmed: isConfirmed ?? this.isConfirmed,
      isEditable: isEditable ?? this.isEditable,
      status: status ?? this.status,
      patientId: patientId ?? this.patientId,
      patientName: patientName ?? this.patientName,
      actions: actions ?? this.actions,
      validationErrors: validationErrors ?? this.validationErrors,
    );
  }

  @override
  Map<String, dynamic> toJson() => {
        'type': 'clinical_card',
        'cardId': cardId,
        'title': title,
        'metricType': metricType,
        'fields': fields,
        'unit': unit,
        'isConfirmed': isConfirmed,
        'isEditable': isEditable,
        'status': status,
        'patientId': patientId,
        'patientName': patientName,
        'actions': actions,
        'validationErrors': validationErrors,
      };

  factory ClinicalCardBlock.fromJson(Map<String, dynamic> json) {
    return ClinicalCardBlock(
      cardId: (json['cardId'] ?? json['id'] ?? 'card_${DateTime.now().millisecondsSinceEpoch}').toString(),
      title: (json['title'] ?? 'Clinical Measurement').toString(),
      metricType: (json['metricType'] ?? json['type_name'] ?? 'general').toString(),
      fields: (json['fields'] as Map<String, dynamic>?) ??
          (Map<String, dynamic>.from(json)
            ..remove('type')
            ..remove('cardId')
            ..remove('title')),
      unit: json['unit']?.toString(),
      isConfirmed: (json['isConfirmed'] as bool?) ?? false,
      isEditable: (json['isEditable'] as bool?) ?? true,
      status: (json['status'] ?? 'review').toString(),
      patientId: json['patientId'] is int ? json['patientId'] : int.tryParse(json['patientId']?.toString() ?? ''),
      patientName: json['patientName']?.toString(),
      actions: (json['actions'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const ['edit', 'confirm', 'cancel'],
      validationErrors: (json['validationErrors'] as Map<String, dynamic>?)?.map((k, v) => MapEntry(k, v.toString())) ?? const {},
    );
  }

  @override
  List<Object?> get props => [
        type,
        cardId,
        title,
        metricType,
        fields,
        unit,
        isConfirmed,
        isEditable,
        status,
        patientId,
        patientName,
        actions,
        validationErrors,
      ];
}

/// 8. Action button / interactive route trigger block.
class ActionBlock extends ClinicalResponseBlock {
  final String actionId;
  final String label;
  final String action; // 'confirm', 'edit', 'cancel', 'navigate', 'export_pdf', 'log_vital'
  final String? route;
  final Map<String, dynamic> parameters;
  final String? iconName;

  const ActionBlock({
    required this.actionId,
    required this.label,
    required this.action,
    this.route,
    this.parameters = const {},
    this.iconName,
  }) : super(type: ClinicalBlockType.action);

  @override
  Map<String, dynamic> toJson() => {
        'type': 'action',
        'actionId': actionId,
        'label': label,
        'action': action,
        'route': route,
        'parameters': parameters,
        'iconName': iconName,
      };

  factory ActionBlock.fromJson(Map<String, dynamic> json) {
    return ActionBlock(
      actionId: (json['actionId'] ?? json['id'] ?? 'act_${DateTime.now().millisecondsSinceEpoch}').toString(),
      label: (json['label'] ?? json['title'] ?? 'Action').toString(),
      action: (json['action'] ?? json['type'] ?? 'navigate').toString(),
      route: json['route']?.toString(),
      parameters: (json['parameters'] as Map<String, dynamic>?) ?? const {},
      iconName: json['iconName']?.toString(),
    );
  }

  @override
  List<Object?> get props => [type, actionId, label, action, route, parameters, iconName];
}

/// Strongly typed container representing the complete structured AI response payload.
class StructuredClinicalResponse extends Equatable {
  final String messageId;
  final AdaptiveInteractionMode interactionMode;
  final List<ClinicalResponseBlock> blocks;
  final List<CitationBlock> citations;
  final String status; // 'complete', 'awaiting_input', 'emergency'
  final List<String> missingInformation;
  final bool hasUncertainty;
  final String? reasoningSummary;

  const StructuredClinicalResponse({
    required this.messageId,
    this.interactionMode = AdaptiveInteractionMode.directAnswer,
    required this.blocks,
    this.citations = const [],
    this.status = 'complete',
    this.missingInformation = const [],
    this.hasUncertainty = false,
    this.reasoningSummary,
  });

  bool get isAwaitingInput =>
      status == 'awaiting_input' ||
      blocks.any((b) => b is FollowUpBlock && !b.isAnswered) ||
      blocks.any((b) => b is ClinicalCardBlock && !b.isConfirmed && b.status == 'review');

  Map<String, dynamic> toJson() => {
        'messageId': messageId,
        'interactionMode': interactionMode.toJson(),
        'blocks': blocks.map((b) => b.toJson()).toList(),
        'citations': citations.map((c) => c.toJson()).toList(),
        'status': status,
        'missingInformation': missingInformation,
        'hasUncertainty': hasUncertainty,
        'reasoningSummary': reasoningSummary,
      };

  factory StructuredClinicalResponse.fromJson(Map<String, dynamic> json) {
    final rawBlocks = json['blocks'] as List<dynamic>? ?? [];
    final blocks = rawBlocks
        .whereType<Map<String, dynamic>>()
        .map((m) => ClinicalResponseBlock.fromJson(m))
        .toList();

    final rawCitations = json['citations'] as List<dynamic>? ?? [];
    final citations = rawCitations
        .whereType<Map<String, dynamic>>()
        .map((m) => CitationBlock.fromJson(m))
        .toList();

    final missing = (json['missingInformation'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        const [];

    return StructuredClinicalResponse(
      messageId: (json['messageId'] ?? 'msg_${DateTime.now().millisecondsSinceEpoch}').toString(),
      interactionMode: AdaptiveInteractionMode.fromJson(json['interactionMode']?.toString()),
      blocks: blocks,
      citations: citations,
      status: (json['status'] ?? 'complete').toString(),
      missingInformation: missing,
      hasUncertainty: (json['hasUncertainty'] as bool?) ?? false,
      reasoningSummary: json['reasoningSummary']?.toString(),
    );
  }

  StructuredClinicalResponse copyWith({
    String? messageId,
    AdaptiveInteractionMode? interactionMode,
    List<ClinicalResponseBlock>? blocks,
    List<CitationBlock>? citations,
    String? status,
    List<String>? missingInformation,
    bool? hasUncertainty,
    String? reasoningSummary,
  }) {
    return StructuredClinicalResponse(
      messageId: messageId ?? this.messageId,
      interactionMode: interactionMode ?? this.interactionMode,
      blocks: blocks ?? this.blocks,
      citations: citations ?? this.citations,
      status: status ?? this.status,
      missingInformation: missingInformation ?? this.missingInformation,
      hasUncertainty: hasUncertainty ?? this.hasUncertainty,
      reasoningSummary: reasoningSummary ?? this.reasoningSummary,
    );
  }

  @override
  List<Object?> get props => [
        messageId,
        interactionMode,
        blocks,
        citations,
        status,
        missingInformation,
        hasUncertainty,
        reasoningSummary,
      ];
}
