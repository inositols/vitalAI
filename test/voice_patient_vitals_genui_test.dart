import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vitalai/core/conversation/models/conversation_intent.dart';
import 'package:vitalai/core/conversation/models/conversation_workflow_state.dart';
import 'package:vitalai/core/conversation/models/follow_up_question.dart';
import 'package:vitalai/core/conversation/models/genui_question_type.dart';
import 'package:vitalai/core/conversation/models/workflow_status.dart';
import 'package:vitalai/core/conversation/services/action_executor.dart';
import 'package:vitalai/core/conversation/services/conversation_orchestrator.dart';
import 'package:vitalai/core/conversation/services/follow_up_question_resolver.dart';
import 'package:vitalai/core/conversation/services/intent_resolver.dart';
import 'package:vitalai/core/conversation/services/workflow_validator.dart';
import 'package:vitalai/core/conversation/widgets/adaptive_genui_follow_up_card.dart';
import 'package:vitalai/core/genui/components/editable_patient_card.dart';
import 'package:vitalai/core/genui/components/vital_input_card.dart';
import 'package:vitalai/core/genui/models/genui_component.dart';
import 'package:vitalai/features/patients/data/models/clinical_note.dart';
import 'package:vitalai/features/patients/data/models/patient_model.dart';
import 'package:vitalai/features/patients/domain/repositories/patient_repository.dart';
import 'package:vitalai/features/reminders/data/models/reminder_model.dart';
import 'package:vitalai/features/reminders/domain/repositories/reminder_repository.dart';
import 'package:vitalai/features/vitals/data/models/vital_record.dart';
import 'package:vitalai/features/vitals/domain/repositories/vitals_repository.dart';

class _InMemoryPatientRepo implements PatientRepository {
  final List<PatientModel> _patients = [];
  final List<ClinicalNote> _notes = [];
  int _nextId = 1;

  @override
  Future<void> deletePatient(int localId, String remoteId) async =>
      _patients.removeWhere((p) => p.id == localId || p.remoteId == remoteId);

  @override
  Future<List<ClinicalNote>> getClinicalNotes(int patientId) async =>
      _notes.where((n) => n.patientId == patientId).toList();

  @override
  Future<PatientModel?> getPatientById(int id) async {
    for (final p in _patients) {
      if (p.id == id) return p;
    }
    return null;
  }

  @override
  Future<PatientModel?> getPatientByRemoteId(String remoteId) async {
    for (final p in _patients) {
      if (p.remoteId == remoteId) return p;
    }
    return null;
  }

  @override
  Future<List<PatientModel>> getPatients() async => List.from(_patients);

  @override
  Future<void> saveClinicalNote(ClinicalNote note) async => _notes.add(note);

  @override
  Future<void> savePatient(PatientModel patient) async {
    if (patient.id == 0) {
      patient.id = _nextId++;
      _patients.add(patient);
    } else {
      final idx = _patients.indexWhere((p) => p.id == patient.id);
      if (idx >= 0) {
        _patients[idx] = patient;
      } else {
        _patients.add(patient);
      }
    }
  }

  @override
  Future<void> syncPatients() async {}
}

class _InMemoryVitalsRepo implements VitalsRepository {
  final List<VitalRecord> _records = [];
  int _nextId = 1;

  @override
  Future<void> deleteVitalRecord(int localId, String remoteId) async =>
      _records.removeWhere((r) => r.id == localId || r.remoteId == remoteId);

  @override
  Future<List<VitalRecord>> getVitals(int patientId) async =>
      _records.where((r) => r.patientId == patientId).toList();

  @override
  Future<List<VitalRecord>> getFilteredVitals({
    required int patientId,
    String? vitalType,
    DateTime? startDate,
    DateTime? endDate,
    bool? abnormalOnly,
  }) async =>
      getVitals(patientId);

  @override
  Future<void> saveVitalRecord(VitalRecord record) async {
    if (record.id == 0) {
      record.id = _nextId++;
      _records.add(record);
    } else {
      final idx = _records.indexWhere((r) => r.id == record.id);
      if (idx >= 0) {
        _records[idx] = record;
      } else {
        _records.add(record);
      }
    }
  }

  @override
  Future<void> syncVitals() async {}
}

class _NoopReminderRepo implements ReminderRepository {
  final List<ReminderModel> _items = [];
  @override
  Future<void> addReminder(ReminderModel reminder) async => _items.add(reminder);
  @override
  Future<void> deleteReminder(String id, int patientId) async =>
      _items.removeWhere((r) => r.id == id && r.patientId == patientId);
  @override
  Future<List<ReminderModel>> getReminders(int patientId) async =>
      _items.where((r) => r.patientId == patientId).toList();
  @override
  Future<void> toggleReminderCompletion(String id, int patientId) async {}
  @override
  Future<void> updateReminder(ReminderModel reminder) async {}
}

void main() {
  late _InMemoryPatientRepo patientRepo;
  late _InMemoryVitalsRepo vitalsRepo;
  late ConversationOrchestrator orchestrator;

  setUp(() {
    patientRepo = _InMemoryPatientRepo();
    vitalsRepo = _InMemoryVitalsRepo();
    orchestrator = ConversationOrchestrator(
      intentResolver: const IntentResolver(),
      validator: const WorkflowValidator(),
      questionResolver: const FollowUpQuestionResolver(),
      actionExecutor: ActionExecutor(
        patientRepository: patientRepo,
        vitalsRepository: vitalsRepo,
        reminderRepository: _NoopReminderRepo(),
      ),
    );
  });

  group('Voice patient creation with conditions, drugs, allergies & vitals', () {
    test('Extracts and persists disease conditions, medications, allergies, and full vitals', () async {
      const voicePrompt =
          'Add a new patient called Amaka Nwosu, 45 years old female diagnosed with hypertension and type 2 diabetes, '
          'taking metformin 500mg and lisinopril 10mg, allergic to penicillin, '
          'BP 142 over 88, temperature 37.1, SpO2 97%, blood sugar 168 mg/dL, weight 74 kg';

      final draftState = await orchestrator.handleUserUtterance(
        voicePrompt,
        ConversationWorkflowState.idle(),
        await patientRepo.getPatients(),
      );

      expect(draftState.intent, equals(ConversationIntent.createPatient));
      expect(draftState.status, equals(WorkflowStatus.awaitingConfirmation));
      expect(draftState.parameters['name'], equals('Amaka Nwosu'));
      expect(draftState.parameters['age'], equals(45));
      expect(draftState.parameters['gender'], equals('Female'));
      expect(draftState.parameters['medicalConditions'], containsAll(['Hypertension', 'Type 2 diabetes']));
      expect(draftState.parameters['medications'], containsAll(['Metformin 500mg', 'Lisinopril 10mg']));
      expect(draftState.parameters['allergies'], contains('Penicillin'));
      expect(draftState.parameters['systolic'], equals(142.0));
      expect(draftState.parameters['diastolic'], equals(88.0));
      expect(draftState.parameters['bodyTemperature'], equals(37.1));
      expect(draftState.parameters['oxygenSaturation'], equals(97.0));
      expect(draftState.parameters['glucoseValue'], equals(168.0));
      expect(draftState.parameters['weight'], equals(74.0));

      final confirmed = await orchestrator.handleConfirmation(draftState);
      expect(confirmed.status, equals(WorkflowStatus.completed));

      final savedPatients = await patientRepo.getPatients();
      expect(savedPatients.length, equals(1));
      final amaka = savedPatients.first;
      expect(amaka.medicalConditions.length, equals(2));
      expect(amaka.medications.length, equals(2));
      expect(amaka.allergies, contains('Penicillin'));
      expect(amaka.weight, equals(74.0));

      final savedVitals = await vitalsRepo.getVitals(amaka.id);
      expect(savedVitals.length, equals(1));
      expect(savedVitals.first.systolic, equals(142.0));
      expect(savedVitals.first.diastolic, equals(88.0));
      expect(savedVitals.first.oxygenSaturation, equals(97.0));
      expect(savedVitals.first.glucoseValue, equals(168.0));
      expect(savedVitals.first.weight, equals(74.0));
    });

    test('Standalone SpO2 & glucose vitals recording does not force fake blood pressure', () async {
      final p = PatientModel()
        ..name = 'Tunde Bello'
        ..gender = 'Male';
      await patientRepo.savePatient(p);

      final spo2Draft = await orchestrator.handleUserUtterance(
        'Record oxygen saturation 97% for Tunde Bello',
        ConversationWorkflowState.idle().copyWith(activePatient: p),
        [p],
      );
      expect(spo2Draft.intent, equals(ConversationIntent.recordVitals));
      expect(spo2Draft.status, equals(WorkflowStatus.awaitingConfirmation));
      expect(spo2Draft.parameters['oxygenSaturation'], equals(97.0));
      expect(spo2Draft.parameters['systolic'], isNull);

      final spo2Done = await orchestrator.handleConfirmation(spo2Draft);
      expect(spo2Done.status, equals(WorkflowStatus.completed));

      final saved = await vitalsRepo.getVitals(p.id);
      expect(saved.length, equals(1));
      expect(saved.first.oxygenSaturation, equals(97.0));
      expect(saved.first.systolic, isNull);
      expect(saved.first.diastolic, isNull);

      final gluDraft = await orchestrator.handleUserUtterance(
        'Log fasting blood sugar 155 mg/dL for Tunde Bello',
        ConversationWorkflowState.idle().copyWith(activePatient: p),
        [p],
      );
      expect(gluDraft.intent, equals(ConversationIntent.recordVitals));
      expect(gluDraft.status, equals(WorkflowStatus.awaitingConfirmation));
      expect(gluDraft.parameters['glucoseValue'], equals(155.0));
      expect(gluDraft.parameters['glucoseMealContext'], equals('fasting'));
    });

    test('Voice update adds medications/conditions/allergies & healthcare scope stays strict', () async {
      final p = PatientModel()
        ..name = 'Kemi Ade'
        ..medicalConditions = ['Hypertension']
        ..medications = ['Amlodipine 5mg'];
      await patientRepo.savePatient(p);

      final updateDraft = await orchestrator.handleUserUtterance(
        'Add medication Metformin 500mg for Kemi Ade',
        ConversationWorkflowState.idle().copyWith(activePatient: p),
        [p],
      );
      expect(updateDraft.intent, equals(ConversationIntent.updatePatientInfo));
      expect(updateDraft.status, equals(WorkflowStatus.awaitingConfirmation));
      expect(updateDraft.parameters['updatedField'], equals('medications'));

      final updateDone = await orchestrator.handleConfirmation(updateDraft);
      expect(updateDone.status, equals(WorkflowStatus.completed));

      final updated = await patientRepo.getPatientById(p.id);
      expect(updated!.medications, containsAll(['Amlodipine 5mg', 'Metformin 500mg']));

      // Recorded patient medication query answered directly from patient record
      final medQuery = await orchestrator.handleUserUtterance(
        'What medications is Kemi Ade taking?',
        ConversationWorkflowState.idle().copyWith(activePatient: updated),
        [updated],
      );
      expect(medQuery.executionSummary, contains('Amlodipine 5mg'));
      expect(medQuery.executionSummary, contains('Metformin 500mg'));

      // Non-healthcare query politely refused even offline
      final offTopic = await orchestrator.handleUserUtterance(
        'Who won the Premier League football score yesterday?',
        ConversationWorkflowState.idle(),
        [updated],
      );
      expect(offTopic.executionSummary?.toLowerCase(), contains('exclusively in healthcare'));
    });
  });

  group('GenUI enhanced healthcare widgets', () {
    testWidgets('EditablePatientCard renders conditions, drugs, allergies, SpO2 & glucose', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: EditablePatientCard(
                component: const GenUiComponent(
                  id: 'ep_1',
                  type: GenUiComponentTypes.editablePatientCard,
                  data: {
                    'name': 'Amaka Nwosu',
                    'age': '45',
                    'bloodPressure': '142/88',
                    'medicalConditions': ['Hypertension', 'Type 2 Diabetes'],
                    'medications': ['Metformin 500mg', 'Lisinopril 10mg'],
                    'allergies': ['Penicillin'],
                    'spo2': 97,
                    'glucoseValue': 168,
                  },
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Hypertension, Type 2 Diabetes'), findsOneWidget);
      expect(find.text('Metformin 500mg, Lisinopril 10mg'), findsOneWidget);
      expect(find.text('Penicillin'), findsOneWidget);
      expect(find.text('97%'), findsOneWidget);
      expect(find.text('168 mg/dL'), findsOneWidget);
    });

    testWidgets('VitalInputCard saves standalone Blood Glucose without requiring BP', (tester) async {
      Map<String, dynamic>? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: VitalInputCard(
                component: const GenUiComponent(
                  id: 'vi_1',
                  type: GenUiComponentTypes.vitalInputCard,
                  data: {'patientName': 'Tunde Bello', 'glucoseValue': 155},
                ),
                onSaveVitals: (data) => saved = data,
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Review & Save Vitals'));
      await tester.pump();

      expect(saved, isNotNull);
      expect(saved!['glucoseValue'], equals(155.0));
      expect(saved!['systolic'], isNull);
    });

    testWidgets('AdaptiveGenUiFollowUpCard confirmation renders readable healthcare labels', (tester) async {
      final state = ConversationWorkflowState.idle().copyWith(intent: ConversationIntent.createPatient);
      const q = FollowUpQuestion(
        id: 'confirm_patient',
        targetField: 'confirmed',
        promptText: 'Ready to register Amaka Nwosu.',
        questionType: GenUiQuestionType.confirmationCard,
        metadata: {
          'name': 'Amaka Nwosu',
          'medicalConditions': ['Hypertension'],
          'medications': ['Lisinopril 10mg'],
          'oxygenSaturation': 97,
          'isPatientAmbiguous': false,
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AdaptiveGenUiFollowUpCard(
                question: q,
                state: state,
                onAnswer: (_) {},
                onConfirm: () {},
                onCancel: () {},
                onSkip: () {},
                onBack: () {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('Ready to Commit Record'), findsOneWidget);
      expect(find.text('Disease Conditions: '), findsOneWidget);
      expect(find.text('Medications / Drugs: '), findsOneWidget);
      expect(find.text('97%'), findsOneWidget);
      expect(find.text('isPatientAmbiguous: '), findsNothing);
    });
  });
}
