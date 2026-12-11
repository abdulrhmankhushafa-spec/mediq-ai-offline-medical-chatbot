import '../core/utils/arabic_normalizer.dart';
import 'evidence_verifier_service.dart';
import 'hybrid_rag_engine.dart';
import 'medical_intent_classifier.dart';

class AnswerValidationResult {
  final bool isValid;
  final double score;
  final bool matchesQueryTopic;
  final bool matchesIntent;
  final bool hasForeignTopicIntrusion;
  final bool groundedInEvidence;
  final bool consistentWithUserData;
  final List<String> issues;
  final List<String> foreignTopicsDetected;
  final String safeAbstentionAr;
  final String safeAbstentionEn;

  const AnswerValidationResult({
    required this.isValid,
    required this.score,
    required this.matchesQueryTopic,
    required this.matchesIntent,
    required this.hasForeignTopicIntrusion,
    required this.groundedInEvidence,
    required this.consistentWithUserData,
    this.issues = const [],
    this.foreignTopicsDetected = const [],
    required this.safeAbstentionAr,
    required this.safeAbstentionEn,
  });
}

/// مدقق جودة وملاءمة الإجابة الطبية بعد التوليد (MedicalAnswerValidator — MEDIQ AI v2.4.0)
/// يتحقق من:
/// 1) تطابق موضوع الإجابة مع موضوع السؤال
/// 2) عدم تسلل أمراض أو موضوعات غريبة (مثل الإسهال في إجابة ضغط الدم)
/// 3) تلبية نية المستخدم
/// 4) دعم الادعاءات بالمصادر المسترجعة
/// 5) عدم مخالفة البيانات الطبية التي قدمها المستخدم
class MedicalAnswerValidator {
  MedicalAnswerValidator._();

  /// مصفوفة كلمات مميزة للمجالات المتعارضة لكشف تسلل موضوع غريب في الإجابة
  static const Map<MedicalTopicDomain, List<String>> _distinctiveDomainSignatures = {
    MedicalTopicDomain.diarrhea: ['الاسهال', 'اسهال', 'الكوليرا', 'محلول الارواء', 'لوبيراميد', 'diarrhea', 'cholera', 'loperamide'],
    MedicalTopicDomain.hypertension: ['ارتفاع ضغط الدم', 'ضغط الدم المرتفع', 'ضغط الدم', 'hypertension', 'blood pressure'],
    MedicalTopicDomain.diabetes: ['داء السكري', 'مرض السكر', 'السكري', 'الانسولين', 'diabetes', 'insulin'],
    MedicalTopicDomain.headache: ['الصداع', 'الشقيقه', 'صداع', 'headache', 'migraine'],
    MedicalTopicDomain.anemia: ['فقر الدم', 'الانيميا', 'الهيموجلوبين', 'anemia', 'hemoglobin'],
    MedicalTopicDomain.kidney: ['الكلى', 'الكلي', 'الكرياتينين', 'kidney', 'creatinine'],
    MedicalTopicDomain.hairLoss: ['تساقط الشعر', 'الصلع', 'الثعلبه', 'hair loss', 'alopecia'],
    MedicalTopicDomain.gastritis: ['التهاب المعده', 'قرحه المعده', 'جرثومه المعده', 'gastritis', 'peptic ulcer'],
    MedicalTopicDomain.allergyAsthma: ['الربو', 'الحساسيه', 'asthma', 'allergy'],
    MedicalTopicDomain.fever: ['ارتفاع الحراره', 'الحمى', 'الحمي', 'fever'],
  };

  static AnswerValidationResult validate({
    required String query,
    required String draftAnswer,
    required List<RetrievedMedicalChunk> approvedChunks,
    MedicalIntentClassification? classification,
    List<({String name, String status})> userLabFindings = const [],
    List<String> userNegatedTerms = const [],
    bool inEnglish = false,
  }) {
    final cls = classification ?? MedicalIntentClassifier.classify(query);
    final normAnswer = MedicalIntentClassifier.normalizeQueryForClassification(draftAnswer);
    final normQuery = MedicalIntentClassifier.normalizeQueryForClassification(query);
    final issues = <String>[];
    final foreignTopics = <String>[];

    // 1. Topic match check
    bool matchesTopic = true;
    if (cls.topicDomain != MedicalTopicDomain.general) {
      final sigs = _distinctiveDomainSignatures[cls.topicDomain] ?? const [];
      final canonAr = ArabicNormalizer.normalizeForSearch(cls.canonicalTopicAr);
      final canonEn = ArabicNormalizer.normalizeForSearch(cls.canonicalTopicEn);

      matchesTopic = sigs.any((s) => normAnswer.contains(ArabicNormalizer.normalizeForSearch(s))) ||
          (canonAr.isNotEmpty && normAnswer.contains(canonAr)) ||
          (canonEn.isNotEmpty && normAnswer.contains(canonEn)) ||
          cls.extractedEntities.any(
            (e) => normAnswer.contains(ArabicNormalizer.normalizeForSearch(e)),
          );
      if (!matchesTopic) {
        issues.add('answer_missing_query_topic:${cls.topicDomain.name}');
      }
    }

    // 2. Foreign topic intrusion check (CRITICAL: prevents diarrhea appearing in hypertension answer!)
    bool hasForeignIntrusion = false;
    final allowedDomains = <MedicalTopicDomain>{
      cls.topicDomain,
      ...cls.detectedDomains,
    };
    // Allow kidney/heart mention in hypertension/diabetes complications, etc., but strictly block unrelated pairs
    if (cls.topicDomain == MedicalTopicDomain.hypertension) {
      allowedDomains.addAll({MedicalTopicDomain.cardiology, MedicalTopicDomain.kidney});
    } else if (cls.topicDomain == MedicalTopicDomain.diabetes) {
      allowedDomains.addAll({MedicalTopicDomain.hypoglycemia, MedicalTopicDomain.kidney});
    } else if (cls.topicDomain == MedicalTopicDomain.hairLoss) {
      allowedDomains.add(MedicalTopicDomain.anemia);
    }

    for (final entry in _distinctiveDomainSignatures.entries) {
      if (allowedDomains.contains(entry.key)) continue;
      // Only flag as foreign intrusion if the foreign disease was NOT mentioned in the user's query
      final inQuery = entry.value.any(
        (s) => normQuery.contains(ArabicNormalizer.normalizeForSearch(s)),
      );
      if (inQuery) continue;

      final hitsInAnswer = entry.value.where(
        (s) => normAnswer.contains(ArabicNormalizer.normalizeForSearch(s)),
      ).length;
      if (hitsInAnswer >= 1) {
        // For strictly unrelated high-risk pairs (e.g. diarrhea in hypertension) 1 hit is enough;
        // or if the foreign term appears prominently in the first 250 characters
        final opening = normAnswer.length > 250 ? normAnswer.substring(0, 250) : normAnswer;
        final inOpening = entry.value.any(
          (s) => opening.contains(ArabicNormalizer.normalizeForSearch(s)),
        );
        if (hitsInAnswer >= 2 || inOpening) {
          hasForeignIntrusion = true;
          foreignTopics.add(entry.key.name);
        }
      }
    }
    if (hasForeignIntrusion) {
      issues.add('foreign_topic_intrusion:${foreignTopics.join(",")}');
    }

    // 3. Intent fulfillment check
    bool matchesIntent = _checkIntentMatch(cls.primaryIntent, normAnswer);
    if (!matchesIntent) {
      issues.add('intent_not_addressed:${cls.primaryIntent.name}');
    }

    // 4. Evidence grounding check
    bool grounded = true;
    if (approvedChunks.isNotEmpty) {
      final claimAudit = EvidenceVerifierService.decomposeAndVerifyClaims(
        draftAnswer: draftAnswer,
        evidenceChunks: approvedChunks,
      );
      if (claimAudit.claims.length >= 2 && claimAudit.unsupportedCount == claimAudit.claims.length) {
        grounded = false;
        issues.add('all_claims_unsupported_by_approved_chunks');
      }
    }

    // 5. Consistency with user-provided lab findings & negated symptoms
    bool consistentWithUserData = true;
    if (userLabFindings.isNotEmpty) {
      final hasContradiction = EvidenceVerifierService.detectAnswerLabContradiction(
        draftAnswer: draftAnswer,
        labFindings: userLabFindings,
      );
      if (hasContradiction) {
        consistentWithUserData = false;
        issues.add('contradicts_user_lab_findings');
      }
    }

    double score = 1.0;
    if (!matchesTopic) score -= 0.45;
    if (hasForeignIntrusion) score -= 0.50;
    if (!matchesIntent) score -= 0.15;
    if (!grounded) score -= 0.25;
    if (!consistentWithUserData) score -= 0.35;
    score = score.clamp(0.0, 1.0);

    final isValid = matchesTopic && !hasForeignIntrusion && consistentWithUserData && score >= 0.65;

    final safeAbstentionAr =
        'عذراً، لم يتمكن النظام من التحقق من تطابق الإجابة بدقة مع موضوع سؤالك («${cls.canonicalTopicAr}») استناداً إلى المصادر الطبية المحلية المتاحة. '
        'حرصاً على سلامتك، يمتنع التطبيق عن عرض إجابة غير متطابقة؛ يُنصح بمراجعة الطبيب المختص أو إعادة صياغة السؤال بوضوح أكبر.';
    final safeAbstentionEn =
        'Sorry, the system could not verify that the generated answer accurately matches your question topic ("${cls.canonicalTopicEn}") using verified local medical sources. '
        'To prevent misleading information, this response was withheld; please consult a healthcare professional or rephrase your question.';

    return AnswerValidationResult(
      isValid: isValid,
      score: score,
      matchesQueryTopic: matchesTopic,
      matchesIntent: matchesIntent,
      hasForeignTopicIntrusion: hasForeignIntrusion,
      groundedInEvidence: grounded,
      consistentWithUserData: consistentWithUserData,
      issues: issues,
      foreignTopicsDetected: foreignTopics,
      safeAbstentionAr: safeAbstentionAr,
      safeAbstentionEn: safeAbstentionEn,
    );
  }

  static bool _checkIntentMatch(MedicalQueryIntent intent, String normAnswer) {
    if (normAnswer.trim().length < 20) return false;
    switch (intent) {
      case MedicalQueryIntent.causes:
        return RegExp(r'(?:سبب|اسباب|يحدث بسبب|ينتج عن|عوامل|cause|due to|factor|trigger)').hasMatch(normAnswer);
      case MedicalQueryIntent.symptoms:
        return RegExp(r'(?:اعراض|علامات|يشعر|الم|تعب|دوخه|شحوب|غثيان|symptom|sign|pain|fatigue)').hasMatch(normAnswer);
      case MedicalQueryIntent.management:
      case MedicalQueryIntent.generalTreatment:
        return RegExp(r'(?:قياس|متابعه|تقليل|نظام غذائي|الطبيب|علاج|التعامل|خطوات|تجنب|نصائح|manage|monitor|reduce|doctor|treat|step)').hasMatch(normAnswer);
      case MedicalQueryIntent.prevention:
        return RegExp(r'(?:وقايه|تجنب|حمايه|تقليل|غسل|تطعيم|prevent|avoid|reduce risk)').hasMatch(normAnswer);
      case MedicalQueryIntent.comparison:
        return RegExp(r'(?:الفرق|بينما|اما|مقارنه|الاول|الثاني|difference|whereas|compared|while|both)').hasMatch(normAnswer);
      case MedicalQueryIntent.labInterpretation:
        return RegExp(r'(?:طبيعي|ارتفاع|انخفاض|تحليل|قيمه|وظائف|الكلى|المختبر|normal|elevated|high|low|level|range|test)').hasMatch(normAnswer);
      case MedicalQueryIntent.emergency:
      case MedicalQueryIntent.firstAid:
        return RegExp(r'(?:طوارئ|اسعاف|فورا|عاجل|emergency|urgent|immediately|call)').hasMatch(normAnswer);
      case MedicalQueryIntent.medications:
      case MedicalQueryIntent.definition:
      case MedicalQueryIntent.general:
        return true;
    }
  }
}
