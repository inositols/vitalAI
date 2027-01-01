import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ana_listener/ana_listener.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../../features/assistant/data/drug_health_grammar.dart';
import 'ctc_decoder.dart';
import 'grammar.dart';

/// Fallback `Ears` implementation backed by `speech_to_text` when the ~120 MB
/// ONNX speech models (`assets/speech/speech.onnx` & `vad.onnx`) have not been
/// downloaded via `tool/setup.sh` yet.
///
/// Packs the recognized UTF-8 transcript bytes into the `Float32List` payload
/// so Ana's exact [Companion] state machine, [AnaFace], [SpellingView], and
/// [WordCard] continue working seamlessly until native Parakeet models are added.
class SttEarsAdapter implements Ears {
  final stt.SpeechToText _speech = stt.SpeechToText();
  final _events = StreamController<EarsEvent>.broadcast();
  bool _initialized = false;
  bool _running = false;
  bool _muted = false;
  bool _startedSpeech = false;
  String _latestTranscript = '';
  List<String> _latestAlternates = const [];
  Timer? _restartTimer;
  Timer? _silenceTimer;

  static Float32List encodeTranscript(String transcript, List<String> alternates) {
    final payload = jsonEncode({
      't': transcript,
      'a': alternates,
    });
    final bytes = utf8.encode(payload);
    final floats = Float32List(bytes.length);
    for (var i = 0; i < bytes.length; i++) {
      floats[i] = bytes[i].toDouble();
    }
    return floats;
  }

  static Decoding decodeTranscript(Float32List payload) {
    final bytes = Uint8List(payload.length);
    for (var i = 0; i < payload.length; i++) {
      bytes[i] = payload[i].round().clamp(0, 255);
    }
    String raw = '';
    List<String> alternates = const [];
    try {
      final map = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      raw = (map['t'] as String? ?? '').trim();
      alternates = (map['a'] as List<dynamic>? ?? const [])
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    } catch (_) {
      return Decoding.nothing;
    }

    if (raw.isEmpty) return Decoding.nothing;

    final lowerRaw = raw.toLowerCase().replaceAll(RegExp(r'[?.!,]+$'), '').trim();
    if (RegExp(r'^(hi|hello|hey|good morning|good afternoon|good evening)(?:\s+(?:ana|anna|vital|vitalai))?$')
        .hasMatch(lowerRaw)) {
      return Decoding([const Reading(Intent.greet, null, 0.0)], raw, 0.05);
    }

    final parsed = DrugHealthGrammar.parse(raw);
    if (parsed.type == DrugHealthCommandType.spelledInput && parsed.target != null) {
      return Decoding(
        [Reading(Intent.define, parsed.target, 0.0)],
        raw,
        0.1,
        spelling: Spelling(
          parsed.target!,
          0.1,
          words: [parsed.target!],
          wordMisfit: 0.1,
          likely: true,
        ),
      );
    }

    final intent = switch (parsed.type) {
      DrugHealthCommandType.stop => Intent.stop,
      DrugHealthCommandType.wrongWord => Intent.wrongWord,
      DrugHealthCommandType.repeat => Intent.repeat,
      DrugHealthCommandType.spellIt => Intent.spell,
      DrugHealthCommandType.enterSpellMode => Intent.dictate,
      DrugHealthCommandType.more => Intent.more,
      DrugHealthCommandType.sideEffects ||
      DrugHealthCommandType.interactions ||
      DrugHealthCommandType.uses =>
        parsed.target != null ? Intent.define : Intent.more,
      _ => Intent.define,
    };

    final readings = <Reading>[
      Reading(
        intent,
        switch (intent) {
          Intent.stop ||
          Intent.wrongWord ||
          Intent.repeat ||
          Intent.spell ||
          Intent.dictate ||
          Intent.more =>
            null,
          _ => parsed.target ?? raw,
        },
        0.0,
      ),
      for (final (idx, alt) in alternates.indexed)
        if (alt.toLowerCase() != raw.toLowerCase())
          Reading(Intent.define, alt, -1.0 - idx),
    ];

    return Decoding(readings, raw, 0.2);
  }

  static Future<double> checkAbsence(Float32List payload, String word) async {
    final decoded = decodeTranscript(payload);
    final heard = decoded.heard.toLowerCase();
    return heard.contains(word.toLowerCase()) ? 0.0 : 10.0;
  }

  @override
  Stream<EarsEvent> get events => _events.stream;

  @override
  Future<bool> hasMicrophone() async {
    try {
      return await _speech.hasPermission;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> requestMicrophone() async {
    try {
      _initialized = await _speech.initialize(
        onStatus: _onStatus,
        onError: (err) {
          if (!_running) return;
          if (!_muted && _events.hasListener) {
            _events.add(const EarsLevel(0));
          }
          _scheduleRestart();
        },
      );
      return _initialized;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> openSettings() async {
    // speech_to_text does not expose an OS settings route directly.
  }

  @override
  Future<void> start() async {
    _running = true;
    if (!_initialized) {
      final ok = await requestMicrophone();
      if (!ok) {
        _events.add(const EarsFailed('Microphone permission is unavailable'));
        return;
      }
    }
    _events.add(const EarsReady());
    if (!_muted) {
      await _beginListen();
    }
  }

  @override
  Future<void> stop() async {
    _running = false;
    _restartTimer?.cancel();
    _silenceTimer?.cancel();
    _startedSpeech = false;
    _latestTranscript = '';
    try {
      if (_speech.isListening) {
        await _speech.stop();
      }
    } catch (_) {}
  }

  @override
  Future<void> mute(bool muted) async {
    _muted = muted;
    if (muted) {
      _restartTimer?.cancel();
      _silenceTimer?.cancel();
      _startedSpeech = false;
      try {
        if (_speech.isListening) {
          await _speech.stop();
        }
      } catch (_) {}
    } else if (_running) {
      _scheduleRestart();
    }
  }

  @override
  Future<void> keep(int utterances) async {
    // Multi-utterance raw PCM joining is only performed by native ana_listener.
  }

  void _onStatus(String status) {
    if (!_running || _muted) return;
    if (status == 'done' || status == 'notListening') {
      if (_latestTranscript.trim().isNotEmpty) {
        _finishUtterance();
      } else {
        _scheduleRestart();
      }
    }
  }

  void _scheduleRestart() {
    _restartTimer?.cancel();
    if (!_running || _muted) return;
    _restartTimer = Timer(const Duration(milliseconds: 350), () {
      if (_running && !_muted) {
        _beginListen();
      }
    });
  }

  Future<void> _beginListen() async {
    if (!_running || _muted || _speech.isListening) return;
    _latestTranscript = '';
    _latestAlternates = const [];
    _startedSpeech = false;
    try {
      await _speech.listen(
        onResult: (result) {
          if (!_running || _muted) return;
          if (!_startedSpeech && result.recognizedWords.trim().isNotEmpty) {
            _startedSpeech = true;
            _events.add(const SpeechStarted());
          }
          _latestTranscript = result.recognizedWords;
          _latestAlternates = result.alternates
              .map((a) => a.recognizedWords.trim())
              .where((w) => w.isNotEmpty)
              .toList();

          if (result.finalResult) {
            _finishUtterance();
            return;
          }
          _silenceTimer?.cancel();
          _silenceTimer = Timer(const Duration(milliseconds: 1400), () {
            if (_running && !_muted && _latestTranscript.trim().isNotEmpty) {
              _finishUtterance();
            }
          });
        },
        onSoundLevelChange: (level) {
          if (!_running || _muted) return;
          final normalized = ((level + 2.0) / 12.0).clamp(0.0, 1.0);
          _events.add(EarsLevel(normalized));
        },
        listenOptions: stt.SpeechListenOptions(
          listenMode: stt.ListenMode.dictation,
          partialResults: true,
        ),
      );
    } catch (_) {
      _scheduleRestart();
    }
  }

  void _finishUtterance() {
    _silenceTimer?.cancel();
    final transcript = _latestTranscript.trim();
    final alts = _latestAlternates;
    _latestTranscript = '';
    _latestAlternates = const [];
    _startedSpeech = false;
    try {
      if (_speech.isListening) {
        _speech.stop();
      }
    } catch (_) {}
    if (transcript.isNotEmpty) {
      _events.add(SpeechEnded(encodeTranscript(transcript, alts)));
    }
  }
}
