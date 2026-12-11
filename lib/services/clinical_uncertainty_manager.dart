import 'evidence_verifier_service.dart';

enum UncertaintyDecision {
  approve,
  educateWithDisclosure,
  blockInsufficientEvidence,
}

class UncertaintyCalibrationResult {
  final String calibratedText;
  final bool hadOverconfidentLanguage;
  final bool requiresInsufficientEvidenceNotice;
  final UncertaintyDecision decision;
  final bool shouldBlockClinicalRecommendation;
  final List<String> softenedPhrases;

  const UncertaintyCalibrationResult({
    required this.calibratedText,
    required this.hadOverconfidentLanguage,
    required this.requiresInsufficientEvidenceNotice,
    this.decision = UncertaintyDecision.approve,
    this.shouldBlockClinicalRecommendation = false,
    this.softenedPhrases = const [],
  });
}

/// مدير عدم اليقين السريري (ClinicalUncertaintyManager — MEDIQ AI v4.0.0)
/// يحدد المعلومات غير المؤكدة، يمنع الجزم التشخيصي أو العلاجي غير المبرر،
/// ويؤثر فعلياً في قرار عرض الإجابة عند نقص الأدلة (حجب التوصيات السريرية غير المدعومة
/// مع السماح بالتثقيف الصحي العام الآمن مصحوباً بإفصاح صريح عن حدود المعرفة).
class ClinicalUncertaintyManager {
  ClinicalUncertaintyManager._();

  static final List<({RegExp pattern, String replacementAr, String replacementEn, String label})>
      _overconfidentReplacements = [
    (
      pattern: RegExp(r'(?:تشخيصك\s+المؤكد\s+هو|أنت\s+مصاب\s+بالتأكيد\s+بـ?)', caseSensitive: false),
      replacementAr: 'من الاحتمالات التي تستدعي تقييم الطبيب',
      replacementEn: 'a possibility that requires physician evaluation',
      label: 'definitive_diagnosis_ar',
    ),
    (
      pattern: RegExp(r'(?:يشفي\s+تماماً\s+100%|مضمون\s+100%|علاج\s+قطعي\s+نهائي)', caseSensitive: false),
      replacementAr: 'قد يساعد في التحسن ضمن الخطة الطبية',
      replacementEn: 'may help improve symptoms under medical guidance',
      label: 'guaranteed_cure_ar',
    ),
    (
      pattern: RegExp(r'\b(?:guaranteed\s+cure|100%\s+certain|definitely\s+have)\b', caseSensitive: false),
      replacementAr: 'احتمال طبي يحتاج تأكيداً سريرياً',
      replacementEn: 'may be associated with (requires clinical confirmation)',
      label: 'overconfident_en',
    ),
  ];

  static final RegExp _prescriptiveOrDiagnosticDirectiveRx = RegExp(
    r'(?:تناول\s+\d+|جرعة\s+\d+|خذ\s+(?:قرص|حبة|كبسولة|ملغ)|أوقف\s+(?:الدواء|العلاج)|'
    r'تشخيصك\s+هو|مصاب\s+بمرض|وصفة\s+علاجية|يُؤكد\s+إصابتك|'
    r'take\s+\d+\s*(?:mg|ml|tablets?)|dose\s+of\s+\d+|stop\s+taking|your\s+diagnosis\s+is|prescribe)',
    caseSensitive: false,
  );

  static UncertaintyCalibrationResult calibrate({
    required String draftAnswer,
    required EvidenceSufficiency sufficiency,
    required bool inEnglish,
  }) {
    var text = draftAnswer;
    final softened = <String>[];

    for (final rule in _overconfidentReplacements) {
      if (rule.pattern.hasMatch(text)) {
        softened.add(rule.label);
        text = text.replaceAll(
          rule.pattern,
          inEnglish ? rule.replacementEn : rule.replacementAr,
        );
      }
    }

    final needsNotice = sufficiency == EvidenceSufficiency.insufficient;
    final isPrescriptive = _prescriptiveOrDiagnosticDirectiveRx.hasMatch(draftAnswer);

    UncertaintyDecision decision = UncertaintyDecision.approve;
    bool blockRecommendation = false;

    if (needsNotice) {
      if (isPrescriptive || softened.isNotEmpty) {
        decision = UncertaintyDecision.blockInsufficientEvidence;
        blockRecommendation = true;
      } else {
        decision = UncertaintyDecision.educateWithDisclosure;
      }

      final notice = inEnglish
          ? '\n\nℹ️ **Evidence Limit:** Available local evidence for this specific query is limited; treat this as general educational context and confirm with a clinician.'
          : '\n\nℹ️ **حدود الأدلة المتاحة:** المعلومات الموثقة محلياً حول هذه الجزئية محدودة؛ يُرجى اعتبارها للتثقيف العام فقط وتأكيد القرار مع الطبيب.';
      if (!text.contains('حدود الأدلة') && !text.contains('Evidence Limit')) {
        text = '$text$notice';
      }
    }

    return UncertaintyCalibrationResult(
      calibratedText: text.trim(),
      hadOverconfidentLanguage: softened.isNotEmpty,
      requiresInsufficientEvidenceNotice: needsNotice,
      decision: decision,
      shouldBlockClinicalRecommendation: blockRecommendation,
      softenedPhrases: softened,
    );
  }
}
