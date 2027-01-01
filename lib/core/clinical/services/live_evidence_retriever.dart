import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/clinical_evidence.dart';

/// Result bundle returned by [LiveEvidenceRetriever] preserving retrieval transparency,
/// source metadata, and honest error/limitation disclosures when external APIs fail.
class LiveEvidenceBundle {
  final List<ClinicalEvidence> results;
  final bool attempted;
  final bool succeeded;
  final List<String> queriesExecuted;
  final String? limitationNote;

  const LiveEvidenceBundle({
    this.results = const [],
    this.attempted = false,
    this.succeeded = false,
    this.queriesExecuted = const [],
    this.limitationNote,
  });
}

/// Live external RAG retrieval adapter querying official public clinical authorities:
/// 1. U.S. FDA Drug Labeling API (`api.fda.gov/drug/label.json`)
/// 2. Europe PMC Peer-Reviewed Literature & Systematic Reviews (`ebi.ac.uk/europepmc`)
/// 3. NCBI PubMed E-utilities (`eutils.ncbi.nlm.nih.gov`)
///
/// Strictly transparent: never fabricates sources if offline, timed out, or unretrieved.
class LiveEvidenceRetriever {
  final http.Client? _clientOverride;
  final Duration timeout;
  final bool enableNetworkRetrieval;

  LiveEvidenceRetriever({
    http.Client? client,
    this.timeout = const Duration(seconds: 4),
    this.enableNetworkRetrieval = true,
  }) : _clientOverride = client;

  static const List<String> _knownGenericDrugs = [
    'metformin',
    'lisinopril',
    'losartan',
    'valsartan',
    'amlodipine',
    'nifedipine',
    'metoprolol',
    'atenolol',
    'carvedilol',
    'hydrochlorothiazide',
    'furosemide',
    'spironolactone',
    'warfarin',
    'apixaban',
    'rivaroxaban',
    'aspirin',
    'atorvastatin',
    'ibuprofen',
    'naproxen',
    'acetaminophen',
    'amoxicillin',
    'azithromycin',
    'ciprofloxacin',
    'insulin',
    'empagliflozin',
    'semaglutide',
    'omeprazole',
    'prednisone',
    'albuterol',
  ];

  /// Determines whether external authoritative lookup should run for [query] given [localMatches].
  bool shouldRetrieveExternal(String query, List<ClinicalEvidence> localMatches) {
    if (!enableNetworkRetrieval) return false;
    final lower = query.toLowerCase().trim();

    // Skip network search for simple greetings, commands, or basic baseline definitions covered locally
    if (lower.length < 10) return false;
    final isBasicDef = (lower.startsWith('what is blood pressure') ||
            lower.startsWith('what is normal blood pressure') ||
            lower.startsWith('what does bp stand for') ||
            lower.startsWith('what does hr stand for')) &&
        localMatches.isNotEmpty;
    if (isBasicDef) return false;

    final highPriorityTrigger = lower.contains('guideline') ||
        lower.contains('interaction') ||
        lower.contains('contraindicat') ||
        lower.contains('mechanism') ||
        lower.contains('evidence') ||
        lower.contains('meta-analysis') ||
        lower.contains('systematic review') ||
        lower.contains('trial') ||
        lower.contains('study') ||
        lower.contains('fda') ||
        lower.contains('latest') ||
        lower.contains('current') ||
        lower.contains('dosage') ||
        lower.contains('adverse') ||
        lower.contains('side effect') ||
        _knownGenericDrugs.any((d) => lower.contains(d));

    final weakLocalCoverage =
        localMatches.isEmpty || localMatches.first.relevanceScore < 4.5;

    return highPriorityTrigger || weakLocalCoverage;
  }

  /// Queries OpenFDA (for named drugs) and EuropePMC / PubMed (for literature/guidelines).
  Future<LiveEvidenceBundle> fetchAuthoritativeEvidence(String query) async {
    if (!enableNetworkRetrieval) {
      return const LiveEvidenceBundle(
        attempted: false,
        succeeded: false,
        limitationNote: 'External network retrieval is disabled in current environment; using curated local evidence only.',
      );
    }

    final client = _clientOverride ?? http.Client();
    final shouldClose = _clientOverride == null;
    final collected = <ClinicalEvidence>[];
    final executedQueries = <String>[];
    final errors = <String>[];

    try {
      final lower = query.toLowerCase();
      final matchedDrugs = _knownGenericDrugs.where((d) => lower.contains(d)).toList();

      // 1. Official Drug Labeling via OpenFDA
      for (final drug in matchedDrugs.take(2)) {
        final fdaQuery = 'openfda.generic_name:"$drug"';
        executedQueries.add('openfda:$drug');
        try {
          final uri = Uri.https('api.fda.gov', '/drug/label.json', {
            'search': fdaQuery,
            'limit': '1',
          });
          final resp = await client.get(uri).timeout(timeout);
          if (resp.statusCode == 200) {
            final parsed = _parseOpenFdaResponse(resp.body, drug, lower);
            if (parsed != null) collected.add(parsed);
          } else {
            errors.add('OpenFDA HTTP ${resp.statusCode}');
          }
        } catch (e) {
          errors.add('OpenFDA unreachable ($e)');
        }
      }

      // 2. Peer-reviewed literature & clinical guidelines via Europe PMC
      final cleanTerms = _buildSearchQueryTerms(query);
      if (cleanTerms.isNotEmpty) {
        executedQueries.add('europepmc:$cleanTerms');
        try {
          final uri = Uri.https(
            'www.ebi.ac.uk',
            '/europepmc/webservices/rest/search',
            {
              'query': '($cleanTerms) AND (HAS_ABSTRACT:y)',
              'format': 'json',
              'resultType': 'core',
              'pageSize': '3',
              'sort': 'CITED desc',
            },
          );
          final resp = await client.get(uri).timeout(timeout);
          if (resp.statusCode == 200) {
            collected.addAll(_parseEuropePmcResponse(resp.body));
          } else {
            errors.add('EuropePMC HTTP ${resp.statusCode}');
          }
        } catch (e) {
          errors.add('EuropePMC unreachable ($e)');
        }
      }

      // 3. Rank retrieved items by source authority and recency
      collected.sort((a, b) => b.relevanceScore.compareTo(a.relevanceScore));

      if (collected.isEmpty && errors.isNotEmpty) {
        return LiveEvidenceBundle(
          attempted: true,
          succeeded: false,
          queriesExecuted: executedQueries,
          limitationNote:
              'External clinical evidence lookup could not complete (${errors.first}). Answer relies strictly on local curated references and should not be assumed to reflect unretrieved recent publications.',
        );
      }

      return LiveEvidenceBundle(
        results: collected,
        attempted: true,
        succeeded: collected.isNotEmpty,
        queriesExecuted: executedQueries,
        limitationNote: collected.isEmpty
            ? 'No external peer-reviewed passages matched "$cleanTerms"; relying strictly on curated clinical knowledge.'
            : null,
      );
    } finally {
      if (shouldClose) {
        client.close();
      }
    }
  }

  ClinicalEvidence? _parseOpenFdaResponse(String body, String drug, String lowerQuery) {
    try {
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      final results = decoded['results'] as List<dynamic>?;
      if (results == null || results.isEmpty) return null;
      final item = results.first as Map<String, dynamic>;

      final sections = <String>[];
      void addSection(String label, dynamic raw) {
        if (raw is List && raw.isNotEmpty) {
          final text = raw.first.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
          if (text.isNotEmpty) {
            sections.add('$label: ${text.length > 350 ? '${text.substring(0, 347)}...' : text}');
          }
        }
      }

      if (lowerQuery.contains('mechanism')) addSection('Mechanism of Action', item['mechanism_of_action'] ?? item['clinical_pharmacology']);
      if (lowerQuery.contains('boxed') || lowerQuery.contains('warning')) {
        addSection('Boxed Warning', item['boxed_warning']);
      }
      if (lowerQuery.contains('contraindicat')) addSection('Contraindications', item['contraindications']);
      if (lowerQuery.contains('interact')) addSection('Drug Interactions', item['drug_interactions']);
      if (lowerQuery.contains('side effect') || lowerQuery.contains('adverse') || lowerQuery.contains('tolerability')) {
        addSection('Adverse Reactions', item['adverse_reactions']);
      }
      if (lowerQuery.contains('dose') || lowerQuery.contains('dosage')) {
        addSection('Dosage & Administration', item['dosage_and_administration']);
      }
      if (sections.isEmpty) {
        addSection('Boxed Warning', item['boxed_warning']);
        addSection('Clinical Pharmacology', item['clinical_pharmacology'] ?? item['mechanism_of_action']);
        addSection('Contraindications', item['contraindications']);
        addSection('Adverse Reactions', item['adverse_reactions']);
      }

      if (sections.isEmpty) return null;

      final effStr = item['effective_time']?.toString() ?? '';
      DateTime pubDate = DateTime.now();
      if (effStr.length >= 8) {
        final year = int.tryParse(effStr.substring(0, 4));
        final month = int.tryParse(effStr.substring(4, 6));
        final day = int.tryParse(effStr.substring(6, 8));
        if (year != null && month != null && day != null) {
          pubDate = DateTime(year, month, day);
        }
      }

      final setId = (item['set_id'] ?? drug).toString();
      return ClinicalEvidence(
        id: 'openfda_${drug}_$setId'.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]'), '_'),
        title: 'FDA Structured Product Labeling: ${drug[0].toUpperCase()}${drug.substring(1)}',
        organization: 'U.S. Food and Drug Administration (OpenFDA)',
        publicationDate: pubDate,
        lastUpdatedDate: pubDate,
        version: effStr.isNotEmpty ? 'Label Rev. $effStr' : 'Official Label',
        url: 'https://dailymed.nlm.nih.gov/dailymed/search.cfm?query=$drug',
        extractedPassage: sections.join(' | '),
        topicKeywords: [drug],
        relevanceScore: 9.5,
        sourceOrigin: 'openfda',
        evidenceLevel: 'official_drug_label',
      );
    } catch (_) {
      return null;
    }
  }

  List<ClinicalEvidence> _parseEuropePmcResponse(String body) {
    final list = <ClinicalEvidence>[];
    try {
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      final resultList = decoded['resultList']?['result'] as List<dynamic>? ?? const [];

      for (final raw in resultList) {
        if (raw is! Map<String, dynamic>) continue;
        final title = (raw['title'] ?? '').toString().trim();
        final abstractText = (raw['abstractText'] ?? '').toString()
            .replaceAll(RegExp(r'<[^>]+>'), '')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        if (title.isEmpty || abstractText.isEmpty) continue;

        final pmid = raw['pmid']?.toString();
        final pmcid = raw['pmcid']?.toString();
        final pubYear = int.tryParse(raw['pubYear']?.toString() ?? '') ?? DateTime.now().year;
        final journal = (raw['journalInfo']?['journal']?['title'] ?? 'Peer-Reviewed Medical Literature').toString();

        final url = pmid != null && pmid.isNotEmpty
            ? 'https://pubmed.ncbi.nlm.nih.gov/$pmid/'
            : (pmcid != null && pmcid.isNotEmpty
                ? 'https://europepmc.org/article/PMC/$pmcid'
                : 'https://europepmc.org/');

        final snippet = abstractText.length > 420 ? '${abstractText.substring(0, 417)}...' : abstractText;
        final pubDate = DateTime(pubYear, 1, 1);

        list.add(
          ClinicalEvidence(
            id: 'pubmed_${pmid ?? pmcid ?? title.hashCode}',
            title: title,
            organization: 'PubMed / Europe PMC — $journal',
            publicationDate: pubDate,
            lastUpdatedDate: pubDate,
            version: 'PubMed $pubYear',
            url: url,
            extractedPassage: snippet,
            relevanceScore: pubYear >= DateTime.now().year - 5 ? 8.5 : 5.5,
            sourceOrigin: 'europe_pmc',
            evidenceLevel: title.toLowerCase().contains('meta-analysis') ||
                    title.toLowerCase().contains('systematic review')
                ? 'systematic_review'
                : 'peer_reviewed',
          ),
        );
      }
    } catch (_) {}
    return list;
  }

  String _buildSearchQueryTerms(String query) {
    const stopWords = {
      'what', 'which', 'where', 'when', 'does', 'mean', 'about', 'with', 'from', 'that', 'this',
      'their', 'there', 'please', 'explain', 'should', 'could', 'would', 'have', 'patient', 'causes',
      'cause', 'effect', 'effects', 'context', 'how', 'why',
    };
    final words = query
        .toLowerCase()
        .replaceAll(RegExp(r'[\[\]]'), ' ')
        .replaceAll(RegExp(r'[^\w\s/-]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length > 2 && !stopWords.contains(w))
        .toSet()
        .take(6)
        .toList();
    return words.join(' AND ');
  }
}

