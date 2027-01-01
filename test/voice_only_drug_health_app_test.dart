import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vitalai/core/clinical/services/clinical_evidence_service.dart';
import 'package:vitalai/core/clinical/services/clinical_scope_classifier.dart';
import 'package:vitalai/core/clinical/services/live_evidence_retriever.dart';
import 'package:vitalai/core/routing/router.dart';
import 'package:vitalai/core/services/ai_service.dart';
import 'package:vitalai/features/assistant/presentation/pages/voice_ai_page.dart';
import 'package:vitalai/features/settings/presentation/bloc/settings_bloc.dart';

void main() {
  late AiService aiService;
  late ClinicalScopeClassifier classifier;

  setUp(() {
    classifier = const ClinicalScopeClassifier();
    aiService = AiService(
      '',
      clinicalEvidenceService: ClinicalEvidenceService(
        liveRetriever: LiveEvidenceRetriever(enableNetworkRetrieval: false),
      ),
    );
  });

  group('Strict Drugs & Health Conditions Only Scope', () {
    test('Allows drug questions, disease/symptom questions, and short spelled words', () {
      expect(
        classifier.classifyDrugOrConditionOnly('What are the side effects of metformin?'),
        equals(ClinicalDomainCategory.clinicalSpecialty),
      );
      expect(
        classifier.classifyDrugOrConditionOnly('Symptoms of hypertension'),
        equals(ClinicalDomainCategory.clinicalSpecialty),
      );
      // Short spelled / typo drug or disease names must pass through so the LLM can spell-check & answer
      expect(
        classifier.classifyDrugOrConditionOnly('metformn'),
        equals(ClinicalDomainCategory.clinicalSpecialty),
      );
      expect(
        classifier.classifyDrugOrConditionOnly('malarya'),
        equals(ClinicalDomainCategory.clinicalSpecialty),
      );
    });

    test('Rejects non-drug/condition topics and removed app features (patients, activity, reminders, IT)', () {
      expect(
        classifier.classifyDrugOrConditionOnly('Add a new patient called Chika Okafor'),
        equals(ClinicalDomainCategory.outOfScope),
      );
      expect(
        classifier.classifyDrugOrConditionOnly('Show my patients'),
        equals(ClinicalDomainCategory.outOfScope),
      );
      expect(
        classifier.classifyDrugOrConditionOnly('Open activity tab'),
        equals(ClinicalDomainCategory.outOfScope),
      );
      expect(
        classifier.classifyDrugOrConditionOnly('Schedule an appointment tomorrow'),
        equals(ClinicalDomainCategory.outOfScope),
      );
      expect(
        classifier.classifyDrugOrConditionOnly('How does FHIR work in an EHR?'),
        equals(ClinicalDomainCategory.outOfScope),
      );
      expect(
        classifier.classifyDrugOrConditionOnly('Who won the football match yesterday?'),
        equals(ClinicalDomainCategory.outOfScope),
      );
    });

    test('AiService in drugsAndConditionsOnly mode refuses unrelated requests and answers drug queries', () async {
      final refusedPatient = await aiService.askAssistant(
        'Add a new patient called John Doe',
        drugsAndConditionsOnly: true,
        skipConsentForNonPhi: true,
      );
      expect(refusedPatient.toLowerCase(), contains('drugs/medications'));
      expect(refusedPatient.toLowerCase(), contains('health conditions'));

      final refusedSports = await aiService.askAssistant(
        'Who won the Premier League football score yesterday?',
        drugsAndConditionsOnly: true,
        skipConsentForNonPhi: true,
      );
      expect(refusedSports.toLowerCase(), contains('drugs/medications'));

      final drugReply = await aiService.askAssistant(
        'What is the mechanism of action of metformin?',
        drugsAndConditionsOnly: true,
        skipConsentForNonPhi: true,
      );
      expect(drugReply.toLowerCase(), contains('gluconeogenesis'));
    });

    test('Router redirects all extra routes directly to / without Patients or Activity tabs', () {
      final paths = appRouter.configuration.routes
          .whereType<dynamic>()
          .map((r) => (r as dynamic).path?.toString())
          .toList();
      expect(paths, equals(['/']));
    });
  });

  group('VoiceAiPage — Single-Feature VN & Spell UI', () {
    testWidgets('Shows only Voice Note mic and Spell/Type input — NO Patients or Activity tabs', (tester) async {
      final settingsBloc = SettingsBloc(
        secureStorage: const FlutterSecureStorage(),
      );

      await tester.pumpWidget(
        BlocProvider<SettingsBloc>.value(
          value: settingsBloc,
          child: MaterialApp(
            home: VoiceAiPage(aiServiceOverride: aiService),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Core single-feature controls exist
      expect(find.text('Tap to record a voice note'), findsOneWidget);
      expect(find.text('Drugs & Health Conditions'), findsOneWidget);
      expect(find.text('Spell a drug, word, or sentence...'), findsOneWidget);
      expect(find.byIcon(Icons.mic_rounded), findsWidgets);

      // Removed tabs and navigation bar MUST NOT exist
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('Patients'), findsNothing);
      expect(find.text('Activity'), findsNothing);

      // Typing / spelling a drug question works immediately
      await tester.enterText(
        find.byType(TextField),
        'Compare lisinopril vs losartan',
      );
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 3),
      );

      expect(find.textContaining('bradykinin', findRichText: true), findsWidgets);

      // Scroll up to confirm the user's spelled/typed message is in the chat thread
      await tester.drag(find.byType(ListView), const Offset(0, 600));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 3),
      );
      expect(find.text('Compare lisinopril vs losartan'), findsOneWidget);

      // Unrelated request is politely refused
      await tester.enterText(
        find.byType(TextField),
        'Add a new patient called Jane Doe',
      );
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 3),
      );

      expect(
        find.textContaining('only answer questions about', findRichText: true),
        findsWidgets,
      );

      await settingsBloc.close();
    });
  });
}
