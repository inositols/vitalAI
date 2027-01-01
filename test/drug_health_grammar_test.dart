import 'package:flutter_test/flutter_test.dart';
import 'package:vitalai/features/assistant/data/drug_health_grammar.dart';

void main() {
  group('DrugHealthGrammar — Lookup & Escape Hatch', () {
    test('parses bare drug names and natural lookup wrappers', () {
      final bare = DrugHealthGrammar.parse('metformin');
      expect(bare.type, equals(DrugHealthCommandType.lookup));
      expect(bare.target, equals('metformin'));

      final whatIs = DrugHealthGrammar.parse('What is lisinopril?');
      expect(whatIs.type, equals(DrugHealthCommandType.lookup));
      expect(whatIs.target, equals('lisinopril'));

      final meaning = DrugHealthGrammar.parse('malaria meaning');
      expect(meaning.type, equals(DrugHealthCommandType.lookup));
      expect(meaning.target, equals('malaria'));
    });

    test('supports "define <command>" escape hatch like Ana', () {
      final escaped = DrugHealthGrammar.parse('define stop');
      expect(escaped.type, equals(DrugHealthCommandType.lookup));
      expect(escaped.target, equals('stop'));
    });
  });

  group('DrugHealthGrammar — Playback & Domain Follow-ups', () {
    test('recognizes Ana playback controls', () {
      expect(DrugHealthGrammar.parse('stop').type, DrugHealthCommandType.stop);
      expect(DrugHealthGrammar.parse('no').type, DrugHealthCommandType.wrongWord);
      expect(DrugHealthGrammar.parse('say that again').type, DrugHealthCommandType.repeat);
      expect(DrugHealthGrammar.parse('spell it').type, DrugHealthCommandType.spellIt);
      expect(DrugHealthGrammar.parse('let me spell it').type, DrugHealthCommandType.enterSpellMode);
      expect(DrugHealthGrammar.parse('more').type, DrugHealthCommandType.more);
      expect(DrugHealthGrammar.parse('another detail').type, DrugHealthCommandType.more);
    });

    test('expands short follow-ups against current subject', () {
      final sideEffects = DrugHealthGrammar.parse('side effects');
      expect(sideEffects.type, DrugHealthCommandType.sideEffects);
      expect(
        sideEffects.toClinicalQuery(currentSubject: 'metformin'),
        equals('What are the side effects of metformin?'),
      );

      final interactions = DrugHealthGrammar.parse('interactions with warfarin');
      expect(interactions.type, DrugHealthCommandType.interactions);
      expect(interactions.target, equals('warfarin'));
      expect(
        interactions.toClinicalQuery(),
        equals('What are the drug interactions and warnings for warfarin?'),
      );

      final uses = DrugHealthGrammar.parse('What is it used for?');
      expect(uses.type, DrugHealthCommandType.uses);
      expect(
        uses.toClinicalQuery(currentSubject: 'losartan'),
        equals('What is losartan used for?'),
      );

      final moa = DrugHealthGrammar.parse('How does it work?');
      expect(moa.type, DrugHealthCommandType.mechanism);
      expect(
        moa.toClinicalQuery(currentSubject: 'metformin'),
        equals('What is the mechanism of action of metformin?'),
      );

      final symptoms = DrugHealthGrammar.parse('symptoms of hypertension');
      expect(symptoms.type, DrugHealthCommandType.symptoms);
      expect(
        symptoms.toClinicalQuery(),
        equals('What are the symptoms of hypertension?'),
      );
    });
  });

  group('DrugHealthGrammar — Spoken Spelling Parser', () {
    test('parses comma/space separated letters including double letters', () {
      expect(
        DrugHealthGrammar.parseSpelledLetters('E, N, T, H, R, A, double L, E, D'),
        equals('enthralled'),
      );
      expect(
        DrugHealthGrammar.parseSpelledLetters('M E T F O R M I N'),
        equals('metformin'),
      );
      expect(
        DrugHealthGrammar.parseSpelledLetters('A, M, O, X, I, C, I, double L, I, N'),
        equals('amoxicillin'),
      );
      expect(
        DrugHealthGrammar.parse('M, E, T, F, O, R, M, I, N').type,
        equals(DrugHealthCommandType.spelledInput),
      );
    });

    test('handles "double u" as letter W and avoids normal phrases', () {
      expect(
        DrugHealthGrammar.parseSpelledLetters('double u, a, r, f, a, r, i, n'),
        equals('warfarin'),
      );
      expect(DrugHealthGrammar.parseSpelledLetters('are you okay'), isNull);
      expect(DrugHealthGrammar.parseSpelledLetters('metformin'), isNull);
    });

    test('spells out words clearly for TTS', () {
      expect(
        DrugHealthGrammar.spellOutForSpeech('metformin'),
        equals('M, E, T, F, O, R, M, I, N.'),
      );
    });

    test('splits long replies into spoken chunks', () {
      final chunks = DrugHealthGrammar.splitIntoSpokenChunks(
        'Metformin is a first-line biguanide.\n\n'
        'It reduces hepatic gluconeogenesis.\n\n'
        'Common side effects include GI upset and nausea.',
      );
      expect(chunks.length, equals(2));
      expect(chunks.first, contains('Metformin is a first-line biguanide.'));
      expect(chunks.last, contains('GI upset'));
    });
  });
}
