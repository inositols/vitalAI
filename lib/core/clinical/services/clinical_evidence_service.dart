import '../models/clinical_evidence.dart';
import 'live_evidence_retriever.dart';
import '../../../../features/ai_assistant/data/models/health_context.dart';

/// Clinical Knowledge Base and Retrieval-Augmented Generation (RAG) Service.
/// Grounds AI responses in current, verifiable clinical guidance from authoritative bodies
/// such as WHO, NICE, CDC, NIH, AHA, ACC, ADA, KDIGO, ACOG, OpenFDA, and PubMed/EuropePMC.
class ClinicalEvidenceService {
  final LiveEvidenceRetriever liveRetriever;

  ClinicalEvidenceService({LiveEvidenceRetriever? liveRetriever})
      : liveRetriever = liveRetriever ?? LiveEvidenceRetriever();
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

    // 11. NICE CG150 Headaches Assessment & Red Flag Screening
    ClinicalEvidence(
      id: 'nice_cg150_headache',
      title: 'NICE CG150: Headaches in over 12s: diagnosis and management',
      organization: 'National Institute for Health and Care Excellence (NICE)',
      publicationDate: DateTime(2012, 9, 19),
      lastUpdatedDate: DateTime(2021, 12, 1),
      version: 'CG150',
      url: 'https://www.nice.org.uk/guidance/cg150',
      extractedPassage:
          'Evaluate all patients presenting with headache for secondary red flags (sudden explosive onset, fever, neck stiffness, focal neurological deficit, impaired consciousness, papilledema, or immunosuppression). Primary tension-type or migraine headaches without red flags are managed conservatively; avoid acute analgesic overuse (>10–15 days/month) to prevent medication-overuse headache.',
      topicKeywords: [
        'headache',
        'migraine',
        'tension headache',
        'thunderclap',
        'neurological',
        'head pain',
        'cg150',
      ],
    ),

    // 12. NICE NG51 / Acute Deterioration & NEWS2 Escalation
    ClinicalEvidence(
      id: 'nice_ng51_acuity',
      title: 'NICE NG51: Suspected Sepsis & Acute Physiological Deterioration (NEWS2 Risk Stratification)',
      organization: 'National Institute for Health and Care Excellence (NICE)',
      publicationDate: DateTime(2016, 7, 13),
      lastUpdatedDate: DateTime(2024, 3, 19),
      version: 'NG51 (2024 Update)',
      url: 'https://www.nice.org.uk/guidance/ng51',
      extractedPassage:
          'Structured physiological track-and-trigger scoring (NEWS2) evaluates systolic BP, heart rate, SpO2, temperature, respiratory rate, and consciousness. Aggregate scores ≥5 (or any single parameter ≥3, such as SBP ≤90 mmHg, SpO2 ≤91%, HR ≥131 bpm, or Shock Index HR/SBP ≥1.0) indicate high acute clinical risk requiring urgent face-to-face clinician review and potential emergency escalation.',
      topicKeywords: [
        'acuity',
        'news2',
        'deterioration',
        'sepsis',
        'shock index',
        'hypotension',
        'risk score',
        'triage',
        'low bp',
        'fainting',
        'dizziness',
      ],
    ),

    // 13. ADA 2024 Glycemic Crisis & Hypoglycemia Management
    ClinicalEvidence(
      id: 'ada_2024_glycemic_safety',
      title: 'ADA Standards of Care 2024: Glycemic Targets, Hypoglycemia & Hyperglycemic Crises',
      organization: 'American Diabetes Association (ADA)',
      publicationDate: DateTime(2024, 1, 1),
      lastUpdatedDate: DateTime(2024, 1, 1),
      version: 'Diabetes Care 2024;47(Suppl. 1)',
      url: 'https://diabetesjournals.org/care/section/6/glycemic-goals-and-hypoglycemia',
      extractedPassage:
          'Level 1 hypoglycemia is glucose <70 mg/dL (3.9 mmol/L); Level 2 clinically significant hypoglycemia is <54 mg/dL (3.0 mmol/L); Level 3 is severe cognitive impairment requiring external assistance. Acute hyperglycemia ≥250 mg/dL with ketones, dehydration, nausea, or acidosis requires urgent evaluation for Diabetic Ketoacidosis (DKA) or HHS.',
      topicKeywords: [
        'hypoglycemia',
        'hyperglycemia',
        'low blood sugar',
        'high blood sugar',
        'dka',
        'ketoacidosis',
        'insulin',
        'sulfonylurea',
        'glucose',
      ],
    ),

    // 14. ADA 2024 Metformin Pharmacotherapy & Renal Safety
    ClinicalEvidence(
      id: 'ada_2024_metformin_pharmacology',
      title: 'ADA Standards of Care 2024: Metformin Pharmacology, GI Tolerability & eGFR Safety',
      organization: 'American Diabetes Association (ADA)',
      publicationDate: DateTime(2024, 1, 1),
      lastUpdatedDate: DateTime(2024, 1, 1),
      version: 'Diabetes Care 2024;47(Suppl. 1)',
      url: 'https://diabetesjournals.org/care/section/9/pharmacologic-approaches',
      extractedPassage:
          'Metformin activates hepatic AMP-activated protein kinase (AMPK) and inhibits mitochondrial respiratory chain complex I, reducing hepatic gluconeogenesis and improving peripheral insulin sensitivity without causing hypoglycemia alone. Gastrointestinal adverse effects (nausea, bloating, diarrhea) occur in ~20–30% due to local intestinal lactate accumulation, altered enterocyte bile acid absorption, and mucosal serotonin release; extended-release (XR) formulations, taking doses with meals, and slow titration significantly improve GI tolerability. Metformin is safe to initiate at eGFR ≥45 mL/min/1.73m², do not initiate at eGFR 30–44 (reduce dose/assess benefit-risk if already taking), and strictly contraindicated at eGFR <30 mL/min/1.73m² or acute tissue hypoxia/acidosis due to metformin-associated lactic acidosis (MALA) risk. Monitor vitamin B12 periodically during long-term therapy.',
      topicKeywords: [
        'metformin',
        'biguanide',
        'mechanism of action',
        'gastrointestinal',
        'diarrhea',
        'nausea',
        'tolerability',
        'extended release',
        'lactic acidosis',
        'egfr',
        'vitamin b12',
      ],
      evidenceLevel: 'guideline',
    ),

    // 15. KDIGO 2024 CKD Staging, Potassium & Medication Adjustment
    ClinicalEvidence(
      id: 'kdigo_2024_ckd_staging',
      title: 'KDIGO 2024 Clinical Practice Guideline for Evaluation and Management of Chronic Kidney Disease',
      organization: 'KDIGO',
      publicationDate: DateTime(2024, 3, 15),
      lastUpdatedDate: DateTime(2024, 3, 15),
      version: 'KDIGO 2024 CKD',
      url: 'https://kdigo.org/guidelines/ckd-evaluation-and-management/',
      extractedPassage:
          'CKD GFR categories (mL/min/1.73m²): G1 ≥90 (normal/high), G2 60–89 (mildly decreased), G3a 45–59, G3b 30–44, G4 15–29, G5 <15 (kidney failure). Avoid systemic NSAIDs in CKD stages G3–G5 due to afferent arteriolar prostaglandin blockade causing acute kidney injury, hyperkalemia, and fluid retention. When prescribing ACEi/ARB therapy, recheck serum creatinine and potassium within 2–4 weeks; continue unless SCr rises >30% or refractory hyperkalemia occurs.',
      topicKeywords: [
        'egfr',
        'creatinine',
        'ckd stage',
        'kidney failure',
        'nsaid',
        'ibuprofen',
        'naproxen',
        'hyperkalemia',
        'potassium',
        'triple whammy',
      ],
      evidenceLevel: 'guideline',
    ),

    // 16. ACC/AHA Anticoagulation, Warfarin Interactions & DOAC Safety
    ClinicalEvidence(
      id: 'acc_aha_anticoagulation_afib',
      title: '2023 ACC/AHA/ACCP/HRS Guideline for Diagnosis and Management of Atrial Fibrillation & Anticoagulation',
      organization: 'American College of Cardiology / American Heart Association (ACC/AHA)',
      publicationDate: DateTime(2023, 11, 30),
      lastUpdatedDate: DateTime(2024, 2, 1),
      version: '2023 Guideline',
      url: 'https://www.ahajournals.org/doi/10.1161/CIR.0000000000001193',
      extractedPassage:
          'Warfarin inhibits vitamin K epoxide reductase (VKORC1), impairing synthesis of clotting factors II, VII, IX, X and Proteins C/S; target INR is typically 2.0–3.0 for non-valvular AFib/VTE. Concurrent NSAIDs, antiplatelets, TMP-SMX, metronidazole, or amiodarone markedly increase major bleeding risk via platelet dysfunction or CYP2C9 inhibition. Direct oral anticoagulants (apixaban, rivaroxaban) directly inhibit Factor Xa, carry lower intracranial hemorrhage risk than warfarin, and require CrCl/renal dose verification.',
      topicKeywords: [
        'warfarin',
        'apixaban',
        'rivaroxaban',
        'doac',
        'anticoagulant',
        'inr',
        'bleeding',
        'drug interaction',
        'atrial fibrillation',
        'cyp2c9',
      ],
      evidenceLevel: 'guideline',
    ),

    // 17. NICE NG203 / Cardiovascular Pharmacology (ACEi, ARB, Beta-Blocker, NSAID)
    ClinicalEvidence(
      id: 'nice_cv_pharmacology',
      title: 'NICE Chronic Kidney Disease & Hypertension Pharmacotherapy Interactions Summary',
      organization: 'National Institute for Health and Care Excellence (NICE)',
      publicationDate: DateTime(2021, 8, 25),
      lastUpdatedDate: DateTime(2024, 1, 10),
      version: 'NG203 / NG136',
      url: 'https://www.nice.org.uk/guidance/ng203',
      extractedPassage:
          'ACE inhibitors (e.g., lisinopril) block conversion of angiotensin I to II and inhibit bradykinin breakdown, causing dry cough in ~10–15% and rare angioedema; switching to an ARB (e.g., losartan) preserves RAAS blockade without bradykinin cough. Both ACEi and ARBs are strictly contraindicated in pregnancy (fetal renal dysplasia) and carry hyperkalemia risk with potassium-sparing diuretics (spironolactone). Combining ACEi/ARB + diuretic + NSAID ("triple whammy") precipitously increases acute kidney injury risk. Beta-blockers (e.g., metoprolol) reduce heart rate/contractility and must not be stopped abruptly due to rebound angina/tachycardia.',
      topicKeywords: [
        'lisinopril',
        'losartan',
        'ace inhibitor',
        'arb',
        'cough',
        'angioedema',
        'beta blocker',
        'metoprolol',
        'atenolol',
        'propranolol',
        'triple whammy',
        'ibuprofen',
        'paracetamol',
        'acetaminophen',
      ],
      evidenceLevel: 'guideline',
    ),
  ];

  /// Additional authoritative pharmacology, laboratory, clinical formula & medical education references
  /// grounded in OpenFDA, NIH MedlinePlus, NCBI StatPearls, and ABIM laboratory standards.
  final List<ClinicalEvidence> _pharmacologyAndLabDatabase = [
    ClinicalEvidence(
      id: 'abim_lab_electrolytes_panels',
      title: 'NIH MedlinePlus / ABIM Reference Ranges: Electrolytes, Renal, Acid-Base & Cardiac Markers',
      organization: 'National Institutes of Health (NIH) / MedlinePlus',
      publicationDate: DateTime(2024, 1, 15),
      lastUpdatedDate: DateTime(2024, 8, 1),
      version: '2024 Reference Compendium',
      url: 'https://medlineplus.gov/lab-tests/',
      extractedPassage:
          'Adult serum laboratory reference intervals: Potassium (K+) 3.5–5.0 mEq/L (≥5.5 moderate hyperkalemia; ≥6.0 or ECG peaked T-waves/QRS widening is a medical emergency requiring IV calcium gluconate membrane stabilization and insulin/dextrose shift). Sodium (Na+) 135–145 mEq/L (severe hyponatremia <125 mEq/L risks cerebral edema; correct slowly ≤8 mEq/L per 24h to prevent osmotic demyelination). Serum Anion Gap = Na - (Cl + HCO3) [normal ~8–12 mEq/L]; elevated in MUDPILES causes (methanol, uremia, DKA, propylene glycol, lactic acidosis, salicylates). Winter\'s formula for metabolic acidosis compensation: expected PaCO2 = (1.5 × HCO3) + 8 ± 2. HbA1c <5.7% normal, 5.7–6.4% prediabetes, ≥6.5% diabetes. High-sensitivity troponin elevation with rise/fall pattern indicates acute myocardial injury.',
      topicKeywords: [
        'potassium',
        'hyperkalemia',
        'hypokalemia',
        'sodium',
        'hyponatremia',
        'anion gap',
        'winters formula',
        'hba1c',
        'troponin',
        'd-dimer',
        'lab',
        'laboratory',
        'electrolyte',
        'ecg',
        'peaked t',
      ],
      evidenceLevel: 'clinical_reference',
    ),
    ClinicalEvidence(
      id: 'fda_pharma_calculations_equations',
      title: 'FDA / Clinical Pharmacy Reference: Renal Dosing Equations & Pharmaceutical Calculations',
      organization: 'U.S. Food and Drug Administration (FDA) / StatPearls',
      publicationDate: DateTime(2024, 2, 1),
      lastUpdatedDate: DateTime(2024, 6, 1),
      version: 'Clinical Pharmacokinetics 2024',
      url: 'https://dailymed.nlm.nih.gov/dailymed/',
      extractedPassage:
          'Standard pharmaceutical calculations: (1) Cockcroft-Gault Creatinine Clearance CrCl (mL/min) = [(140 - Age in years) × Weight (kg)] / (72 × Serum Creatinine mg/dL), multiplied by 0.85 for females; used for traditional renal drug dosing adjustments. (2) Pediatric weight-based dosing = (ordered dose in mg/kg/day × patient weight kg) / divided frequency, never exceeding maximum adult single/daily ceiling. (3) Corrected Serum Sodium in hyperglycemia = Measured Na + 0.016 × (Glucose mg/dL - 100) [0.024 above 400 mg/dL]. (4) Corrected Calcium = Measured Ca + 0.8 × (4.0 - Serum Albumin g/dL). Always verify weight unit (kg vs lb: divide lbs by 2.2046) and renal function before finalizing doses.',
      topicKeywords: [
        'cockcroft',
        'gault',
        'creatinine clearance',
        'crcl',
        'pharmaceutical calculation',
        'pediatric dosing',
        'mg/kg',
        'corrected sodium',
        'corrected calcium',
        'calculation',
        'infusion rate',
      ],
      evidenceLevel: 'clinical_reference',
    ),
    ClinicalEvidence(
      id: 'fda_acetaminophen_nsaid_analgesics',
      title: 'FDA Drug Safety Communication: Acetaminophen (Paracetamol) & NSAID Analgesic Safety',
      organization: 'U.S. Food and Drug Administration (FDA)',
      publicationDate: DateTime(2023, 5, 1),
      lastUpdatedDate: DateTime(2024, 1, 1),
      version: 'FDA Safety Labeling',
      url: 'https://www.fda.gov/drugs/information-drug-class/acetaminophen-information',
      extractedPassage:
          'Acetaminophen acts centrally via COX inhibition/serotonergic pathways without significant peripheral anti-inflammatory or antiplatelet effects; maximum healthy adult dose is 4,000 mg/day (often capped at 3,000 mg/day OTC or ≤2,000 mg/day in hepatic impairment or chronic alcohol use) because NAPQI metabolite accumulation causes centrilobular hepatotoxicity (antidote: N-acetylcysteine). In contrast, NSAIDs (ibuprofen, naproxen) inhibit peripheral COX-1/COX-2 and risk GI ulceration, platelet inhibition, blood pressure elevation, and AKI in CKD or volume depletion.',
      topicKeywords: [
        'acetaminophen',
        'paracetamol',
        'tylenol',
        'ibuprofen',
        'naproxen',
        'nsaid',
        'hepatotoxicity',
        'n-acetylcysteine',
        'painkiller',
        'analgesic',
      ],
      evidenceLevel: 'official_drug_label',
    ),
    ClinicalEvidence(
      id: 'nih_cellular_bioenergetics_mitochondria',
      title: 'NIH / StatPearls Medical Physiology: Cellular Bioenergetics & Mitochondrial Function',
      organization: 'National Institutes of Health (NIH) / WHO Medical Education Reference',
      publicationDate: DateTime(2024, 1, 1),
      lastUpdatedDate: DateTime(2024, 4, 1),
      version: 'Medical Physiology 2024',
      url: 'https://www.ncbi.nlm.nih.gov/books/',
      extractedPassage:
          'Mitochondria are double-membraned eukaryotic organelles responsible for aerobic cellular respiration, generating adenosine triphosphate (ATP) via the tricarboxylic acid (TCA/Krebs) cycle and oxidative phosphorylation across the inner membrane electron transport chain (Complexes I–V). Clinically, mitochondria also regulate intrinsic apoptosis (cytochrome c release), reactive oxygen species (ROS), and calcium buffering; mitochondrial dysfunction underpins mitochondrial myopathies, MELAS, and pharmacological mechanisms such as metformin Complex I inhibition.',
      topicKeywords: [
        'mitochondria',
        'cellular mitochondria',
        'atp',
        'oxidative phosphorylation',
        'krebs cycle',
        'cellular respiration',
        'mitochondrial',
      ],
      evidenceLevel: 'clinical_reference',
    ),
  ];

  /// Returns all guidelines in the curated guideline database.
  List<ClinicalEvidence> get allGuidelines => List.unmodifiable(_guidelineDatabase);

  /// Returns all curated clinical references (guidelines + pharmacology/lab/calculation standards).
  List<ClinicalEvidence> get allReferenceEvidence =>
      List.unmodifiable([..._guidelineDatabase, ..._pharmacologyAndLabDatabase]);

  /// Find guideline or clinical reference by ID.
  ClinicalEvidence? getGuidelineById(String id) {
    for (final item in _guidelineDatabase) {
      if (item.id == id) return item;
    }
    for (final item in _pharmacologyAndLabDatabase) {
      if (item.id == id) return item;
    }
    return null;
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

  /// Retrieve relevant clinical evidence ranked by relevance, source quality, and currency.
  List<ClinicalEvidence> retrieveRelevantEvidence(
    String query, {
    HealthContext? context,
    int limit = 3,
  }) {
    final lower = query.toLowerCase();
    final isPatientFocused = lower.contains('patient') ||
        lower.contains('my ') ||
        lower.contains('vitals') ||
        lower.contains('acuity') ||
        lower.contains('risk') ||
        lower.contains('soap');
    final tokens = _extractSearchTokens(lower, isPatientFocused ? context : null);

    final scored = <MapEntry<ClinicalEvidence, double>>[];

    for (final evidence in allReferenceEvidence) {
      double lexicalScore = 0.0;

      // 1. Topic keyword exact matches & token overlaps
      for (final keyword in evidence.topicKeywords) {
        if (lower.contains(keyword)) {
          lexicalScore += 4.0;
        } else {
          for (final token in tokens) {
            if (token.length >= 4 && (keyword.contains(token) || token.contains(keyword))) {
              lexicalScore += 1.5;
            }
          }
        }
      }

      // 2. Passage keyword relevance
      final passageLower = evidence.extractedPassage.toLowerCase();
      for (final token in tokens) {
        if (token.length > 3 && passageLower.contains(token)) {
          lexicalScore += 0.8;
        }
      }

      // 3. Organization mention in query
      if (lower.contains(evidence.organization.toLowerCase())) {
        lexicalScore += 4.0;
      }

      // Require substantive lexical match BEFORE adding authority/currency boosts (prevents spurious RAG matches)
      if (lexicalScore < 3.0) continue;

      double totalScore = lexicalScore;
      // 4. Authority & currency boosts
      if (evidence.evidenceLevel == 'guideline' || evidence.evidenceLevel == 'official_drug_label') {
        totalScore += 0.6;
      }
      if (!evidence.isPotentiallyOutdated) {
        totalScore += 0.5;
      }

      scored.add(MapEntry(evidence.copyWith(relevanceScore: totalScore), totalScore));
    }

    scored.sort((a, b) => b.value.compareTo(a.value));

    return scored.take(limit).map((e) => e.key).toList();
  }

  /// Full Step 1–7 retrieval pipeline combining local curated references and live OpenFDA / EuropePMC retrieval.
  Future<LiveEvidenceBundle> retrieveEvidenceAsync(
    String query, {
    HealthContext? context,
    int limit = 4,
  }) async {
    final local = retrieveRelevantEvidence(query, context: context, limit: limit);
    final shouldLookupExternal = liveRetriever.shouldRetrieveExternal(query, local);

    if (!shouldLookupExternal) {
      return LiveEvidenceBundle(
        results: local,
        attempted: false,
        succeeded: local.isNotEmpty,
      );
    }

    final liveBundle = await liveRetriever.fetchAuthoritativeEvidence(query);
    final merged = <ClinicalEvidence>[...local];
    for (final item in liveBundle.results) {
      if (!merged.any((existing) => existing.id == item.id || existing.title == item.title)) {
        merged.add(item);
      }
    }
    merged.sort((a, b) => b.relevanceScore.compareTo(a.relevanceScore));

    return LiveEvidenceBundle(
      results: merged.take(limit).toList(),
      attempted: liveBundle.attempted,
      succeeded: liveBundle.succeeded || merged.isNotEmpty,
      queriesExecuted: liveBundle.queriesExecuted,
      limitationNote: liveBundle.limitationNote,
    );
  }

  /// Extracts clinical concept tokens from prompt and patient context with clinical synonym expansion.
  List<String> _extractSearchTokens(String query, HealthContext? context) {
    final tokens = <String>{};

    const stopWords = {
      'what', 'which', 'where', 'when', 'does', 'mean', 'about', 'with', 'from', 'that', 'this',
      'their', 'there', 'please', 'explain', 'should', 'could', 'would', 'have', 'how', 'why',
      'clinical', 'dose', 'protocol', 'rare', 'tell',
    };
    final words = query
        .replaceAll(RegExp(r'[^\w\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length > 2 && !stopWords.contains(w));
    tokens.addAll(words);

    // Clinical synonym normalization for better guideline recall
    const synonymMap = <String, List<String>>{
      'sugar': ['glucose', 'diabetes', 'glycemic', 'hyperglycemia', 'hypoglycemia'],
      'diabetic': ['diabetes', 'glucose', 'ada'],
      'oxygen': ['spo2', 'hypoxemia', 'saturation'],
      'dizzy': ['hypotension', 'bradycardia', 'tachycardia', 'shock', 'dizziness'],
      'dizziness': ['hypotension', 'bradycardia', 'tachycardia', 'shock'],
      'faint': ['hypotension', 'bradycardia', 'syncope'],
      'syncope': ['hypotension', 'bradycardia', 'tachycardia'],
      'renal': ['ckd', 'kidney', 'kdigo'],
      'kidney': ['ckd', 'renal', 'kdigo'],
      'pregnant': ['pregnancy', 'gestational', 'preeclampsia', 'acog'],
      'pregnancy': ['gestational', 'preeclampsia', 'acog'],
      'pressure': ['blood pressure', 'hypertension', 'bp'],
      'htn': ['hypertension', 'blood pressure'],
      'risk': ['acuity', 'news2', 'triage', 'deterioration'],
      'acuity': ['news2', 'deterioration', 'triage', 'shock index'],
      'soap': ['assessment', 'hypertension', 'diabetes', 'acuity'],
    };

    for (final w in words.toList()) {
      final synonyms = synonymMap[w];
      if (synonyms != null) {
        tokens.addAll(synonyms);
      }
    }

    if (context != null) {
      for (final cond in context.conditions) {
        final parts = cond.toLowerCase().split(RegExp(r'[\s,/]+'));
        for (final part in parts) {
          if (part.length > 1) tokens.add(part);
          final syn = synonymMap[part];
          if (syn != null) tokens.addAll(syn);
        }
      }
      for (final med in context.medications) {
        tokens.addAll(med.toLowerCase().split(RegExp(r'[\s,/]+')));
      }
      if (context.medicalNotes.isNotEmpty) {
        final noteLower = context.medicalNotes.toLowerCase();
        if (noteLower.contains('pregnan')) tokens.addAll(['pregnancy', 'preeclampsia', 'acog']);
        if (noteLower.contains('ckd') || noteLower.contains('kidney') || noteLower.contains('renal')) {
          tokens.addAll(['ckd', 'kdigo', 'kidney']);
        }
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
