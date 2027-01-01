import 'dart:io';
import 'dart:typed_data';

import 'package:ana_listener/ana_listener.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../core/clinical/services/clinical_evidence_service.dart';
import '../core/di/injection.dart';
import '../core/services/ai_service.dart';
import 'companion.dart';
import 'dictionary/dictionary.dart';
import 'history/history.dart';
import 'speech/ctc_decoder.dart';
import 'speech/mouth.dart';
import 'speech/recognizer.dart';
import 'speech/stt_ears_adapter.dart';
import 'ui/home_page.dart';
import 'ui/theme.dart';

/// Launches Ana's exact [HomePage] & [Companion] inside VitalAI:
/// - Automatically uses Ana's native [DeviceEars] + [Recognizer] (`CtcDecoder`)
///   when `assets/speech/speech.onnx`, `vad.onnx`, and `tokens.txt` are bundled
///   (after running `tool/setup.sh`).
/// - Gracefully falls back to [SttEarsAdapter] (`speech_to_text`) before those
///   ~120 MB ONNX models are fetched, keeping Ana's exact UI & hands-free flow.
class AnaStartupPage extends StatefulWidget {
  const AnaStartupPage({super.key});

  @override
  State<AnaStartupPage> createState() => _AnaStartupPageState();
}

class _AnaStartupPageState extends State<AnaStartupPage> {
  late Future<Companion> _companion = _assemble();

  static Future<bool> _hasAsset(String path) async {
    try {
      await rootBundle.load(path);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<Companion> _assemble() async {
    final folder = await getDatabasesPath();
    final history = await History.open(p.join(folder, 'vitalai_history.db'));

    final aiService =
        locator.isRegistered<AiService>() ? locator<AiService>() : null;
    final evidenceService = locator.isRegistered<ClinicalEvidenceService>()
        ? locator<ClinicalEvidenceService>()
        : ClinicalEvidenceService();

    // Open Ana's optional offline SQLite dictionary.db if installed via tool/setup.sh
    Dictionary dictionary;
    if (await _hasAsset('assets/dictionary/dictionary.db')) {
      final dbPath = await DeviceEars.install('assets/dictionary/dictionary.db');
      dictionary = await Dictionary.open(
        dbPath,
        aiService: aiService,
        evidenceService: evidenceService,
      );
    } else {
      dictionary = Dictionary.vitalAi(
        aiService: aiService,
        evidenceService: evidenceService,
      );
    }

    // Use native ana_listener + Parakeet 110M CTC when ONNX assets exist
    final hasNativeModels = await _hasAsset('assets/speech/speech.onnx') &&
        await _hasAsset('assets/speech/vad.onnx') &&
        await _hasAsset('assets/speech/tokens.txt') &&
        await _hasAsset('assets/dictionary/lexicon.txt');

    late final Ears ears;
    late final Future<Decoding> Function(Float32List logProbs) decode;
    late final Future<double> Function(Float32List logProbs, String word) absence;

    if (hasNativeModels) {
      final (lexicon, tokens) = await (
        rootBundle.load('assets/dictionary/lexicon.txt'),
        rootBundle.loadString('assets/speech/tokens.txt'),
      ).wait;
      final recognizer = await Recognizer.spawn(
        lexicon: Uint8List.sublistView(lexicon),
        tokens: tokens,
      );
      ears = DeviceEars();
      decode = recognizer.decode;
      absence = recognizer.absence;
    } else {
      ears = SttEarsAdapter();
      decode = (payload) async => SttEarsAdapter.decodeTranscript(payload);
      absence = SttEarsAdapter.checkAbsence;
    }

    final companion = Companion(
      dictionary: dictionary,
      history: history,
      ears: ears,
      mouth: DeviceMouth(memory: File(p.join(folder, 'voice.txt'))),
      decode: decode,
      absence: absence,
    );
    await companion.wake();
    return companion;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _companion,
        builder: (context, snapshot) {
          if (snapshot.data case final companion?) {
            return HomePage(companion: companion);
          }
          final colors = AnaColors.of(context);
          return Scaffold(
            body: Center(
              child: snapshot.hasError
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'VitalAI couldn’t start the voice engine.\n'
                          '${snapshot.error}',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: colors.ink, fontSize: 16),
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: () =>
                              setState(() => _companion = _assemble()),
                          child: const Text('Try again'),
                        ),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
          );
        },
      );
}
