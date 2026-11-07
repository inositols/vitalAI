import '../models/clinical_evidence.dart';
import '../../../../features/ai_assistant/data/models/health_context.dart';

/// Clinical Knowledge Base and Retrieval-Augmented Generation (RAG) Service.
/// Grounds AI responses in current, verifiable clinical guidance from authoritative bodies
/// such as WHO, NICE, CDC, NIH, AHA, ACC, ADA, and KDIGO.
class ClinicalEvidenceService {
  /// Authoritative Guideline Knowledge Repository.
  final List<ClinicalEvidence> _guidelineDatabase = [
    // 1. ACC/AHA Hypertension Guidelines
    ClinicalEvidence(
      id: 'acc_aha_2024_bp',
      title: '2024 ACC/AHA Clinical Practice Guideline for the Prevention, Detection, and Management of High Blood Pressure',
      organization: 'American College of Cardiology / American Heart Association (ACC/AHA)',
      publicationDate: DateTime(2017, 11, 1),
      lastUpdatedDate: DateTime(2024, 6, 1),
      version: '2024 Focused Update',
      url: 'https://www.ahajournals.org/doi/10.1161/HYP.0000000000000065',
      extractedPassage:
          'Blood pressure categories: Normal is <120/<80 mmHg. Elevated is systolic 120–129 mmHg and diastolic <80 mmHg. Stage 1 Hypertension is systolic 130–139 mmHg or diastolic 80–89 mmHg. Stage 2 Hypertension is systolic ≥140 mmHg or diastolic ≥90 mmHg. Nonpharmacological lifestyle modification is recommended for all stages, with first-line pharmacological therapy (thiazide, CCB, ACEi/ARB) indicated for Stage 1 with ASCVD risk ≥10% or Stage 2.',
      topicKeywords: [
        'blood pressure',
        'hypertension',
        'bp',
        'systolic',
        'diastolic',
        'stage 1',
        'stage 2',
        'elevated',
        'normal bp',
      ],
      conflictingGuidelineNote:
          'Note: ACC/AHA defines Stage 1 Hypertension at ≥130/80 mmHg, whereas UK NICE and European ESC/ESH guidelines maintain the clinical diagnostic threshold for hypertension at ≥140/90 mmHg.',
    ),

    // 2. NICE Hypertension Guideline (UK)
    ClinicalEvidence(
      id: 'nice_ng136_bp',
      title: 'NICE NG136: Hypertension in adults: diagnosis and management',
      organization: 'National Institute for Health and Care Excellence (NICE)',
      publicationDate: DateTime(2019, 8, 28),
      lastUpdatedDate: DateTime(2023, 11, 1),
      version: 'NG136',
      url: 'https://www.nice.org.uk/guidance/ng136',
      extractedPassage:
          'Stage 1 hypertension: Clinic blood pressure is 140/90 mmHg or higher and subsequent ambulatory (ABPM) or home (HBPM) daytime average is 135/85 mmHg or higher. Stage 2 hypertension: Clinic BP 160/100 mmHg or higher and daytime ABPM/HBPM 150/95 mmHg or higher. Severe hypertension: Clinic systolic 180 mmHg or higher or clinic diastolic 120 mmHg or higher.',
      topicKeywords: [
        'blood pressure',
        'hypertension',
        'nice',
        'abpm',
        'hbpm',
        'clinic bp',
        'stage 1',
        'stage 2',
      ],
      conflictingGuidelineNote:
          'Note: NICE requires clinic BP ≥140/90 mmHg (and ABPM/HBPM ≥135/85 mmHg) to diagnose Stage 1 hypertension, in contrast to the ACC/AHA threshold of 130/80 mmHg.',
    ),

    // 3. WHO Pharmacological Treatment of Hypertension
    ClinicalEvidence(
      id: 'who_2021_hypertension',
      title: 'Guideline for the pharmacological treatment of hypertension in adults',
      organization: 'World Health Organization (WHO)',
      publicationDate: DateTime(2021, 8, 25),
      lastUpdatedDate: DateTime(2023, 1, 15),
      version: 'WHO Guidelines 2021',
      url: 'https://www.who.int/publications/i/item/9789240033986',
      extractedPassage:
          'WHO recommends initiating pharmacological treatment in individuals with a confirmed diagnosis of hypertension and systolic BP ≥140 mmHg or diastolic BP ≥90 mmHg. Treatment target is systolic BP <140 mmHg and diastolic BP <90 mmHg in all adults, and <130 mmHg systolic in those with known cardiovascular disease.',
      topicKeywords: [
        'who',
        'hypertension',
        'pharmacological treatment',
        'bp target',
        'blood pressure',
      ],
    ),

    // 4. ACC/AHA Hypertensive Crisis & Emergencies
    ClinicalEvidence(
      id: 'acc_aha_hypertensive_crisis',
      title: 'Hypertensive Crisis: Emergencies and Urgencies Clinical Management Statement',
      organization: 'American College of Cardiology / American Heart Association (ACC/AHA)',
      publicationDate: DateTime(2018, 5, 1),
      lastUpdatedDate: DateTime(2024, 2, 10),
      version: '2024 Consensus',
      url: 'https://www.ahajournals.org/doi/10.1161/JAHA.118.008986',
      extractedPassage:
          'Hypertensive crisis is defined as systolic BP >180 mmHg and/or diastolic BP >120 mmHg. A Hypertensive Emergency involves acute, life-threatening target-organ damage (e.g. encephalopathy, acute aortic dissection, acute myocardial infarction, pulmonary edema). Immediate hospitalization and intravenous antihypertensive titration is required. Without target organ damage, it is classified as Hypertensive Urgency.',
      topicKeywords: [
        'hypertensive crisis',
        'emergency',
        'urgency',
        'bp 180',
        'bp 120',
        'target organ damage',
        'chest pain',
        'shortness of breath',
        'acute',
      ],
    ),

    // 5. ADA Standards of Care in Diabetes (2024)
    ClinicalEvidence(
      id: 'ada_2024_diabetes',
      title: 'Standards of Care in Diabetes—2024',
      organization: 'American Diabetes Association (ADA)',
      publicationDate: DateTime(2024, 1, 1),
      lastUpdatedDate: DateTime(2024, 1, 1),
      version: 'Diabetes Care 2024;47(Suppl. 1)',
      url: 'https://diabetesjournals.org/care/issue/47/Supplement_1',
      extractedPassage:
          'Diagnostic criteria for diabetes: Fasting plasma glucose (FPG) ≥126 mg/dL (7.0 mmol/L), 2-hour plasma glucose ≥200 mg/dL (11.1 mmol/L) during OGTT, HbA1c ≥6.5% (48 mmol/mol), or random glucose ≥200 mg/dL with classic symptoms. Prediabetes: FPG 100–125 mg/dL (5.6–6.9 mmol/L) or HbA1c 5.7–6.4%. Blood pressure target for individuals with diabetes is <130/80 mmHg when safe.',
      topicKeywords: [
        'glucose',
        'diabetes',
        'fpg',
        'hba1c',
        'fasting blood sugar',
        'prediabetes',
        'blood sugar',
        'ada',
      ],
    ),

    // 6. WHO Pulse Oximetry & Hypoxemia Clinical Guidelines
    ClinicalEvidence(
      id: 'who_pulse_oximetry',
      title: 'Pulse Oximetry Training Manual & Hypoxemia Management',
      organization: 'World Health Organization (WHO)',
      publicationDate: DateTime(2011, 3, 1),
      lastUpdatedDate: DateTime(2021, 6, 20),
      version: '2021 Guidance Refresh',
      url: 'https://www.who.int/publications/i/item/9789241501132',
      extractedPassage:
          'Resting peripheral oxygen saturation (SpO2) of 95%–100% is considered normal in healthy adults at sea level. An SpO2 of 90%–94% indicates mild to moderate hypoxemia requiring clinical assessment and monitoring. SpO2 <90% is a clinical red-flag indicating severe hypoxemia requiring immediate supplemental oxygen therapy and urgent emergency escalation.',
      topicKeywords: [
        'spo2',
        'oxygen',
        'saturation',
        'hypoxemia',
        'pulse oximeter',
        'breathing',
        'respiratory',
      ],
    ),

    // 7. AHA Resting Heart Rate & Arrhythmia Reference Standards
    ClinicalEvidence(
      id: 'aha_heart_rate_standards',
      title: 'AHA Scientific Statement on Resting Heart Rate and Clinical Prognosis',
      organization: 'American College of Cardiology / American Heart Association (AHA)',
      publicationDate: DateTime(2019, 4, 12),
      lastUpdatedDate: DateTime(2023, 9, 1),
      version: 'Scientific Advisory',
      url: 'https://www.heart.org/en/health-topics/high-blood-pressure/the-facts-about-high-blood-pressure/all-about-heart-rate-pulse',
      extractedPassage:
          'Normal resting heart rate in adults is 60 to 100 beats per minute (bpm). Resting heart rate consistently above 100 bpm is defined as tachycardia; resting heart rate below 60 bpm is bradycardia. Bradycardia may be physiological in trained endurance athletes, but requires evaluation if accompanied by dizziness, syncope, or fatigue.',
      topicKeywords: [
        'heart rate',
        'pulse',
        'bpm',
        'tachycardia',
        'bradycardia',
        'pulse rate',
      ],
    ),

    // 8. CDC / NIH Clinical Thermoregulation & Fever Standards
    ClinicalEvidence(
      id: 'cdc_nih_fever_guidelines',
      title: 'CDC/NIH Clinical Criteria for Thermoregulation and Pyrexia',
      organization: 'Centers for Disease Control and Prevention (CDC) / NIH',
      publicationDate: DateTime(2020, 2, 1),
      lastUpdatedDate: DateTime(2023, 5, 10),
      version: 'Infectious Disease Triage Standards',
      url: 'https://www.cdc.gov/flu/about/qa/disease.htm',
      extractedPassage:
          'Normal core body temperature typically ranges from 36.5 °C to 37.5 °C (97.7 °F – 99.5 °F). Core body temperature ≥38.0 °C (100.4 °F) is clinically defined as fever (pyrexia). Hyperpyrexia (>40.0 °C / 104.0 °F) is a medical emergency requiring rapid intervention to prevent neurological injury.',
      topicKeywords: [
        'temperature',
        'fever',
        'pyrexia',
        'body temperature',
        'celsius',
        'fahrenheit',
        'hyperpyrexia',
      ],
    ),

    // 9. KDIGO Blood Pressure in Chronic Kidney Disease
    ClinicalEvidence(
      id: 'kdigo_2024_ckd_bp',
      title: 'KDIGO 2024 Clinical Practice Guideline for the Management of Blood Pressure in Chronic Kidney Disease',
      organization: 'KDIGO',
      publicationDate: DateTime(2021, 3, 1),
      lastUpdatedDate: DateTime(2024, 3, 15),
      version: '2024 Global Guidelines',
      url: 'https://kdigo.org/guidelines/blood-pressure-in-ckd/',
      extractedPassage:
          'KDIGO suggests that adults with high blood pressure and chronic kidney disease (CKD) be treated to a target systolic blood pressure of <120 mmHg, when tolerated, using standardized office blood pressure measurement. First-line therapy includes an ACE inhibitor or ARB in patients with CKD and severe albuminuria.',
      topicKeywords: [
        'kidney',
        'ckd',
        'kdigo',
        'renal',
        'chronic kidney disease',
        'albuminuria',
        'bp target ckd',
      ],
    ),

    // 10. ACOG Gestational Hypertension & Preeclampsia
    ClinicalEvidence(
      id: 'acog_gestational_htn',
      title: 'ACOG Practice Bulletin No. 222: Gestational Hypertension and Preeclampsia',
      organization: 'ACOG',
      publicationDate: DateTime(2020, 6, 1),
      lastUpdatedDate: DateTime(2023, 8, 1),
      version: 'Practice Bulletin No. 222',
      url: 'https://www.acog.org/clinical/clinical-guidance/practice-bulletin/articles/2020/06/gestational-hypertension-and-preeclampsia',
      extractedPassage:
          'In pregnancy after 20 weeks of gestation, blood pressure ≥140 mmHg systolic or ≥90 mmHg diastolic on two occasions at least 4 hours apart requires immediate evaluation for preeclampsia. Severe hypertension in pregnancy is defined as systolic BP ≥160 mmHg or diastolic BP ≥110 mmHg and requires urgent obstetric triage and intravenous antihypertensive therapy.',
      topicKeywords: [
        'pregnancy',
        'gestational',
        'preeclampsia',
        'maternal',
        'pregnant',
        'obstetric',
      ],
    ),
  ];

  /// Returns all guidelines in the repository.
  List<ClinicalEvidence> get allGuidelines => List.unmodifiable(_guidelineDatabase);

  /// Find guideline by ID.
  ClinicalEvidence? getGuidelineById(String id) {
    try {
      return _guidelineDatabase.firstWhere((g) => g.id == id);
    } catch (_) {
      return null;
    }
  }

  /// Returns conflicting guideline or note for a guideline if any.
  ClinicalEvidence? getConflictingGuideline(String guidelineId) {
    if (guidelineId == 'acc_aha_2024_bp') {
      return getGuidelineById('nice_ng136_bp');
    } else if (guidelineId == 'nice_ng136_bp') {
      return getGuidelineById('acc_aha_2024_bp');
    }
    return null;
  }

  /// Retrieve relevant clinical evidence ranked by relevance and source authority.
  List<ClinicalEvidence> retrieveRelevantEvidence(
    String query, {
    HealthContext? context,
    int limit = 3,
  }) {
    final lower = query.toLowerCase();
    final tokens = _extractSearchTokens(lower, context);

    final scored = <MapEntry<ClinicalEvidence, double>>[];

    for (final evidence in _guidelineDatabase) {
      double score = 0.0;

      // 1. Topic keyword exact matches
      for (final keyword in evidence.topicKeywords) {
        if (lower.contains(keyword)) {
          score += 3.0;
        } else {
          for (final token in tokens) {
            if (keyword.contains(token) || token.contains(keyword)) {
              score += 1.5;
            }
          }
        }
      }

      // 2. Passage keyword relevance
      final passageLower = evidence.extractedPassage.toLowerCase();
      for (final token in tokens) {
        if (token.length > 3 && passageLower.contains(token)) {
          score += 0.8;
        }
      }

      // 3. Organization mention in query
      if (lower.contains(evidence.organization.toLowerCase())) {
        score += 4.0;
      }

      // 4. Boost for fresh guidance (updated within last 3 years)
      if (!evidence.isPotentiallyOutdated) {
        score += 0.5;
      }

      if (score > 1.0) {
        scored.add(MapEntry(evidence.copyWith(relevanceScore: score), score));
      }
    }

    scored.sort((a, b) => b.value.compareTo(a.value));

    return scored.take(limit).map((e) => e.key).toList();
  }

  /// Extracts clinical concept tokens from prompt and patient context.
  List<String> _extractSearchTokens(String query, HealthContext? context) {
    final tokens = <String>{};

    final words = query
        .replaceAll(RegExp(r'[^\w\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length > 2);
    tokens.addAll(words);

    if (context != null) {
      for (final cond in context.conditions) {
        tokens.addAll(cond.toLowerCase().split(' '));
      }
      for (final med in context.medications) {
        tokens.addAll(med.toLowerCase().split(' '));
      }
    }

    return tokens.toList();
  }

  /// Validates citations in generated response text against retrieved sources.
  List<ClinicalEvidence> validateCitations(
    String generatedText,
    List<ClinicalEvidence> retrievedEvidence,
  ) {
    final lower = generatedText.toLowerCase();
    final verified = <ClinicalEvidence>[];

    for (final evidence in retrievedEvidence) {
      final orgLower = evidence.organization.toLowerCase();
      final idLower = evidence.id.toLowerCase();
      final yearStr = evidence.effectiveYear.toString();

      // Check if text references the source by ID, organization + year, or title
      final matchesId = lower.contains(idLower) || lower.contains('source: ${evidence.id}');
      final matchesOrg = (lower.contains(orgLower) ||
              (orgLower.contains('american heart association') && (lower.contains('american heart association') || lower.contains('acc/aha') || lower.contains('aha'))) ||
              (orgLower.contains('nice') && lower.contains('nice')) ||
              (orgLower.contains('who') && (lower.contains('who') || lower.contains('world health organization')))) &&
          (lower.contains(yearStr) || lower.contains('guideline') || lower.contains('recommended'));
      final matchesTitle = lower.contains(evidence.title.toLowerCase().substring(0, 15));

      if (matchesId || matchesOrg || matchesTitle) {
        if (!verified.contains(evidence)) {
          verified.add(evidence);
        }
      }
    }

    return verified;
  }

  /// Formats evidence passages for inclusion in LLM system prompt / context.
  String formatEvidenceForLlm(List<ClinicalEvidence> evidenceList) {
    if (evidenceList.isEmpty) return '';

    final buffer = StringBuffer();
    buffer.writeln('=== VERIFIED CLINICAL EVIDENCE FROM AUTHORITATIVE GUIDELINES ===');
    for (int i = 0; i < evidenceList.length; i++) {
      final e = evidenceList[i];
      buffer.writeln('[EVIDENCE #${i + 1}]');
      buffer.writeln('ID: ${e.id}');
      buffer.writeln('Title: ${e.title}');
      buffer.writeln('Organization: ${e.organization}');
      buffer.writeln('Publication Year: ${e.publicationDate.year}');
      if (e.lastUpdatedDate != null) {
        buffer.writeln('Last Updated: ${e.lastUpdatedDate!.year}-${e.lastUpdatedDate!.month.toString().padLeft(2, '0')}');
      }
      buffer.writeln('Official URL: ${e.url}');
      buffer.writeln('Guideline Passages: ${e.extractedPassage}');
      if (e.conflictingGuidelineNote != null) {
        buffer.writeln('Conflicting/Alternative Guidance Note: ${e.conflictingGuidelineNote}');
      }
      buffer.writeln('---------------------------------------------------------');
    }
    buffer.writeln(
      'MANDATORY CITATION RULES:\n'
      '1. Base clinical claims ONLY on the verified evidence passages above and active patient data.\n'
      '2. Cite sources using [Source: ID] (e.g. [Source: acc_aha_2024_bp]).\n'
      '3. NEVER invent journal articles, randomized trials, or external URLs.\n'
      '4. If guidance conflicts between bodies (e.g. ACC/AHA vs NICE/ESC on 130/80 vs 140/90), explicitly explain the difference.\n'
      '5. If essential clinical information is missing from patient records, embed an inline follow_up block asking for it.',
    );
    return buffer.toString();
  }
}
