import 'package:vitalai/core/clinical/services/clinical_decision_service.dart';
import 'package:vitalai/features/patients/domain/repositories/patient_repository.dart';
import 'package:vitalai/features/patients/data/models/patient_model.dart';
import 'package:vitalai/features/vitals/domain/repositories/vitals_repository.dart';
import 'package:vitalai/features/vitals/data/models/vital_record.dart';
import '../../data/models/health_context.dart';

/// HealthContextService is responsible for gathering patient data,
/// calculating recent vital trends, running clinical acuity & safety scoring,
/// formatting AI health context payloads, and generating clinician suggestions.
class HealthContextService {
  final PatientRepository patientRepository;
  final VitalsRepository vitalsRepository;
  final ClinicalDecisionService clinicalDecisionService;

  HealthContextService({
    required this.patientRepository,
    required this.vitalsRepository,
    this.clinicalDecisionService = const ClinicalDecisionService(),
  });

  /// Builds a complete HealthContext payload for the given patient ID.
  Future<HealthContext> buildHealthContext(
    int patientId, {
    Duration dateWindow = const Duration(days: 30),
  }) async {
    final patients = await patientRepository.getPatients();
    final PatientModel? patient = patientId > 0
        ? patients.cast<PatientModel?>().firstWhere(
              (p) => p?.id == patientId,
              orElse: () => null,
            )
        : (patients.isNotEmpty ? patients.first : null);

    final now = DateTime.now();
    final targetPatientId = patient?.id ?? patientId;
    final allVitals = targetPatientId > 0 ? await vitalsRepository.getVitals(targetPatientId) : <VitalRecord>[];

    // Sort vitals chronologically
    allVitals.sort((a, b) => a.dateTime.compareTo(b.dateTime));

    final startDate = now.subtract(dateWindow);
    final windowVitals = allVitals
        .where((v) => v.dateTime.isAfter(startDate) || v.dateTime.isAtSameMomentAs(startDate))
        .toList();

    final targetVitals = windowVitals.isNotEmpty ? windowVitals : allVitals;
    final latestRec = allVitals.isNotEmpty ? allVitals.last : null;

    // 1. Calculate metric trends
    final bpSystolic = _calculateTrend(targetVitals.map((v) => v.systolic).whereType<double>().toList());
    final bpDiastolic = _calculateTrend(targetVitals.map((v) => v.diastolic).whereType<double>().toList());
    final glucose = _calculateTrend(targetVitals.map((v) => v.glucoseValue).whereType<double>().toList());
    final pulse = _calculateTrend(targetVitals.map((v) => v.pulseRate).whereType<double>().toList());
    final spo2 = _calculateTrend(targetVitals.map((v) => v.oxygenSaturation).whereType<double>().toList());
    final temp = _calculateTrend(targetVitals.map((v) => v.bodyTemperature).whereType<double>().toList());
    final weight = _calculateTrend(targetVitals.map((v) => v.weight).whereType<double>().toList());
    final bmi = _calculateTrend(targetVitals.map((v) => v.bmi).whereType<double>().toList());

    // 2. Extract symptoms & notes
    final symptoms = <String>[];
    for (var v in targetVitals.reversed) {
      if (v.note != null && v.note!.trim().isNotEmpty) {
        symptoms.add('[${_formatDate(v.dateTime)}] Note: ${v.note!.trim()}');
      }
      if (v.tags.isNotEmpty) {
        symptoms.add('[${_formatDate(v.dateTime)}] Tags: ${v.tags.join(', ')}');
      }
    }

    // 3. Compute Age
    final int age;
    if (patient != null) {
      age = now.year - patient.dateOfBirth.year -
          ((now.month < patient.dateOfBirth.month ||
                  (now.month == patient.dateOfBirth.month && now.day < patient.dateOfBirth.day))
              ? 1
              : 0);
    } else {
      age = 30;
    }

    final patientName = (patient != null && patient.name.trim().isNotEmpty)
        ? patient.name.trim()
        : 'User';

    final draftContext = HealthContext(
      patientId: targetPatientId,
      patientName: patientName,
      gender: patient?.gender ?? 'Other',
      age: age > 0 ? age : 30,
      medicalNotes: patient?.notes ?? '',
      conditions: patient?.medicalConditions ?? [],
      allergies: patient?.allergies ?? [],
      medications: patient?.medications ?? [],
      bpSystolicTrend: bpSystolic,
      bpDiastolicTrend: bpDiastolic,
      glucoseTrend: glucose,
      pulseTrend: pulse,
      spo2Trend: spo2,
      tempTrend: temp,
      weightTrend: weight,
      bmiTrend: bmi,
      recentSymptoms: symptoms,
      totalVitalsCount: targetVitals.length,
      latestVitalDate: latestRec?.dateTime,
      recentRecords: List.unmodifiable(allVitals),
      latestRecord: latestRec,
    );

    final assessment = clinicalDecisionService.evaluatePatient(
      patient: patient,
      context: draftContext,
      latestRecord: latestRec,
      history: allVitals,
    );

    return HealthContext(
      patientId: draftContext.patientId,
      patientName: draftContext.patientName,
      gender: draftContext.gender,
      age: draftContext.age,
      medicalNotes: draftContext.medicalNotes,
      conditions: draftContext.conditions,
      allergies: draftContext.allergies,
      medications: draftContext.medications,
      bpSystolicTrend: draftContext.bpSystolicTrend,
      bpDiastolicTrend: draftContext.bpDiastolicTrend,
      glucoseTrend: draftContext.glucoseTrend,
      pulseTrend: draftContext.pulseTrend,
      spo2Trend: draftContext.spo2Trend,
      tempTrend: draftContext.tempTrend,
      weightTrend: draftContext.weightTrend,
      bmiTrend: draftContext.bmiTrend,
      recentSymptoms: draftContext.recentSymptoms,
      totalVitalsCount: draftContext.totalVitalsCount,
      latestVitalDate: draftContext.latestVitalDate,
      recentRecords: draftContext.recentRecords,
      latestRecord: draftContext.latestRecord,
      clinicalAssessment: assessment,
    );
  }

  /// Dynamically generates smart clinician-oriented contextual suggestions.
  List<String> generateSmartSuggestions(HealthContext context) {
    final suggestions = <String>[];
    final assessment = context.clinicalAssessment ??
        clinicalDecisionService.evaluatePatient(
          context: context,
          latestRecord: context.latestRecord,
          history: context.recentRecords,
        );

    if (assessment.alerts.isNotEmpty || assessment.acuityLevel != ClinicalAcuityLevel.low) {
      suggestions.add('Assess clinical acuity & risk factors for ${context.patientName}');
    }

    if (context.hasVitalsData) {
      suggestions.add('Evaluate vitals against ${assessment.bpTarget.guidelineSource} targets');
      suggestions.add('Draft SOAP clinical assessment note');
    }

    if (context.hasBpData) {
      suggestions.add('Analyse my blood pressure trend');
    }

    if (context.hasGlucoseData) {
      suggestions.add('Explain my glucose pattern');
    }

    if (context.conditions.isNotEmpty) {
      suggestions.add('Review ${context.conditions.first} guidelines & targets for ${context.patientName}');
    }

    if (context.hasMedications) {
      suggestions.add('Check medication & allergy safety interactions');
      suggestions.add('Review my medication adherence');
    }

    if (context.allergies.isNotEmpty) {
      suggestions.add('Check drug safety with ${context.allergies.join(', ')} allergies');
    }

    suggestions.add('Prepare questions for my doctor');
    suggestions.add('Compare ACC/AHA vs NICE hypertension guidelines');

    return suggestions.toSet().toList(); // Remove duplicates while preserving order
  }

  MetricTrend _calculateTrend(List<double> values) {
    if (values.isEmpty) {
      return const MetricTrend();
    }

    final totalReadings = values.length;
    final average = values.reduce((a, b) => a + b) / totalReadings;
    final highest = values.reduce((a, b) => a > b ? a : b);
    final lowest = values.reduce((a, b) => a < b ? a : b);

    String direction = 'stable';
    if (totalReadings >= 2) {
      final mid = totalReadings ~/ 2;
      final olderSub = values.sublist(0, mid.clamp(1, totalReadings));
      final recentSub = values.sublist(mid);

      final olderAvg = olderSub.reduce((a, b) => a + b) / olderSub.length;
      final recentAvg = recentSub.reduce((a, b) => a + b) / recentSub.length;

      final diffPercent = (recentAvg - olderAvg) / (olderAvg == 0 ? 1 : olderAvg);
      if (diffPercent > 0.03) {
        direction = 'Increasing slightly';
      } else if (diffPercent < -0.03) {
        direction = 'Decreasing slightly';
      } else {
        direction = 'Stable';
      }
    }

    return MetricTrend(
      average: average,
      highest: highest,
      lowest: lowest,
      direction: direction,
      totalReadings: totalReadings,
    );
  }

  String _formatDate(DateTime dt) {
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }
}
