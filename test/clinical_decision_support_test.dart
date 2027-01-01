import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vitalai/core/clinical/services/clinical_decision_service.dart';
import 'package:vitalai/core/clinical/services/clinical_evidence_service.dart';
import 'package:vitalai/core/conversation/models/conversation_intent.dart';
import 'package:vitalai/core/conversation/models/conversation_workflow_state.dart';
import 'package:vitalai/core/conversation/services/action_executor.dart';
import 'package:vitalai/core/conversation/services/intent_resolver.dart';
import 'package:vitalai/core/genui/genui_parser.dart';
import 'package:vitalai/core/genui/genui_renderer.dart';
import 'package:vitalai/core/genui/models/genui_component_model.dart';
import 'package:vitalai/core/services/ai_service.dart';
import 'package:vitalai/features/ai_assistant/data/models/health_context.dart';
import 'package:vitalai/features/ai_assistant/domain/services/health_context_service.dart';
import 'package:vitalai/features/patients/data/models/clinical_note.dart';
import 'package:vitalai/features/patients/data/models/patient_model.dart';
import 'package:vitalai/features/patients/domain/repositories/patient_repository.dart';
import 'package:vitalai/features/reminders/data/models/reminder_model.dart';
import 'package:vitalai/features/reminders/domain/repositories/reminder_repository.dart';
import 'package:vitalai/features/vitals/data/models/vital_record.dart';
import 'package:vitalai/features/vitals/domain/repositories/vitals_repository.dart';

class _InMemoryPatientRepo implements PatientRepository {
  final List<PatientModel> patients;
  _InMemoryPatientRepo(this.patients);

  @override
  Future<List<PatientModel>> getPatients() async => patients;

  @override
  Future<PatientModel?> getPatientById(int id) async {
    try {
      return patients.firstWhere((p) => p.id == id);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<PatientModel?> getPatientByRemoteId(String remoteId) async => null;

  @override
  Future<void> savePatient(PatientModel patient) async {}

  @override
  Future<void> deletePatient(int localId, String remoteId) async {}

  @override
  Future<void> syncPatients() async {}

  @override
  Future<List<ClinicalNote>> getClinicalNotes(int patientId) async => [];

  @override
  Future<void> saveClinicalNote(ClinicalNote note) async {}
}

class _InMemoryVitalsRepo implements VitalsRepository {
  final List<VitalRecord> records;
  _InMemoryVitalsRepo(this.records);

  @override
  Future<List<VitalRecord>> getVitals(int patientId) async =>
      records.where((r) => r.patientId == patientId).toList();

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
    records.add(record);
  }

  @override
  Future<void> deleteVitalRecord(int localId, String remoteId) async {}

  @override
  Future<void> syncVitals() async {}
}

class _InMemoryReminderRepo implements ReminderRepository {
  @override
  Future<void> addReminder(ReminderModel reminder) async {}

  @override
  Future<void> deleteReminder(String id, int patientId) async {}

  @override
  Future<List<ReminderModel>> getReminders(int patientId) async => [];

  @override
  Future<void> toggleReminderCompletion(String id, int patientId) async {}

  @override
  Future<void> updateReminder(ReminderModel reminder) async {}
}

void main() {
  const decisionService = ClinicalDecisionService();
  final evidenceService = ClinicalEvidenceService();

  group('ClinicalDecisionService - Condition-Adjusted Targets & Hemodynamics', () {
    test('Applies KDIGO <120 mmHg SBP target for CKD patients', () {
      final ckdPatient = PatientModel()
        ..id = 10
        ..name = 'Samuel Eze'
        ..gender = 'Male'
        ..dateOfBirth = DateTime(1964, 3, 12)
        ..medicalConditions = ['Chronic Kidney Disease (Stage 3)'];

      final reading = VitalRecord()
        ..patientId = 10
        ..systolic = 128
        ..diastolic = 78
        ..pulseRate = 74;

      final assessment = decisionService.evaluatePatient(
        patient: ckdPatient,
        latestRecord: reading,
      );

      expect(assessment.bpTarget.targetSystolic, equals(120));
      expect(assessment.bpTarget.citationId, equals('kdigo_2024_ckd_bp'));
      expect(assessment.isAtBpTarget, isFalse);
      expect(assessment.bpClassification, contains('KDIGO'));
      expect(assessment.relevantGuidelineIds, contains('kdigo_2024_ckd_bp'));
    });

    test('Applies ADA <130/80 mmHg target for Diabetes patients', () {
      final dmPatient = PatientModel()
        ..id = 11
        ..name = 'Amina Bello'
        ..gender = 'Female'
        ..dateOfBirth = DateTime(1976, 8, 5)
        ..medicalConditions = ['Type 2 Diabetes'];

      final reading = VitalRecord()
        ..patientId = 11
        ..systolic = 134
        ..diastolic = 84;

      final assessment = decisionService.evaluatePatient(
        patient: dmPatient,
        latestRecord: reading,
      );

      expect(assessment.bpTarget.targetSystolic, equals(130));
      expect(assessment.bpTarget.targetDiastolic, equals(80));
      expect(assessment.isAtBpTarget, isFalse);
      expect(assessment.bpClassification, contains('ADA Diabetes Target'));
    });

    test('Escalates pregnancy severe hypertension & ACEi teratogenicity per ACOG', () {
      final pregnantPatient = PatientModel()
        ..id = 12
        ..name = 'Grace Obi'
        ..gender = 'Female'
        ..dateOfBirth = DateTime(1996, 1, 20)
        ..medicalConditions = ['Pregnancy (28 weeks)', 'Chronic Hypertension']
        ..medications = ['Lisinopril 10mg'];

      final reading = VitalRecord()
        ..patientId = 12
        ..systolic = 162
        ..diastolic = 112;

      final assessment = decisionService.evaluatePatient(
        patient: pregnantPatient,
        latestRecord: reading,
      );

      expect(assessment.hasCriticalAlert, isTrue);
      expect(assessment.acuityLevel, equals(ClinicalAcuityLevel.critical));
      expect(
        assessment.alerts.any((a) => a.title.contains('Severe Pregnancy Hypertension')),
        isTrue,
      );
      expect(
        assessment.alerts.any((a) => a.title.contains('Teratogenic Medication Warning')),
        isTrue,
      );
    });

    test('Computes Shock Index, MAP, and NEWS2-inspired critical acuity for shock vitals', () {
      final patient = PatientModel()
        ..id = 13
        ..name = 'Tunde Adebayo'
        ..gender = 'Male'
        ..dateOfBirth = DateTime(1958, 11, 2)
        ..medications = ['Metformin 1000mg'];

      final reading = VitalRecord()
        ..patientId = 13
        ..systolic = 84
        ..diastolic = 50
        ..pulseRate = 118
        ..oxygenSaturation = 89
        ..bodyTemperature = 38.8;

      final assessment = decisionService.evaluatePatient(
        patient: patient,
        latestRecord: reading,
      );

      expect(assessment.hemodynamics.meanArterialPressure, closeTo(61.33, 0.1));
      expect(assessment.hemodynamics.pulsePressure, closeTo(34.0, 0.1));
      expect(assessment.hemodynamics.shockIndex, closeTo(118 / 84, 0.01));
      expect(assessment.acuityLevel, equals(ClinicalAcuityLevel.critical));
      expect(assessment.news2Score, greaterThanOrEqualTo(6));
      expect(
        assessment.alerts.any((a) => a.title.contains('Elevated Shock Index')),
        isTrue,
      );
      expect(
        assessment.alerts.any((a) => a.title.contains('Severe Hypoxemia')),
        isTrue,
      );
      expect(
        assessment.alerts.any((a) => a.title.contains('Metformin Hold Alert')),
        isTrue,
      );
    });

    test('Detects beta-blocker bradycardia and anticoagulant hypertensive crisis risks', () {
      final bradyAlerts = decisionService.evaluateMedicationAndAllergyRisks(
        medications: ['Metoprolol 50mg'],
        allergies: ['Penicillin'],
        conditions: ['Atrial Fibrillation'],
        pulse: 46,
      );
      expect(
        bradyAlerts.any((a) => a.title.contains('Beta-Blocker Associated Bradycardia')),
        isTrue,
      );
      expect(
        bradyAlerts.any((a) => a.title.contains('Penicillin')),
        isTrue,
      );

      final bleedAlerts = decisionService.evaluateMedicationAndAllergyRisks(
        medications: ['Apixaban 5mg'],
        allergies: [],
        conditions: ['DVT'],
        systolic: 186,
        diastolic: 122,
      );
      expect(
        bleedAlerts.any((a) => a.title.contains('Hemorrhage Risk')),
        isTrue,
      );
    });
  });

  group('Zero-Hallucination Trends, SOAP & Full Context Wiring', () {
    test('compareVitalsWindow refuses synthetic interpolation when < 2 readings exist', () {
      final singleRecord = [
        VitalRecord()
          ..patientId = 1
          ..systolic = 142
          ..diastolic = 88
          ..dateTime = DateTime.now(),
      ];

      final summary = decisionService.compareVitalsWindow(records: singleRecord);
      expect(summary.hasEnoughData, isFalse);
      expect(summary.latestReadingText, equals('142/88 mmHg'));
    });

    test('compareVitalsWindow calculates accurate real 7-day vs prior delta', () {
      final now = DateTime(2026, 12, 1, 10, 0);
      final records = [
        VitalRecord()
          ..patientId = 1
          ..systolic = 148
          ..diastolic = 92
          ..dateTime = now.subtract(const Duration(days: 11)),
        VitalRecord()
          ..patientId = 1
          ..systolic = 144
          ..diastolic = 90
          ..dateTime = now.subtract(const Duration(days: 9)),
        VitalRecord()
          ..patientId = 1
          ..systolic = 128
          ..diastolic = 80
          ..dateTime = now.subtract(const Duration(days: 3)),
        VitalRecord()
          ..patientId = 1
          ..systolic = 124
          ..diastolic = 78
          ..dateTime = now.subtract(const Duration(days: 1)),
      ];

      final summary = decisionService.compareVitalsWindow(
        records: records,
        referenceNow: now,
      );

      expect(summary.hasEnoughData, isTrue);
      expect(summary.previousAvgSystolic, equals(146.0));
      expect(summary.currentAvgSystolic, equals(126.0));
      expect(summary.systolicDelta, equals(-20.0));
      expect(summary.latestReadingText, equals('124/78 mmHg'));
    });

    test('buildSoapNote synthesizes patient-specific objective telemetry without placeholders', () {
      final latest = VitalRecord()
        ..patientId = 7
        ..systolic = 152
        ..diastolic = 94
        ..pulseRate = 88;

      final soap = decisionService.buildSoapNote(
        patientName: 'Ibrahim Musa',
        age: 57,
        gender: 'Male',
        conditions: ['Type 2 Diabetes'],
        medications: ['Metformin 500mg'],
        allergies: ['Sulfa'],
        latestRecord: latest,
      );

      expect(soap, contains('Ibrahim Musa'));
      expect(soap, contains('57-year-old Male'));
      expect(soap, contains('BP 152/94 mmHg'));
      expect(soap, contains('Sulfa'));
      expect(soap.toLowerCase(), isNot(contains('chika okafor')));
    });

    test('ActionExecutor injects real HealthContext into AiService.askAssistant for active patient', () async {
      final patient = PatientModel()
        ..id = 99
        ..name = 'Ngozi Nwankwo'
        ..gender = 'Female'
        ..dateOfBirth = DateTime(1970, 4, 10)
        ..medicalConditions = ['Chronic Kidney Disease']
        ..allergies = ['Ibuprofen']
        ..medications = ['Amlodipine 5mg'];

      final vital = VitalRecord()
        ..patientId = 99
        ..systolic = 136
        ..diastolic = 84
        ..pulseRate = 76
        ..dateTime = DateTime.now();

      final patientRepo = _InMemoryPatientRepo([patient]);
      final vitalsRepo = _InMemoryVitalsRepo([vital]);
      final healthContextService = HealthContextService(
        patientRepository: patientRepo,
        vitalsRepository: vitalsRepo,
      );
      final aiService = AiService('', clinicalEvidenceService: evidenceService);

      final executor = ActionExecutor(
        patientRepository: patientRepo,
        vitalsRepository: vitalsRepo,
        reminderRepository: _InMemoryReminderRepo(),
        aiService: aiService,
        healthContextService: healthContextService,
      );

      final workflowState = ConversationWorkflowState.idle().copyWith(
        intent: ConversationIntent.generalQuery,
        activePatient: patient,
        lastUserUtterance: 'Assess clinical acuity & risk factors for Ngozi Nwankwo',
      );

      final result = await executor.executeWorkflowAction(workflowState);
      expect(result.isSuccess, isTrue);
      expect(result.summaryText, contains('Ngozi Nwankwo'));
      expect(result.summaryText, contains('risk_gauge_card'));
      expect(result.summaryText, contains('KDIGO'));
      expect(result.metadata['assessment'], isA<ClinicalAssessment>());

      final components = GenUiParser.parseComponents(result.summaryText);
      expect(components.any((c) => c is GenUiRiskGaugeModel), isTrue);
    });
  });

  group('IntentResolver Clinical Routing & UI Risk Card Rendering', () {
    const resolver = IntentResolver();

    test('Does not misclassify clinical guideline or interpretation queries as workflows', () {
      expect(
        resolver.classify('Compare ACC/AHA vs NICE hypertension guidelines'),
        equals(ConversationIntent.generalQuery),
      );
      expect(
        resolver.classify('What does my blood pressure reading of 135/85 mean?'),
        equals(ConversationIntent.generalQuery),
      );
      expect(
        resolver.classify('Assess clinical acuity & risk factors'),
        equals(ConversationIntent.generalQuery),
      );
      expect(
        resolver.classify('Show patients with high BP'),
        equals(ConversationIntent.generalQuery),
      );
      expect(
        resolver.classify("Record Chika's blood pressure as 118 over 76"),
        equals(ConversationIntent.recordVitals),
      );
    });

    testWidgets('GenUiRenderer renders RiskGaugeCardWidget from AI acuity assessment', (tester) async {
      final aiService = AiService('', clinicalEvidenceService: evidenceService);
      final context = HealthContext(
        patientId: 5,
        patientName: 'Dr Patient Test',
        gender: 'Male',
        age: 64,
        medicalNotes: '',
        conditions: const ['Chronic Kidney Disease'],
        allergies: const ['Aspirin'],
        medications: const ['Lisinopril 20mg'],
        bpSystolicTrend: const MetricTrend(average: 168, highest: 168, lowest: 168, totalReadings: 1),
        bpDiastolicTrend: const MetricTrend(average: 98, highest: 98, lowest: 98, totalReadings: 1),
        glucoseTrend: const MetricTrend(),
        pulseTrend: const MetricTrend(average: 88, totalReadings: 1),
        spo2Trend: const MetricTrend(average: 96, totalReadings: 1),
        tempTrend: const MetricTrend(),
        weightTrend: const MetricTrend(),
        bmiTrend: const MetricTrend(),
        recentSymptoms: const [],
        totalVitalsCount: 1,
      );

      final response = await aiService.askAssistant(
        'Assess clinical acuity & risk factors',
        healthContext: context,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: GenUiRenderer(content: response),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('Clinical Acuity'), findsWidgets);
      expect(find.textContaining('KDIGO'), findsWidgets);
    });
  });
}
