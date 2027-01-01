/// Classification result for VitalAI's strict healthcare specialization boundary.
enum ClinicalDomainCategory {
  /// Medicine, pharmacology, nursing, public health, diagnostics, research, health tech, bio/physiology.
  clinicalSpecialty,

  /// Greetings, acknowledgments, conversational meta, patient/UI workspace commands, or clarifications.
  conversationalMeta,

  /// Clearly unrelated topics outside healthcare (e.g. generic coding, sports, politics, finance).
  outOfScope,
}

/// Enforces VitalAI's strict healthcare-only specialization without rejecting legitimate
/// medical education, pharmaceutical math, clinical IT, research, or public health queries.
class ClinicalScopeClassifier {
  const ClinicalScopeClassifier();

  static const List<String> _healthSignals = [
    // Medical & clinical domains
    'health', 'medical', 'medicine', 'clinical', 'patient', 'doctor', 'physician', 'nurse', 'nursing',
    'pharmacy', 'pharmac', 'drug', 'medication', 'pill', 'dose', 'dosage', 'dosing', 'prescription',
    'mechanism', 'side effect', 'adverse', 'contraindicat', 'interact', 'tolerability', 'bioavailability',
    'half-life', 'clearance', 'titrat', 'therapeutic', 'toxicity', 'overdose', 'antidote', 'allergy',
    // Anatomy, physiology, biochemistry, pathology
    'disease', 'disorder', 'syndrome', 'symptom', 'sign', 'diagnosis', 'differential', 'prognosis',
    'pathophys', 'etiology', 'anatomy', 'physiology', 'cell', 'mitochondri', 'enzyme', 'receptor',
    'hormone', 'insulin', 'glucagon', 'kidney', 'renal', 'hepatic', 'liver', 'cardiac', 'heart',
    'lung', 'pulmonary', 'respiratory', 'neurolog', 'brain', 'vascular', 'arteri', 'venous',
    // Vitals & clinical entities
    'blood pressure', 'bp', 'systolic', 'diastolic', 'hypertension', 'hypotension', 'pulse',
    'heart rate', 'tachycardia', 'bradycardia', 'spo2', 'oxygen', 'hypoxemia', 'saturation',
    'temperature', 'fever', 'pyrexia', 'hypothermia', 'glucose', 'sugar', 'diabetes', 'hba1c',
    'bmi', 'weight', 'respiratory rate', 'shock index', 'map', 'acuity', 'news2', 'triage',
    // Specific common drug classes & molecules
    'metformin', 'lisinopril', 'losartan', 'amlodipine', 'atenolol', 'metoprolol', 'warfarin',
    'apixaban', 'rivaroxaban', 'heparin', 'aspirin', 'ibuprofen', 'acetaminophen', 'paracetamol',
    'naproxen', 'statin', 'atorvastatin', 'furosemide', 'hydrochlorothiazide', 'spironolactone',
    'amoxicillin', 'azithromycin', 'antibiotic', 'antiviral', 'antifungal', 'steroid', 'prednisone',
    'opioid', 'naloxone', 'ace inhibitor', 'arb', 'beta blocker', 'calcium channel', 'diuretic',
    'ssri', 'insulin', 'glp-1', 'sglt2', 'sulfonylurea', 'nsaid',
    // Diagnostics & Labs
    'lab', 'creatinine', 'egfr', 'potassium', 'sodium', 'electrolyte', 'calcium', 'magnesium',
    'hemoglobin', 'hematocrit', 'wbc', 'platelet', 'cbc', 'cmp', 'bmp', 'troponin', 'd-dimer',
    'bnp', 'tsh', 'thyroid', 'ast', 'alt', 'bilirubin', 'cholesterol', 'hdl', 'ldl', 'triglyceride',
    'urinalysis', 'culture', 'biopsy', 'ecg', 'ekg', 'x-ray', 'mri', 'ct scan', 'ultrasound',
    // Guidelines, calculations, research, documentation, health tech
    'guideline', 'who', 'nice', 'cdc', 'nih', 'acc/aha', 'aha', 'ada', 'kdigo', 'acog', 'fda',
    'cockcroft', 'gault', 'creatinine clearance', 'anion gap', 'wells score', 'cha2ds2', 'meld',
    'pediatric dosing', 'mg/kg', 'infusion rate', 'dilution', 'clinical trial', 'meta-analysis',
    'systematic review', 'randomized', 'cohort', 'odds ratio', 'sensitivity', 'specificity', 'nnt',
    'ehr', 'emr', 'fhir', 'hl7', 'icd-10', 'snomed', 'soap', 'telehealth', 'epidemiology', 'vaccine',
    'public health', 'sanitation', 'nutrition', 'diet', 'sleep', 'mental health', 'anxiety', 'depression',
    'headache', 'migraine', 'chest pain', 'dyspnea', 'shortness of breath', 'stroke', 'sepsis',
    'pregnan', 'obstetric', 'preeclampsia', 'pediatric', 'geriatric', 'oncology', 'infection',
    'inflammation', 'immune', 'gastrointestinal', 'nausea', 'diarrhea', 'lactic acidosis',
    'vitamin', 'deficiency', 'hydration', 'electrolytes', 'cholesterol', 'keto', 'fasting',
  ];

  static const List<String> _clearOutOfScopeSignals = [
    'javascript', 'python code', 'java code', 'c++', 'react app', 'flutter widget bug', 'sql query',
    'leetcode', 'binary tree', 'blockchain', 'cryptocurrency', 'bitcoin', 'stock market', 'forex',
    'world cup', 'football score', 'premier league', 'nba', 'celebrity', 'movie review', 'netflix',
    'horoscope', 'astrology', 'capital of ', 'president of ', 'election', 'weather forecast',
    'flight ticket', 'hotel booking', 'video game', 'playstation', 'write a poem about',
    'scrape amazon', 'marketing strategy', 'seo optimization', 'recipe for chocolate cake',
    'play chess', 'chess puzzle', 'solve this riddle', 'translate into klingon',
  ];

  static const List<String> _conversationalMetaSignals = [
    'hello', 'hi', 'hey', 'good morning', 'good afternoon', 'good evening', 'thank', 'thanks',
    'who are you', 'what can you do', 'help', 'how are you', 'ok', 'okay', 'got it', 'understood',
    'cancel', 'skip', 'back', 'confirm', 'yes', 'no', 'enable ai', 'grant consent', 'remove demo',
    'show my patients', 'list patients', 'switch patient', 'switch to',
  ];

  /// Determines whether [query] is health-related, conversational meta, or out-of-scope.
  /// If [hasActiveHealthContext] is true and the query looks like a pronoun/continuation follow-up,
  /// keeps it in-scope so multi-turn medical conversations continue uninterrupted.
  ClinicalDomainCategory classify(
    String query, {
    bool hasActiveHealthContext = false,
  }) {
    final lower = query.toLowerCase().trim();
    if (lower.isEmpty) return ClinicalDomainCategory.conversationalMeta;

    // 1. Always catch unambiguous non-health topics first unless paired with explicit healthcare domain terms
    final hasExplicitHealthcareITContext = lower.contains('ehr') ||
        lower.contains('emr') ||
        lower.contains('fhir') ||
        lower.contains('hl7') ||
        lower.contains('healthcare') ||
        lower.contains('medical') ||
        lower.contains('clinical') ||
        lower.contains('patient') ||
        lower.contains('hospital') ||
        lower.contains('pharmacy');

    for (final signal in _clearOutOfScopeSignals) {
      if (lower.contains(signal) && !hasExplicitHealthcareITContext) {
        return ClinicalDomainCategory.outOfScope;
      }
    }

    // 2. Check explicit health & clinical terminology (broad scientific & healthcare coverage)
    for (final signal in _healthSignals) {
      if (lower.contains(signal)) {
        return ClinicalDomainCategory.clinicalSpecialty;
      }
    }

    // 3. Check numeric biometric / lab / unit notation
    if (RegExp(r'\d{2,3}\s*(?:/|over)\s*\d{2,3}').hasMatch(lower) ||
        RegExp(r'\b\d+(?:\.\d+)?\s*(?:mg/dl|mmol/l|meq/l|mmhg|bpm|mcg|mg|ml/min|iu/l|u/l|%)\b')
            .hasMatch(lower)) {
      return ClinicalDomainCategory.clinicalSpecialty;
    }

    // 4. Conversational meta or workspace commands
    final stripped = lower.replaceAll(RegExp(r'[?.!,]'), '').trim();
    for (final meta in _conversationalMetaSignals) {
      if (stripped == meta || stripped.startsWith('$meta ')) {
        return ClinicalDomainCategory.conversationalMeta;
      }
    }

    // 5. Multi-turn conversational pronoun / follow-up continuation inside an active health session
    if (hasActiveHealthContext) {
      final isFollowUpContinuation = lower.contains(' it') ||
          lower.startsWith('it ') ||
          lower.contains('its ') ||
          lower.contains('this ') ||
          lower.contains('that ') ||
          lower.contains('they ') ||
          lower.contains('those ') ||
          lower.startsWith('why') ||
          lower.startsWith('how') ||
          lower.startsWith('what about') ||
          lower.startsWith('and ') ||
          lower.startsWith('compare') ||
          lower.startsWith('explain more') ||
          lower.startsWith('clarify') ||
          lower.startsWith('actually') ||
          lower.startsWith('wait') ||
          lower.startsWith('no,') ||
          lower.split(RegExp(r'\s+')).length <= 7;
      if (isFollowUpContinuation) {
        return ClinicalDomainCategory.clinicalSpecialty;
      }
    }

    // 6. Default refusal for unrecognized off-topic requests
    return ClinicalDomainCategory.outOfScope;
  }

  static const List<String> _nonDrugConditionAppCommands = [
    'add patient', 'add a patient', 'add a new patient', 'create patient', 'create a patient',
    'show patients', 'show my patients', 'list patients', 'my patients', 'switch patient',
    'switch to ', 'patient tab', 'activity tab', 'open activity', 'show activity',
    'schedule appointment', 'book appointment', 'set reminder', 'add reminder',
    'export pdf', 'open chart', 'remove demo', 'delete patient',
  ];

  static const List<String> _nonDrugConditionTechOrMisc = [
    'fhir', 'hl7', 'ehr', 'emr', 'icd-10', 'snomed', 'telehealth', 'marketing', 'seo',
    'software', 'coding', 'programming', 'flutter', 'dart', 'python', 'javascript',
    'weather', 'football', 'soccer', 'basketball', 'movie', 'music', 'song', 'recipe',
    'cook ', 'travel', 'flight', 'hotel', 'salary', 'business', 'invest', 'crypto',
    'bitcoin', 'stock', 'election', 'president', 'capital of', 'joke', 'story about',
    'math problem', 'history of ', 'geography',
  ];

  /// Strict mode limiting AI strictly to **drugs/medications** or **health conditions/diseases/symptoms**.
  /// Short 1–3 word inputs (e.g. spelled drug or condition names with typos like `"metformn"` or
  /// `"malarya"`) are permitted so the AI can confirm spelling and answer if drug/condition-related.
  ClinicalDomainCategory classifyDrugOrConditionOnly(String query) {
    final lower = query.toLowerCase().trim();
    if (lower.isEmpty) return ClinicalDomainCategory.conversationalMeta;

    // 1. Refuse unambiguous non-health / coding / sports / trivia topics immediately
    for (final signal in _clearOutOfScopeSignals) {
      if (lower.contains(signal)) {
        return ClinicalDomainCategory.outOfScope;
      }
    }
    for (final signal in _nonDrugConditionTechOrMisc) {
      if (lower.contains(signal)) {
        return ClinicalDomainCategory.outOfScope;
      }
    }

    // 2. Refuse patient/activity/appointment app management commands
    for (final cmd in _nonDrugConditionAppCommands) {
      if (lower.contains(cmd)) {
        return ClinicalDomainCategory.outOfScope;
      }
    }

    // 3. Explicit drug or health condition signals
    for (final signal in _healthSignals) {
      if (lower.contains(signal)) {
        return ClinicalDomainCategory.clinicalSpecialty;
      }
    }

    // 4. Short drug/condition greeting
    final stripped = lower.replaceAll(RegExp(r'[?.!,]'), '').trim();
    if (stripped == 'hi' ||
        stripped == 'hello' ||
        stripped == 'hey' ||
        stripped == 'good morning' ||
        stripped == 'good afternoon' ||
        stripped == 'good evening' ||
        stripped == 'thanks' ||
        stripped == 'thank you') {
      return ClinicalDomainCategory.conversationalMeta;
    }

    // 5. Allow short spelled words / phrases (1–3 words) that may be unfamiliar or misspelled
    // drug names or disease conditions (the LLM system prompt enforces final strictness).
    final words = stripped.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isNotEmpty && words.length <= 3) {
      return ClinicalDomainCategory.clinicalSpecialty;
    }

    return ClinicalDomainCategory.outOfScope;
  }

  /// Polite refusal message used in Drugs & Health Conditions-only mode.
  String buildDrugsAndConditionsOnlyRefusal() {
    return "I can **only** answer questions about **drugs/medications** or **health conditions**.\n\n"
        "Try recording a voice note or spelling a drug name, symptom, or condition — for example:\n"
        "• *\"Metformin side effects and mechanism\"*\n"
        "• *\"Symptoms of malaria\"*\n"
        "• *\"Compare lisinopril vs losartan\"*";
  }

  /// Polite domain-boundary message explaining VitalAI's exclusive healthcare scope.
  String buildOutOfScopeResponse(String query) {
    return "I'm **VitalAI**, a clinical AI assistant specialized exclusively in healthcare, medicine, pharmacology, diagnostics, clinical guidelines, medical education, and public health.\n\n"
        "I can't assist with topics outside healthcare, such as general software coding, sports, finance, or entertainment. "
        "If your question relates to a clinical concept, pharmaceutical calculation, healthcare system, or patient care scenario, feel free to reframe it in that context and I'll be glad to help.";
  }
}
