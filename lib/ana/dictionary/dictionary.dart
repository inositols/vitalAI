import 'package:sqflite/sqflite.dart';

import '../../core/clinical/services/clinical_evidence_service.dart';
import '../../core/clinical/services/clinical_scope_classifier.dart';
import '../../core/services/ai_service.dart';
import 'entry.dart';

/// Looks drugs and health conditions up in:
/// 1. Ana's optional offline SQLite `dictionary.db` (if built via `tool/setup.sh`)
/// 2. VitalAI's curated local `ClinicalEvidenceService` & built-in drug/condition index
/// 3. VitalAI's `AiService` (`drugsAndConditionsOnly: true`) when configured or online
class Dictionary {
  Dictionary(
    this._db, {
    this.aiService,
    this.evidenceService,
    this.scopeClassifier = const ClinicalScopeClassifier(),
  });

  static Future<Dictionary> open(
    String path, {
    AiService? aiService,
    ClinicalEvidenceService? evidenceService,
  }) async =>
      Dictionary(
        await openDatabase(path, readOnly: true),
        aiService: aiService,
        evidenceService: evidenceService,
      );

  /// Creates a VitalAI drug & condition dictionary without requiring `dictionary.db`.
  factory Dictionary.vitalAi({
    AiService? aiService,
    ClinicalEvidenceService? evidenceService,
  }) =>
      Dictionary(
        null,
        aiService: aiService,
        evidenceService: evidenceService,
      );

  final Database? _db;
  final AiService? aiService;
  final ClinicalEvidenceService? evidenceService;
  final ClinicalScopeClassifier scopeClassifier;

  static const List<String> _knownTerms = [
    'acetaminophen',
    'albuterol',
    'amlodipine',
    'amoxicillin',
    'anemia',
    'angina',
    'apixaban',
    'aspirin',
    'asthma',
    'atenolol',
    'atorvastatin',
    'atrial fibrillation',
    'azithromycin',
    'cefuroxime',
    'cephalexin',
    'ciprofloxacin',
    'clopidogrel',
    'copd',
    'dexamethasone',
    'diabetes',
    'doxycycline',
    'enalapril',
    'epinephrine',
    'escitalopram',
    'fluconazole',
    'furosemide',
    'gabapentin',
    'gastritis',
    'gerd',
    'heart failure',
    'hydrochlorothiazide',
    'hyperglycemia',
    'hyperlipidemia',
    'hypertension',
    'hypoglycemia',
    'hypothyroidism',
    'ibuprofen',
    'insulin',
    'levothyroxine',
    'lisinopril',
    'losartan',
    'malaria',
    'metformin',
    'metoprolol',
    'metronidazole',
    'migraine',
    'naproxen',
    'omeprazole',
    'ondansetron',
    'pantoprazole',
    'paracetamol',
    'pneumonia',
    'prednisone',
    'preeclampsia',
    'rivaroxaban',
    'salbutamol',
    'sepsis',
    'sertraline',
    'simvastatin',
    'spironolactone',
    'stroke',
    'tuberculosis',
    'typhoid',
    'urinary tract infection',
    'warfarin',
  ];

  static String _keyOf(String word) =>
      word.toLowerCase().replaceAll('’', "'").replaceAll('-', ' ').trim();

  /// Finds a drug or health condition entry, or returns null when out-of-scope or not found.
  Future<Entry?> lookUp(String word) async {
    final raw = word.trim();
    if (raw.isEmpty) return null;

    final scope = scopeClassifier.classifyDrugOrConditionOnly(raw);
    if (scope == ClinicalDomainCategory.outOfScope) {
      return null;
    }

    final key = _keyOf(raw);

    // 1. Try local SQLite dictionary if available
    final db = _db;
    if (db != null) {
      final dbEntry = await _lookUpSqlite(db, key);
      if (dbEntry != null) return dbEntry;
    }

    // 2. Try VitalAI AI + Curated ClinicalEvidenceService
    if (aiService != null) {
      final reply = await aiService!.askAssistant(
        raw,
        drugsAndConditionsOnly: true,
        skipConsentForNonPhi: true,
      );
      if (_isRefusal(reply)) return null;
      return _entryFromClinicalText(raw, reply);
    }

    // 3. Pure curated offline evidence fallback
    final ev = evidenceService;
    if (ev != null) {
      final hits = ev.retrieveRelevantEvidence(raw, limit: 3);
      if (hits.isNotEmpty) {
        return Entry(
          word: _titleCase(raw),
          senses: [
            for (final h in hits)
              Sense(
                h.extractedPassage,
                partOfSpeech: h.organization,
              ),
          ],
          related: [
            for (final kw in hits.first.topicKeywords.take(5))
              RelatedWord(kw, exact: false, sense: 0),
          ],
        );
      }
    }

    return null;
  }

  static bool _isRefusal(String reply) {
    final lower = reply.toLowerCase().replaceAll('*', '');
    return lower.contains('can only answer questions about drugs') ||
        lower.contains('only answer questions about drugs/medications') ||
        lower.contains('only answer questions related to drugs') ||
        lower.contains('only help with drugs') ||
        lower.contains("i'm sorry, but i can only") ||
        lower.contains('i’m sorry, but i can only') ||
        lower.contains('outside the scope of drugs');
  }

  Entry _entryFromClinicalText(String query, String rawReply) {
    // Strip JSON/markdown fences so Ana's WordCard reads cleanly aloud.
    final cleaned = rawReply
        .replaceAll(RegExp(r'```(?:json)?[\s\S]*?```', multiLine: true), '')
        .replaceAll('**', '')
        .replaceAll('__', '')
        .replaceAll(RegExp(r'^#{1,6}\s*', multiLine: true), '')
        .replaceAll(RegExp(r'^>\s*', multiLine: true), '')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();

    final blocks = cleaned
        .split(RegExp(r'\n{2,}'))
        .map((b) => b.replaceAll(RegExp(r'^\s*[-*•]\s+', multiLine: true), '').trim())
        .where((b) => b.isNotEmpty)
        .toList();

    if (blocks.isEmpty) {
      return Entry(
        word: _titleCase(query),
        senses: [Sense(cleaned.isEmpty ? 'No verified details available.' : cleaned)],
      );
    }

    final senses = <Sense>[];
    String? example;
    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      final colonIdx = block.indexOf(':');
      String? label;
      String body = block;
      if (colonIdx > 2 && colonIdx < 34 && !block.substring(0, colonIdx).contains('.')) {
        label = block.substring(0, colonIdx).trim();
        body = block.substring(colonIdx + 1).trim();
      }
      if (body.isEmpty) continue;
      if (label != null &&
          (label.toLowerCase().contains('example') ||
              label.toLowerCase().contains('clinical note') ||
              label.toLowerCase().contains('key takeaway')) &&
          example == null) {
        example = body;
      } else {
        senses.add(
          Sense(
            body,
            partOfSpeech: label ?? (i == 0 ? 'drug / health condition' : null),
          ),
        );
      }
    }

    if (senses.isEmpty) {
      senses.add(Sense(blocks.first, partOfSpeech: 'drug / health condition'));
    } else if (example != null && senses.first.example == null) {
      senses[0] = Sense(
        senses[0].definition,
        partOfSpeech: senses[0].partOfSpeech,
        example: example,
      );
    }

    final lower = query.toLowerCase();
    final related = <RelatedWord>[
      for (final term in _knownTerms)
        if (term != lower && cleaned.toLowerCase().contains(term))
          RelatedWord(term, exact: true, sense: 0),
    ].take(6).toList();

    return Entry(
      word: _displayWord(query),
      senses: senses,
      related: related,
    );
  }

  static String _displayWord(String raw) {
    final trimmed = raw.trim();
    if (trimmed.split(RegExp(r'\s+')).length <= 3) {
      return _titleCase(trimmed);
    }
    return trimmed;
  }

  static String _titleCase(String s) {
    final t = s.trim();
    if (t.isEmpty) return t;
    return t
        .split(RegExp(r'\s+'))
        .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  Future<Entry?> _lookUpSqlite(Database db, String key) async {
    var rows = await db.query('entries', where: 'key = ?', whereArgs: [key], limit: 1);
    String? askedAs;
    if (rows.isEmpty) {
      final forms = await db.query(
        'forms',
        where: 'form = ?',
        whereArgs: [key],
      );
      if (forms.isEmpty) return null;
      rows = await db.query(
        'entries',
        where: 'key = ?',
        whereArgs: [forms.first['base'] as String],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      askedAs = key;
    }
    final id = rows.first['id'];
    final senses = await db.query(
      'senses',
      where: 'entry_id = ?',
      whereArgs: [id],
      orderBy: 'rank',
    );
    final related = await db.query(
      'related',
      where: 'entry_id = ?',
      whereArgs: [id],
      orderBy: 'rank',
    );
    return Entry(
      word: rows.first['word'] as String,
      askedAs: askedAs,
      senses: [
        for (final s in senses)
          Sense(
            s['definition'] as String,
            partOfSpeech: s['pos'] as String?,
            example: s['example'] as String?,
          ),
      ],
      related: [
        for (final r in related)
          RelatedWord(
            r['word'] as String,
            exact: r['exact'] == 1,
            sense: r['sense'] as int?,
          ),
      ],
    );
  }

  /// Words that sound the same as [word] but are spelled differently.
  Future<List<String>> homophones(String word) async {
    final db = _db;
    if (db == null) return const [];
    final rows = await db.rawQuery(
      'SELECT b.key FROM entries a JOIN entries b ON a.sound = b.sound '
      'WHERE a.key = ? AND b.key != a.key LIMIT 4',
      [word.toLowerCase()],
    );
    return [for (final r in rows) r['key'] as String];
  }

  /// Drugs and health conditions beginning with [typed].
  Future<List<String>> startingWith(String typed, {int limit = 8}) async {
    final key = _keyOf(typed);
    if (key.length < 2) return const [];

    final matches = <String>{
      for (final term in _knownTerms)
        if (term.startsWith(key)) term,
    };

    final db = _db;
    if (db != null && matches.length < limit) {
      final rows = await db.rawQuery(
        'SELECT word FROM entries WHERE key >= ? AND key < ? '
        'ORDER BY key != ?, sound IS NULL, length(key), key LIMIT ?',
        [key, '$key\uffff', key, limit],
      );
      for (final r in rows) {
        matches.add(r['word'] as String);
        if (matches.length >= limit) break;
      }
    }

    return matches.take(limit).toList();
  }

  Future<void> close() async {
    await _db?.close();
  }
}
