import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../../../../core/di/injection.dart';
import '../../../../core/genui/genui_renderer.dart';
import '../../../../core/services/ai_audio_service.dart';
import '../../../../core/services/ai_service.dart';
import '../../../../core/theme/design_tokens.dart';
import '../../../../core/widgets/app_brand_logo.dart';
import '../../../ai_assistant/data/models/chat_message.dart';
import '../../../settings/presentation/bloc/settings_bloc.dart';
import '../../../settings/presentation/bloc/settings_event.dart';
import '../../../settings/presentation/widgets/api_key_dialog.dart';
import '../../data/drug_health_grammar.dart';

enum _CompanionPhase {
  idle,
  listening,
  thinking,
  speaking,
}

/// Ana-inspired hands-free voice companion strictly for **drugs and health conditions**.
///
/// Supports:
/// - Hands-free continuous loop: listen → look up → speak out loud → return to listening
/// - Spoken commands (`"side effects"`, `"interactions"`, `"uses"`, `"mechanism"`,
///   `"contraindications"`, `"symptoms"`, `"treatment"`, `"spell it"`, `"say that again"`,
///   `"more"`, `"no"`, `"stop"`, `"let me spell it"`, `"define <word>"`)
/// - Letter-by-letter spelling (`"M, E, T, F, O, R, M, I, N"`, `"double L"`)
/// - Silent search/spell typing bar (magnifying glass): typed queries display without
///   auto-reading aloud; tap the speaker icon on any card to hear it
/// - Device TTS voice picker (talking-head icon), preferring natural/enhanced English voices
class VoiceAiPage extends StatefulWidget {
  final AiService? aiServiceOverride;

  const VoiceAiPage({
    super.key,
    this.aiServiceOverride,
  });

  @override
  State<VoiceAiPage> createState() => _VoiceAiPageState();
}

class _VoiceAiPageState extends State<VoiceAiPage> {
  final TextEditingController _textController = TextEditingController();
  final FocusNode _inputFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final List<ChatMessage> _messages = [];

  stt.SpeechToText? _speech;
  bool _speechAvailable = false;
  bool _handsFreeEnabled = true;
  bool _isSpellMode = false;
  bool _interruptedDuringSpeech = false;
  bool _isDisposed = false;

  _CompanionPhase _phase = _CompanionPhase.idle;
  String _currentTranscript = '';
  String _spellBuffer = '';
  String? _voiceErrorMessage;
  String? _lastFailedPrompt;

  // Companion conversational state (Ana-style)
  String? _currentSubject;
  String? _lastSpokenText;
  String? _speakingMessageId;
  List<String> _remainingChunks = const [];
  List<String> _lastSpeechAlternates = const [];
  int _lastAlternateIndex = 0;

  Timer? _silenceTimer;

  static const List<String> _examplePrompts = [
    'Explain metformin mechanism and side effects',
    'What are the symptoms of hypertension?',
    'Compare lisinopril vs losartan',
    'Warfarin drug interactions and warnings',
  ];

  AiService get _aiService =>
      widget.aiServiceOverride ?? locator<AiService>();

  AiAudioService? get _audioService =>
      locator.isRegistered<AiAudioService>() ? locator<AiAudioService>() : null;

  @override
  void initState() {
    super.initState();
    _initSpeech();
  }

  Future<void> _initSpeech() async {
    try {
      _speech = stt.SpeechToText();
      final available = await _speech!.initialize(
        onStatus: (status) {
          if (_isDisposed) return;
          if ((status == 'done' || status == 'notListening') &&
              _phase == _CompanionPhase.listening &&
              _currentTranscript.trim().isNotEmpty) {
            _handleSpeechFinished();
          }
        },
        onError: (err) {
          if (!mounted) return;
          setState(() {
            _voiceErrorMessage =
                'Voice error (${err.errorMsg}). Check microphone permission or spell/type below.';
            if (_phase == _CompanionPhase.listening) {
              _phase = _CompanionPhase.idle;
            }
          });
        },
      );
      if (mounted) {
        setState(() => _speechAvailable = available);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _speechAvailable = false;
          _voiceErrorMessage =
              'Speech recognition could not be initialized on this device. You can still spell or type below.';
        });
      }
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _silenceTimer?.cancel();
    _speech?.stop();
    try {
      _audioService?.stop();
    } catch (_) {}
    _textController.dispose();
    _inputFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Voice listening & hands-free loop
  // ---------------------------------------------------------------------------

  Future<void> _startListening({bool keepSpellBuffer = false}) async {
    if (_isDisposed) return;
    _silenceTimer?.cancel();
    await _stopSpeakingQuietly();

    if (!mounted) return;
    setState(() {
      _currentTranscript = '';
      if (!keepSpellBuffer) {
        _spellBuffer = '';
        _isSpellMode = false;
      }
      _voiceErrorMessage = null;
      _phase = _CompanionPhase.listening;
    });

    if (!_speechAvailable) {
      await _initSpeech();
    }

    if (!_speechAvailable || _speech == null) {
      if (mounted) {
        setState(() {
          _phase = _CompanionPhase.idle;
          _voiceErrorMessage =
              'Microphone speech recognition is unavailable or permission was denied. Check mic access or spell/type below.';
        });
      }
      return;
    }

    try {
      await _speech!.listen(
        onResult: (result) {
          if (!mounted || _phase != _CompanionPhase.listening) return;

          final alternates = result.alternates
              .map((a) => a.recognizedWords.trim())
              .where((w) => w.isNotEmpty)
              .toList();

          setState(() {
            _currentTranscript = result.recognizedWords;
            if (alternates.isNotEmpty) {
              _lastSpeechAlternates = alternates;
            }
          });

          if (result.finalResult) {
            _handleSpeechFinished();
            return;
          }

          _silenceTimer?.cancel();
          final waitMs = _isSpellMode ? 2800 : 1500;
          _silenceTimer = Timer(Duration(milliseconds: waitMs), () {
            if (mounted &&
                _phase == _CompanionPhase.listening &&
                _currentTranscript.trim().isNotEmpty) {
              _handleSpeechFinished();
            }
          });
        },
        listenOptions: stt.SpeechListenOptions(
          listenMode: _isSpellMode
              ? stt.ListenMode.dictation
              : stt.ListenMode.confirmation,
          partialResults: true,
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _phase = _CompanionPhase.idle;
          _voiceErrorMessage =
              'Could not start voice note ($e). Check microphone permission or type below.';
        });
      }
    }
  }

  Future<void> _stopListeningAndIdle() async {
    _silenceTimer?.cancel();
    try {
      await _speech?.stop();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _phase = _CompanionPhase.idle;
        _currentTranscript = '';
        _isSpellMode = false;
        _spellBuffer = '';
      });
    }
  }

  Future<void> _handleSpeechFinished() async {
    _silenceTimer?.cancel();
    try {
      await _speech?.stop();
    } catch (_) {}

    final chunk = _currentTranscript.trim();
    if (!mounted) return;
    setState(() {
      _currentTranscript = '';
    });

    if (chunk.isEmpty) {
      setState(() => _phase = _CompanionPhase.idle);
      return;
    }

    // If in multi-pause spelling mode, collect letters across pauses
    if (_isSpellMode) {
      final lower = chunk.toLowerCase().trim();
      final isDonePhrase = RegExp(
        r'^(done|finish|finished|look it up|search|that is it|that\x27s it|stop)$',
      ).hasMatch(lower);

      if (lower == 'cancel' || lower == 'never mind') {
        setState(() {
          _isSpellMode = false;
          _spellBuffer = '';
          _phase = _CompanionPhase.idle;
        });
        return;
      }

      if (!isDonePhrase) {
        _spellBuffer = _spellBuffer.isEmpty ? chunk : '$_spellBuffer $chunk';
        final maybeWord = DrugHealthGrammar.parseSpelledLetters(_spellBuffer);
        if (maybeWord != null && maybeWord.length >= 3) {
          // Wait briefly for user to continue spelling or say "done"
          await _startListening(keepSpellBuffer: true);
          return;
        }
        await _startListening(keepSpellBuffer: true);
        return;
      }

      final combined = _spellBuffer.trim();
      setState(() {
        _isSpellMode = false;
        _spellBuffer = '';
      });
      if (combined.isEmpty) {
        await _resumeHandsFreeIfEnabled();
        return;
      }
      final parsedWord =
          DrugHealthGrammar.parseSpelledLetters(combined) ?? combined;
      _lastAlternateIndex = 0;
      await _processUtterance(parsedWord, fromVoice: true, speakReply: true);
      return;
    }

    _lastAlternateIndex = 0;
    await _processUtterance(chunk, fromVoice: true, speakReply: true);
  }

  Future<void> _stopSpeakingQuietly() async {
    _interruptedDuringSpeech = true;
    try {
      await _audioService?.stop();
    } catch (_) {}
    if (mounted) {
      setState(() => _speakingMessageId = null);
    }
  }

  Future<void> _interruptSpeakingAndListen() async {
    await _stopSpeakingQuietly();
    if (_handsFreeEnabled) {
      await _startListening();
    } else if (mounted) {
      setState(() => _phase = _CompanionPhase.idle);
    }
  }

  Future<void> _resumeHandsFreeIfEnabled() async {
    if (_isDisposed || !mounted) return;
    if (_handsFreeEnabled && !_interruptedDuringSpeech) {
      // Brief pause so TTS audio tail fades before reopening mic
      await Future<void>.delayed(const Duration(milliseconds: 280));
      if (!_isDisposed && mounted && _phase != _CompanionPhase.thinking) {
        await _startListening();
      }
    } else {
      setState(() => _phase = _CompanionPhase.idle);
    }
  }

  // ---------------------------------------------------------------------------
  // Ana-style command handling (voice & silent typed queries)
  // ---------------------------------------------------------------------------

  Future<void> _processUtterance(
    String rawInput, {
    required bool fromVoice,
    required bool speakReply,
  }) async {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return;

    final utterance = DrugHealthGrammar.parse(trimmed);

    // 1. Playback / voice controls
    switch (utterance.type) {
      case DrugHealthCommandType.stop:
        await _stopSpeakingQuietly();
        if (mounted) setState(() => _phase = _CompanionPhase.idle);
        return;

      case DrugHealthCommandType.enterSpellMode:
        _addLocalExchange(
          userText: trimmed,
          aiText:
              'Go ahead and spell the drug or condition letter by letter. Say **"done"** when finished.',
          fromVoice: fromVoice,
          speakReply: speakReply,
        );
        if (fromVoice) {
          setState(() {
            _isSpellMode = true;
            _spellBuffer = '';
          });
          await _startListening(keepSpellBuffer: true);
        }
        return;

      case DrugHealthCommandType.repeat:
        final prev = _lastSpokenText;
        if (prev == null || prev.trim().isEmpty) {
          await _addLocalExchange(
            userText: trimmed,
            aiText: 'Nothing to repeat yet. Say or spell a drug or health condition.',
            fromVoice: fromVoice,
            speakReply: speakReply,
          );
        } else if (speakReply) {
          await _speakText('repeat_${DateTime.now().microsecondsSinceEpoch}', prev);
          await _resumeHandsFreeIfEnabled();
        } else {
          await _addLocalExchange(
            userText: trimmed,
            aiText: prev,
            fromVoice: fromVoice,
            speakReply: false,
          );
        }
        return;

      case DrugHealthCommandType.spellIt:
        final subj = _currentSubject;
        if (subj == null || subj.isEmpty) {
          await _addLocalExchange(
            userText: trimmed,
            aiText: 'Ask about a drug or health condition first, then say **"spell it"**.',
            fromVoice: fromVoice,
            speakReply: speakReply,
          );
        } else {
          final spelledOut = DrugHealthGrammar.spellOutForSpeech(subj);
          await _addLocalExchange(
            userText: trimmed,
            aiText: '**$subj** is spelled: $spelledOut',
            fromVoice: fromVoice,
            speakReply: speakReply,
            spokenOverride: '$subj is spelled. $spelledOut',
          );
        }
        return;

      case DrugHealthCommandType.more:
        if (_remainingChunks.isEmpty) {
          await _addLocalExchange(
            userText: trimmed,
            aiText: 'No more sections left. Ask for **side effects**, **interactions**, **uses**, or another drug/condition.',
            fromVoice: fromVoice,
            speakReply: speakReply,
          );
        } else {
          final nextChunk = _remainingChunks.first;
          _remainingChunks = _remainingChunks.sublist(1);
          await _addLocalExchange(
            userText: trimmed,
            aiText: nextChunk,
            fromVoice: fromVoice,
            speakReply: speakReply,
          );
        }
        return;

      case DrugHealthCommandType.wrongWord:
        await _handleWrongWord(speakReply: speakReply);
        return;

      case DrugHealthCommandType.lookup:
      case DrugHealthCommandType.spelledInput:
      case DrugHealthCommandType.sideEffects:
      case DrugHealthCommandType.uses:
      case DrugHealthCommandType.interactions:
      case DrugHealthCommandType.contraindications:
      case DrugHealthCommandType.mechanism:
      case DrugHealthCommandType.symptoms:
      case DrugHealthCommandType.treatment:
        break;
    }

    // 2. Resolve clinical query (using _currentSubject for follow-ups like "side effects")
    final query = utterance.toClinicalQuery(currentSubject: _currentSubject);
    if (query == null || query.trim().isEmpty) {
      await _addLocalExchange(
        userText: trimmed,
        aiText:
            'Which drug or health condition? Say or spell the name first (for example, *"metformin"* or *"malaria"*).',
        fromVoice: fromVoice,
        speakReply: speakReply,
      );
      return;
    }

    final newSubject = DrugHealthGrammar.extractSubject(utterance);
    if (newSubject != null && newSubject.isNotEmpty) {
      _currentSubject = newSubject;
    }

    final displayUserText = utterance.type == DrugHealthCommandType.spelledInput
        ? '${utterance.target} (spelled)'
        : trimmed;

    await _sendPrompt(
      query,
      displayUserText: displayUserText,
      fromVoice: fromVoice,
      speakReply: speakReply,
    );
  }

  Future<void> _handleWrongWord({required bool speakReply}) async {
    final nextIdx = _lastAlternateIndex + 1;
    if (nextIdx < _lastSpeechAlternates.length) {
      _lastAlternateIndex = nextIdx;
      final candidate = _lastSpeechAlternates[nextIdx];
      await _processUtterance(
        candidate,
        fromVoice: true,
        speakReply: speakReply,
      );
      return;
    }
    await _addLocalExchange(
      userText: 'No',
      aiText: 'Sorry about that. Say **"let me spell it"** or tap the search bar to spell the exact name.',
      fromVoice: true,
      speakReply: speakReply,
    );
  }

  Future<void> _addLocalExchange({
    required String userText,
    required String aiText,
    required bool fromVoice,
    required bool speakReply,
    String? spokenOverride,
  }) async {
    final msgId = 'a_${DateTime.now().microsecondsSinceEpoch}';
    setState(() {
      _messages.add(
        ChatMessage(
          id: 'u_${DateTime.now().microsecondsSinceEpoch}',
          conversationId: 'voice_drug_health',
          sender: 'user',
          content: userText,
          timestamp: DateTime.now(),
          status: fromVoice ? 'voice' : 'typed',
        ),
      );
      _messages.add(
        ChatMessage(
          id: msgId,
          conversationId: 'voice_drug_health',
          sender: 'ai',
          content: aiText,
          timestamp: DateTime.now(),
        ),
      );
      _lastSpokenText = spokenOverride ?? aiText;
    });
    _scrollToBottom();

    if (speakReply) {
      await _speakText(msgId, spokenOverride ?? aiText);
      await _resumeHandsFreeIfEnabled();
    } else if (mounted) {
      setState(() => _phase = _CompanionPhase.idle);
    }
  }

  Future<void> _sendPrompt(
    String rawPrompt, {
    String? displayUserText,
    bool fromVoice = false,
    bool speakReply = false,
  }) async {
    final trimmed = rawPrompt.trim();
    if (trimmed.isEmpty || _phase == _CompanionPhase.thinking) return;

    final priorHistory = List<ChatMessage>.from(_messages);
    final userMsg = ChatMessage(
      id: 'u_${DateTime.now().microsecondsSinceEpoch}',
      conversationId: 'voice_drug_health',
      sender: 'user',
      content: displayUserText ?? trimmed,
      timestamp: DateTime.now(),
      status: fromVoice ? 'voice' : 'typed',
    );

    setState(() {
      _messages.add(userMsg);
      _phase = _CompanionPhase.thinking;
      _lastFailedPrompt = null;
      _voiceErrorMessage = null;
    });
    _scrollToBottom();

    try {
      final reply = await _aiService.askAssistant(
        trimmed,
        history: priorHistory,
        drugsAndConditionsOnly: true,
        skipConsentForNonPhi: true,
      );

      if (!mounted) return;
      final aiMsgId = 'a_${DateTime.now().microsecondsSinceEpoch}';
      final chunks = DrugHealthGrammar.splitIntoSpokenChunks(reply);
      final spokenFirst = chunks.isNotEmpty ? chunks.first : reply;
      _remainingChunks = chunks.length > 1 ? chunks.sublist(1) : const [];
      _lastSpokenText = spokenFirst;

      setState(() {
        _messages.add(
          ChatMessage(
            id: aiMsgId,
            conversationId: 'voice_drug_health',
            sender: 'ai',
            content: reply,
            timestamp: DateTime.now(),
          ),
        );
        _phase = _CompanionPhase.idle;
      });
      _scrollToBottom();

      // Ana rule: voice queries speak aloud & return to listening; typed queries stay silent!
      if (speakReply) {
        await _speakText(aiMsgId, spokenFirst);
        await _resumeHandsFreeIfEnabled();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _CompanionPhase.idle;
        _lastFailedPrompt = trimmed;
        _messages.add(
          ChatMessage(
            id: 'e_${DateTime.now().microsecondsSinceEpoch}',
            conversationId: 'voice_drug_health',
            sender: 'ai',
            content:
                'Unable to get a response right now. Tap retry or check your connection / API key.',
            timestamp: DateTime.now(),
            status: 'error',
          ),
        );
      });
      _scrollToBottom();
    }
  }

  Future<void> _speakText(String messageId, String text) async {
    final audio = _audioService;
    if (audio == null || !mounted) return;
    _interruptedDuringSpeech = false;
    setState(() {
      _phase = _CompanionPhase.speaking;
      _speakingMessageId = messageId;
    });
    try {
      await audio.speakAndWait(messageId: messageId, rawText: text);
    } catch (_) {
      // Safe fallback
    } finally {
      if (mounted) {
        setState(() {
          _speakingMessageId = null;
          if (_phase == _CompanionPhase.speaking) {
            _phase = _CompanionPhase.idle;
          }
        });
      }
    }
  }

  void _submitTyped() {
    final text = _textController.text.trim();
    if (text.isEmpty) return;
    _textController.clear();
    // Ana behavior: typed entries are shown silently without auto-reading aloud
    _processUtterance(text, fromVoice: false, speakReply: false);
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _toggleSpeakMessage(String messageId, String text) async {
    final audio = _audioService;
    if (audio == null) return;
    if (_speakingMessageId == messageId) {
      await _stopSpeakingQuietly();
      if (mounted) setState(() => _phase = _CompanionPhase.idle);
    } else {
      await _speakText(messageId, text);
    }
  }

  Future<void> _openVoicePicker() async {
    final audio = _audioService;
    if (audio == null) return;

    final voices = await audio.getAvailableVoices(englishOnly: true);
    if (!mounted) return;
    final current = audio.selectedVoice;

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        if (voices.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'No English TTS voices were returned by this device. Check system Text-to-Speech settings.',
            ),
          );
        }
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Text(
                  'Choose Voice',
                  style: AppTypography.titleSmall(color: AppColors.secondary),
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: voices.length,
                  itemBuilder: (itemCtx, idx) {
                    final v = voices[idx];
                    final selected = current?.id == v.id;
                    return ListTile(
                      leading: Icon(
                        v.isEnhancedOrNatural
                            ? Icons.auto_awesome_rounded
                            : Icons.record_voice_over_rounded,
                        color: v.isEnhancedOrNatural
                            ? AppColors.primary
                            : Colors.grey,
                      ),
                      title: Text(v.displayName),
                      subtitle: Text(
                        v.isEnhancedOrNatural
                            ? '${v.locale} • Natural/Enhanced'
                            : v.locale,
                      ),
                      trailing: selected
                          ? const Icon(Icons.check_rounded, color: AppColors.primary)
                          : null,
                      onTap: () async {
                        await audio.setVoice(v);
                        if (ctx.mounted) Navigator.of(ctx).pop();
                        await _speakText(
                          'voice_preview',
                          'Ready to look up drugs and health conditions.',
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _openApiKeyDialog(BuildContext context) {
    final currentKey = context.read<SettingsBloc>().state.apiKey;
    showDialog(
      context: context,
      builder: (_) => ApiKeyDialog(
        currentApiKey: currentKey,
        onSave: (newKey) {
          context.read<SettingsBloc>().add(ApiKeyUpdated(newKey));
        },
      ),
    );
  }

  void _resetChat() {
    _stopSpeakingQuietly();
    _silenceTimer?.cancel();
    _speech?.stop();
    setState(() {
      _messages.clear();
      _currentSubject = null;
      _lastSpokenText = null;
      _remainingChunks = const [];
      _lastSpeechAlternates = const [];
      _lastAlternateIndex = 0;
      _lastFailedPrompt = null;
      _voiceErrorMessage = null;
      _isSpellMode = false;
      _spellBuffer = '';
      _phase = _CompanionPhase.idle;
      _textController.clear();
    });
  }

  void _handleMicTap() {
    switch (_phase) {
      case _CompanionPhase.listening:
        _stopListeningAndIdle();
        break;
      case _CompanionPhase.speaking:
        _interruptSpeakingAndListen();
        break;
      case _CompanionPhase.idle:
        _startListening();
        break;
      case _CompanionPhase.thinking:
        break;
    }
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
      appBar: AppBar(
        backgroundColor: isDark ? AppColors.darkBackground : AppColors.lightBackground,
        elevation: 0,
        title: Row(
          children: [
            const AppBrandLogo(size: 32),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'VitalAI',
                    style: AppTypography.titleSmall(
                      color: isDark ? Colors.white : AppColors.secondary,
                    ),
                  ),
                  Text(
                    'Drugs & Health Conditions',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _handsFreeEnabled ? 'Hands-free loop ON' : 'Hands-free loop OFF',
            icon: Icon(
              _handsFreeEnabled ? Icons.hearing_rounded : Icons.hearing_disabled_rounded,
              color: _handsFreeEnabled ? AppColors.primary : Colors.grey,
            ),
            onPressed: () {
              setState(() => _handsFreeEnabled = !_handsFreeEnabled);
            },
          ),
          IconButton(
            tooltip: 'Choose voice',
            icon: const Icon(Icons.record_voice_over_rounded),
            onPressed: _openVoicePicker,
          ),
          IconButton(
            tooltip: 'Search or spell',
            icon: const Icon(Icons.search_rounded),
            onPressed: () => _inputFocusNode.requestFocus(),
          ),
          if (_messages.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.refresh_rounded),
              tooltip: 'New session',
              onPressed: _resetChat,
            ),
          IconButton(
            icon: const Icon(Icons.key_rounded),
            tooltip: 'Configure API Key',
            onPressed: () => _openApiKeyDialog(context),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_phase != _CompanionPhase.idle || _voiceErrorMessage != null)
              _buildLiveStatusStrip(isDark),
            Expanded(
              child: _messages.isEmpty
                  ? _buildEmptyState(isDark)
                  : _buildChatThread(isDark),
            ),
            _buildComposer(isDark),
          ],
        ),
      ),
    );
  }

  Widget _buildLiveStatusStrip(bool isDark) {
    final isSpeaking = _phase == _CompanionPhase.speaking;
    final isListening = _phase == _CompanionPhase.listening;
    final isThinking = _phase == _CompanionPhase.thinking;

    final Color accent = _voiceErrorMessage != null
        ? AppColors.error
        : isSpeaking
            ? const Color(0xFF0D9488)
            : isListening
                ? AppColors.primary
                : const Color(0xFF64748B);

    final String label = _voiceErrorMessage != null
        ? _voiceErrorMessage!
        : isSpeaking
            ? 'Speaking aloud — tap here or say "stop" to interrupt'
            : isListening
                ? (_isSpellMode
                    ? 'Spelling mode: ${_spellBuffer.isEmpty ? "say letters, then \"done\"" : "$_spellBuffer $_currentTranscript"}'
                    : _currentTranscript.isEmpty
                        ? 'Listening for a drug, condition, or command...'
                        : _currentTranscript)
                : isThinking
                    ? 'Looking up drug & health evidence...'
                    : '';

    return InkWell(
      onTap: isSpeaking
          ? _interruptSpeakingAndListen
          : isListening
              ? _stopListeningAndIdle
              : null,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        color: accent.withValues(alpha: isDark ? 0.22 : 0.1),
        child: Row(
          children: [
            if (isThinking)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(
                _voiceErrorMessage != null
                    ? Icons.error_outline_rounded
                    : isSpeaking
                        ? Icons.volume_up_rounded
                        : Icons.graphic_eq_rounded,
                size: 18,
                color: accent,
              ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white : AppColors.secondary,
                ),
              ),
            ),
            if (_voiceErrorMessage != null)
              TextButton(
                onPressed: _startListening,
                child: const Text('Retry'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(bool isDark) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      child: Column(
        children: [
          const SizedBox(height: 12),
          GestureDetector(
            onTap: _handleMicTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              width: 128,
              height: 128,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: _phase == _CompanionPhase.listening
                      ? [const Color(0xFF0F766E), const Color(0xFF2DD4BF)]
                      : [AppColors.primary, const Color(0xFF14B8A6)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primary.withValues(
                      alpha: _phase == _CompanionPhase.listening ? 0.45 : 0.3,
                    ),
                    blurRadius: _phase == _CompanionPhase.listening ? 34 : 26,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Icon(
                _phase == _CompanionPhase.listening
                    ? Icons.graphic_eq_rounded
                    : Icons.mic_rounded,
                color: Colors.white,
                size: 56,
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            _phase == _CompanionPhase.listening
                ? 'Listening hands-free...'
                : 'Tap to record a voice note',
            style: AppTypography.titleMedium(
              color: isDark ? Colors.white : AppColors.secondary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Put your phone down and say a drug or health condition — '
            'VitalAI answers aloud and goes right back to listening. '
            'Or tap the search icon to spell/type silently.',
            textAlign: TextAlign.center,
            style: AppTypography.bodySmall(
              color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
            ),
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: const [
              _CommandChip('"side effects"'),
              _CommandChip('"interactions"'),
              _CommandChip('"spell it"'),
              _CommandChip('"say that again"'),
              _CommandChip('"more"'),
              _CommandChip('"let me spell it"'),
              _CommandChip('"no"'),
              _CommandChip('"stop"'),
            ],
          ),
          const SizedBox(height: 22),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkSurface : Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Try asking',
                  style: AppTypography.labelMedium(
                    color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                ..._examplePrompts.map(
                  (prompt) => InkWell(
                    onTap: () => _processUtterance(
                      prompt,
                      fromVoice: false,
                      speakReply: false,
                    ),
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        children: [
                          const Icon(Icons.mic_none_rounded, size: 18, color: AppColors.primary),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '"$prompt"',
                              style: AppTypography.bodySmall(
                                color: isDark ? Colors.white : AppColors.secondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChatThread(bool isDark) {
    final showLoader = _phase == _CompanionPhase.thinking;
    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      itemCount: _messages.length + (showLoader ? 1 : 0),
      itemBuilder: (ctx, idx) {
        if (idx == _messages.length) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.primary,
                    backgroundColor: AppColors.primary.withValues(alpha: 0.15),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  'Checking drug & health evidence...',
                  style: AppTypography.bodySmall(
                    color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                  ),
                ),
              ],
            ),
          );
        }

        final msg = _messages[idx];
        if (msg.isUser) {
          return Align(
            alignment: Alignment.centerRight,
            child: Container(
              margin: const EdgeInsets.only(bottom: 12, left: 48),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.subtleTealSurface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.subtleTealBorder),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (msg.status == 'voice') ...[
                    const Icon(Icons.graphic_eq_rounded, size: 15, color: AppColors.primary),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      msg.content,
                      style: AppTypography.bodyMedium(color: AppColors.secondary),
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        final isThisSpeaking = _speakingMessageId == msg.id;

        return Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 28,
                height: 28,
                margin: const EdgeInsets.only(top: 2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isDark ? AppColors.darkBorder : AppColors.subtleTealBorder,
                  ),
                ),
                child: ClipOval(
                  child: Image.asset(
                    'assets/images/vitalai_logo.png',
                    width: 28,
                    height: 28,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      color: AppColors.primary,
                      child: const Icon(Icons.medication_rounded, color: Colors.white, size: 15),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GenUiRenderer(
                      content: msg.content,
                      textStyle: AppTypography.bodyMedium(
                        color: isDark ? Colors.white : AppColors.secondary,
                      ),
                      onFollowUpAnswered: (questionId, answer) {
                        final answerText = answer is List
                            ? answer.join(', ')
                            : answer?.toString() ?? '';
                        if (answerText.trim().isNotEmpty) {
                          _processUtterance(
                            answerText.trim(),
                            fromVoice: false,
                            speakReply: false,
                          );
                        }
                      },
                      onActionTriggered: (action, params) {
                        final prompt = params?['prompt']?.toString().trim() ?? '';
                        if (prompt.isNotEmpty) {
                          _processUtterance(
                            prompt,
                            fromVoice: false,
                            speakReply: false,
                          );
                        }
                      },
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.copy_rounded, size: 16),
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Copy',
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: msg.content));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Copied response'),
                                duration: Duration(seconds: 1),
                              ),
                            );
                          },
                        ),
                        IconButton(
                          icon: Icon(
                            isThisSpeaking
                                ? Icons.stop_circle_outlined
                                : Icons.volume_up_rounded,
                            size: 18,
                            color: isThisSpeaking ? AppColors.primary : null,
                          ),
                          visualDensity: VisualDensity.compact,
                          tooltip: isThisSpeaking ? 'Stop reading' : 'Read aloud',
                          onPressed: () => _toggleSpeakMessage(msg.id, msg.content),
                        ),
                        if (msg.status == 'error' && _lastFailedPrompt != null)
                          TextButton.icon(
                            icon: const Icon(Icons.refresh_rounded, size: 16),
                            label: const Text('Retry'),
                            onPressed: () => _sendPrompt(
                              _lastFailedPrompt!,
                              speakReply: false,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildComposer(bool isDark) {
    final isActive = _phase == _CompanionPhase.listening ||
        _phase == _CompanionPhase.speaking;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : Colors.white,
        border: Border(
          top: BorderSide(
            color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
          ),
        ),
      ),
      child: Row(
        children: [
          GestureDetector(
            onTap: _handleMicTap,
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: isActive ? const Color(0xFF0F766E) : AppColors.primary,
                shape: BoxShape.circle,
              ),
              child: Icon(
                _phase == _CompanionPhase.speaking
                    ? Icons.stop_rounded
                    : _phase == _CompanionPhase.listening
                        ? Icons.graphic_eq_rounded
                        : Icons.mic_rounded,
                color: Colors.white,
                size: 22,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: _textController,
              focusNode: _inputFocusNode,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _submitTyped(),
              decoration: InputDecoration(
                hintText: _currentSubject != null
                    ? 'Spell a drug, word, or sentence... (current: $_currentSubject)'
                    : 'Spell a drug, word, or sentence...',
                hintStyle: const TextStyle(fontSize: 14, color: Color(0xFF94A3B8)),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.send_rounded, color: AppColors.primary),
            tooltip: 'Send',
            onPressed: _phase == _CompanionPhase.thinking ? null : _submitTyped,
          ),
        ],
      ),
    );
  }
}

class _CommandChip extends StatelessWidget {
  final String label;
  const _CommandChip(this.label);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.subtleTealBorder,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
          color: isDark ? Colors.white70 : AppColors.secondary,
        ),
      ),
    );
  }
}
