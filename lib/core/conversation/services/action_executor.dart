import 'package:uuid/uuid.dart';
import '../../../../features/activity/data/models/activity_item.dart';
import '../../../../features/activity/domain/repositories/activity_repository.dart';
import '../../../../features/ai_assistant/data/models/health_context.dart';
import '../../../../features/ai_assistant/domain/services/health_context_service.dart';
import '../../../../features/patients/data/models/clinical_note.dart';
import '../../../../features/patients/data/models/patient_model.dart';
import '../../../../features/patients/domain/repositories/patient_repository.dart';
import '../../../../features/reminders/data/models/reminder_model.dart';
import '../../../../features/reminders/domain/repositories/reminder_repository.dart';
import '../../../../features/vitals/data/models/vital_record.dart';
import '../../../../features/vitals/domain/repositories/vitals_repository.dart';
import '../../clinical/services/clinical_decision_service.dart';
import '../../clinical/services/clinical_scope_classifier.dart';
import '../../di/injection.dart';
import '../../database/db_service.dart';
import '../../services/clinical_data_seeder.dart';
import '../../../../features/patients/presentation/bloc/patient_bloc.dart';
import '../../../../features/patients/presentation/bloc/patient_event.dart';
import '../../../../features/settings/presentation/bloc/settings_bloc.dart';
import '../../../../features/settings/presentation/bloc/settings_event.dart';
import '../../services/ai_service.dart';
import '../models/conversation_intent.dart';
import '../models/conversation_workflow_state.dart';

/// Allowlisted application action types.
enum AppActionType {
  saveVitalRecord,
  createPatient,
  updatePatientInfo,
  saveClinicalNote,
  createReminder,
  cancelReminder,
  queryPatientHistory,
  compareVitals,
  openPatientDetails,
  switchPatient,
  generalQuery,
}

/// Execution outcome returned by ActionExecutor.
class ActionExecutionResult {
  final bool isSuccess;
  final String summaryText;
  final dynamic data;
  final String? errorMessage;
  final AppActionType actionType;
  final Map<String, dynamic> metadata;

  const ActionExecutionResult({
    required this.isSuccess,
    required this.summaryText,
    required this.actionType,
    this.data,
    this.errorMessage,
    this.metadata = const {},
  });

  factory ActionExecutionResult.success({
    required String summaryText,
    required AppActionType actionType,
    dynamic data,
    Map<String, dynamic> metadata = const {},
  }) =>
      ActionExecutionResult(
        isSuccess: true,
        summaryText: summaryText,
        actionType: actionType,
        data: data,
        metadata: metadata,
      );

  factory ActionExecutionResult.failure({
    required String errorMessage,
    required AppActionType actionType,
  }) =>
      ActionExecutionResult(
        isSuccess: false,
        summaryText: 'Action failed: $errorMessage',
        actionType: actionType,
        errorMessage: errorMessage,
      );
}

/// Authorized Application Execution Layer controlling all database reads and writes.
class ActionExecutor {
  final PatientRepository patientRepository;
  final VitalsRepository vitalsRepository;
  final ReminderRepository reminderRepository;
  final ActivityRepository? activityRepository;
  final AiService? aiService;
  final HealthContextService? healthContextService;
  final ClinicalDecisionService clinicalDecisionService;
  final ClinicalScopeClassifier clinicalScopeClassifier;

  // Authorization flag - can check provider authentication credentials
  final bool isAuthorizedProvider;

  ActionExecutor({
    required this.patientRepository,
    required this.vitalsRepository,
    required this.reminderRepository,
    this.activityRepository,
    this.aiService,
    this.healthContextService,
    this.clinicalDecisionService = const ClinicalDecisionService(),
    this.clinicalScopeClassifier = const ClinicalScopeClassifier(),
    this.isAuthorizedProvider = true,
  });

  /// Executes an authorized action based on the active workflow state.
  Future<ActionExecutionResult> executeWorkflowAction(ConversationWorkflowState state) async {
    // 1. Strict Authorization Guard
    if (!isAuthorizedProvider) {
      return ActionExecutionResult.failure(
        errorMessage: 'Unauthorized access. Valid healthcare provider credentials are required.',
        actionType: _mapIntentToAction(state.intent),
      );
    }

    // 2. Strict Confirmation Requirement for Consequential Actions
    if (state.intent.isConsequentialWrite && !state.isConfirmed) {
      return ActionExecutionResult.failure(
        errorMessage: 'Consequential action requires explicit confirmation before execution.',
        actionType: _mapIntentToAction(state.intent),
      );
    }

    // 3. Dispatch to authorized execution routine
    try {
      switch (state.intent) {
        case ConversationIntent.recordVitals:
          return await _executeRecordVitals(state);

        case ConversationIntent.createPatient:
          return await _executeCreatePatient(state);

        case ConversationIntent.updatePatientInfo:
          return await _executeUpdatePatient(state);

        case ConversationIntent.draftClinicalNote:
          return await _executeSaveNote(state);

        case ConversationIntent.manageAppointments:
          return await _executeManageAppointment(state);

        case ConversationIntent.compareVitals:
          return await _executeCompareVitals(state);

        case ConversationIntent.queryPatientHistory:
          return await _executeQueryHistory(state);

        case ConversationIntent.openPatientDetails:
        case ConversationIntent.findPatient:
          return await _executeOpenPatient(state);

        case ConversationIntent.switchPatient:
          return await _executeSwitchPatient(state);

        case ConversationIntent.generalQuery:
          return await _executeGeneralQuery(state);
      }
    } catch (e) {
      return ActionExecutionResult.failure(
        errorMessage: 'Database operation failed: ${e.toString()}',
        actionType: _mapIntentToAction(state.intent),
      );
    }
  }

  Future<ActionExecutionResult> _executeRecordVitals(ConversationWorkflowState state) async {
    final patientId = state.activePatient?.id ?? (state.parameters['patientId'] as int);
    final patientName = state.activePatient?.name ?? state.parameters['patientName'] ?? 'Patient';

    final systolic = (state.parameters['systolic'] as num?)?.toDouble();
    final diastolic = (state.parameters['diastolic'] as num?)?.toDouble();
    final pulse = (state.parameters['pulseRate'] as num?)?.toDouble();
    final temp = (state.parameters['bodyTemperature'] as num?)?.toDouble();
    final spo2 = (state.parameters['oxygenSaturation'] as num?)?.toDouble();
    final glucose = (state.parameters['glucoseValue'] as num?)?.toDouble();
    final glucoseMealContext = state.parameters['glucoseMealContext']?.toString();
    final weight = (state.parameters['weight'] as num?)?.toDouble();
    final obsDate = state.parameters['date'] as DateTime? ?? DateTime.now();

    PatientModel? patient = state.activePatient;
    try {
      patient ??= await patientRepository.getPatientById(patientId);
    } catch (_) {}

    double? bmi;
    if (weight != null && patient != null && patient.height > 0) {
      final heightMeters = patient.height > 3 ? patient.height / 100.0 : patient.height;
      if (heightMeters > 0) {
        bmi = double.parse((weight / (heightMeters * heightMeters)).toStringAsFixed(1));
      }
    }

    final record = VitalRecord()
      ..patientId = patientId
      ..systolic = systolic
      ..diastolic = diastolic
      ..pulseRate = pulse
      ..bodyTemperature = bodyTemperatureInCelsius(temp, state.parameters['tempUnit'])
      ..oxygenSaturation = spo2
      ..glucoseValue = glucose
      ..glucoseMealContext = glucoseMealContext
      ..weight = weight
      ..bmi = bmi
      ..note = state.parameters['note']?.toString()
      ..dateTime = obsDate
      ..updatedAt = DateTime.now();

    await vitalsRepository.saveVitalRecord(record);

    if (weight != null && patient != null) {
      patient.weight = weight;
      patient.updatedAt = DateTime.now();
      try {
        await patientRepository.savePatient(patient);
      } catch (_) {}
    }

    List<VitalRecord> history = [];
    try {
      history = await vitalsRepository.getVitals(patientId);
    } catch (_) {}

    final assessment = clinicalDecisionService.evaluatePatient(
      patient: patient,
      latestRecord: record,
      history: history,
    );

    final soapDraft = patient != null
        ? clinicalDecisionService.buildSoapNote(
            patientName: patient.name,
            age: patient.age,
            gender: patient.gender,
            conditions: patient.medicalConditions,
            medications: patient.medications,
            allergies: patient.allergies,
            medicalNotes: patient.notes ?? '',
            latestRecord: record,
            assessment: assessment,
          )
        : null;

    final recordedParts = <String>[
      if (systolic != null && diastolic != null) '${systolic.toInt()}/${diastolic.toInt()} mmHg',
      if (pulse != null) 'HR ${pulse.toInt()} bpm',
      if (record.bodyTemperature != null) 'Temp ${record.bodyTemperature!.toStringAsFixed(1)}°C',
      if (spo2 != null) 'SpO₂ ${spo2.toInt()}%',
      if (glucose != null) 'Glucose ${glucose.toStringAsFixed(glucose.truncateToDouble() == glucose ? 0 : 1)} ${state.parameters['glucoseUnit'] ?? 'mg/dL'}',
      if (weight != null) 'Weight ${weight.toStringAsFixed(1)} kg',
    ];
    final recordedLabel = recordedParts.isNotEmpty ? recordedParts.join(', ') : 'Vital signs';

    // Audit log
    await activityRepository?.logActivity(
      ActivityItem(
        patientId: patientId,
        patientName: patientName,
        title: systolic != null && diastolic != null ? 'Blood Pressure Recorded' : 'Vitals Recorded',
        subtitle: '$recordedLabel • ${assessment.acuityLevel.label}',
        category: ActivityCategory.vitals,
        timestamp: DateTime.now(),
      ),
    );

    final alertLead = assessment.alerts.isNotEmpty
        ? ' ⚠️ ${assessment.alerts.first.title}: ${assessment.alerts.first.recommendation ?? assessment.alerts.first.message}'
        : '';

    return ActionExecutionResult.success(
      summaryText:
          'Recorded $recordedLabel for $patientName '
          '(${assessment.bpClassification ?? assessment.acuityLevel.label}; Target ${assessment.bpTarget.formattedTarget}).$alertLead',
      actionType: AppActionType.saveVitalRecord,
      data: record,
      metadata: {
        'assessment': assessment,
        'patient': patient,
        'latestRecord': record,
        'soapDraft': ?soapDraft,
      },
    );
  }

  Future<ActionExecutionResult> _executeCreatePatient(ConversationWorkflowState state) async {
    final name = state.parameters['name']?.toString().trim() ?? '';
    final dob = state.parameters['dateOfBirth'] as DateTime? ??
        (state.parameters['age'] is num
            ? DateTime(DateTime.now().year - (state.parameters['age'] as num).toInt(), 1, 1)
            : DateTime.now().subtract(const Duration(days: 365 * 30)));
    final phone = state.parameters['phone']?.toString();
    final email = state.parameters['email']?.toString();
    final gender = state.parameters['gender']?.toString() ?? 'Female';

    final patient = PatientModel()
      ..name = name
      ..dateOfBirth = dob
      ..phone = phone
      ..email = email
      ..gender = gender
      ..emergencyContact = phone ?? ''
      ..updatedAt = DateTime.now();

    final complaint = state.parameters['complaint']?.toString();
    final duration = state.parameters['duration']?.toString();
    if (complaint != null && complaint.isNotEmpty) {
      patient.notes = duration != null ? '$complaint (duration: $duration)' : complaint;
    }

    final rawConditions = state.parameters['medicalConditions'];
    if (rawConditions is List) {
      patient.medicalConditions = rawConditions
          .map((e) => e.toString().trim())
          .where((s) => s.isNotEmpty)
          .toList();
    } else if (rawConditions is String && rawConditions.trim().isNotEmpty) {
      patient.medicalConditions = rawConditions
          .split(RegExp(r'\s*,\s*'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }

    final rawMedications = state.parameters['medications'];
    if (rawMedications is List) {
      patient.medications = rawMedications
          .map((e) => e.toString().trim())
          .where((s) => s.isNotEmpty)
          .toList();
    } else if (rawMedications is String && rawMedications.trim().isNotEmpty) {
      patient.medications = rawMedications
          .split(RegExp(r'\s*,\s*'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }

    final rawAllergies = state.parameters['allergies'];
    if (rawAllergies is List) {
      patient.allergies = rawAllergies
          .map((e) => e.toString().trim())
          .where((s) => s.isNotEmpty)
          .toList();
    } else if (rawAllergies is String && rawAllergies.trim().isNotEmpty) {
      patient.allergies = rawAllergies
          .split(RegExp(r'\s*,\s*'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }

    final heightParam = (state.parameters['height'] as num?)?.toDouble();
    final weightParam = (state.parameters['weight'] as num?)?.toDouble();
    if (heightParam != null && heightParam > 0) patient.height = heightParam;
    if (weightParam != null && weightParam > 0) patient.weight = weightParam;

    await patientRepository.savePatient(patient);

    // Save initial vitals if provided during creation (without fabricating missing BP!)
    final systolic = (state.parameters['systolic'] as num?)?.toDouble();
    final diastolic = (state.parameters['diastolic'] as num?)?.toDouble();
    final temp = (state.parameters['bodyTemperature'] as num?)?.toDouble();
    final pulse = (state.parameters['pulseRate'] as num?)?.toDouble();
    final spo2 = (state.parameters['oxygenSaturation'] as num?)?.toDouble();
    final glucose = (state.parameters['glucoseValue'] as num?)?.toDouble();
    final glucoseMealContext = state.parameters['glucoseMealContext']?.toString();

    VitalRecord? initialRecord;
    if (systolic != null ||
        diastolic != null ||
        temp != null ||
        pulse != null ||
        spo2 != null ||
        glucose != null ||
        weightParam != null) {
      double? bmi;
      if (weightParam != null && patient.height > 0) {
        final hm = patient.height > 3 ? patient.height / 100.0 : patient.height;
        if (hm > 0) bmi = double.parse((weightParam / (hm * hm)).toStringAsFixed(1));
      }
      initialRecord = VitalRecord()
        ..patientId = patient.id
        ..systolic = systolic
        ..diastolic = diastolic
        ..pulseRate = pulse
        ..bodyTemperature = bodyTemperatureInCelsius(temp, state.parameters['tempUnit'])
        ..oxygenSaturation = spo2
        ..glucoseValue = glucose
        ..glucoseMealContext = glucoseMealContext
        ..weight = weightParam
        ..bmi = bmi
        ..dateTime = DateTime.now()
        ..updatedAt = DateTime.now();
      await vitalsRepository.saveVitalRecord(initialRecord);
    }

    final assessment = clinicalDecisionService.evaluatePatient(
      patient: patient,
      latestRecord: initialRecord,
      history: initialRecord != null ? [initialRecord] : const [],
    );

    // Auto-select newly registered patient
    if (locator.isRegistered<PatientBloc>()) {
      locator<PatientBloc>().add(PatientSelected(patient));
    }

    final detailParts = <String>[
      if (patient.medicalConditions.isNotEmpty) 'Conditions: ${patient.medicalConditions.join(', ')}',
      if (patient.medications.isNotEmpty) 'Drugs: ${patient.medications.join(', ')}',
      if (patient.allergies.isNotEmpty) 'Allergies: ${patient.allergies.join(', ')}',
      if (initialRecord != null) 'Initial vitals saved',
    ];
    final extraSummary = detailParts.isNotEmpty ? ' (${detailParts.join(' • ')})' : '';
    final alertNote = assessment.alerts.isNotEmpty
        ? ' ⚠️ ${assessment.alerts.first.title}: ${assessment.alerts.first.recommendation ?? assessment.alerts.first.message}'
        : '';

    await activityRepository?.logActivity(
      ActivityItem(
        patientId: patient.id,
        patientName: patient.name,
        title: 'New Patient Registered',
        subtitle: 'Profile created for ${patient.name}$extraSummary',
        category: ActivityCategory.patients,
        timestamp: DateTime.now(),
      ),
    );

    return ActionExecutionResult.success(
      summaryText: 'Successfully created patient profile for ${patient.name}$extraSummary.$alertNote',
      actionType: AppActionType.createPatient,
      data: patient,
      metadata: {
        'assessment': assessment,
        'latestRecord': ?initialRecord,
        'patient': patient,
      },
    );
  }

  Future<ActionExecutionResult> _executeSwitchPatient(ConversationWorkflowState state) async {
    final dynamic rawPid = state.activePatient?.id ?? state.parameters['patientId'];
    final int? patientId = rawPid is int ? rawPid : int.tryParse(rawPid?.toString() ?? '');
    PatientModel? patient;

    if (patientId != null && patientId != 0) {
      patient = await patientRepository.getPatientById(patientId);
    }
    if (patient == null && rawPid != null) {
      final all = await patientRepository.getPatients();
      final byRemote = all.where((p) => p.remoteId == rawPid.toString()).toList();
      if (byRemote.isNotEmpty) patient = byRemote.first;
    }
    if (patient == null && state.activePatient != null) {
      patient = state.activePatient;
    }

    if (patient != null) {
      if (locator.isRegistered<PatientBloc>()) {
        locator<PatientBloc>().add(PatientSelected(patient));
      }
      return ActionExecutionResult.success(
        summaryText: 'Switched context to ${patient.name}.',
        actionType: AppActionType.switchPatient,
        data: patient,
      );
    }

    final targetName = state.parameters['targetPatientName']?.toString() ??
        state.parameters['patientName']?.toString();
    if (targetName != null && targetName.isNotEmpty) {
      final patients = await patientRepository.getPatients();
      final match = patients
          .where((p) => p.name.toLowerCase().contains(targetName.toLowerCase()))
          .toList();
      if (match.length == 1) {
        final p = match.first;
        if (locator.isRegistered<PatientBloc>()) {
          locator<PatientBloc>().add(PatientSelected(p));
        }
        return ActionExecutionResult.success(
          summaryText: 'Switched context to ${p.name}.',
          actionType: AppActionType.switchPatient,
          data: p,
        );
      } else if (match.isEmpty) {
        return ActionExecutionResult.failure(
          errorMessage: 'Patient "$targetName" was not found in your recorded patients.',
          actionType: AppActionType.switchPatient,
        );
      }
    }

    return ActionExecutionResult.success(
      summaryText: 'Please select a patient to switch to.',
      actionType: AppActionType.switchPatient,
      data: null,
    );
  }

  Future<ActionExecutionResult> _executeUpdatePatient(ConversationWorkflowState state) async {
    final patientId = state.activePatient?.id ?? (state.parameters['patientId'] as int);
    final patient = await patientRepository.getPatientById(patientId);
    if (patient == null) {
      return ActionExecutionResult.failure(
        errorMessage: 'Patient ID $patientId not found.',
        actionType: AppActionType.updatePatientInfo,
      );
    }

    final field = state.parameters['updatedField']?.toString();
    final newValue = state.parameters['newValue']?.toString() ?? '';

    if (field == 'phone') {
      patient.phone = newValue;
    } else if (field == 'email') {
      patient.email = newValue;
    } else if (field == 'emergencyContact') {
      patient.emergencyContact = newValue;
    } else if (field == 'notes') {
      patient.notes = newValue;
    } else if (field == 'height') {
      final parsedH = double.tryParse(newValue);
      if (parsedH != null && parsedH > 0) patient.height = parsedH;
    } else if (field == 'weight') {
      final parsedW = double.tryParse(newValue);
      if (parsedW != null && parsedW > 0) patient.weight = parsedW;
    } else if (field == 'medications') {
      final additions = newValue
          .split(RegExp(r'\s*,\s*|\s+and\s+', caseSensitive: false))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty);
      final updated = List<String>.from(patient.medications);
      for (final item in additions) {
        if (!updated.any((e) => e.toLowerCase() == item.toLowerCase())) {
          updated.add(item);
        }
      }
      patient.medications = updated;
    } else if (field == 'medicalConditions') {
      final additions = newValue
          .split(RegExp(r'\s*,\s*|\s+and\s+', caseSensitive: false))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty);
      final updated = List<String>.from(patient.medicalConditions);
      for (final item in additions) {
        if (!updated.any((e) => e.toLowerCase() == item.toLowerCase())) {
          updated.add(item);
        }
      }
      patient.medicalConditions = updated;
    } else if (field == 'allergies') {
      final additions = newValue
          .split(RegExp(r'\s*,\s*|\s+and\s+', caseSensitive: false))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty);
      final updated = List<String>.from(patient.allergies);
      for (final item in additions) {
        if (!updated.any((e) => e.toLowerCase() == item.toLowerCase())) {
          updated.add(item);
        }
      }
      patient.allergies = updated;
    }
    patient.updatedAt = DateTime.now();

    await patientRepository.savePatient(patient);

    List<VitalRecord> vitals = [];
    try {
      vitals = await vitalsRepository.getVitals(patient.id);
      vitals.sort((a, b) => a.dateTime.compareTo(b.dateTime));
    } catch (_) {}
    final assessment = clinicalDecisionService.evaluatePatient(
      patient: patient,
      latestRecord: vitals.isNotEmpty ? vitals.last : null,
      history: vitals,
    );

    if (locator.isRegistered<PatientBloc>()) {
      locator<PatientBloc>().add(PatientSelected(patient));
    }

    await activityRepository?.logActivity(
      ActivityItem(
        patientId: patient.id,
        patientName: patient.name,
        title: 'Patient Record Updated',
        subtitle: 'Updated $field for ${patient.name}',
        category: ActivityCategory.patients,
        timestamp: DateTime.now(),
      ),
    );

    final alertNote = assessment.alerts.isNotEmpty
        ? ' ⚠️ ${assessment.alerts.first.title}: ${assessment.alerts.first.recommendation ?? assessment.alerts.first.message}'
        : '';

    return ActionExecutionResult.success(
      summaryText: 'Updated $field ($newValue) for ${patient.name}.$alertNote',
      actionType: AppActionType.updatePatientInfo,
      data: patient,
      metadata: {
        'assessment': assessment,
        'patient': patient,
        'latestRecord': vitals.isNotEmpty ? vitals.last : null,
      },
    );
  }

  Future<ActionExecutionResult> _executeSaveNote(ConversationWorkflowState state) async {
    final patientId = state.activePatient?.id ?? (state.parameters['patientId'] as int);
    final patientName = state.activePatient?.name ?? state.parameters['patientName'] ?? 'Patient';

    final note = ClinicalNote(
      patientId: patientId,
      visitType: state.parameters['visitType']?.toString() ?? 'General Consultation',
      content: state.parameters['content']?.toString() ?? '',
      authorName: 'Dr. Adeyemi',
      date: DateTime.now(),
      isDraft: false,
    );

    await patientRepository.saveClinicalNote(note);

    await activityRepository?.logActivity(
      ActivityItem(
        patientId: patientId,
        patientName: patientName,
        title: 'Clinical Note Saved',
        subtitle: '${note.visitType} for $patientName',
        category: ActivityCategory.notes,
        timestamp: DateTime.now(),
      ),
    );

    return ActionExecutionResult.success(
      summaryText: 'Saved clinical note for $patientName.',
      actionType: AppActionType.saveClinicalNote,
      data: note,
    );
  }

  Future<ActionExecutionResult> _executeManageAppointment(ConversationWorkflowState state) async {
    final patientId = state.activePatient?.id ?? (state.parameters['patientId'] as int);
    final patientName = state.activePatient?.name ?? state.parameters['patientName'] ?? 'Patient';

    final title = state.parameters['title']?.toString() ?? 'Follow-up Appointment';
    final timeStr = state.parameters['time']?.toString() ?? '09:00 AM';

    // Parse hour / minute
    int hour = 9;
    int minute = 0;
    final match = RegExp(r'(\d{1,2}):?(\d{2})?\s*(am|pm)?', caseSensitive: false).firstMatch(timeStr);
    if (match != null) {
      hour = int.tryParse(match.group(1)!) ?? 9;
      minute = int.tryParse(match.group(2) ?? '0') ?? 0;
      final amPm = match.group(3)?.toLowerCase();
      if (amPm == 'pm' && hour < 12) hour += 12;
      if (amPm == 'am' && hour == 12) hour = 0;
    }

    final reminder = ReminderModel(
      id: const Uuid().v4(),
      patientId: patientId,
      title: title,
      time: timeStr,
      hour: hour,
      minute: minute,
      createdAt: DateTime.now(),
    );

    await reminderRepository.addReminder(reminder);

    await activityRepository?.logActivity(
      ActivityItem(
        patientId: patientId,
        patientName: patientName,
        title: 'Follow-up Appointment Scheduled',
        subtitle: '$title at $timeStr for $patientName',
        category: ActivityCategory.patients,
        timestamp: DateTime.now(),
      ),
    );

    return ActionExecutionResult.success(
      summaryText: 'Scheduled $title for $patientName at $timeStr.',
      actionType: AppActionType.createReminder,
      data: reminder,
    );
  }

  Future<ActionExecutionResult> _executeCompareVitals(ConversationWorkflowState state) async {
    final patientId = state.activePatient?.id ?? (state.parameters['patientId'] as int);
    final vitals = await vitalsRepository.getVitals(patientId);
    PatientModel? patient = state.activePatient;
    try {
      patient ??= await patientRepository.getPatientById(patientId);
    } catch (_) {}

    final sortedVitals = List<VitalRecord>.from(vitals)
      ..sort((a, b) => a.dateTime.compareTo(b.dateTime));
    final latest = sortedVitals.isNotEmpty ? sortedVitals.last : null;
    final comparison = clinicalDecisionService.compareVitalsWindow(records: sortedVitals);
    final assessment = clinicalDecisionService.evaluatePatient(
      patient: patient,
      latestRecord: latest,
      history: sortedVitals,
    );

    final patientName = patient?.name ?? state.parameters['patientName']?.toString() ?? 'the patient';
    final String summary;
    if (vitals.isEmpty) {
      summary = 'No blood pressure readings are recorded for $patientName yet. Record readings first to compare trends.';
    } else if (!comparison.hasEnoughData) {
      summary = 'Only 1 BP reading (${comparison.latestReadingText}) is recorded for $patientName; at least 2 readings are needed to calculate a longitudinal comparison.';
    } else {
      final currStr = comparison.currentAvgSystolic != null && comparison.currentAvgDiastolic != null
          ? '${comparison.currentAvgSystolic!.round()}/${comparison.currentAvgDiastolic!.round()} mmHg'
          : comparison.latestReadingText;
      final prevStr = comparison.previousAvgSystolic != null && comparison.previousAvgDiastolic != null
          ? '${comparison.previousAvgSystolic!.round()}/${comparison.previousAvgDiastolic!.round()} mmHg'
          : 'prior baseline';
      final delta = comparison.systolicDelta;
      final deltaStr = delta != null
          ? ' (${delta >= 0 ? '+' : ''}${delta.round()} mmHg systolic shift)'
          : '';
      summary =
          "$patientName's recent BP averages $currStr compared to $prevStr$deltaStr. "
          'Acuity: ${assessment.acuityLevel.label} (Target ${assessment.bpTarget.formattedTarget}).';
    }

    return ActionExecutionResult.success(
      summaryText: summary,
      actionType: AppActionType.compareVitals,
      data: vitals,
      metadata: {
        'comparison': comparison,
        'assessment': assessment,
        'patient': patient,
        'latestRecord': latest,
      },
    );
  }

  Future<ActionExecutionResult> _executeQueryHistory(ConversationWorkflowState state) async {
    final dynamic rawPid = state.activePatient?.id ?? state.parameters['patientId'];
    final int patientId = rawPid is int ? rawPid : int.tryParse(rawPid?.toString() ?? '') ?? 0;
    final vitals = await vitalsRepository.getVitals(patientId);
    final notes = await patientRepository.getClinicalNotes(patientId);
    PatientModel? patient = state.activePatient;
    try {
      patient ??= await patientRepository.getPatientById(patientId);
    } catch (_) {}

    final sortedVitals = List<VitalRecord>.from(vitals)
      ..sort((a, b) => a.dateTime.compareTo(b.dateTime));
    final latest = sortedVitals.isNotEmpty ? sortedVitals.last : null;
    final assessment = clinicalDecisionService.evaluatePatient(
      patient: patient,
      latestRecord: latest,
      history: sortedVitals,
    );
    final soapDraft = patient != null
        ? clinicalDecisionService.buildSoapNote(
            patientName: patient.name,
            age: patient.age,
            gender: patient.gender,
            conditions: patient.medicalConditions,
            medications: patient.medications,
            allergies: patient.allergies,
            medicalNotes: patient.notes ?? '',
            latestRecord: latest,
            assessment: assessment,
          )
        : null;

    return ActionExecutionResult.success(
      summaryText:
          'Found ${vitals.length} vitals readings and ${notes.length} clinical notes. ${assessment.clinicalSummary}',
      actionType: AppActionType.queryPatientHistory,
      data: {'vitals': vitals, 'notes': notes},
      metadata: {
        'assessment': assessment,
        'patient': patient,
        'latestRecord': latest,
        'soapDraft': ?soapDraft,
      },
    );
  }

  Future<ActionExecutionResult> _executeOpenPatient(ConversationWorkflowState state) async {
    final dynamic rawPid = state.activePatient?.id ?? state.parameters['patientId'];
    final int patientId = rawPid is int ? rawPid : int.tryParse(rawPid?.toString() ?? '') ?? 0;
    PatientModel? patient;
    if (patientId != 0) {
      patient = await patientRepository.getPatientById(patientId);
    }
    if (patient == null && rawPid != null) {
      final all = await patientRepository.getPatients();
      final byRemote = all.where((p) => p.remoteId == rawPid.toString()).toList();
      if (byRemote.isNotEmpty) patient = byRemote.first;
    }

    if (patient == null) {
      return ActionExecutionResult.failure(
        errorMessage: 'Patient ID $patientId not found.',
        actionType: AppActionType.openPatientDetails,
      );
    }

    return ActionExecutionResult.success(
      summaryText: 'Opened clinical chart for ${patient.name}.',
      actionType: AppActionType.openPatientDetails,
      data: patient,
    );
  }

  Future<ActionExecutionResult> _executeGeneralQuery(ConversationWorkflowState state) async {
    final utterance = state.lastUserUtterance;
    final lower = utterance.toLowerCase().trim();

    // 0. Enable AI Consent direct conversational command
    if (lower.contains('enable ai') ||
        lower.contains('grant consent') ||
        lower.contains('grant ai') ||
        lower.contains('allow ai') ||
        lower.contains('turn on ai') ||
        lower.contains('activate ai')) {
      if (locator.isRegistered<SettingsBloc>()) {
        locator<SettingsBloc>().add(const AiConsentToggled(true));
      }
      return ActionExecutionResult.success(
        summaryText:
            "✓ AI Data Sharing has been successfully enabled! Live Gemini AI clinical insights and assistant features are now active.",
        actionType: AppActionType.generalQuery,
        data: "ai_consent_enabled",
      );
    }

    // 0b. Remove unadded demo patients command
    if (lower.contains('remove all patients') ||
        lower.contains('clear demo') ||
        lower.contains('delete demo') ||
        lower.contains('remove demo') ||
        lower.contains('patients i didn\'t add') ||
        lower.contains('patients i didnt add') ||
        lower.contains('remove default patients') ||
        lower.contains('delete all patients')) {
      if (locator.isRegistered<DbService>()) {
        await ClinicalDataSeeder.purgeDemoPatients(locator<DbService>());
      }
      if (locator.isRegistered<PatientBloc>()) {
        locator<PatientBloc>().add(PatientListRequested());
      }
      return ActionExecutionResult.success(
        summaryText:
            "✓ All pre-seeded demo patients and sample records have been removed. Your patient list is now completely clean, and you can add your own patients through chat.",
        actionType: AppActionType.generalQuery,
        data: "purged_demo_patients",
      );
    }

    // 0c. List all patients query
    if (lower == 'show my patients' ||
        lower == 'list patients' ||
        lower == 'view patients' ||
        lower == 'show patients' ||
        lower == 'all patients' ||
        lower == 'my patients' ||
        lower.contains('how many patients')) {
      final allPatients = await patientRepository.getPatients();
      if (allPatients.isEmpty) {
        return ActionExecutionResult.success(
          summaryText:
              "You don't have any patients in your records yet. Would you like to add a new patient now? Simply tell me their details, e.g. 'Add Chika Okafor, 28 years old.'",
          actionType: AppActionType.generalQuery,
          data: allPatients,
        );
      }
      return ActionExecutionResult.success(
        summaryText:
            "You currently have ${allPatients.length} patient${allPatients.length == 1 ? '' : 's'} recorded:",
        actionType: AppActionType.generalQuery,
        data: allPatients,
      );
    }

    // 1. High blood pressure / high clinical risk patients query (only when querying patient cohorts)
    final isCohortFilterQuery = lower.contains('patients requiring review') ||
        ((lower.contains('patient') || lower.contains('show my') || lower.contains('who has')) &&
            (lower.contains('high blood pressure') ||
                lower.contains('hypertension') ||
                lower.contains('high bp') ||
                lower.contains('high risk')));
    if (isCohortFilterQuery) {
      final allPatients = await patientRepository.getPatients();
      final List<PatientModel> highBpPatients = [];
      for (final p in allPatients) {
        final vitals = await vitalsRepository.getVitals(p.id);
        vitals.sort((a, b) => a.dateTime.compareTo(b.dateTime));
        final latest = vitals.isNotEmpty ? vitals.last : null;
        final assessment = clinicalDecisionService.evaluatePatient(
          patient: p,
          latestRecord: latest,
          history: vitals,
        );
        final exceedsTarget = latest != null && !assessment.isAtBpTarget;
        if (exceedsTarget ||
            assessment.acuityLevel != ClinicalAcuityLevel.low ||
            p.medicalConditions.any((c) => c.toLowerCase().contains('hypertension'))) {
          highBpPatients.add(p);
        }
      }

      final summary = highBpPatients.isNotEmpty
          ? 'Found ${highBpPatients.length} patient${highBpPatients.length == 1 ? '' : 's'} above personalized clinical targets or with elevated acuity:'
          : 'No patients currently exceed personalized blood pressure or acuity thresholds.';

      return ActionExecutionResult.success(
        summaryText: summary,
        actionType: AppActionType.generalQuery,
        data: highBpPatients.isNotEmpty ? highBpPatients : allPatients,
      );
    }

    // Build real HealthContext for active patient (or resolved patientId) so clinician CDS is never blind to patient data
    final HealthContext? patientHealthContext = await _resolveHealthContext(state);

    // Enforce healthcare, drugs, disease conditions, and recorded patient scope even offline
    final scope = clinicalScopeClassifier.classify(
      utterance,
      hasActiveHealthContext: patientHealthContext != null || state.chatHistory.isNotEmpty,
    );
    if (scope == ClinicalDomainCategory.outOfScope) {
      final refusal = clinicalScopeClassifier.buildOutOfScopeResponse(utterance);
      return ActionExecutionResult.success(
        summaryText: refusal,
        actionType: AppActionType.generalQuery,
        data: refusal,
      );
    }

    // 2. Try AiService (handles Gemini/River AI, live RAG, claim verification, and memory continuity)
    if (aiService != null) {
      try {
        final aiAnswer = await aiService!.askAssistant(
          utterance,
          healthContext: patientHealthContext,
          history: state.chatHistory.isNotEmpty ? state.chatHistory : null,
          answeredFollowUps: state.parameters.isNotEmpty ? state.parameters : null,
        );
        if (aiAnswer.trim().isNotEmpty &&
            !aiAnswer.toLowerCase().contains('consent required')) {
          return ActionExecutionResult.success(
            summaryText: aiAnswer,
            actionType: AppActionType.generalQuery,
            data: aiAnswer,
            metadata: {
              'assessment': ?patientHealthContext?.clinicalAssessment,
              'healthContext': ?patientHealthContext,
            },
          );
        }
      } catch (_) {}
    }

    // 3. Clinical & recorded-patient grounded offline responses
    final answer = _generateClinicalGeneralAnswer(utterance, patientContext: patientHealthContext);
    return ActionExecutionResult.success(
      summaryText: answer,
      actionType: AppActionType.generalQuery,
      data: answer,
      metadata: {
        'assessment': ?patientHealthContext?.clinicalAssessment,
        'healthContext': ?patientHealthContext,
      },
    );
  }

  Future<HealthContext?> _resolveHealthContext(ConversationWorkflowState state) async {
    final dynamic rawPid = state.activePatient?.id ?? state.parameters['patientId'];
    final int? pid = rawPid is int ? rawPid : int.tryParse(rawPid?.toString() ?? '');
    if (pid == null || pid <= 0) return null;
    try {
      final service = healthContextService ??
          HealthContextService(
            patientRepository: patientRepository,
            vitalsRepository: vitalsRepository,
            clinicalDecisionService: clinicalDecisionService,
          );
      return await service.buildHealthContext(pid);
    } catch (_) {
      return null;
    }
  }

  String _generateClinicalGeneralAnswer(String utterance, {HealthContext? patientContext}) {
    final lower = utterance.toLowerCase().trim();

    if (patientContext != null) {
      if (lower.contains('medication') || lower.contains('drug') || lower.contains('taking') || lower.contains('prescription')) {
        final meds = patientContext.medications;
        final alerts = patientContext.clinicalAssessment?.alerts ?? const [];
        final alertText = alerts.isNotEmpty
            ? '\n⚠️ Safety alert: ${alerts.first.title} — ${alerts.first.message}'
            : '';
        return meds.isNotEmpty
            ? 'Recorded medications for ${patientContext.patientName}: ${meds.join(', ')}.$alertText'
            : 'No medications are currently recorded for ${patientContext.patientName}. You can say "Add medication [drug name] for ${patientContext.patientName}" to record one.';
      }
      if (lower.contains('condition') || lower.contains('disease') || lower.contains('diagnosis')) {
        final conds = patientContext.conditions;
        return conds.isNotEmpty
            ? 'Recorded disease conditions for ${patientContext.patientName}: ${conds.join(', ')}.'
            : 'No disease conditions are currently recorded for ${patientContext.patientName}. You can say "Add condition [condition] for ${patientContext.patientName}" to record one.';
      }
      if (lower.contains('allergy') || lower.contains('allergies') || lower.contains('allergic')) {
        final allergies = patientContext.allergies;
        return allergies.isNotEmpty
            ? 'Recorded allergies for ${patientContext.patientName}: ${allergies.join(', ')}.'
            : 'No known allergies are recorded in ${patientContext.patientName}\'s profile. Confirm clinically before prescribing.';
      }
    }

    if (lower.contains('hello') ||
        lower.contains('hi') ||
        lower.contains('good morning') ||
        lower.contains('good afternoon') ||
        lower.contains('good evening')) {
      return "Hello! I am VitalAI, your clinical assistant. How can I help you manage your patients, review vital signs, or draft notes today?";
    }

    if (lower.contains('consent') || lower.contains('ai sharing') || lower.contains('privacy')) {
      return "To safeguard patient confidentiality, VitalAI requires consent before sending health records to cloud AI services. You can toggle AI Data Sharing anytime in Profile > Settings or by saying 'Enable AI'.";
    }

    if (lower.contains('normal blood pressure') || lower.contains('normal bp') || lower.contains('target bp')) {
      return "Normal resting adult blood pressure is defined as systolic below 120 mmHg and diastolic below 80 mmHg. Elevated is 120–129/<80 mmHg, Stage 1 Hypertension is 130–139/80–89 mmHg, and Stage 2 Hypertension is ≥140/≥90 mmHg.";
    }

    if (lower.contains('heart rate') || lower.contains('pulse') || lower.contains('tachycardia') || lower.contains('bradycardia')) {
      return "Normal resting adult heart rate is 60–100 beats per minute (bpm). A resting rate consistently over 100 bpm is tachycardia, while below 60 bpm is bradycardia (which can be normal in endurance athletes).";
    }

    if (lower.contains('temperature') || lower.contains('fever')) {
      return "Normal core body temperature ranges from 36.5 °C to 37.5 °C (97.7 °F – 99.5 °F). A core reading of 38.0 °C (100.4 °F) or above is classified as a fever (pyrexia).";
    }

    if (lower.contains('oxygen') || lower.contains('spo2') || lower.contains('saturation')) {
      return "Normal peripheral blood oxygen saturation (SpO2) ranges between 95% and 100%. Readings consistently below 90% indicate hypoxemia requiring immediate clinical evaluation.";
    }

    if (lower.contains('vital signs') || lower.contains('vitals range') || lower.contains('normal vitals')) {
      return "Standard resting adult vitals reference ranges:\n• Blood Pressure: <120/80 mmHg\n• Heart Rate: 60–100 bpm\n• Body Temperature: 36.5–37.5 °C (97.7–99.5 °F)\n• Oxygen Saturation (SpO2): 95–100%\n• Respiratory Rate: 12–20 breaths/min.";
    }

    if (lower.contains('what can you do') || lower.contains('help') || lower.contains('features')) {
      return "I can assist you with:\n• Registering new patients and drafting records\n• Logging vital signs via speech or text\n• Analyzing vital trends and comparing 7-day readings\n• Drafting clinical encounter visit notes\n• Scheduling appointments and follow-up reminders.";
    }

    return "I've received your request. I can assist you with adding patients, recording vitals, tracking trends, and drafting clinical visit notes.";
  }

  AppActionType _mapIntentToAction(ConversationIntent intent) {
    switch (intent) {
      case ConversationIntent.recordVitals:
        return AppActionType.saveVitalRecord;
      case ConversationIntent.createPatient:
        return AppActionType.createPatient;
      case ConversationIntent.updatePatientInfo:
        return AppActionType.updatePatientInfo;
      case ConversationIntent.draftClinicalNote:
        return AppActionType.saveClinicalNote;
      case ConversationIntent.manageAppointments:
        return AppActionType.createReminder;
      case ConversationIntent.compareVitals:
        return AppActionType.compareVitals;
      case ConversationIntent.queryPatientHistory:
        return AppActionType.queryPatientHistory;
      case ConversationIntent.switchPatient:
        return AppActionType.switchPatient;
      case ConversationIntent.generalQuery:
        return AppActionType.generalQuery;
      default:
        return AppActionType.openPatientDetails;
    }
  }

  static double? bodyTemperatureInCelsius(double? temp, dynamic unit) {
    if (temp == null) return null;
    if (unit?.toString().toUpperCase() == 'F' || temp > 50) {
      return (temp - 32) * 5 / 9;
    }
    return temp;
  }
}
