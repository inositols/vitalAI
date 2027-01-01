import '../../../features/ai_assistant/data/models/health_context.dart';
import '../models/clinical_evidence.dart';

/// Verification status for an individual clinical claim against retrieved evidence.
enum ClaimSupportStatus {
  supported,
  conflicting,
  outdated,
  unverified,
}

/// Claim-level audit record linking a clinical statement to its supporting source passage.
class ClinicalClaimRecord {
  final String claimText;
  final ClinicalEvidence? supportingSource;
  final String? relevantPassageExcerpt;
  final bool appliesToQuestion;
  final bool isOutdated;
  final ClaimSupportStatus status;
  final String rationale;

  const ClinicalClaimRecord({
    required this.claimText,
    this.supportingSource,
    this.relevantPassageExcerpt,
    required this.appliesToQuestion,
    required this.isOutdated,
    required this.status,
    required this.rationale,
  });

  bool get isSupported => status == ClaimSupportStatus.supported;
}

/// Complete claim-level validation report for a clinical response.
class ClaimValidationReport {
  final List<ClinicalClaimRecord> claims;
  final List<ClinicalEvidence> verifiedCitations;
  final int supportedCount;
  final int conflictingCount;
  final int outdatedCount;
  final int unverifiedCount;
  final bool automationSufficient;
  final String? qualificationNotice;

  const ClaimValidationReport({
    this.claims = const [],
    this.verifiedCitations = const [],
    this.supportedCount = 0,
    this.conflictingCount = 0,
    this.outdatedCount = 0,
    this.unverifiedCount = 0,
    this.automationSufficient = false,
    this.qualificationNotice,
  });

  bool get hasUnsupportedOrConflicting =>
      conflictingCount > 0 || unverifiedCount > 0 || outdatedCount > 0;
}

/// Verifies substantive clinical claims against retrieved [ClinicalEvidence] passages
/// and active [HealthContext], flagging numeric conflicts, outdated sources, and unverified statements.
class ClaimValidationService {
  const ClaimValidationService();

  static const Set<String> _stopWords = {
    'the', 'and', 'for', 'with', 'that', 'this', 'from', 'are', 'was', 'were',
    'can', 'may', 'should', 'could', 'would', 'when', 'where', 'which', 'what',
    'have', 'has', 'had', 'not', 'but', 'into', 'than', 'more', 'most', 'also',
    'such', 'only', 'both', 'some', 'any', 'all', 'per', 'via', 'often', 'typically',
    'patients', 'patient', 'clinical', 'adults', 'adult', 'blood', 'use', 'used',
  };

  /// Inspects [responseText] claim-by-claim against [retrievedEvidence] (and patient records if relevant).
  ClaimValidationReport validateResponse({
    required String query,
    required String responseText,
    required List<ClinicalEvidence> retrievedEvidence,
    HealthContext? healthContext,
    String? retrievalLimitationNote,
  }) {
    final claims = _extractSubstantiveClaims(responseText);
    if (claims.isEmpty) {
      return ClaimValidationReport(
        claims: const [],
        verifiedCitations: const [],
        automationSufficient: false,
        qualificationNotice: retrievalLimitationNote,
      );
    }

    final queryTokens = _tokenize(query);
    final patientNumericTokens = _extractPatientContextTokens(healthContext);

    final records = <ClinicalClaimRecord>[];
    final verifiedSources = <ClinicalEvidence>{};
    int supported = 0;
    int conflicting = 0;
    int outdated = 0;
    int unverified = 0;

    for (final claim in claims) {
      final record = _verifySingleClaim(
        claim: claim,
        queryTokens: queryTokens,
        evidencePool: retrievedEvidence,
        patientTokens: patientNumericTokens,
      );
      records.add(record);
      switch (record.status) {
        case ClaimSupportStatus.supported:
          supported++;
          if (record.supportingSource != null) {
            verifiedSources.add(record.supportingSource!);
          }
          break;
        case ClaimSupportStatus.conflicting:
          conflicting++;
          if (record.supportingSource != null) {
            verifiedSources.add(record.supportingSource!);
          }
          break;
        case ClaimSupportStatus.outdated:
          outdated++;
          if (record.supportingSource != null) {
            verifiedSources.add(record.supportingSource!);
          }
          break;
        case ClaimSupportStatus.unverified:
          unverified++;
          break;
      }
    }

    final automationSufficient =
        retrievedEvidence.isNotEmpty && claims.isNotEmpty && conflicting == 0;

    final notices = <String>[];
    if (conflicting > 0) {
      notices.add(
        '$conflicting statement${conflicting == 1 ? '' : 's'} flagged for potential discrepancy against retrieved clinical thresholds/contraindications—verify with primary reference before acting.',
      );
    }
    if (outdated > 0) {
      notices.add(
        '$outdated cited source${outdated == 1 ? ' is' : 's are'} >5 years old; confirm current specialty updates.',
      );
    }
    if (unverified > 0) {
      notices.add(
        '$unverified claim${unverified == 1 ? ' was' : 's were'} not directly matched in retrieved passages and should be treated as unverified automated guidance.',
      );
    }
    if (retrievalLimitationNote != null && retrievalLimitationNote.isNotEmpty) {
      notices.add(retrievalLimitationNote);
    }

    return ClaimValidationReport(
      claims: records,
      verifiedCitations: verifiedSources.toList(),
      supportedCount: supported,
      conflictingCount: conflicting,
      outdatedCount: outdated,
      unverifiedCount: unverified,
      automationSufficient: automationSufficient && unverified == 0,
      qualificationNotice: notices.isNotEmpty ? notices.join(' ') : null,
    );
  }

  ClinicalClaimRecord _verifySingleClaim({
    required String claim,
    required Set<String> queryTokens,
    required List<ClinicalEvidence> evidencePool,
    required Set<String> patientTokens,
  }) {
    final claimLower = claim.toLowerCase();
    final claimTokens = _tokenize(claim);
    final claimNumbers = _extractSignificantNumbers(claimLower);

    // 1. Check if claim is strictly summarizing active patient vitals/records
    if (patientTokens.isNotEmpty &&
        claimNumbers.isNotEmpty &&
        claimNumbers.every((n) => patientTokens.contains(n))) {
      return ClinicalClaimRecord(
        claimText: claim,
        supportingSource: null,
        relevantPassageExcerpt: 'Verified against active patient chart measurements.',
        appliesToQuestion: true,
        isOutdated: false,
        status: ClaimSupportStatus.supported,
        rationale: 'Matches active patient vital/health context values.',
      );
    }

    if (evidencePool.isEmpty) {
      return ClinicalClaimRecord(
        claimText: claim,
        appliesToQuestion: false,
        isOutdated: false,
        status: ClaimSupportStatus.unverified,
        rationale: 'No retrieved authoritative passages were available to verify this claim.',
      );
    }

    ClinicalEvidence? bestEvidence;
    double bestScore = -1.0;
    bool bestApplies = false;
    bool hasNumericConflict = false;
    bool hasPolarityConflict = false;
    String? conflictReason;

    for (final ev in evidencePool) {
      final evText = '${ev.title} ${ev.extractedPassage} ${ev.conflictingGuidelineNote ?? ''}'.toLowerCase();
      final evTokens = _tokenize(evText)..addAll(ev.topicKeywords.map((k) => k.toLowerCase()));
      final sharedTokens = claimTokens.intersection(evTokens);
      if (sharedTokens.isEmpty) continue;

      final evApplies = queryTokens.intersection(evTokens).isNotEmpty ||
          ev.topicKeywords.any((k) => queryTokens.contains(k.toLowerCase()));

      final evNumbers = _extractSignificantNumbers(evText);
      bool numericConflictForEv = false;
      if (claimNumbers.isNotEmpty && evNumbers.isNotEmpty) {
        // Check if claim states a clinical cutoff/threshold/dose where ALL stated numbers diverge from passage
        final matchedNums = claimNumbers.intersection(evNumbers);
        final looksLikeThresholdOrDose = claimLower.contains('normal') ||
            claimLower.contains('target') ||
            claimLower.contains('threshold') ||
            claimLower.contains('stage') ||
            claimLower.contains('contraindicat') ||
            claimLower.contains('maximum') ||
            claimLower.contains('inr') ||
            claimLower.contains('egfr') ||
            claimLower.contains('meq/l') ||
            claimLower.contains('mmhg') ||
            claimLower.contains('mg/dl');
        if (looksLikeThresholdOrDose && matchedNums.isEmpty) {
          numericConflictForEv = true;
        }
      }

      // Negation / safety polarity check: source says contraindicated/avoid vs claim states safe
      bool polarityConflictForEv = false;
      final sourceForbids = evText.contains('contraindicated') || evText.contains('avoid ');
      final claimPermits = claimLower.contains('is safe in') ||
          claimLower.contains('safely used in') ||
          claimLower.contains('recommended in pregnancy');
      if (sourceForbids && claimPermits && claimLower.contains('pregnan') == evText.contains('pregnan')) {
        polarityConflictForEv = true;
      }

      final score = sharedTokens.length.toDouble() +
          (evApplies ? 1.5 : 0.0) -
          (numericConflictForEv ? 3.0 : 0.0) -
          (polarityConflictForEv ? 4.0 : 0.0);

      if (score > bestScore || (bestEvidence == null)) {
        bestScore = score;
        bestEvidence = ev;
        bestApplies = evApplies;
        hasNumericConflict = numericConflictForEv;
        hasPolarityConflict = polarityConflictForEv;
        if (polarityConflictForEv) {
          conflictReason = 'Contraindication/safety polarity conflicts with retrieved source.';
        } else if (numericConflictForEv) {
          conflictReason = 'Clinical numeric threshold (${claimNumbers.join(', ')}) was not corroborated by source passage.';
        }
      }
    }

    if (bestEvidence == null || bestScore < 1.5) {
      return ClinicalClaimRecord(
        claimText: claim,
        appliesToQuestion: false,
        isOutdated: false,
        status: ClaimSupportStatus.unverified,
        rationale: 'Insufficient lexical/concept alignment with retrieved evidence passages.',
      );
    }

    final excerpt = _extractRelevantSentence(bestEvidence.extractedPassage, claimTokens);

    if (hasPolarityConflict || hasNumericConflict) {
      return ClinicalClaimRecord(
        claimText: claim,
        supportingSource: bestEvidence,
        relevantPassageExcerpt: excerpt,
        appliesToQuestion: bestApplies,
        isOutdated: bestEvidence.isPotentiallyOutdated,
        status: ClaimSupportStatus.conflicting,
        rationale: conflictReason ?? 'Potential mismatch against retrieved clinical passage.',
      );
    }

    if (bestEvidence.isPotentiallyOutdated) {
      return ClinicalClaimRecord(
        claimText: claim,
        supportingSource: bestEvidence,
        relevantPassageExcerpt: excerpt,
        appliesToQuestion: bestApplies,
        isOutdated: true,
        status: ClaimSupportStatus.outdated,
        rationale: 'Supporting source effective year (${bestEvidence.effectiveYear}) is older than 5 years.',
      );
    }

    return ClinicalClaimRecord(
      claimText: claim,
      supportingSource: bestEvidence,
      relevantPassageExcerpt: excerpt,
      appliesToQuestion: bestApplies,
      isOutdated: false,
      status: ClaimSupportStatus.supported,
      rationale: 'Claim concepts aligned with ${bestEvidence.organization} (${bestEvidence.effectiveYear}).',
    );
  }

  List<String> _extractSubstantiveClaims(String rawResponse) {
    // Remove JSON blocks cleanly before parsing prose claims
    final prose = rawResponse
        .replaceAll(RegExp(r'```(?:json)?[\s\S]*?```', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'[*#`•]'), ' ')
        .replaceAll(RegExp(r'\[Source:[^\]]+\]'), '');

    final candidates = prose.split(RegExp(r'(?<=[.!?])\s+|\n+'));
    final claims = <String>[];

    final substantiveTrigger = RegExp(
      r'(mmhg|mg/dl|meq/l|ml/min|mg/kg|bpm|%|inr|egfr|hba1c|ampk|vkorc1|cox|raas|\b(?:mg|mcg|ml|iu|units?)\b|'
      r'inhibit|reduce|increase|cause|contraindicat|interact|threshold|stage|target|normal|dosing|regimen|daily|'
      r'risk|emergency|triage|hypoglycemia|hyperkalemia|acidosis|creatinine|formula|clearance|indicated|prescribe)',
      caseSensitive: false,
    );

    for (final raw in candidates) {
      final line = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (line.length < 24) continue;
      final lower = line.toLowerCase();
      if (lower.startsWith('disclaimer:') ||
          lower.startsWith('hello ') ||
          lower.startsWith('would you like') ||
          lower.contains('vitalai operates strictly') ||
          lower.contains('does not replace')) {
        continue;
      }
      if (substantiveTrigger.hasMatch(line)) {
        claims.add(line);
      }
    }
    return claims.take(8).toList();
  }

  Set<String> _tokenize(String text) {
    return text
        .toLowerCase()
        .replaceAll(RegExp(r'[^\w\s/%.-]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 3 && !_stopWords.contains(w))
        .toSet();
  }

  Set<String> _extractSignificantNumbers(String lower) {
    final nums = <String>{};
    for (final m in RegExp(r'\b\d+(?:\.\d+)?\b').allMatches(lower)) {
      final val = m.group(0)!;
      // Ignore single small list numbers (1., 2., 3.) unless paired cleanly with units/decimals
      if (val.length >= 2 || val.contains('.')) {
        nums.add(val);
      }
    }
    return nums;
  }

  Set<String> _extractPatientContextTokens(HealthContext? ctx) {
    if (ctx == null) return const {};
    final set = <String>{};
    if (ctx.bpSystolicTrend.average != null) {
      set.add(ctx.bpSystolicTrend.average!.round().toString());
    }
    if (ctx.bpDiastolicTrend.average != null) {
      set.add(ctx.bpDiastolicTrend.average!.round().toString());
    }
    if (ctx.latestRecord?.systolic != null) {
      set.add(ctx.latestRecord!.systolic!.toInt().toString());
    }
    if (ctx.latestRecord?.diastolic != null) {
      set.add(ctx.latestRecord!.diastolic!.toInt().toString());
    }
    if (ctx.latestRecord?.pulseRate != null) {
      set.add(ctx.latestRecord!.pulseRate!.toInt().toString());
    }
    if (ctx.latestRecord?.glucoseValue != null) {
      set.add(ctx.latestRecord!.glucoseValue!.toInt().toString());
    }
    if (ctx.latestRecord?.oxygenSaturation != null) {
      set.add(ctx.latestRecord!.oxygenSaturation!.toInt().toString());
    }
    return set;
  }

  String _extractRelevantSentence(String passage, Set<String> claimTokens) {
    final sentences = passage.split(RegExp(r'(?<=[.;])\s+'));
    String best = sentences.first;
    int bestHits = -1;
    for (final s in sentences) {
      final sTokens = _tokenize(s);
      final hits = sTokens.intersection(claimTokens).length;
      if (hits > bestHits) {
        bestHits = hits;
        best = s;
      }
    }
    return best.trim();
  }
}
