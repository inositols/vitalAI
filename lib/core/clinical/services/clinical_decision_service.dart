import 'dart:math' as math;

import '../../../features/ai_assistant/data/models/health_context.dart';
import '../../../features/patients/data/models/patient_model.dart';
import '../../../features/vitals/data/models/vital_record.dart';

/// Clinical acuity tier aligned with NEWS2 physiological risk stratification.
enum ClinicalAcuityLevel {
  low('Low Acuity', 'low'),
  moderate('Moderate Risk', 'moderate'),
  high('High Risk', 'high'),
  critical('Critical / Emergent', 'critical');

  final String label;
  final String riskCardLevel;
  const ClinicalAcuityLevel(this.label, this.riskCardLevel);
}

/// Condition-adjusted blood pressure target derived from authoritative guidelines.
class ClinicalBpTarget {
  final double targetSystolic;
  final double targetDiastolic;
  final String guidelineSource;
  final String citationId;
  final String rationale;

  const ClinicalBpTarget({
    required this.targetSystolic,
    required this.targetDiastolic,
    required this.guidelineSource,
    required this.citationId,
    required this.rationale,
  });

  String get formattedTarget => '<${targetSystolic.toInt()}/${targetDiastolic.toInt()} mmHg';
}

/// Derived cardiovascular and hemodynamic parameters computed from recorded vitals.
class DerivedHemodynamics {
  final double? meanArterialPressure;
  final double? pulsePressure;
  final double? shockIndex;
  final List<String> clinicalNotes;

  const DerivedHemodynamics({
    this.meanArterialPressure,
    this.pulsePressure,
    this.shockIndex,
    this.clinicalNotes = const [],
  });

  bool get hasAny =>
      meanArterialPressure != null || pulsePressure != null || shockIndex != null;
}

/// Patient-specific clinical safety or interaction alert.
class SafetyAlert {
  final String title;
  final String severity; // 'critical', 'high', 'moderate', 'info'
  final String message;
  final String? recommendation;
  final String? citationId;

  const SafetyAlert({
    required this.title,
    required this.severity,
    required this.message,
    this.recommendation,
    this.citationId,
  });
}

/// Real longitudinal 7-day vs prior 7-day vital comparison without synthetic data.
class VitalComparisonSummary {
  final List<double> currentWindowSystolic;
  final List<double> previousWindowSystolic;
  final List<String> dayLabels;
  final double? currentAvgSystolic;
  final double? currentAvgDiastolic;
  final double? previousAvgSystolic;
  final double? previousAvgDiastolic;
  final double? systolicDelta;
  final String latestReadingText;
  final String latestTimestampText;
  final bool hasEnoughData;

  const VitalComparisonSummary({
    this.currentWindowSystolic = const [],
    this.previousWindowSystolic = const [],
    this.dayLabels = const [],
    this.currentAvgSystolic,
    this.currentAvgDiastolic,
    this.previousAvgSystolic,
    this.previousAvgDiastolic,
    this.systolicDelta,
    required this.latestReadingText,
    required this.latestTimestampText,
    required this.hasEnoughData,
  });
}

/// Structured, deterministic clinical decision support assessment for a patient.
class ClinicalAssessment {
  final ClinicalAcuityLevel acuityLevel;
  final int news2Score;
  final int compositeAcuityScore;
  final double riskPercentage;
  final ClinicalBpTarget bpTarget;
  final String? bpClassification;
  final bool isAtBpTarget;
  final DerivedHemodynamics hemodynamics;
  final List<SafetyAlert> alerts;
  final List<String> contributingFactors;
  final List<String> clinicalNextSteps;
  final List<String> relevantGuidelineIds;
  final bool hasCriticalAlert;
  final String clinicalSummary;

  const ClinicalAssessment({
    required this.acuityLevel,
    required this.news2Score,
    required this.compositeAcuityScore,
    required this.riskPercentage,
    required this.bpTarget,
    this.bpClassification,
    this.isAtBpTarget = true,
    required this.hemodynamics,
    this.alerts = const [],
    this.contributingFactors = const [],
    this.clinicalNextSteps = const [],
    this.relevantGuidelineIds = const [],
    required this.hasCriticalAlert,
    required this.clinicalSummary,
  });

  /// Formats clinician-facing telemetry block for prompt injection or clinical review.
  String toClinicianContextString() {
    final buf = StringBuffer();
    buf.writeln('=== COMPUTED CLINICAL DECISION SUPPORT (DETERMINISTIC) ===');
    buf.writeln(
      '• Acuity Stratification: ${acuityLevel.label} '
      '(NEWS2-inspired score: $news2Score, Composite Acuity: $compositeAcuityScore)',
    );
    buf.writeln(
      '• Personalized BP Target: ${bpTarget.formattedTarget} '
      '(${bpTarget.guidelineSource}: ${bpTarget.rationale})',
    );
    if (bpClassification != null) {
      buf.writeln('• BP Classification: $bpClassification');
    }
    if (hemodynamics.hasAny) {
      final parts = <String>[];
      if (hemodynamics.meanArterialPressure != null) {
        parts.add('MAP ${hemodynamics.meanArterialPressure!.toStringAsFixed(0)} mmHg');
      }
      if (hemodynamics.pulsePressure != null) {
        parts.add('Pulse Pressure ${hemodynamics.pulsePressure!.toStringAsFixed(0)} mmHg');
      }
      if (hemodynamics.shockIndex != null) {
        parts.add('Shock Index ${hemodynamics.shockIndex!.toStringAsFixed(2)}');
      }
      buf.writeln('• Derived Hemodynamics: ${parts.join(' | ')}');
      for (final note in hemodynamics.clinicalNotes) {
        buf.writeln('  - $note');
      }
    }
    if (alerts.isNotEmpty) {
      buf.writeln('• Active Clinical & Safety Alerts (${alerts.length}):');
      for (final a in alerts) {
        buf.writeln('  [${a.severity.toUpperCase()}] ${a.title}: ${a.message}');
        if (a.recommendation != null) {
          buf.writeln('    -> Action: ${a.recommendation}');
        }
      }
    }
    if (clinicalNextSteps.isNotEmpty) {
      buf.writeln('• Recommended Point-of-Care Next Steps:');
      for (final s in clinicalNextSteps) {
        buf.writeln('  - $s');
      }
    }
    return buf.toString();
  }
}

/// Deterministic, zero-hallucination Clinical Decision Support (CDS) engine.
/// Evaluates physiological vitals, condition-adjusted targets (ACC/AHA, NICE, KDIGO, ADA, ACOG, WHO),
/// derived hemodynamics (MAP, Pulse Pressure, Shock Index), NEWS2-inspired acuity, and medication/allergy safety.
class ClinicalDecisionService {
  const ClinicalDecisionService();

  /// Evaluates all available clinical inputs for a patient into an actionable [ClinicalAssessment].
  ClinicalAssessment evaluatePatient({
    PatientModel? patient,
    HealthContext? context,
    VitalRecord? latestRecord,
    List<VitalRecord> history = const [],
    double? overrideSystolic,
    double? overrideDiastolic,
    double? overridePulse,
    double? overrideSpo2,
    double? overrideTemp,
    double? overrideGlucose,
  }) {
    final conditions = patient?.medicalConditions ?? context?.conditions ?? const <String>[];
    final medications = patient?.medications ?? context?.medications ?? const <String>[];
    final allergies = patient?.allergies ?? context?.allergies ?? const <String>[];
    final medicalNotes = patient?.notes ?? context?.medicalNotes ?? '';

    final modifiers = _extractConditionModifiers(conditions, medicalNotes);
    final bpTarget = resolveBpTarget(conditions: conditions, medicalNotes: medicalNotes);

    final sys = overrideSystolic ?? latestRecord?.systolic ?? context?.bpSystolicTrend.average;
    final dia = overrideDiastolic ?? latestRecord?.diastolic ?? context?.bpDiastolicTrend.average;
    final pulse = overridePulse ?? latestRecord?.pulseRate ?? context?.pulseTrend.average;
    final spo2 = overrideSpo2 ?? latestRecord?.oxygenSaturation ?? context?.spo2Trend.average;
    final temp = overrideTemp ?? latestRecord?.bodyTemperature ?? context?.tempTrend.average;
    final glucose = overrideGlucose ?? latestRecord?.glucoseValue ?? context?.glucoseTrend.average;

    final alerts = <SafetyAlert>[];
    final factors = <String>[];
    final nextSteps = <String>[];
    final guidelineIds = <String>{bpTarget.citationId};

    int news2Score = 0;
    int maxSingleParamNews2 = 0;
    int compositeModifier = 0;

    void addParamScore(int pts) {
      news2Score += pts;
      if (pts > maxSingleParamNews2) maxSingleParamNews2 = pts;
    }

    // 1. Evaluate Blood Pressure against personalized targets
    String? bpClassification;
    bool atTarget = true;
    if (sys != null && dia != null) {
      bpClassification = classifyBloodPressure(
        systolic: sys,
        diastolic: dia,
        bpTarget: bpTarget,
        isPregnant: modifiers.isPregnant,
        hasCkd: modifiers.hasCkd,
        hasDiabetes: modifiers.hasDiabetes,
      );
      atTarget = sys < bpTarget.targetSystolic && dia < bpTarget.targetDiastolic;

      // NEWS2 Systolic scoring
      if (sys <= 90) {
        addParamScore(3);
        alerts.add(SafetyAlert(
          title: 'Acute Hypotension (SBP ${sys.toInt()} mmHg)',
          severity: 'critical',
          message: 'Systolic BP ≤90 mmHg risks organ hypoperfusion.',
          recommendation: 'Assess perfusion, orthostasis, sepsis/volume status, and hold antihypertensives.',
          citationId: 'nice_ng51_acuity',
        ));
        guidelineIds.add('nice_ng51_acuity');
      } else if (sys <= 100) {
        addParamScore(2);
        factors.add('Low-normal systolic BP (${sys.toInt()} mmHg)');
      } else if (sys <= 110) {
        addParamScore(1);
      } else if (sys >= 220) {
        addParamScore(3);
      }

      // Hypertension & Obstetric Thresholds
      if (modifiers.isPregnant && (sys >= 160 || dia >= 110)) {
        compositeModifier += 3;
        guidelineIds.add('acog_gestational_htn');
        alerts.add(SafetyAlert(
          title: 'Severe Pregnancy Hypertension (${sys.toInt()}/${dia.toInt()} mmHg)',
          severity: 'critical',
          message: 'Meets ACOG severe gestational hypertension/preeclampsia crisis threshold (≥160/110 mmHg).',
          recommendation: 'Urgent obstetric triage for severe preeclampsia screening and IV antihypertensive therapy.',
          citationId: 'acog_gestational_htn',
        ));
      } else if (modifiers.isPregnant && (sys >= 140 || dia >= 90)) {
        compositeModifier += 2;
        guidelineIds.add('acog_gestational_htn');
        alerts.add(SafetyAlert(
          title: 'Gestational Hypertension Alert (${sys.toInt()}/${dia.toInt()} mmHg)',
          severity: 'high',
          message: 'BP ≥140/90 mmHg in pregnancy requires preeclampsia evaluation (ACOG Bulletin 222).',
          recommendation: 'Repeat BP in 4h, order urine protein/CBC/LFTs/creatinine, screen for headache or visual changes.',
          citationId: 'acog_gestational_htn',
        ));
      } else if (sys > 180 || dia > 120 || (sys >= 180 && dia >= 120)) {
        compositeModifier += 3;
        guidelineIds.add('acc_aha_hypertensive_crisis');
        alerts.add(SafetyAlert(
          title: 'Hypertensive Crisis Range (${sys.toInt()}/${dia.toInt()} mmHg)',
          severity: 'critical',
          message: 'Exceeds ACC/AHA >180/120 mmHg severe hypertension threshold.',
          recommendation: 'Screen immediately for end-organ damage (chest pain, dyspnea, neuro deficits, AKI); treat as Emergency if positive.',
          citationId: 'acc_aha_hypertensive_crisis',
        ));
      } else if (!atTarget) {
        if (sys >= 140 || dia >= 90) {
          compositeModifier += 2;
          guidelineIds.addAll(['acc_aha_2024_bp', 'nice_ng136_bp']);
          factors.add('BP ${sys.toInt()}/${dia.toInt()} mmHg exceeds Stage 2 / NICE threshold (target ${bpTarget.formattedTarget})');
        } else {
          compositeModifier += 1;
          guidelineIds.addAll(['acc_aha_2024_bp', 'nice_ng136_bp']);
          factors.add('BP ${sys.toInt()}/${dia.toInt()} mmHg above personalized target (${bpTarget.formattedTarget})');
        }
      }
    }

    // 2. Derived Hemodynamics (MAP, Pulse Pressure, Shock Index)
    final hemodynamics = computeHemodynamics(systolic: sys, diastolic: dia, pulseRate: pulse);
    if (hemodynamics.shockIndex != null && hemodynamics.shockIndex! >= 1.0) {
      compositeModifier += 3;
      guidelineIds.add('nice_ng51_acuity');
      alerts.add(SafetyAlert(
        title: 'Elevated Shock Index (${hemodynamics.shockIndex!.toStringAsFixed(2)})',
        severity: 'critical',
        message: 'Heart rate exceeds systolic BP (HR/SBP ≥ 1.0), suggesting occult hemodynamic instability or shock.',
        recommendation: 'Immediate physician evaluation, volume/sepsis/hemorrhage workup, and continuous monitoring.',
        citationId: 'nice_ng51_acuity',
      ));
    }
    if (hemodynamics.meanArterialPressure != null && hemodynamics.meanArterialPressure! < 65) {
      compositeModifier += 2;
      guidelineIds.add('nice_ng51_acuity');
      alerts.add(SafetyAlert(
        title: 'Low Mean Arterial Pressure (${hemodynamics.meanArterialPressure!.toStringAsFixed(0)} mmHg)',
        severity: 'critical',
        message: 'MAP <65 mmHg falls below critical end-organ autoregulatory perfusion threshold.',
        recommendation: 'Urgent hemodynamic assessment for hypoperfusion.',
        citationId: 'nice_ng51_acuity',
      ));
    }

    // 3. SpO2 Evaluation
    if (spo2 != null) {
      guidelineIds.add('who_pulse_oximetry');
      if (spo2 <= 91) {
        addParamScore(3);
        alerts.add(SafetyAlert(
          title: 'Severe Hypoxemia (SpO₂ ${spo2.toStringAsFixed(0)}%)',
          severity: 'critical',
          message: 'Peripheral oxygen saturation ≤91% requires urgent respiratory triage (WHO / NEWS2 red-flag).',
          recommendation: 'Initiate supplemental oxygen immediately, assess airway/breathing, and escalate to emergency care.',
          citationId: 'who_pulse_oximetry',
        ));
      } else if (spo2 <= 94) {
        addParamScore(2);
        factors.add('Mild–moderate hypoxemia (SpO₂ ${spo2.toStringAsFixed(0)}%)');
        alerts.add(SafetyAlert(
          title: 'Suboptimal Oxygenation (SpO₂ ${spo2.toStringAsFixed(0)}%)',
          severity: 'high',
          message: 'SpO₂ 92–94% falls below normal adult resting baseline (95–100%).',
          recommendation: 'Verify oximeter waveform/perfusion and evaluate respiratory status or chronic lung baseline.',
          citationId: 'who_pulse_oximetry',
        ));
      }
    }

    // 4. Heart Rate Evaluation
    if (pulse != null) {
      guidelineIds.add('aha_heart_rate_standards');
      if (pulse <= 40) {
        addParamScore(3);
        alerts.add(SafetyAlert(
          title: 'Severe Bradycardia (${pulse.toInt()} bpm)',
          severity: 'critical',
          message: 'Heart rate ≤40 bpm risks inadequate cardiac output or high-grade conduction block.',
          recommendation: 'Obtain 12-lead ECG, review nodal-blocking drugs, and assess for syncope/chest pain.',
          citationId: 'aha_heart_rate_standards',
        ));
      } else if (pulse <= 50) {
        addParamScore(1);
        factors.add('Bradycardia (${pulse.toInt()} bpm)');
      } else if (pulse >= 131) {
        addParamScore(3);
        alerts.add(SafetyAlert(
          title: 'Marked Tachycardia (${pulse.toInt()} bpm)',
          severity: 'critical',
          message: 'Resting pulse ≥131 bpm indicates high physiological stress or tachyarrhythmia.',
          recommendation: 'Assess for fever, hypoxia, hypovolemia, sepsis, thyroid excess, or arrhythmia (ECG).',
          citationId: 'aha_heart_rate_standards',
        ));
      } else if (pulse >= 111) {
        addParamScore(2);
        factors.add('Tachycardia (${pulse.toInt()} bpm)');
      } else if (pulse > 100) {
        addParamScore(1);
        factors.add('Mild tachycardia (${pulse.toInt()} bpm)');
      }
    }

    // 5. Temperature Evaluation
    if (temp != null) {
      guidelineIds.add('cdc_nih_fever_guidelines');
      if (temp <= 35.0) {
        addParamScore(3);
        alerts.add(SafetyAlert(
          title: 'Hypothermia (${temp.toStringAsFixed(1)} °C)',
          severity: 'critical',
          message: 'Core temperature ≤35.0 °C (95.0 °F) indicates clinically significant hypothermia or severe sepsis.',
          recommendation: 'Active rewarming and sepsis/exposure workup.',
          citationId: 'cdc_nih_fever_guidelines',
        ));
      } else if (temp <= 36.0) {
        addParamScore(1);
      } else if (temp >= 40.0) {
        addParamScore(2);
        compositeModifier += 2;
        alerts.add(SafetyAlert(
          title: 'Hyperpyrexia (${temp.toStringAsFixed(1)} °C)',
          severity: 'critical',
          message: 'Temperature ≥40.0 °C (104.0 °F) carries risk of neurological injury and severe systemic illness.',
          recommendation: 'Urgent emergency evaluation, cooling measures, and infectious/toxin workup.',
          citationId: 'cdc_nih_fever_guidelines',
        ));
      } else if (temp >= 39.1) {
        addParamScore(2);
        factors.add('High fever (${temp.toStringAsFixed(1)} °C)');
      } else if (temp >= 38.0) {
        addParamScore(1);
        factors.add('Fever / Pyrexia (${temp.toStringAsFixed(1)} °C)');
      }
    }

    // 6. Glucose Evaluation
    if (glucose != null) {
      guidelineIds.addAll(['ada_2024_diabetes', 'ada_2024_glycemic_safety']);
      if (glucose < 54) {
        compositeModifier += 3;
        alerts.add(SafetyAlert(
          title: 'Level 2 Critical Hypoglycemia (${glucose.toStringAsFixed(0)} mg/dL)',
          severity: 'critical',
          message: 'Blood glucose <54 mg/dL (<3.0 mmol/L) poses acute neuroglycopenic danger (ADA 2024).',
          recommendation: 'Administer rapid-acting carbohydrates immediately (or glucagon/IV dextrose if altered) and recheck in 15 minutes.',
          citationId: 'ada_2024_glycemic_safety',
        ));
      } else if (glucose < 70) {
        compositeModifier += 2;
        alerts.add(SafetyAlert(
          title: 'Level 1 Hypoglycemia (${glucose.toStringAsFixed(0)} mg/dL)',
          severity: 'high',
          message: 'Blood glucose <70 mg/dL (<3.9 mmol/L) requires prompt glycemic correction.',
          recommendation: 'Treat with 15g fast-acting carbohydrate, recheck in 15 min, and review insulin/sulfonylurea dosing.',
          citationId: 'ada_2024_glycemic_safety',
        ));
      } else if (glucose >= 250) {
        compositeModifier += 2;
        alerts.add(SafetyAlert(
          title: 'Marked Hyperglycemia (${glucose.toStringAsFixed(0)} mg/dL)',
          severity: 'high',
          message: 'Glucose ≥250 mg/dL warrants evaluation for dehydration, infection, or DKA/HHS.',
          recommendation: 'Assess ketones/anion gap, hydration status, and medication adherence.',
          citationId: 'ada_2024_glycemic_safety',
        ));
      } else if (glucose >= 180) {
        compositeModifier += 1;
        factors.add('Hyperglycemia (${glucose.toStringAsFixed(0)} mg/dL)');
      }
    }

    // 7. Acute Longitudinal Variability / Spike Detection from real history
    if (history.length >= 2 && sys != null) {
      final bpHist = history.where((r) => r.systolic != null).toList();
      if (bpHist.length >= 2) {
        final priorRecords = bpHist.sublist(0, bpHist.length - 1);
        final priorMean =
            priorRecords.map((r) => r.systolic!).reduce((a, b) => a + b) / priorRecords.length;
        final delta = sys - priorMean;
        if (delta >= 20) {
          compositeModifier += 1;
          factors.add('Acute SBP surge (+${delta.toStringAsFixed(0)} mmHg above prior average ${priorMean.toStringAsFixed(0)} mmHg)');
        }
      }
    }

    // 8. Medication, Condition & Allergy Cross-Checks
    final medAlerts = evaluateMedicationAndAllergyRisks(
      medications: medications,
      allergies: allergies,
      conditions: conditions,
      medicalNotes: medicalNotes,
      systolic: sys,
      diastolic: dia,
      pulse: pulse,
      spo2: spo2,
      glucose: glucose,
    );
    for (final a in medAlerts) {
      alerts.add(a);
      if (a.citationId != null) guidelineIds.add(a.citationId!);
      if (a.severity == 'critical') compositeModifier += 2;
      if (a.severity == 'high') compositeModifier += 1;
    }

    // Collect factor strings from alerts if not already added
    for (final a in alerts) {
      if (!factors.contains(a.title)) factors.add(a.title);
    }

    // 9. Determine Final Acuity Tier & Normalized Gauge Percentage
    final compositeScore = news2Score + compositeModifier;
    final hasCritical = alerts.any((a) => a.severity == 'critical') || maxSingleParamNews2 >= 3;

    ClinicalAcuityLevel acuityLevel;
    if (hasCritical || compositeScore >= 6) {
      acuityLevel = ClinicalAcuityLevel.critical;
    } else if (news2Score >= 5 || compositeScore >= 4) {
      acuityLevel = ClinicalAcuityLevel.high;
    } else if (news2Score >= 2 || compositeScore >= 2 || alerts.any((a) => a.severity == 'high')) {
      acuityLevel = ClinicalAcuityLevel.moderate;
    } else {
      acuityLevel = ClinicalAcuityLevel.low;
    }

    final double riskPercentage;
    switch (acuityLevel) {
      case ClinicalAcuityLevel.critical:
        riskPercentage = (78.0 + math.min(compositeScore * 2.5, 21.0)).clamp(78.0, 99.0);
        break;
      case ClinicalAcuityLevel.high:
        riskPercentage = (55.0 + math.min(compositeScore * 4.0, 22.0)).clamp(55.0, 77.0);
        break;
      case ClinicalAcuityLevel.moderate:
        riskPercentage = (28.0 + math.min(compositeScore * 6.0, 24.0)).clamp(28.0, 54.0);
        break;
      case ClinicalAcuityLevel.low:
        riskPercentage = (8.0 + math.min(compositeScore * 8.0, 16.0)).clamp(8.0, 25.0);
        break;
    }

    // 10. Actionable Clinician Next Steps
    for (final a in alerts) {
      if (a.recommendation != null && !nextSteps.contains(a.recommendation!)) {
        nextSteps.add(a.recommendation!);
      }
    }
    if (sys == null && pulse == null && spo2 == null && glucose == null && temp == null) {
      factors.add('No recent physiological readings recorded in profile');
      nextSteps.add('Record baseline vitals (BP, HR, SpO₂, Temp) to establish risk stratification.');
    } else if (nextSteps.isEmpty) {
      nextSteps.add('Current recorded parameters fall within target parameters (${bpTarget.formattedTarget}). Continue routine monitoring.');
    }

    final summaryBuffer = StringBuffer();
    summaryBuffer.write('${acuityLevel.label} (NEWS2 $news2Score, Composite $compositeScore). ');
    if (bpClassification != null) {
      summaryBuffer.write('BP: $bpClassification (Target ${bpTarget.formattedTarget}). ');
    }
    if (alerts.isNotEmpty) {
      summaryBuffer.write('${alerts.length} clinical alert${alerts.length == 1 ? '' : 's'} identified.');
    } else {
      summaryBuffer.write('No acute physiological red flags identified.');
    }

    return ClinicalAssessment(
      acuityLevel: acuityLevel,
      news2Score: news2Score,
      compositeAcuityScore: compositeScore,
      riskPercentage: riskPercentage,
      bpTarget: bpTarget,
      bpClassification: bpClassification,
      isAtBpTarget: atTarget,
      hemodynamics: hemodynamics,
      alerts: alerts,
      contributingFactors: factors,
      clinicalNextSteps: nextSteps,
      relevantGuidelineIds: guidelineIds.toList(),
      hasCriticalAlert: hasCritical,
      clinicalSummary: summaryBuffer.toString().trim(),
    );
  }

  /// Determines condition-specific BP targets using KDIGO 2024, ADA 2024, ACOG 222, and ACC/AHA 2024.
  ClinicalBpTarget resolveBpTarget({
    List<String> conditions = const [],
    String medicalNotes = '',
  }) {
    final modifiers = _extractConditionModifiers(conditions, medicalNotes);

    if (modifiers.isPregnant) {
      return const ClinicalBpTarget(
        targetSystolic: 140,
        targetDiastolic: 90,
        guidelineSource: 'ACOG Bulletin 222',
        citationId: 'acog_gestational_htn',
        rationale: 'Pregnancy threshold ≥140/90 mmHg warrants preeclampsia workup; ≥160/110 mmHg requires urgent triage.',
      );
    }

    if (modifiers.hasCkd) {
      return const ClinicalBpTarget(
        targetSystolic: 120,
        targetDiastolic: 80,
        guidelineSource: 'KDIGO 2024 CKD Guideline',
        citationId: 'kdigo_2024_ckd_bp',
        rationale: 'Adults with CKD and hypertension target standardized office SBP <120 mmHg when tolerated.',
      );
    }

    if (modifiers.hasDiabetes) {
      return const ClinicalBpTarget(
        targetSystolic: 130,
        targetDiastolic: 80,
        guidelineSource: 'ADA 2024 Standards of Care',
        citationId: 'ada_2024_diabetes',
        rationale: 'Individuals with diabetes have a recommended BP target of <130/80 mmHg when safely tolerated.',
      );
    }

    return const ClinicalBpTarget(
      targetSystolic: 120,
      targetDiastolic: 80,
      guidelineSource: 'ACC/AHA 2024 / NICE NG136',
      citationId: 'acc_aha_2024_bp',
      rationale: 'Optimal adult baseline <120/80 mmHg (ACC/AHA Stage 1 at ≥130/80; NICE/WHO diagnostic threshold ≥140/90).',
    );
  }

  /// Classifies a blood pressure reading factoring comorbidities and pregnancy.
  String classifyBloodPressure({
    required double systolic,
    required double diastolic,
    required ClinicalBpTarget bpTarget,
    bool isPregnant = false,
    bool hasCkd = false,
    bool hasDiabetes = false,
  }) {
    if (isPregnant) {
      if (systolic >= 160 || diastolic >= 110) {
        return 'Severe Gestational Hypertension / Preeclampsia Crisis (ACOG ≥160/110)';
      }
      if (systolic >= 140 || diastolic >= 90) {
        return 'Gestational Hypertension Range (ACOG ≥140/90)';
      }
    }

    if (systolic < 90 || diastolic < 50) {
      return 'Hypotension (<90 mmHg systolic)';
    }
    if (systolic > 180 || diastolic > 120 || (systolic >= 180 && diastolic >= 120)) {
      return 'Hypertensive Crisis Range (ACC/AHA >180/120)';
    }
    if (systolic >= 160 || diastolic >= 100) {
      return 'Stage 2 Hypertension (ACC/AHA & NICE Stage 2)';
    }
    if (systolic >= 140 || diastolic >= 90) {
      return 'Stage 2 Hypertension (ACC/AHA 2024) / Stage 1 Clinic HTN (NICE NG136)';
    }
    if (systolic >= 130 || diastolic >= 80) {
      if (hasDiabetes) {
        return 'Stage 1 Hypertension (ACC/AHA) — Above ADA Diabetes Target (<130/80)';
      }
      if (hasCkd) {
        return 'Stage 1 Hypertension (ACC/AHA) — Above KDIGO CKD SBP Target (<120)';
      }
      return 'Stage 1 Hypertension (ACC/AHA ≥130/80; below NICE ≥140/90 clinic threshold)';
    }
    if (systolic >= 120 && diastolic < 80) {
      if (hasCkd) {
        return 'Elevated BP (ACC/AHA) — Above KDIGO CKD SBP Target (<120)';
      }
      return 'Elevated Blood Pressure (120–129/<80 mmHg)';
    }
    return 'Normal / Optimal (<120/80 mmHg)';
  }

  /// Computes Mean Arterial Pressure, Pulse Pressure, and Shock Index from real measurements.
  DerivedHemodynamics computeHemodynamics({
    double? systolic,
    double? diastolic,
    double? pulseRate,
  }) {
    double? map;
    double? pp;
    double? si;
    final notes = <String>[];

    if (systolic != null && diastolic != null && systolic > diastolic) {
      map = (systolic + 2.0 * diastolic) / 3.0;
      pp = systolic - diastolic;
      if (map < 65) {
        notes.add('Low MAP (${map.toStringAsFixed(0)} mmHg < 65 mmHg perfusion threshold)');
      }
      if (pp > 60) {
        notes.add('Widened pulse pressure (${pp.toStringAsFixed(0)} mmHg > 60 mmHg; consider arterial stiffness or aortic regurgitation)');
      } else if (pp < 25) {
        notes.add('Narrowed pulse pressure (${pp.toStringAsFixed(0)} mmHg < 25 mmHg; consider low stroke volume)');
      }
    }

    if (pulseRate != null && systolic != null && systolic > 0) {
      si = pulseRate / systolic;
      if (si >= 1.0) {
        notes.add('Elevated Shock Index (${si.toStringAsFixed(2)} ≥ 1.0; evaluate hemodynamic instability)');
      } else if (si >= 0.85) {
        notes.add('Borderline Shock Index (${si.toStringAsFixed(2)}; monitor hemodynamic trend)');
      }
    }

    return DerivedHemodynamics(
      meanArterialPressure: map,
      pulsePressure: pp,
      shockIndex: si,
      clinicalNotes: notes,
    );
  }

  /// Cross-checks active medications and allergies against vitals and documented comorbidities.
  List<SafetyAlert> evaluateMedicationAndAllergyRisks({
    required List<String> medications,
    required List<String> allergies,
    required List<String> conditions,
    String medicalNotes = '',
    double? systolic,
    double? diastolic,
    double? pulse,
    double? spo2,
    double? glucose,
  }) {
    final alerts = <SafetyAlert>[];
    final medText = medications.join(' ').toLowerCase();
    final noteText = '$medicalNotes ${conditions.join(' ')}'.toLowerCase();
    final combinedMedsAndNotes = '$medText ${medicalNotes.toLowerCase()}';
    final modifiers = _extractConditionModifiers(conditions, medicalNotes);

    if (allergies.isNotEmpty) {
      alerts.add(SafetyAlert(
        title: 'Documented Patient Allergies: ${allergies.join(', ')}',
        severity: 'info',
        message: 'Verify all pharmacologic interventions against documented drug/substance allergies.',
        recommendation: 'Avoid cross-reactive classes prior to ordering or administering medications.',
      ));
    }

    final onBetaBlocker = RegExp(r'\b(metoprolol|atenolol|propranolol|bisoprolol|carvedilol|nebivolol|labetalol)\b')
        .hasMatch(medText);
    if (onBetaBlocker && pulse != null && pulse < 55) {
      alerts.add(SafetyAlert(
        title: 'Beta-Blocker Associated Bradycardia (${pulse.toInt()} bpm)',
        severity: 'high',
        message: 'Active beta-blocker therapy combined with resting heart rate <55 bpm increases risk of symptomatic bradycardia/heart block.',
        recommendation: 'Hold or review next dose if symptomatic (dizziness/syncope) and obtain ECG.',
        citationId: 'aha_heart_rate_standards',
      ));
    }

    final onAceOrArb = RegExp(r'\b(lisinopril|enalapril|ramipril|captopril|losartan|valsartan|irbesartan|olmesartan|telmisartan|candesartan)\b')
        .hasMatch(medText);
    if (onAceOrArb && modifiers.isPregnant) {
      alerts.add(SafetyAlert(
        title: 'Teratogenic Medication Warning: ACEi/ARB in Pregnancy',
        severity: 'critical',
        message: 'Patient record lists an ACE inhibitor or ARB alongside pregnancy context; RAAS blockers are contraindicated in pregnancy.',
        recommendation: 'Urgent clinician switch to pregnancy-safe antihypertensive (e.g., labetalol or extended-release nifedipine per ACOG).',
        citationId: 'acog_gestational_htn',
      ));
    } else if (onAceOrArb && systolic != null && systolic < 95) {
      alerts.add(SafetyAlert(
        title: 'Antihypertensive Hypotension Risk (SBP ${systolic.toInt()} mmHg)',
        severity: 'high',
        message: 'RAAS blockade (ACEi/ARB) with SBP <95 mmHg raises risk of acute kidney injury and syncope.',
        recommendation: 'Assess orthostatic vitals, volume status, and renal panel before continuing full dose.',
      ));
    }

    final onAnticoagulant = RegExp(r'\b(warfarin|apixaban|rivaroxaban|dabigatran|edoxaban|heparin|enoxaparin)\b')
        .hasMatch(medText);
    if (onAnticoagulant && systolic != null && diastolic != null && (systolic >= 180 || diastolic >= 120)) {
      alerts.add(SafetyAlert(
        title: 'Anticoagulation + Severe Hypertension Hemorrhage Risk',
        severity: 'critical',
        message: 'Systemic anticoagulation combined with BP ≥180/120 mmHg significantly elevates hemorrhagic stroke risk.',
        recommendation: 'Urgent BP management and neurological screening.',
        citationId: 'acc_aha_hypertensive_crisis',
      ));
    }

    final onHypoglycemic = RegExp(r'\b(insulin|glipizide|glyburide|glimepiride|gliclazide|repaglinide)\b')
        .hasMatch(medText);
    if (onHypoglycemic && glucose != null && glucose < 75) {
      alerts.add(SafetyAlert(
        title: 'Medication-Associated Hypoglycemia Risk (${glucose.toStringAsFixed(0)} mg/dL)',
        severity: glucose < 54 ? 'critical' : 'high',
        message: 'Active insulin or sulfonylurea therapy with low/borderline blood glucose (<75 mg/dL).',
        recommendation: 'Treat promptly if <70 mg/dL and evaluate basal/bolus or sulfonylurea dose reduction.',
        citationId: 'ada_2024_glycemic_safety',
      ));
    }

    final onMetformin = RegExp(r'\bmetformin\b').hasMatch(medText);
    if (onMetformin && ((spo2 != null && spo2 < 90) || (systolic != null && systolic < 90))) {
      alerts.add(SafetyAlert(
        title: 'Metformin Hold Alert During Acute Hypoxia/Hypotension',
        severity: 'high',
        message: 'Acute hypoxemia or hypoperfusion increases metformin-associated lactic acidosis risk.',
        recommendation: 'Temporarily hold metformin during acute clinical instability and check serum lactate/eGFR.',
        citationId: 'ada_2024_diabetes',
      ));
    }

    final hasNsaid = RegExp(r'\b(ibuprofen|naproxen|diclofenac|meloxicam|celecoxib|ketorolac|indomethacin|nsaid)\b')
        .hasMatch(combinedMedsAndNotes);
    final hasHtnOrCkd = modifiers.hasCkd ||
        noteText.contains('hypertension') ||
        noteText.contains('heart failure') ||
        onAceOrArb;
    if (hasNsaid && hasHtnOrCkd) {
      alerts.add(SafetyAlert(
        title: 'NSAID Nephrotoxicity & Blood Pressure Interaction',
        severity: 'high',
        message: 'NSAID exposure in CKD/hypertension/RAAS therapy impairs renal perfusion and counteracts antihypertensive efficacy.',
        recommendation: 'Avoid systemic NSAIDs where possible and evaluate safer analgesic alternatives.',
        citationId: 'kdigo_2024_ckd_bp',
      ));
    }

    return alerts;
  }

  /// Computes a strictly data-backed comparison between the latest [windowDays] and prior [windowDays].
  VitalComparisonSummary compareVitalsWindow({
    required List<VitalRecord> records,
    int windowDays = 7,
    DateTime? referenceNow,
  }) {
    final bpRecords = records
        .where((r) => r.systolic != null && r.diastolic != null)
        .toList()
      ..sort((a, b) => a.dateTime.compareTo(b.dateTime));

    if (bpRecords.isEmpty) {
      return const VitalComparisonSummary(
        latestReadingText: 'No BP readings recorded',
        latestTimestampText: 'No data available',
        hasEnoughData: false,
      );
    }

    final latest = bpRecords.last;
    final latestText = '${latest.systolic!.toInt()}/${latest.diastolic!.toInt()} mmHg';
    final latestTime = _formatDateTimeShort(latest.dateTime);

    final now = referenceNow ?? DateTime.now();
    final currentCutoff = now.subtract(Duration(days: windowDays));
    final previousCutoff = now.subtract(Duration(days: windowDays * 2));

    var currentRecords = bpRecords
        .where((r) => !r.dateTime.isBefore(currentCutoff))
        .toList();
    var previousRecords = bpRecords
        .where((r) => !r.dateTime.isBefore(previousCutoff) && r.dateTime.isBefore(currentCutoff))
        .toList();

    // If all readings fall outside the trailing 14-day wall-clock window (or within one day),
    // split the chronological series cleanly into recent half vs earlier half so clinicians still see real trends.
    if (currentRecords.isEmpty || (previousRecords.isEmpty && bpRecords.length >= 2)) {
      if (bpRecords.length >= 2) {
        final mid = bpRecords.length ~/ 2;
        previousRecords = bpRecords.sublist(0, mid);
        currentRecords = bpRecords.sublist(mid);
      }
    }

    final currSys = currentRecords.map((r) => r.systolic!).toList();
    final prevSys = previousRecords.map((r) => r.systolic!).toList();

    final currAvgSys = currSys.isNotEmpty
        ? currSys.reduce((a, b) => a + b) / currSys.length
        : null;
    final currAvgDia = currentRecords.isNotEmpty
        ? currentRecords.map((r) => r.diastolic!).reduce((a, b) => a + b) / currentRecords.length
        : null;
    final prevAvgSys = prevSys.isNotEmpty
        ? prevSys.reduce((a, b) => a + b) / prevSys.length
        : null;
    final prevAvgDia = previousRecords.isNotEmpty
        ? previousRecords.map((r) => r.diastolic!).reduce((a, b) => a + b) / previousRecords.length
        : null;

    final delta = (currAvgSys != null && prevAvgSys != null) ? (currAvgSys - prevAvgSys) : null;

    final labels = currentRecords
        .map((r) => '${r.dateTime.month}/${r.dateTime.day}')
        .toList();

    return VitalComparisonSummary(
      currentWindowSystolic: currSys,
      previousWindowSystolic: prevSys,
      dayLabels: labels,
      currentAvgSystolic: currAvgSys,
      currentAvgDiastolic: currAvgDia,
      previousAvgSystolic: prevAvgSys,
      previousAvgDiastolic: prevAvgDia,
      systolicDelta: delta,
      latestReadingText: latestText,
      latestTimestampText: latestTime,
      hasEnoughData: bpRecords.length >= 2,
    );
  }

  /// Synthesizes a zero-hallucination clinical SOAP note from verified patient records.
  String buildSoapNote({
    required String patientName,
    required int age,
    required String gender,
    List<String> conditions = const [],
    List<String> medications = const [],
    List<String> allergies = const [],
    String medicalNotes = '',
    VitalRecord? latestRecord,
    HealthContext? context,
    ClinicalAssessment? assessment,
  }) {
    final eval = assessment ??
        evaluatePatient(
          context: context,
          latestRecord: latestRecord,
        );

    final sys = latestRecord?.systolic ?? context?.bpSystolicTrend.average;
    final dia = latestRecord?.diastolic ?? context?.bpDiastolicTrend.average;
    final pulse = latestRecord?.pulseRate ?? context?.pulseTrend.average;
    final temp = latestRecord?.bodyTemperature ?? context?.tempTrend.average;
    final spo2 = latestRecord?.oxygenSaturation ?? context?.spo2Trend.average;
    final glucose = latestRecord?.glucoseValue ?? context?.glucoseTrend.average;

    final subjectiveParts = <String>[
      '$age-year-old $gender ($patientName)',
      if (conditions.isNotEmpty) 'PMH: ${conditions.join(', ')}',
      if (allergies.isNotEmpty) 'Allergies: ${allergies.join(', ')}',
      if (medications.isNotEmpty) 'Active Meds: ${medications.join(', ')}',
      if (medicalNotes.trim().isNotEmpty) 'Notes: ${medicalNotes.trim()}',
      if (context != null && context.recentSymptoms.isNotEmpty)
        'Symptoms/Context: ${context.recentSymptoms.take(2).join('; ')}',
    ];

    final vitalsParts = <String>[
      if (sys != null && dia != null) 'BP ${sys.toInt()}/${dia.toInt()} mmHg',
      if (pulse != null) 'HR ${pulse.toInt()} bpm',
      if (temp != null) 'Temp ${temp.toStringAsFixed(1)} °C',
      if (spo2 != null) 'SpO2 ${spo2.toStringAsFixed(0)}%',
      if (glucose != null) 'Glucose ${glucose.toStringAsFixed(0)} mg/dL',
      if (eval.hemodynamics.meanArterialPressure != null)
        'MAP ${eval.hemodynamics.meanArterialPressure!.toStringAsFixed(0)} mmHg',
      if (eval.hemodynamics.shockIndex != null)
        'Shock Index ${eval.hemodynamics.shockIndex!.toStringAsFixed(2)}',
    ];
    final objectiveLine = vitalsParts.isNotEmpty
        ? vitalsParts.join(', ')
        : 'No vital sign measurements recorded in active chart.';

    final assessmentLine = eval.clinicalSummary;
    final planLines = eval.clinicalNextSteps.take(3).map((s) => '• $s').join('\n');

    return 'SOAP Encounter Note ($patientName):\n'
        'Subjective: ${subjectiveParts.join('. ')}.\n'
        'Objective: $objectiveLine.\n'
        'Assessment: $assessmentLine\n'
        'Plan:\n$planLines';
  }

  _ConditionModifiers _extractConditionModifiers(List<String> conditions, String medicalNotes) {
    final text = '${conditions.join(' ')} $medicalNotes'.toLowerCase();
    return _ConditionModifiers(
      hasCkd: text.contains('ckd') ||
          text.contains('chronic kidney') ||
          text.contains('renal') ||
          text.contains('nephropathy'),
      hasDiabetes: text.contains('diabetes') ||
          text.contains('diabetic') ||
          text.contains('t2dm') ||
          text.contains('t1dm'),
      isPregnant: text.contains('pregnant') ||
          text.contains('pregnancy') ||
          text.contains('gestational') ||
          text.contains('preeclampsia') ||
          text.contains('trimester'),
    );
  }

  static String _formatDateTimeShort(DateTime dt) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final hour = dt.hour == 0 ? 12 : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
    final period = dt.hour >= 12 ? 'PM' : 'AM';
    final min = dt.minute.toString().padLeft(2, '0');
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year} • $hour:$min $period';
  }
}

class _ConditionModifiers {
  final bool hasCkd;
  final bool hasDiabetes;
  final bool isPregnant;

  const _ConditionModifiers({
    required this.hasCkd,
    required this.hasDiabetes,
    required this.isPregnant,
  });
}
