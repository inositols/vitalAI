/// Spoken command categories for VitalAI's Ana-style hands-free
/// **Drugs & Health Conditions** voice companion.
enum DrugHealthCommandType {
  /// Look up or explain a drug or health condition (e.g. "metformin", "what is malaria?").
  lookup,

  /// Side effects / adverse effects of the current or named drug.
  sideEffects,

  /// Indications / clinical uses of the current or named drug.
  uses,

  /// Drug-drug / food interactions and warnings.
  interactions,

  /// Contraindications / when not to use.
  contraindications,

  /// Mechanism of action / pathophysiology.
  mechanism,

  /// Symptoms / clinical signs of the current or named condition.
  symptoms,

  /// Treatment / management of the current or named condition.
  treatment,

  /// Repeat the previous spoken explanation.
  repeat,

  /// Spell out the current drug or health condition letter-by-letter.
  spellIt,

  /// Read the next section / more detail of the last answer.
  more,

  /// Spoken spelling input (e.g. "M, E, T, F, O, R, M, I, N" or "double L").
  spelledInput,

  /// Enter multi-pause letter-by-letter spelling mode ("let me spell it").
  enterSpellMode,

  /// Interrupt speaking immediately.
  stop,

  /// Reject the last recognition and try the next-best sounding alternative.
  wrongWord,
}

/// Parsed result of a single spoken or typed utterance.
class DrugHealthUtterance {
  final DrugHealthCommandType type;
  final String? target;
  final String rawText;

  const DrugHealthUtterance({
    required this.type,
    required this.rawText,
    this.target,
  });

  /// Converts the parsed utterance into a clear query for the AI / evidence engine.
  /// Uses [currentSubject] when the user speaks a short follow-up like "side effects".
  String? toClinicalQuery({String? currentSubject}) {
    final subject = (target != null && target!.trim().isNotEmpty)
        ? target!.trim()
        : (currentSubject != null && currentSubject.trim().isNotEmpty)
            ? currentSubject.trim()
            : null;

    switch (type) {
      case DrugHealthCommandType.lookup:
      case DrugHealthCommandType.spelledInput:
        return subject;
      case DrugHealthCommandType.sideEffects:
        return subject != null
            ? 'What are the side effects of $subject?'
            : null;
      case DrugHealthCommandType.uses:
        return subject != null ? 'What is $subject used for?' : null;
      case DrugHealthCommandType.interactions:
        return subject != null
            ? 'What are the drug interactions and warnings for $subject?'
            : null;
      case DrugHealthCommandType.contraindications:
        return subject != null
            ? 'What are the contraindications for $subject?'
            : null;
      case DrugHealthCommandType.mechanism:
        return subject != null
            ? 'What is the mechanism of action of $subject?'
            : null;
      case DrugHealthCommandType.symptoms:
        return subject != null
            ? 'What are the symptoms of $subject?'
            : null;
      case DrugHealthCommandType.treatment:
        return subject != null
            ? 'What is the treatment and management for $subject?'
            : null;
      case DrugHealthCommandType.repeat:
      case DrugHealthCommandType.spellIt:
      case DrugHealthCommandType.more:
      case DrugHealthCommandType.enterSpellMode:
      case DrugHealthCommandType.stop:
      case DrugHealthCommandType.wrongWord:
        return null;
    }
  }
}

/// Ana-inspired spoken grammar, letter-by-letter spelling parser, and speech chunker
/// specialized exclusively for **drugs/medications** and **health conditions**.
class DrugHealthGrammar {
  const DrugHealthGrammar._();

  static const Map<String, String> _letterNameMap = {
    'a': 'a',
    'ay': 'a',
    'eh': 'a',
    'b': 'b',
    'be': 'b',
    'bee': 'b',
    'c': 'c',
    'see': 'c',
    'sea': 'c',
    'cee': 'c',
    'd': 'd',
    'dee': 'd',
    'e': 'e',
    'ee': 'e',
    'f': 'f',
    'ef': 'f',
    'eff': 'f',
    'g': 'g',
    'gee': 'g',
    'ji': 'g',
    'h': 'h',
    'aitch': 'h',
    'each': 'h',
    'i': 'i',
    'eye': 'i',
    'aye': 'i',
    'j': 'j',
    'jay': 'j',
    'k': 'k',
    'kay': 'k',
    'okay': 'k',
    'l': 'l',
    'el': 'l',
    'ell': 'l',
    'm': 'm',
    'em': 'm',
    'n': 'n',
    'en': 'n',
    'o': 'o',
    'oh': 'o',
    'owe': 'o',
    'p': 'p',
    'pea': 'p',
    'pee': 'p',
    'q': 'q',
    'cue': 'q',
    'queue': 'q',
    'kew': 'q',
    'r': 'r',
    'are': 'r',
    'ar': 'r',
    's': 's',
    'es': 's',
    'ess': 's',
    't': 't',
    'tea': 't',
    'tee': 't',
    'u': 'u',
    'you': 'u',
    'yu': 'u',
    'v': 'v',
    'vee': 'v',
    'w': 'w',
    'doubleyou': 'w',
    'doubleu': 'w',
    'x': 'x',
    'ex': 'x',
    'y': 'y',
    'why': 'y',
    'wye': 'y',
    'z': 'z',
    'zee': 'z',
    'zed': 'z',
  };

  /// Parses an utterance into a [DrugHealthUtterance].
  /// Supports escaping command words by prefixing with `"define "` (e.g. `"define stop"`).
  static DrugHealthUtterance parse(String rawInput) {
    final raw = rawInput.trim();
    if (raw.isEmpty) {
      return DrugHealthUtterance(type: DrugHealthCommandType.lookup, rawText: raw);
    }

    final normalized = raw
        .toLowerCase()
        .replaceAll(RegExp(r'[?.!]+$'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    // 0. Explicit escape hatch: "define <word>" always looks up the word literally.
    final defineMatch = RegExp(r'^define\s+(.+)$').firstMatch(normalized);
    if (defineMatch != null) {
      return DrugHealthUtterance(
        type: DrugHealthCommandType.lookup,
        target: defineMatch.group(1)!.trim(),
        rawText: raw,
      );
    }

    // 1. Playback / interruption controls
    if (RegExp(r'^(stop|quiet|shut up|be quiet|silence|hold on|pause)$')
        .hasMatch(normalized)) {
      return DrugHealthUtterance(type: DrugHealthCommandType.stop, rawText: raw);
    }

    if (RegExp(r'^(no|nope|wrong|wrong word|not that|not quite|that was wrong)$')
        .hasMatch(normalized)) {
      return DrugHealthUtterance(
          type: DrugHealthCommandType.wrongWord, rawText: raw);
    }

    if (RegExp(
            r'^(say that again|repeat|repeat that|again|pardon|come again|read that again)$')
        .hasMatch(normalized)) {
      return DrugHealthUtterance(
          type: DrugHealthCommandType.repeat, rawText: raw);
    }

    if (RegExp(r'^(spell it|how do you spell it|how is it spelled|spell that|spell)$')
        .hasMatch(normalized)) {
      return DrugHealthUtterance(
          type: DrugHealthCommandType.spellIt, rawText: raw);
    }

    if (RegExp(
            r'^(let me spell it|let me spell|i want to spell it|i will spell it|spell a word|spelling mode)$')
        .hasMatch(normalized)) {
      return DrugHealthUtterance(
          type: DrugHealthCommandType.enterSpellMode, rawText: raw);
    }

    if (RegExp(
            r'^(more|tell me more|another detail|next|continue|go on|keep going|more details|read more)$')
        .hasMatch(normalized)) {
      return DrugHealthUtterance(type: DrugHealthCommandType.more, rawText: raw);
    }

    // 2. Spoken letter-by-letter spelling (e.g. "E, N, T, H, R, A, double L, E, D")
    final spelled = parseSpelledLetters(raw);
    if (spelled != null) {
      return DrugHealthUtterance(
        type: DrugHealthCommandType.spelledInput,
        target: spelled,
        rawText: raw,
      );
    }

    // 3. Domain follow-up commands (with optional explicit drug/condition target)
    final cmdPatterns = <(DrugHealthCommandType, List<RegExp>)>[
      (
        DrugHealthCommandType.sideEffects,
        [
          RegExp(r'^(?:side effects|adverse effects)(?:\s+(?:of|for)\s+(.+))?$'),
          RegExp(r'^what are the (?:side|adverse) effects(?:\s+(?:of|for)\s+(.+))?$'),
        ],
      ),
      (
        DrugHealthCommandType.uses,
        [
          RegExp(r'^(?:uses|indications|what is it used for|used for)(?:\s+(?:of|for)\s+(.+))?$'),
          RegExp(r'^what is (.+) used for$'),
        ],
      ),
      (
        DrugHealthCommandType.interactions,
        [
          RegExp(r'^(?:interactions|drug interactions)(?:\s+(?:of|for|with)\s+(.+))?$'),
          RegExp(r'^what interacts with (.+)$'),
        ],
      ),
      (
        DrugHealthCommandType.contraindications,
        [
          RegExp(r'^(?:contraindications|warnings)(?:\s+(?:of|for)\s+(.+))?$'),
          RegExp(r'^when (?:not to|should i not) (?:use|take)(?:\s+(.+))?$'),
        ],
      ),
      (
        DrugHealthCommandType.mechanism,
        [
          RegExp(r'^(?:mechanism|mechanism of action|mode of action)(?:\s+(?:of|for)\s+(.+))?$'),
          RegExp(r'^how does (?:it|(.+)) work$'),
        ],
      ),
      (
        DrugHealthCommandType.symptoms,
        [
          RegExp(r'^(?:symptoms|signs|signs and symptoms)(?:\s+(?:of|for)\s+(.+))?$'),
          RegExp(r'^what are the (?:symptoms|signs)(?:\s+(?:of|for)\s+(.+))?$'),
        ],
      ),
      (
        DrugHealthCommandType.treatment,
        [
          RegExp(r'^(?:treatment|management)(?:\s+(?:of|for)\s+(.+))?$'),
          RegExp(r'^how is (?:it|(.+)) treated$'),
        ],
      ),
    ];

    for (final (type, patterns) in cmdPatterns) {
      for (final pattern in patterns) {
        final m = pattern.firstMatch(normalized);
        if (m != null) {
          final target = m.groupCount >= 1 ? m.group(1)?.trim() : null;
          return DrugHealthUtterance(
            type: type,
            target: (target == null || target == 'it') ? null : target,
            rawText: raw,
          );
        }
      }
    }

    // 4. Natural lookup wrappers: "what is metformin", "metformin meaning", "what does X mean"
    final whatIs = RegExp(
      r'^(?:what is|what are|what does|meaning of|explain|tell me about|look up)\s+(.+?)(?:\s+mean|\s+meaning)?$',
    ).firstMatch(normalized);
    if (whatIs != null) {
      final target = whatIs.group(1)!.trim();
      if (target.isNotEmpty) {
        return DrugHealthUtterance(
          type: DrugHealthCommandType.lookup,
          target: target,
          rawText: raw,
        );
      }
    }

    final trailingMeaning =
        RegExp(r'^(.+?)\s+meaning$').firstMatch(normalized);
    if (trailingMeaning != null) {
      return DrugHealthUtterance(
        type: DrugHealthCommandType.lookup,
        target: trailingMeaning.group(1)!.trim(),
        rawText: raw,
      );
    }

    // 5. Bare word / drug / condition or full sentence
    return DrugHealthUtterance(
      type: DrugHealthCommandType.lookup,
      target: raw,
      rawText: raw,
    );
  }

  /// Parses spoken letter-by-letter spelling into a single word.
  ///
  /// Examples:
  /// - `"E, N, T, H, R, A, double L, E, D"` → `"enthralled"`
  /// - `"M E T F O R M I N"` → `"metformin"`
  /// - `"A, M, O, X, I, C, I, double L, I, N"` → `"amoxicillin"`
  ///
  /// Returns `null` when the input looks like a normal word/sentence rather than spelling.
  static String? parseSpelledLetters(String input) {
    final cleaned = input
        .toLowerCase()
        .replaceAll(RegExp(r'[,.\-–—;/]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) return null;

    // Strip optional intro like "spelled" or "it is spelled"
    final body = cleaned
        .replaceFirst(RegExp(r'^(?:it is |it\x27s )?(?:spelled|spelt)\s+'), '')
        .trim();

    final tokens = body.split(' ').where((t) => t.isNotEmpty).toList();
    if (tokens.length < 3) return null;

    final out = StringBuffer();
    int i = 0;
    int literalSingleCount = 0;
    bool sawMultiplier = false;

    while (i < tokens.length) {
      final token = tokens[i];

      // Handle "double u" / "double you" as letter 'w'
      if (token == 'double' && i + 1 < tokens.length) {
        final next = tokens[i + 1];
        if (next == 'u' || next == 'you') {
          out.write('w');
          literalSingleCount++;
          i += 2;
          continue;
        }
        final repeated = _letterNameMap[next];
        if (repeated == null) return null;
        out.write(repeated * 2);
        sawMultiplier = true;
        literalSingleCount += 2;
        i += 2;
        continue;
      }

      // Handle "triple <letter>"
      if (token == 'triple' && i + 1 < tokens.length) {
        final repeated = _letterNameMap[tokens[i + 1]];
        if (repeated == null) return null;
        out.write(repeated * 3);
        sawMultiplier = true;
        literalSingleCount += 3;
        i += 2;
        continue;
      }

      final letter = _letterNameMap[token];
      if (letter == null) return null;
      if (token.length == 1) literalSingleCount++;
      out.write(letter);
      i++;
    }

    final result = out.toString();
    // Guard against normal short English sentences made purely of homophones
    // like "are you okay" (zero 1-char tokens and no multiplier).
    if (result.length < 3) return null;
    if (literalSingleCount < 2 && !sawMultiplier) return null;
    return result;
  }

  /// Extracts a clean short subject name for follow-ups & spelling.
  /// e.g. `"What are the side effects of metformin?"` → `"metformin"`.
  static String? extractSubject(DrugHealthUtterance utterance) {
    final t = utterance.target?.trim();
    if (t == null || t.isEmpty) return null;
    final words = t.split(RegExp(r'\s+'));
    if (words.length <= 3) {
      return t.replaceAll(RegExp(r'[?.!,]+$'), '').trim();
    }
    return null;
  }

  /// Formats a word for clear letter-by-letter TTS readout.
  /// e.g. `"metformin"` → `"M, E, T, F, O, R, M, I, N."`
  static String spellOutForSpeech(String word) {
    final clean = word.replaceAll(RegExp(r'[^a-zA-Z0-9\s-]'), '').trim();
    if (clean.isEmpty) return '';
    final letters = clean
        .split('')
        .where((ch) => ch.trim().isNotEmpty)
        .map((ch) => ch == '-' ? 'dash' : ch.toUpperCase())
        .toList();
    return '${letters.join(', ')}.';
  }

  /// Splits a markdown/plain explanation into bite-sized spoken chunks so the
  /// hands-free companion speaks concisely and advances on `"more"` / `"next"`.
  static List<String> splitIntoSpokenChunks(String rawText) {
    final text = rawText
        .replaceAll(RegExp(r'```(?:json)?[\s\S]*?```', multiLine: true), '')
        .trim();
    if (text.isEmpty) return const [];

    final paragraphs = text
        .split(RegExp(r'\n{2,}'))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();

    if (paragraphs.length <= 1) {
      return [text];
    }

    // Group short intro + first point together so the first readout is substantive
    // without dumping an entire long monograph at once.
    final chunks = <String>[];
    final first = paragraphs.first;
    if (first.length < 110 && paragraphs.length >= 2) {
      chunks.add('$first\n\n${paragraphs[1]}');
      chunks.addAll(paragraphs.skip(2));
    } else {
      chunks.addAll(paragraphs);
    }
    return chunks;
  }
}
