import '../core/utils/arabic_normalizer.dart';
import 'evidence_verifier_service.dart';
import 'hybrid_rag_engine.dart';
import 'longitudinal_health_record_service.dart';
import 'medical_conflict_resolver_service.dart';

class ContradictionFinding {
  final String code;
  final String severity; // 'high' | 'medium'
  final String descriptionAr;
  final String descriptionEn;

  const ContradictionFinding({
    required this.code,
    required this.severity,
    required this.descriptionAr,
    required this.descriptionEn,
  });
}

class ContradictionDetectionReport {
  final bool hasContradictions;
  final List<ContradictionFinding> findings;

  const ContradictionDetectionReport({
    required this.hasContradictions,
    this.findings = const [],
  });

  static const ContradictionDetectionReport clean = ContradictionDetectionReport(
    hasContradictions: false,
  );
}

/// كاشف التناقضات الطبية (MedicalContradictionDetector — MEDIQ AI v4.0.0)
/// يكتشف التناقضات الداخلية داخل الإجابة، التناقض مع تحاليل وأعراض المستخدم المنفية،
/// التناقض مع السجل الصحي الزمني، والتناقض بين المصادر الطبية المسترجعة.
class MedicalContradictionDetector {
  MedicalContradictionDetector._();

  static final RegExp _claimsAllNormalRx = RegExp(
    r'(?:طبيعي[هة]?\s+تماما|النتائج\s+طبيعيه(?:\s+بالكامل)?|لا\s+يوجد\s+اي\s+ارتفاع|all\s+normal|completely\s+normal)',
    caseSensitive: false,
  );

  static final RegExp _claimsCriticalAbnormalRx = RegExp(
    r'(?:مرتفع[هة]?\s+جدا|منخفض[هة]?\s+بشكل\s+خطير|طارئ[هة]?|خطير[هة]?(?:\s+جدا)?|critically\s+high|dangerously\s+low|emergency)',
    caseSensitive: false,
  );

  static final RegExp _safeToTakeRx = RegExp(
    r'(?:امن\s+تماما|يمكنك\s+تناوله\s+بامان|safe\s+to\s+take\s+freely)',
    caseSensitive: false,
  );

  static final RegExp _strictlyAvoidRx = RegExp(
    r'(?:ممنوع\s+تماما|يمنع\s+استخدامه|تجنبه\s+تماما|strictly\s+contraindicated|do\s+not\s+take)',
    caseSensitive: false,
  );

  static ContradictionDetectionReport detect({
    required String draftAnswer,
    List<RetrievedMedicalChunk> retrievedChunks = const [],
    List<({String name, String status})> userLabFindings = const [],
    List<String> userNegatedSymptoms = const [],
    List<LongitudinalHealthEntry> timelineEntries = const [],
  }) {
    final norm = ArabicNormalizer.normalizeForSearch(draftAnswer);
    final findings = <ContradictionFinding>[];

    // 1. Internal polarity contradiction (normal vs critical in same reply)
    if (_claimsAllNormalRx.hasMatch(norm) && _claimsCriticalAbnormalRx.hasMatch(norm)) {
      findings.add(const ContradictionFinding(
        code: 'internal_normal_vs_critical',
        severity: 'high',
        descriptionAr: 'تعارض داخلي: تصف الإجابة الحالة بأنها طبيعية تماماً وفي الوقت نفسه خطيرة أو مرتفعة جداً.',
        descriptionEn: 'Internal contradiction: answer states results are completely normal while also calling them critically abnormal.',
      ));
    }

    // 2. Internal medication safety contradiction (completely safe vs strictly contraindicated)
    if (_safeToTakeRx.hasMatch(norm) && _strictlyAvoidRx.hasMatch(norm)) {
      findings.add(const ContradictionFinding(
        code: 'internal_safe_vs_contraindicated',
        severity: 'high',
        descriptionAr: 'تعارض داخلي: تجمع الإجابة بين وصف الدواء بأنه آمن تماماً وممنوع تماماً في آن واحد.',
        descriptionEn: 'Internal contradiction: answer simultaneously states medication is completely safe and strictly contraindicated.',
      ));
    }

    // 3. Contradiction with abnormal user lab results
    if (userLabFindings.isNotEmpty &&
        EvidenceVerifierService.detectAnswerLabContradiction(
          draftAnswer: draftAnswer,
          labFindings: userLabFindings,
        )) {
      findings.add(const ContradictionFinding(
        code: 'contradicts_user_abnormal_labs',
        severity: 'high',
        descriptionAr: 'تعارض مع نتائج التحاليل: توجد قيم غير طبيعية لكن الإجابة ادّعت أن النتائج طبيعية.',
        descriptionEn: 'Contradiction with lab results: abnormal findings exist, yet the answer claimed everything is normal.',
      ));
    }

    // 4. Contradiction with user-negated symptoms
    for (final neg in userNegatedSymptoms) {
      final normNeg = ArabicNormalizer.normalizeForSearch(neg);
      if (normNeg.length >= 3 &&
          RegExp('(?:بما انك تعاني من|لديك|تعاني من|you have)\\s+$normNeg', caseSensitive: false)
              .hasMatch(norm)) {
        findings.add(ContradictionFinding(
          code: 'contradicts_negated_symptom',
          severity: 'medium',
          descriptionAr: 'تعارض مع إفادة المستخدم: افترضت الإجابة وجود عرض ($neg) سبق أن نفاه المستخدم.',
          descriptionEn: 'Contradiction with user statement: answer assumed a symptom ($neg) that the user explicitly denied.',
        ));
      }
    }

    // 5. Contradiction with confirmed chronic diagnosis in longitudinal record
    for (final entry in timelineEntries.where((e) => e.type == HealthRecordEntryType.diagnosis)) {
      final normTitle = ArabicNormalizer.normalizeForSearch(entry.title);
      if (normTitle.length >= 4 &&
          RegExp('(?:لا تعاني من|ليس لديك)\\s+$normTitle', caseSensitive: false).hasMatch(norm)) {
        findings.add(ContradictionFinding(
          code: 'contradicts_longitudinal_diagnosis',
          severity: 'medium',
          descriptionAr: 'تعارض مع السجل الصحي الزمني الموثّق (${entry.title}).',
          descriptionEn: 'Contradiction with documented longitudinal diagnosis (${entry.title}).',
        ));
      }
    }

    // 6. Cross-source contradiction from retrieved chunks
    if (retrievedChunks.length >= 2) {
      final sourceConflict = MedicalConflictResolverService.detectChunkConflicts(retrievedChunks);
      if (sourceConflict.hasConflict) {
        findings.add(ContradictionFinding(
          code: 'cross_source_conflict',
          severity: 'medium',
          descriptionAr: sourceConflict.disclosureAr,
          descriptionEn: sourceConflict.disclosureEn,
        ));
      }
    }

    return ContradictionDetectionReport(
      hasContradictions: findings.isNotEmpty,
      findings: findings,
    );
  }
}
