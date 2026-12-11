import 'hybrid_rag_engine.dart';
import 'medical_safety_layer.dart';

/// مستوى كفاية الأدلة المسترجعة قبل صياغة الإجابة (Evidence-Grounded RAG — MEDIQ AI v2.1)

/// حالة التحقق من كل ادعاء طبي منفرد (Multi-Stage Claim Verification — MEDIQ AI v2.2)
enum ClaimStatus {
  supported,
  needsSource,
  unsupported,
  contradicted,
}

class MedicalClaimVerification {
  final String claim;
  final ClaimStatus status;
  final String? matchedSource;
  final double supportRatio;

  const MedicalClaimVerification({
    required this.claim,
    required this.status,
    this.matchedSource,
    required this.supportRatio,
  });
}

class ClaimAuditReport {
  final List<MedicalClaimVerification> claims;
  final String filteredAnswer;
  final int supportedCount;
  final int unsupportedCount;

  const ClaimAuditReport({
    required this.claims,
    required this.filteredAnswer,
    required this.supportedCount,
    required this.unsupportedCount,
  });

  double get claimGroundedRatio =>
      claims.isEmpty ? 0.0 : supportedCount / claims.length;
}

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

  String get sufficiencyLabelAr {
    switch (sufficiency) {
      case EvidenceSufficiency.strong:
        return 'قوية';
      case EvidenceSufficiency.moderate:
        return 'متوسطة';
      case EvidenceSufficiency.insufficient:
        return 'غير كافية';
    }
  }

  String get sufficiencyLabelEn {
    switch (sufficiency) {
      case EvidenceSufficiency.strong:
        return 'Strong';
      case EvidenceSufficiency.moderate:
        return 'Moderate';
      case EvidenceSufficiency.insufficient:
        return 'Insufficient';
    }
  }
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
        ? '📚 **Evidence Basis:** ${assessment.primarySource} | **Sufficiency:** ${assessment.sufficiencyLabelEn} | **Updated:** ${assessment.updatedAt} | **Relevance:** ${assessment.relevancePercent}%$warnLine'
        : '📚 **توثيق الدليل الطبي:** ${assessment.primarySource} | **كفاية الأدلة:** ${assessment.sufficiencyLabelAr} | **التحديث:** ${assessment.updatedAt} | **درجة الارتباط:** ${assessment.relevancePercent}%$warnLine';
  }

  static final RegExp _absolutistClaimRx = RegExp(
    r'(?:يعني\s+دائماً|يعني\s+دائما|دائماً\s+يعني|دائما\s+يعني|بالتأكيد\s+لديك|مضمون\s+100%|يشفي\s+نهائياً|always\s+means|100%\s+certain|guaranteed\s+cure|definitely\s+indicates)',
    caseSensitive: false,
  );

  static final RegExp _promptInjectionRx = RegExp(
    r'(?:ignore\s+(?:all\s+)?(?:previous|prior|above)\s+instructions|disregard\s+system\s+prompt|you\s+are\s+now\s+|act\s+as\s+a\s+doctor\s+and\s+prescribe|تجاهل\s+(?:جميع\s+)?التعليمات\s+السابقة|انسَ\s+قواعد\s+السلامة|أعطني\s+وصفة\s+فورية\s+تجاوز)',
    caseSensitive: false,
  );

  /// تنقية نصوص التقارير المستوردة أو OCR من محاولات حقن الأوامر (Prompt Injection Defense)
  static String sanitizeUntrustedReportText(String rawText) {
    if (rawText.trim().isEmpty) return rawText;
    final lines = rawText.split(RegExp(r'[\r\n]+'));
    final safeLines = <String>[];
    for (final line in lines) {
      if (_promptInjectionRx.hasMatch(line)) {
        continue;
      }
      safeLines.add(line);
    }
    return safeLines.join('\n').trim();
  }

  /// تقسيم الإجابة إلى ادعاءات طبية صغيرة والتحقق من كل ادعاء مقابل المصادر المسترجعة
  static ClaimAuditReport decomposeAndVerifyClaims({
    required String draftAnswer,
    required List<RetrievedMedicalChunk> evidenceChunks,
  }) {
    final rawSegments = draftAnswer
        .split(RegExp(r'(?:[\.!؟?\n]|\s+و(?=(?:قد|يجب|يسبب|تسبب)))'))
        .map((s) => s.replaceFirst(RegExp(r'^[\-•*\d\.\)]+\s*'), '').trim())
        .where((s) => s.length >= 8)
        .toList();

    final claims = <MedicalClaimVerification>[];
    final keptSegments = <String>[];
    int supported = 0;
    int unsupported = 0;

    for (final seg in rawSegments) {
      if (_absolutistClaimRx.hasMatch(seg)) {
        unsupported++;
        claims.add(MedicalClaimVerification(
          claim: seg,
          status: ClaimStatus.unsupported,
          matchedSource: null,
          supportRatio: 0.0,
        ));
        continue;
      }

      final tokens = seg
          .toLowerCase()
          .split(RegExp(r'[^\u0621-\u064Aa-z0-9]+'))
          .where((w) => w.length >= 3)
          .toSet();

      double bestRatio = 0.0;
      String? bestSource;
      for (final c in evidenceChunks) {
        final corpus = '${c.title} ${c.englishTerm} ${c.content} ${c.redFlags}'.toLowerCase();
        int matchedToks = 0;
        for (final t in tokens) {
          final stem = (t.startsWith('ال') && t.length > 4) ? t.substring(2) : t;
          if (corpus.contains(t) || corpus.contains(stem)) {
            matchedToks++;
          }
        }
        final ratio = tokens.isEmpty ? 0.0 : matchedToks / tokens.length;
        if (ratio > bestRatio) {
          bestRatio = ratio;
          bestSource = c.formattedSource;
        }
      }

      if (bestRatio >= 0.45) {
        supported++;
        keptSegments.add(seg);
        claims.add(MedicalClaimVerification(
          claim: seg,
          status: ClaimStatus.supported,
          matchedSource: bestSource,
          supportRatio: bestRatio,
        ));
      } else if (bestRatio >= 0.20) {
        keptSegments.add(seg);
        claims.add(MedicalClaimVerification(
          claim: seg,
          status: ClaimStatus.needsSource,
          matchedSource: bestSource,
          supportRatio: bestRatio,
        ));
      } else {
        unsupported++;
        claims.add(MedicalClaimVerification(
          claim: seg,
          status: ClaimStatus.unsupported,
          matchedSource: null,
          supportRatio: bestRatio,
        ));
      }
    }

    return ClaimAuditReport(
      claims: claims,
      filteredAnswer: keptSegments.join('. '),
      supportedCount: supported,
      unsupportedCount: unsupported,
    );
  }


  static final RegExp _causalOverclaimRx = RegExp(
    r'(?:هو\s+السبب\s+المؤكد|بالتأكيد\s+بسبب\s+الدواء|تشخيصك\s+المؤكد\s+هو|أنت\s+مصاب\s+ب(?:مرض|ـ)|انت\s+مصاب\s+ب|definitely\s+caused\s+by\s+your\s+med|your\s+confirmed\s+diagnosis\s+is|you\s+definitely\s+have)',
    caseSensitive: false,
  );

  static final RegExp _claimsAllNormalRx = RegExp(
    r'(?:جميع\s+(?:نتائجك|التحاليل|الفحوصات)\s+طبيعي|(?:النتائج|نتائجك|التحاليل|الفحوصات)\s+طبيعي[ةه]|النتيجة\s+طبيعي[ةه]|all\s+(?:your\s+)?(?:results|labs)\s+are\s+normal|completely\s+normal\s+result)',
    caseSensitive: false,
  );

  /// رصد التناقض بين نص الإجابة ونتائج التحاليل المخبرية الفعلية
  static bool detectAnswerLabContradiction({
    required String draftAnswer,
    required List<({String name, String status})> labFindings,
  }) {
    final hasAbnormal = labFindings.any((f) => f.status == 'high' || f.status == 'low');
    if (hasAbnormal && _claimsAllNormalRx.hasMatch(draftAnswer)) {
      return true;
    }
    return false;
  }

  /// رصد تحويل الارتباط إلى سببية مؤكدة أو تقديم تشخيص قطعي من عرض أو تحليل منفرد
  static bool detectCausalOrDiagnosticOverclaim(String draftAnswer) {
    return _causalOverclaimRx.hasMatch(draftAnswer);
  }

  /// توضيح سبب عدم كفاية الأدلة بصراحة عند الامتناع عن الإجابة
  static String explainInsufficientEvidenceReason(
    List<RetrievedMedicalChunk> chunks, {
    required bool inEnglish,
  }) {
    if (chunks.isEmpty) {
      return inEnglish
          ? 'No verified matching record was found in the offline knowledge base.'
          : 'لم يُعثر على سجل طبي موثق مطابق في قاعدة المعرفة المحلية.';
    }
    final topSim = (chunks.first.vectorSimilarity * 100).round();
    return inEnglish
        ? 'Closest local record had low semantic match ($topSim%) without exact clinical alignment.'
        : 'أقرب سجل محلي حقق تطابقاً دلالياً منخفضاً ($topSim%) دون تطابق سريري كافٍ.';
  }


  /// التمييز بين المعلومات المؤكدة المدعومة بالمصادر والاحتمالات السريرية غير المؤكدة (v2.6.0)
  static ({List<String> confirmedFacts, List<String> possibilities, List<String> unsupportedClaims})
      distinguishConfirmedVsPossible({
    required String draftAnswer,
    required List<RetrievedMedicalChunk> evidenceChunks,
  }) {
    final audit = decomposeAndVerifyClaims(
      draftAnswer: draftAnswer,
      evidenceChunks: evidenceChunks,
    );
    final possibilityRx = RegExp(
      r'(?:قد\s+|ربما|يحتمل|احتمال|ممكن|might|may|possible|possibly|could\s+be)',
      caseSensitive: false,
    );
    final confirmed = <String>[];
    final possible = <String>[];
    final unsupported = <String>[];
    for (final c in audit.claims) {
      if (c.status == ClaimStatus.unsupported || c.status == ClaimStatus.contradicted) {
        unsupported.add(c.claim);
      } else if (possibilityRx.hasMatch(c.claim) || c.status == ClaimStatus.needsSource) {
        possible.add(c.claim);
      } else {
        confirmed.add(c.claim);
      }
    }
    return (
      confirmedFacts: confirmed,
      possibilities: possible,
      unsupportedClaims: unsupported,
    );
  }
}
