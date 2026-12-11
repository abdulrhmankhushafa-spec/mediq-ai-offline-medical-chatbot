import 'hybrid_rag_engine.dart';
import 'medical_safety_layer.dart';

/// مستوى كفاية الأدلة المسترجعة قبل صياغة الإجابة (Evidence-Grounded RAG — MEDIQ AI v2.1)
enum EvidenceSufficiency {
  strong,
  moderate,
  insufficient,
}

class EvidenceAssessment {
  final EvidenceSufficiency sufficiency;
  final double topRelevanceScore;
  final int relevancePercent;
  final String primarySource;
  final String updatedAt;
  final bool hasLowEvidenceWarning;

  const EvidenceAssessment({
    required this.sufficiency,
    required this.topRelevanceScore,
    required this.relevancePercent,
    required this.primarySource,
    required this.updatedAt,
    required this.hasLowEvidenceWarning,
  });
}

class VerificationResult {
  final String verifiedAnswer;
  final bool hadUnsupportedDosageFlag;
  final double groundednessScore;

  const VerificationResult({
    required this.verifiedAnswer,
    required this.hadUnsupportedDosageFlag,
    required this.groundednessScore,
  });
}

/// مراجع الأدلة والتحقق النهائي من الإجابات (Evidence-Grounded RAG)
/// - يقيّم مدى صلة المصادر المسترجعة وحداثتها قبل السماح للنموذج بالتوليد
/// - يمنع اختراع إجابات طبية عند عدم كفاية الأدلة
/// - يفحص مخرجات النموذج بحثاً عن جرعات دوائية غير مدعومة بالمصدر المسترجع
/// - يضيف بطاقة موثوقية المصدر (المصدر، تاريخ التحديث، درجة الارتباط، وتنبيه ضعف الأدلة)
class EvidenceVerifierService {
  static final RegExp _dosageClaimRx = RegExp(
    r'(?<![0-9])\d+(?:\.\d+)?\s*(?:mg|mcg|ml|g|iu|مجم|ملجم|ملغم|ميكروجرام|مل|جرام)(?![\u0621-\u064Aa-zA-Z])',
    caseSensitive: false,
  );

  static EvidenceAssessment assessEvidence(
    List<RetrievedMedicalChunk> chunks, {
    String fallbackVersionDate = '2026.3',
  }) {
    if (chunks.isEmpty) {
      return EvidenceAssessment(
        sufficiency: EvidenceSufficiency.insufficient,
        topRelevanceScore: 0.0,
        relevancePercent: 0,
        primarySource: 'لا يوجد مصدر مطابق',
        updatedAt: fallbackVersionDate,
        hasLowEvidenceWarning: true,
      );
    }

    final top = chunks.first;
    final score = top.rrfScore;
    // Normalize combined vector similarity + lexical match + RRF score into 15-99% relevance
    final double normalized = (top.vectorSimilarity.clamp(0.0, 1.0) * 75.0) +
        (top.matchedLexical ? 22.0 : 0.0) +
        (score > 0.5 ? 12.0 : (score * 180.0).clamp(0.0, 12.0));
    final pct = normalized.clamp(15.0, 99.0).round();

    final EvidenceSufficiency suff;
    if (top.matchedLexical || top.vectorSimilarity >= 0.32 || score >= 0.025) {
      suff = EvidenceSufficiency.strong;
    } else if (top.vectorSimilarity >= 0.16 || score >= 0.012) {
      suff = EvidenceSufficiency.moderate;
    } else {
      suff = EvidenceSufficiency.insufficient;
    }

    return EvidenceAssessment(
      sufficiency: suff,
      topRelevanceScore: score,
      relevancePercent: pct,
      primarySource: top.formattedSource.isNotEmpty
          ? top.formattedSource
          : 'MEDIQ Verified KB',
      updatedAt: fallbackVersionDate,
      hasLowEvidenceWarning: suff != EvidenceSufficiency.strong,
    );
  }

  /// التحقق النهائي من الإجابة المولدة مقارنة بالأدلة المسترجعة
  static VerificationResult verifyGroundedResponse({
    required String draftAnswer,
    required List<RetrievedMedicalChunk> evidenceChunks,
    required bool inEnglish,
  }) {
    final cleaned = MedicalSafetyLayer.sanitizeGeneratedOutput(draftAnswer);
    final evidenceCorpus = evidenceChunks
        .map((c) => '${c.title} ${c.englishTerm} ${c.content} ${c.redFlags}')
        .join(' ')
        .toLowerCase();

    // Detect explicit numeric dosages introduced by the LLM that are absent from retrieved evidence
    final draftDosages = _dosageClaimRx
        .allMatches(cleaned)
        .map((m) => m.group(0)!.toLowerCase().replaceAll(RegExp(r'\s+'), ''))
        .toSet();
    final evidenceDosages = _dosageClaimRx
        .allMatches(evidenceCorpus)
        .map((m) => m.group(0)!.toLowerCase().replaceAll(RegExp(r'\s+'), ''))
        .toSet();

    final unsupportedDosages = draftDosages.difference(evidenceDosages);
    final hasUnsupportedDosage = unsupportedDosages.isNotEmpty;

    // Estimate groundedness ratio via significant-token overlap
    final answerTokens = cleaned
        .toLowerCase()
        .split(RegExp(r'[^\u0621-\u064Aa-z0-9]+'))
        .where((w) => w.length >= 4)
        .toSet();
    int supportedTokens = 0;
    for (final tok in answerTokens) {
      if (evidenceCorpus.contains(tok)) supportedTokens++;
    }
    final groundedness = answerTokens.isEmpty
        ? 0.0
        : (supportedTokens / answerTokens.length).clamp(0.0, 1.0);

    var finalAnswer = cleaned;
    if (hasUnsupportedDosage) {
      final warning = inEnglish
          ? '\n\n⚠️ **Dosage Verification Note:** Specific numeric doses should always be confirmed with your physician or pharmacist based on your age, weight, and kidney/liver function.'
          : '\n\n⚠️ **تنبيه التحقق من الجرعة:** أي جرعة رقمية محددة يجب تأكيدها دائماً مع الطبيب أو الصيدلي حسب العمر والوزن ووظائف الكلى والكبد.';
      if (!finalAnswer.contains('تنبيه التحقق من الجرعة') &&
          !finalAnswer.contains('Dosage Verification Note')) {
        finalAnswer = '$finalAnswer$warning';
      }
    }

    return VerificationResult(
      verifiedAnswer: finalAnswer,
      hadUnsupportedDosageFlag: hasUnsupportedDosage,
      groundednessScore: groundedness,
    );
  }

  /// تنسيق بطاقة توثيق الدليل الطبي في ذيل الإجابة
  static String formatEvidenceFooter(
    EvidenceAssessment assessment, {
    required bool inEnglish,
  }) {
    if (assessment.sufficiency == EvidenceSufficiency.insufficient) {
      return inEnglish
          ? '⚠️ **Insufficient Local Evidence:** The offline medical knowledge base does not contain enough verified evidence to answer this specific question reliably. Please consult a qualified physician.'
          : '⚠️ **عدم كفاية الأدلة المحلية:** لا تحتوي قاعدة المعرفة الطبية المحلية على أدلة موثقة كافية للإجابة بدقة عن هذا السؤال تحديداً؛ يُفضّل استشارة الطبيب المختص بدلاً من التخمين.';
    }

    final warnLine = assessment.hasLowEvidenceWarning
        ? (inEnglish
            ? '\n⚠️ *Moderate evidence match — verify nuanced details with a clinician.*'
            : '\n⚠️ *درجة تطابق متوسطة مع الأدلة المحلية — يُنصح بتأكيد التفاصيل الدقيقة مع الطبيب.*')
        : '';

    return inEnglish
        ? '📚 **Evidence Basis:** ${assessment.primarySource} | **Updated:** ${assessment.updatedAt} | **Relevance:** ${assessment.relevancePercent}%$warnLine'
        : '📚 **توثيق الدليل الطبي:** ${assessment.primarySource} | **التحديث:** ${assessment.updatedAt} | **درجة الارتباط:** ${assessment.relevancePercent}%$warnLine';
  }
}
