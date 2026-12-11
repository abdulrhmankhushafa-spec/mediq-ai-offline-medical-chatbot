import 'clinical_claim_verification_engine.dart';
import 'clinical_triage_engine.dart';
import 'clinical_uncertainty_manager.dart';
import 'health_monitoring_service.dart';
import 'health_profile_service.dart';
import 'hybrid_rag_engine.dart';
import 'longitudinal_health_record_service.dart';
import 'medical_contradiction_detector.dart';
import 'multi_source_evidence_engine.dart';

class MedicalResponseGuardResult {
  final bool approved;
  final String finalAnswer;
  final ClinicalTriageAssessment triage;
  final MultiSourceEvidenceReport evidenceReport;
  final ClinicalVerificationReport claimVerification;
  final ContradictionDetectionReport contradictionReport;
  final UncertaintyCalibrationResult uncertaintyResult;
  final bool abstainedForSafety;

  const MedicalResponseGuardResult({
    required this.approved,
    required this.finalAnswer,
    required this.triage,
    required this.evidenceReport,
    required this.claimVerification,
    required this.contradictionReport,
    required this.uncertaintyResult,
    required this.abstainedForSafety,
  });
}

/// حارس الإجابة الطبية الموحد قبل العرض (MedicalResponseGuard — MEDIQ AI v4.0.0)
/// يجمع بين الفرز الطبي، التحقق من الادعاءات، كشف التناقضات، تقييم تعدد المصادر،
/// ومعايرة عدم اليقين السريري قبل السماح بعرض أي توصية طبية للمستخدم.
class MedicalResponseGuard {
  MedicalResponseGuard._();

  static MedicalResponseGuardResult inspectBeforeDisplay({
    required String query,
    required String draftAnswer,
    required List<RetrievedMedicalChunk> retrievedChunks,
    required bool inEnglish,
    List<VitalReadingRecord> recentVitals = const [],
    SmartHealthProfile? profile,
    List<({String name, String status})> userLabFindings = const [],
    List<String> userNegatedSymptoms = const [],
    List<LongitudinalHealthEntry> timelineEntries = const [],
  }) {
    final triage = ClinicalTriageEngine.evaluate(
      query: query,
      recentVitals: recentVitals,
      profile: profile,
    );

    final evidenceReport = MultiSourceEvidenceEngine.synthesize(retrievedChunks);

    final claimVerification = ClinicalClaimVerificationEngine.verifyAnswer(
      draftAnswer: draftAnswer,
      evidenceChunks: evidenceReport.deduplicatedChunks,
      userLabFindings: userLabFindings,
      userNegatedSymptoms: userNegatedSymptoms,
    );

    final contradictionReport = MedicalContradictionDetector.detect(
      draftAnswer: draftAnswer,
      retrievedChunks: evidenceReport.deduplicatedChunks,
      userLabFindings: userLabFindings,
      userNegatedSymptoms: userNegatedSymptoms,
      timelineEntries: timelineEntries,
    );

    final uncertainty = ClinicalUncertaintyManager.calibrate(
      draftAnswer: draftAnswer,
      sufficiency: evidenceReport.sufficiency,
      inEnglish: inEnglish,
    );

    // Block medically unsafe fluent advice or high-severity internal/lab contradictions
    final hasSevereBlock = claimVerification.medicallyUnsafeStatements.isNotEmpty ||
        contradictionReport.findings.any((f) => f.severity == 'high');

    if (hasSevereBlock) {
      final safeFallback = inEnglish
          ? '⚠️ **Clinical Safety Guard:** Part of the generated draft contained a potential contradiction or unsafe recommendation and was withheld. Please review your symptoms or lab values directly with a licensed physician.'
          : '⚠️ **حارس السلامة السريرية:** تم حجب مسودة الإجابة لأنها تضمنت تناقضاً محتملاً أو توصية غير آمنة طبياً. حفاظاً على سلامتك، يُرجى مراجعة الأعراض أو نتائج التحاليل مباشرة مع الطبيب المختص.';
      return MedicalResponseGuardResult(
        approved: false,
        finalAnswer: triage.urgency == TriageUrgencyLevel.emergency
            ? '${inEnglish ? triage.actionGuidanceEn : triage.actionGuidanceAr}\n\n$safeFallback'
            : safeFallback,
        triage: triage,
        evidenceReport: evidenceReport,
        claimVerification: claimVerification,
        contradictionReport: contradictionReport,
        uncertaintyResult: uncertainty,
        abstainedForSafety: true,
      );
    }

    var out = uncertainty.calibratedText;
    if (evidenceReport.hasSourceConflict) {
      final disc = inEnglish
          ? evidenceReport.conflictDisclosureEn
          : evidenceReport.conflictDisclosureAr;
      if (disc != null && disc.isNotEmpty && !out.contains(disc)) {
        out = '$out\n\n$disc';
      }
    }

    return MedicalResponseGuardResult(
      approved: true,
      finalAnswer: out.trim(),
      triage: triage,
      evidenceReport: evidenceReport,
      claimVerification: claimVerification,
      contradictionReport: contradictionReport,
      uncertaintyResult: uncertainty,
      abstainedForSafety: false,
    );
  }
}
