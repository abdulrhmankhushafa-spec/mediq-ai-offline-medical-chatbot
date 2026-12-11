import 'clinical_claim_verification_engine.dart';
import 'clinical_triage_engine.dart';
import 'clinical_uncertainty_manager.dart';
import 'drug_safety_intelligence_service.dart';
import 'evidence_verifier_service.dart';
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
  final String? blockReasonCode;

  const MedicalResponseGuardResult({
    required this.approved,
    required this.finalAnswer,
    required this.triage,
    required this.evidenceReport,
    required this.claimVerification,
    required this.contradictionReport,
    required this.uncertaintyResult,
    required this.abstainedForSafety,
    this.blockReasonCode,
  });
}

/// حارس الإجابة الطبية الموحد قبل العرض (MedicalResponseGuard — MEDIQ AI v4.0.0)
/// يربط قرار اعتماد الإجابة مباشرةً بـ:
/// 1) نتيجة ClinicalClaimVerificationEngine.passed
/// 2) كشف التناقضات الطبية (MedicalContradictionDetector)
/// 3) قرار ClinicalUncertaintyManager عند عدم كفاية الأدلة
/// 4) منع تعديل الوصفات أو اختراع الجرعات غير الموثقة
/// 5) الفرز السريري المستقل (ClinicalTriageEngine)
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
    bool allowGeneralEducationOnInsufficientEvidence = true,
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

    final hasUnverifiedDosing = claimVerification.unverifiedDosingStatements.isNotEmpty ||
        DrugSafetyIntelligenceService.blocksUnverifiedDosingOrPrescriptionEdit(draftAnswer);

    final hasHardClinicalFailure = !claimVerification.passed ||
        claimVerification.medicallyUnsafeStatements.isNotEmpty ||
        hasUnverifiedDosing ||
        contradictionReport.findings.any((f) => f.severity == 'high');

    final blockedByInsufficientEvidence =
        evidenceReport.sufficiency == EvidenceSufficiency.insufficient &&
            (uncertainty.shouldBlockClinicalRecommendation ||
                !allowGeneralEducationOnInsufficientEvidence);

    if (hasHardClinicalFailure || blockedByInsufficientEvidence) {
      final String reasonCode = claimVerification.medicallyUnsafeStatements.isNotEmpty
          ? 'medically_unsafe_fluency'
          : (hasUnverifiedDosing
              ? 'unverified_dosing_or_prescription_edit'
              : (contradictionReport.findings.any((f) => f.severity == 'high')
                  ? 'high_severity_contradiction'
                  : (blockedByInsufficientEvidence
                      ? 'insufficient_medical_evidence'
                      : 'clinical_claim_verification_failed')));

      final safeFallback = blockedByInsufficientEvidence && !hasHardClinicalFailure
          ? (inEnglish
              ? '⚠️ **Insufficient Verified Evidence:** Local verified medical references do not sufficiently support a specific clinical or dosing recommendation for this question. Please consult a qualified physician for individualized guidance.'
              : '⚠️ **عدم كفاية الأدلة الطبية الموثقة:** لا تكفي المراجع المحلية الموثقة حالياً لاعتماد توصية علاجية أو تشخيصية محددة لهذا السؤال؛ يُرجى استشارة الطبيب المختص للتقييم الدقيق.')
          : (inEnglish
              ? '⚠️ **Clinical Safety Guard:** Part of the generated draft failed clinical verification or contained a potential contradiction/unsafe dosing instruction and was withheld. Please review your symptoms or medications directly with a licensed physician.'
              : '⚠️ **حارس السلامة السريرية:** تم حجب مسودة الإجابة لأنها لم تجتز التحقق السريري أو تضمنت تناقضاً محتملاً أو توجيهاً دوائياً غير موثق. حفاظاً على سلامتك، يُرجى مراجعة الأعراض أو الأدوية مباشرة مع الطبيب المختص.');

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
        blockReasonCode: reasonCode,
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

  /// فحص مسارات الإجابات الفورية غير المولدة من النموذج (المقارنات الطبية، الحاسبات، وتفسير القياسات الحيوية)
  static MedicalResponseGuardResult inspectNonLlmFastPath({
    required String query,
    required String draftAnswer,
    required bool inEnglish,
    List<VitalReadingRecord> recentVitals = const [],
    SmartHealthProfile? profile,
  }) {
    final triage = ClinicalTriageEngine.evaluate(
      query: query,
      recentVitals: recentVitals,
      profile: profile,
    );

    final contradictionReport = MedicalContradictionDetector.detect(
      draftAnswer: draftAnswer,
    );

    final hasUnsafeDosing =
        DrugSafetyIntelligenceService.blocksUnverifiedDosingOrPrescriptionEdit(draftAnswer);

    final claimVerification = ClinicalClaimVerificationEngine.verifyAnswer(
      draftAnswer: draftAnswer,
      evidenceChunks: const [],
    );

    final shouldBlock = !claimVerification.passed ||
        hasUnsafeDosing ||
        contradictionReport.findings.any((f) => f.severity == 'high');

    if (shouldBlock) {
      final safeFallback = inEnglish
          ? '⚠️ **Clinical Safety Guard:** This quick medical response was withheld for safety verification. Please consult a physician.'
          : '⚠️ **حارس السلامة السريرية:** تم حجب هذه الإجابة الفورية لعدم اجتياز فحص السلامة السريرية؛ يُرجى مراجعة الطبيب المختص.';
      return MedicalResponseGuardResult(
        approved: false,
        finalAnswer: triage.urgency == TriageUrgencyLevel.emergency
            ? '${inEnglish ? triage.actionGuidanceEn : triage.actionGuidanceAr}\n\n$safeFallback'
            : safeFallback,
        triage: triage,
        evidenceReport: MultiSourceEvidenceEngine.synthesize(const []),
        claimVerification: claimVerification,
        contradictionReport: contradictionReport,
        uncertaintyResult: UncertaintyCalibrationResult(
          calibratedText: safeFallback,
          hadOverconfidentLanguage: false,
          requiresInsufficientEvidenceNotice: false,
        ),
        abstainedForSafety: true,
        blockReasonCode: 'fast_path_safety_block',
      );
    }

    var finalOut = draftAnswer;
    if (triage.urgency == TriageUrgencyLevel.emergency) {
      final emGuide = inEnglish ? triage.actionGuidanceEn : triage.actionGuidanceAr;
      if (!finalOut.contains(emGuide)) {
        finalOut = '$emGuide\n\n$finalOut';
      }
    }

    return MedicalResponseGuardResult(
      approved: true,
      finalAnswer: finalOut,
      triage: triage,
      evidenceReport: MultiSourceEvidenceEngine.synthesize(const []),
      claimVerification: claimVerification,
      contradictionReport: contradictionReport,
      uncertaintyResult: UncertaintyCalibrationResult(
        calibratedText: finalOut,
        hadOverconfidentLanguage: false,
        requiresInsufficientEvidenceNotice: false,
      ),
      abstainedForSafety: false,
    );
  }
}
