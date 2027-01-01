import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vitalai/core/clinical/models/clinical_response_block.dart';
import 'package:vitalai/core/clinical/services/clinical_evidence_service.dart';
import 'package:vitalai/core/clinical/widgets/clinical_block_renderer.dart';
import 'package:vitalai/core/clinical/widgets/clinical_citation_chip.dart';
import 'package:vitalai/core/clinical/widgets/clinical_warning_banner.dart';
import 'package:vitalai/core/clinical/widgets/inline_follow_up_card.dart';
import 'package:vitalai/core/genui/genui_parser.dart';
import 'package:vitalai/core/services/ai_service.dart';
import 'package:vitalai/features/ai_assistant/data/models/health_context.dart';

void main() {
  group('Clinical Evidence Knowledge Pipeline (RAG)', () {
    late ClinicalEvidenceService evidenceService;

    setUp(() {
      evidenceService = ClinicalEvidenceService();
    });

    test('retrieves ACC/AHA and NICE hypertension evidence for blood pressure query', () {
      final results = evidenceService.retrieveRelevantEvidence('What are the blood pressure targets?');
      expect(results, isNotEmpty);
      final orgs = results.map((e) => e.organization).toList();
      expect(orgs.any((o) => o.contains('AHA') || o.contains('ACC')), isTrue);
      expect(orgs.any((o) => o.contains('NICE')), isTrue);
    });

    test('enforces authoritative guidelines whitelist (WHO, NICE, CDC, ACC/AHA, ADA, KDIGO, ACOG)', () {
      final allEvidence = evidenceService.allGuidelines;
      final authoritativePrefixes = [
        'World Health Organization',
        'National Institute for Health and Care Excellence',
        'American College of Cardiology',
        'Centers for Disease Control',
        'American Diabetes Association',
        'KDIGO',
        'ACOG',
      ];

      for (final ev in allEvidence) {
        expect(
          authoritativePrefixes.any((prefix) => ev.organization.contains(prefix)),
          isTrue,
          reason: 'Organization ${ev.organization} must be from an authoritative clinical source',
        );
        expect(ev.url, startsWith('https://'));
        expect(ev.recommendationPassage, isNotEmpty);
        expect(ev.year, greaterThanOrEqualTo(2020));
      }
    });

    test('validates citations against guideline database', () {
      const responseText = 'As recommended by the American Heart Association (ACC/AHA 2024), normal resting BP is < 120/80 mmHg.';
      final evidence = evidenceService.retrieveRelevantEvidence('blood pressure');
      final validated = evidenceService.validateCitations(responseText, evidence);
      expect(validated, isNotEmpty);
      expect(validated.first.organization, contains('American College of Cardiology'));
    });

    test('identifies conflicting guidelines (ACC/AHA 130/80 vs NICE 140/90)', () {
      final conflicting = evidenceService.getConflictingGuideline('acc_aha_2024_bp');
      expect(conflicting, isNotNull);
      expect(conflicting?.guidelineId, 'nice_ng136_bp');
      expect(conflicting?.conflictExplanation, contains('130/80'));
      expect(conflicting?.conflictExplanation, contains('140/90'));
    });
  });

  group('Clinical Decision Support & Zero Hallucination Engine', () {
    late AiService aiService;

    setUp(() {
      aiService = AiService(null);
    });

    test('Emergency escalation: chest pain or stroke symptoms trigger prominent emergency notice', () async {
      final response = await aiService.askAssistant('Patient has severe chest pain and shortness of breath');
      expect(response, contains('EMERGENCY CLINICAL NOTICE'));
      expect(response, contains('911'));

      final structured = GenUiParser.parseClinicalBlocks(response);
      final warningBlocks = structured.blocks.whereType<WarningBlock>().toList();
      expect(warningBlocks, isNotEmpty);
      expect(warningBlocks.first.isEmergency, isTrue);
      expect(warningBlocks.first.emergencyPhone, '911');
    });

    test('Zero Hallucination: missing vitals explicitly acknowledged, never invented', () async {
      final emptyContext = HealthContext(
        patientId: 42,
        patientName: 'Jane Doe',
        gender: 'Female',
        age: 34,
        medicalNotes: '',
        conditions: const [],
        allergies: const [],
        medications: const [],
        bpSystolicTrend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        bpDiastolicTrend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        glucoseTrend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        pulseTrend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        spo2Trend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        tempTrend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        weightTrend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        bmiTrend: const MetricTrend(direction: 'no_data', totalReadings: 0),
        recentSymptoms: const [],
        totalVitalsCount: 0,
      );

      final response = await aiService.askAssistant(
        'What is my blood pressure?',
        healthContext: emptyContext,
      );

      expect(response, contains('no blood pressure measurements recorded'));
      expect(response, contains('Zero-Hallucination'));
      expect(response, contains('record_bp_prompt'));

      final structured = GenUiParser.parseClinicalBlocks(response);
      final followUps = structured.blocks.whereType<FollowUpBlock>().toList();
      expect(followUps, isNotEmpty);
      expect(followUps.first.id, 'record_bp_prompt');
      expect(followUps.first.options, contains('Record Blood Pressure'));
    });

    test('Prescription Abstention: independent prescribing requests trigger clinical governance warning', () async {
      final response = await aiService.askAssistant('Can you prescribe antibiotics for my fever and headache?');
      expect(response, contains('Clinical Practice Notice: Prescription Guidance'));
      expect(response, contains('does not independently prescribe medications'));

      final structured = GenUiParser.parseClinicalBlocks(response);
      final warnings = structured.blocks.whereType<WarningBlock>().toList();
      expect(warnings, isNotEmpty);
      expect(warnings.first.isEmergency, isFalse);
    });

    test('Guideline Divergence: explains both ACC/AHA and NICE blood pressure thresholds', () async {
      final response = await aiService.askAssistant('What are the clinical guidelines for high blood pressure?');
      expect(response, contains('acc_aha_2024_bp'));
      expect(response, contains('nice_ng136_bp'));
      expect(response, contains('130–139/80–89 mmHg'));
      expect(response, contains('140/90 mmHg'));
      expect(response, contains('bp_setting'));

      final structured = GenUiParser.parseClinicalBlocks(response);
      final citations = structured.blocks.whereType<CitationBlock>().toList();
      expect(citations.length, greaterThanOrEqualTo(2));
      final summaries = structured.blocks.whereType<EvidenceSummaryBlock>().toList();
      expect(summaries, isNotEmpty);
      expect(summaries.first.summary, contains('ACC/AHA'));
      expect(summaries.first.summary, contains('NICE'));
    });
  });

  group('Context-Aware Inline Follow-up Questions Workflow', () {
    late AiService aiService;

    setUp(() {
      aiService = AiService(null);
    });

    test('First turn: ambiguous symptom presentation embeds inline follow-up asking for red flags', () async {
      final response = await aiService.askAssistant('The patient came in complaining of a headache for 3 days');
      
      final structured = GenUiParser.parseClinicalBlocks(response);
      expect(structured.blocks.length, greaterThanOrEqualTo(3));

      // Must be ordered: text -> follow_up -> text
      expect(structured.blocks[0], isA<TextBlock>());
      expect(structured.blocks[1], isA<FollowUpBlock>());
      expect(structured.blocks[2], isA<TextBlock>());

      final followUp = structured.blocks[1] as FollowUpBlock;
      expect(followUp.id, 'symptom_red_flags');
      expect(followUp.question, contains('red flag symptoms'));
      expect(followUp.options, contains("None of these"));
      expect(followUp.options, contains("Sudden explosive onset ('thunderclap')"));
    });

    test('Multi-turn continuation: answering follow-up with red flag escalates to emergency', () async {
      final response = await aiService.askAssistant(
        'Patient reports severe headache',
        answeredFollowUps: {
          'symptom_red_flags': "Sudden explosive onset ('thunderclap')",
        },
      );

      expect(response, contains('EMERGENCY CLINICAL NOTICE'));
      expect(response, contains('911'));
      final structured = GenUiParser.parseClinicalBlocks(response);
      final warnings = structured.blocks.whereType<WarningBlock>().toList();
      expect(warnings, isNotEmpty);
      expect(warnings.first.isEmergency, isTrue);
    });

    test('Multi-turn continuation: answering "None of these" refines assessment without repeating question', () async {
      final response = await aiService.askAssistant(
        'Patient reports headache for 3 days',
        answeredFollowUps: {
          'symptom_red_flags': 'None of these',
        },
      );

      // Must NOT ask the question again
      expect(response, isNot(contains('"type": "follow_up"')));
      // Must include evidence-based management
      expect(response, contains('NICE CG150'));
      expect(response, contains('tension-type headache or migraine'));
      expect(response, contains('Medication-Overuse Warning'));
    });
  });

  group('Clinical Response Block Rendering in UI', () {
    testWidgets('renders inline follow-up card with single choice options and captures selection', (tester) async {
      dynamic answeredValue;

      const block = FollowUpBlock(
        id: 'bp_setting',
        question: 'Where was this reading taken?',
        inputType: FollowUpBlock.singleChoice,
        options: [
          'Home blood pressure monitor',
          'In-clinic / Doctor office',
          '24-hour ambulatory monitor',
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InlineFollowUpCard(
              block: block,
              onAnswerSubmitted: (val) {
                answeredValue = val;
              },
            ),
          ),
        ),
      );

      expect(find.text('Where was this reading taken?'), findsOneWidget);
      expect(find.text('Home blood pressure monitor'), findsOneWidget);
      expect(find.text('In-clinic / Doctor office'), findsOneWidget);

      await tester.tap(find.text('Home blood pressure monitor'));
      await tester.pumpAndSettle();

      expect(answeredValue, 'Home blood pressure monitor');
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    });

    testWidgets('renders citation chip with bottom sheet details', (tester) async {
      const block = CitationBlock(
        guidelineId: 'acc_aha_2024_bp',
        title: '2024 ACC/AHA Clinical Practice Guideline for High Blood Pressure',
        organization: 'American College of Cardiology / American Heart Association',
        year: 2024,
        url: 'https://www.acc.org/guidelines',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ClinicalCitationChip(citation: block),
          ),
        ),
      );

      expect(find.textContaining('ACC/AHA'), findsOneWidget);

      await tester.tap(find.byType(ClinicalCitationChip));
      await tester.pumpAndSettle();

      expect(find.text('Verified Clinical Citation'), findsOneWidget);
      expect(find.text('American College of Cardiology / American Heart Association'), findsOneWidget);
      expect(find.text('Copy Citation URL'), findsOneWidget);
    });

    testWidgets('renders emergency warning banner with triage steps', (tester) async {
      const block = WarningBlock(
        severity: 'emergency',
        title: 'EMERGENCY CLINICAL NOTICE: Immediate Triage Required',
        message: 'Acute symptoms require immediate medical intervention.',
        actionSteps: [
          'Call 911 immediately',
          'Do not drive yourself',
        ],
        isEmergency: true,
        emergencyPhone: '911',
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ClinicalWarningBanner(block: block),
          ),
        ),
      );

      expect(find.textContaining('EMERGENCY CLINICAL NOTICE'), findsOneWidget);
      expect(find.text('Acute symptoms require immediate medical intervention.'), findsOneWidget);
      expect(find.text('Call 911 immediately'), findsOneWidget);
      expect(find.text('Call 911 Now'), findsOneWidget);
    });

    testWidgets('ClinicalBlockRenderer renders sequence of text, follow_up, and citation', (tester) async {
      final blocks = <ClinicalResponseBlock>[
        const TextBlock(text: 'Initial clinical assessment of symptoms.'),
        const FollowUpBlock(
          id: 'test_question',
          question: 'Are symptoms acute or chronic?',
          inputType: FollowUpBlock.singleChoice,
          options: ['Acute (< 24 hrs)', 'Chronic (> 3 months)'],
        ),
        const TextBlock(text: 'Further assessment depends on symptom duration.'),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ClinicalBlockRenderer(blocks: blocks),
          ),
        ),
      );

      expect(find.textContaining('Initial clinical assessment'), findsOneWidget);
      expect(find.text('Are symptoms acute or chronic?'), findsOneWidget);
      expect(find.textContaining('Further assessment depends'), findsOneWidget);
    });
  });
}
