import 'package:flutter_test/flutter_test.dart';
import 'package:vitalai/core/clinical/models/clinical_response_block.dart';
import 'package:vitalai/core/clinical/services/clinical_evidence_service.dart';
import 'package:vitalai/core/genui/genui_parser.dart';
import 'package:vitalai/core/services/ai_service.dart';
import 'package:vitalai/features/ai_assistant/data/models/health_context.dart';
import 'package:vitalai/features/patients/data/models/patient_model.dart';

void main() {
  group('Adaptive Clinical AI Interaction System Tests', () {
    late AiService aiService;
    late ClinicalEvidenceService evidenceService;

    setUp(() {
      evidenceService = ClinicalEvidenceService();
      aiService = AiService('', clinicalEvidenceService: evidenceService);
    });

    test('Mode 1: Direct Answer Mode - Factual inquiry returns concise text with citations and zero unnecessary follow-ups', () async {
      const prompt = 'What is normal blood pressure range?';
      final responseText = await aiService.askAssistant(prompt);

      final structured = GenUiParser.parseClinicalBlocks(responseText);

      expect(structured.interactionMode, equals(AdaptiveInteractionMode.directAnswer));
      expect(structured.blocks, isNotEmpty);
      expect(structured.blocks.first, isA<TextBlock>());
      
      final textBlock = structured.blocks.first as TextBlock;
      expect(textBlock.content, contains('120'));
      expect(textBlock.content, contains('80'));

      // Whitelisted guidelines present
      final hasAhaCitation = structured.citations.any((c) => c.organization.contains('American Heart Association') || c.id.contains('acc_aha'));
      expect(hasAhaCitation, isTrue);

      // Rule: No unnecessary follow-up questions for direct factual inquiries
      final hasFollowUp = structured.blocks.any((b) => b is FollowUpBlock);
      expect(hasFollowUp, isFalse);
    });

    test('Mode 2: Clarification Mode - Ambiguous symptoms embed inline follow-up questions and explain rationale', () async {
      const prompt = 'I have a terrible headache';
      final responseText = await aiService.askAssistant(prompt);

      final structured = GenUiParser.parseClinicalBlocks(responseText);

      expect(structured.interactionMode, equals(AdaptiveInteractionMode.clarification));
      expect(structured.blocks.length, greaterThanOrEqualTo(2));

      // First block is introductory context
      expect(structured.blocks[0], isA<TextBlock>());

      // Second block is the inline follow-up question
      expect(structured.blocks[1], isA<FollowUpBlock>());
      final followUp = structured.blocks[1] as FollowUpBlock;
      expect(followUp.question, contains('red flag'));
      expect(followUp.options, contains('Sudden explosive onset (\'thunderclap\')'));

      // Third block is clinical explanation why clarification was needed
      expect(structured.blocks[2], isA<TextBlock>());
      final rationale = structured.blocks[2] as TextBlock;
      expect(rationale.content, contains('emergency'));
    });

    test('Mode 3: Structured Data Capture Mode - Vital measurement returns review card with confirmation safeguard', () async {
      const prompt = "Record this patient's blood pressure as 118 over 76";
      final responseText = await aiService.askAssistant(prompt);

      final structured = GenUiParser.parseClinicalBlocks(responseText);

      expect(structured.interactionMode, equals(AdaptiveInteractionMode.structuredDataCapture));
      
      // Must contain review text
      final textBlock = structured.blocks.firstWhere((b) => b is TextBlock) as TextBlock;
      expect(textBlock.content, contains('I understood the following blood pressure reading. Please review it before saving.'));

      // Must contain clinical data card block
      final cardBlock = structured.blocks.firstWhere((b) => b is ClinicalCardBlock) as ClinicalCardBlock;
      expect(cardBlock.title, equals('Blood Pressure'));
      expect(cardBlock.metricType, equals('blood_pressure'));
      expect(cardBlock.fields['systolic'], equals(118));
      expect(cardBlock.fields['diastolic'], equals(76));
      expect(cardBlock.unit, equals('mmHg'));
      expect(cardBlock.isConfirmed, isFalse);
      expect(cardBlock.isEditable, isTrue);
      expect(cardBlock.actions, containsAll(['edit', 'confirm', 'cancel']));
      expect(structured.status, equals('awaiting_input'));
    });

    test('Mode 4: Clinical Reasoning Mode - Delineates guideline divergence (ACC/AHA vs NICE/ESC)', () async {
      const prompt = 'What is considered high blood pressure according to guidelines?';
      final responseText = await aiService.askAssistant(prompt);

      final structured = GenUiParser.parseClinicalBlocks(responseText);

      expect(structured.interactionMode, equals(AdaptiveInteractionMode.clinicalReasoning));
      
      // Citations from both authoritative guideline bodies
      expect(structured.citations.any((c) => c.organization.contains('American Heart Association')), isTrue);
      expect(structured.citations.any((c) => c.organization.contains('National Institute for Health and Care Excellence')), isTrue);

      // Evidence summary explicates divergence (130/80 vs 140/90)
      final summaryBlock = structured.blocks.firstWhere((b) => b is EvidenceSummaryBlock) as EvidenceSummaryBlock;
      expect(summaryBlock.summary, contains('130'));
      expect(summaryBlock.summary, contains('140/90'));
      expect(summaryBlock.summary, contains('Divergence'));
    });

    test('Strict Patient Context Isolation - Distinguishes between distinct patients without contamination', () async {
      final patientA = PatientModel()
        ..id = 1
        ..remoteId = 'uuid-a'
        ..name = 'Patient A';

      final patientB = PatientModel()
        ..id = 2
        ..remoteId = 'uuid-b'
        ..name = 'Patient B';

      final contextA = HealthContext(
        patientId: 1,
        patientName: patientA.name,
        gender: 'Male',
        age: 50,
        medicalNotes: '',
        conditions: const ['Hypertension'],
        allergies: const [],
        medications: const ['Amlodipine 5mg'],
        bpSystolicTrend: const MetricTrend(direction: 'stable', average: 130, totalReadings: 5),
        bpDiastolicTrend: const MetricTrend(direction: 'stable', average: 82, totalReadings: 5),
        glucoseTrend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        pulseTrend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        spo2Trend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        tempTrend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        weightTrend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        bmiTrend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        recentSymptoms: const [],
        totalVitalsCount: 5,
      );

      final contextB = HealthContext(
        patientId: 2,
        patientName: patientB.name,
        gender: 'Female',
        age: 62,
        medicalNotes: '',
        conditions: const ['Type 2 Diabetes'],
        allergies: const [],
        medications: const ['Metformin 500mg'],
        bpSystolicTrend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        bpDiastolicTrend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        glucoseTrend: const MetricTrend(direction: 'rising', average: 155, totalReadings: 8),
        pulseTrend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        spo2Trend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        tempTrend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        weightTrend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        bmiTrend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        recentSymptoms: const [],
        totalVitalsCount: 8,
      );

      final responseA = await aiService.askAssistant('Explain this condition', healthContext: contextA);
      final responseB = await aiService.askAssistant('Explain this condition', healthContext: contextB);

      expect(responseA, isNot(equals(responseB)));
      expect(responseA, isNotEmpty);
      expect(responseB, isNotEmpty);
    });

    test('Clinical Evidence Service - Retrieves whitelisted sources and detects conflicting guidelines', () async {
      const query = 'Stage 1 hypertension diagnostic threshold';
      final results = evidenceService.retrieveRelevantEvidence(query);

      expect(results, isNotEmpty);
      for (final ev in results) {
        expect(ev.organization, isNotEmpty);
        expect(ev.url, isNotEmpty);
      }

      final conflictingGuideline = evidenceService.getConflictingGuideline('acc_aha_2024_bp');
      expect(conflictingGuideline, isNotNull);
      expect(conflictingGuideline!.id, equals('nice_ng136_bp'));
      expect(conflictingGuideline.conflictingGuidelineNote, contains('140/90'));
    });
  });
}
