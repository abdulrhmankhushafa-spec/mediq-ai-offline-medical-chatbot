import '../core/utils/arabic_normalizer.dart';
import '../core/utils/medical_dictionary.dart';
import 'medical_intent_classifier.dart';
import 'medical_query_relevance_guard.dart';

/// نتيجة عزل السياق للسؤال الحالي (Context Isolation — MEDIQ AI v2.4.0)
/// تفصل بين الموضوع الطبي السابق (الذي لا يُمرَّر إلا عند المتابعة الصريحة)
/// وبين الحقائق الشخصية الطبية المستقرة (الأمراض المزمنة والأدوية).
class IsolatedQueryContext {
  final bool isFollowUp;
  final String? effectiveTopic;
  final MedicalTopicDomain effectiveDomain;
  final Set<String> personalConditions;
  final Set<String> personalMedications;
  final String? reportedDuration;

  const IsolatedQueryContext({
    required this.isFollowUp,
    required this.effectiveTopic,
    required this.effectiveDomain,
    this.personalConditions = const {},
    this.personalMedications = const {},
    this.reportedDuration,
  });

  String formatIsolatedPromptNote({required bool inEnglish}) {
    final lines = <String>[];
    if (isFollowUp && effectiveTopic != null && effectiveTopic!.trim().isNotEmpty) {
      lines.add(
        inEnglish
            ? '- Active follow-up topic: $effectiveTopic'
            : '- موضوع المتابعة الحالي: $effectiveTopic',
      );
    }
    if (personalConditions.isNotEmpty) {
      lines.add(
        inEnglish
            ? '- Known user conditions: ${personalConditions.join(", ")}'
            : '- أمراض مزمنة ذكرها المستخدم: ${personalConditions.join("، ")}',
      );
    }
    if (personalMedications.isNotEmpty) {
      lines.add(
        inEnglish
            ? '- Mentioned medications: ${personalMedications.join(", ")}'
            : '- أدوية ذكرها المستخدم: ${personalMedications.join("، ")}',
      );
    }
    if (isFollowUp && reportedDuration != null && reportedDuration!.isNotEmpty) {
      lines.add(
        inEnglish ? '- Duration: $reportedDuration' : '- المدة: $reportedDuration',
      );
    }
    if (lines.isEmpty) return '';
    return '${inEnglish ? "Isolated Medical Context (User-Stated Facts Only):" : "سياق طبي معزول (حقائق المستخدم فقط):"}\n${lines.join("\n")}';
  }
}

/// ذاكرة سياقية طبية منظمة للمحادثة الجارية (MEDIQ AI v2.1 → v2.4 Context Isolation)
/// تفصل بشكل صارم بين الحقائق التي ذكرها المستخدم فعلياً وبين الاستنتاجات أو الفرضيات،
/// وتمنع تلوث سؤال طبي جديد بموضوع طبي سابق غير مرتبط.
class StructuredMedicalContext {
  final Set<String> knownConditions;
  final Set<String> currentSymptoms;
  final Set<String> mentionedMedications;
  final List<String> recentTopics;
  String? activeTopic;
  MedicalTopicDomain activeDomain;
  String? reportedDuration;

  StructuredMedicalContext({
    Set<String>? knownConditions,
    Set<String>? currentSymptoms,
    Set<String>? mentionedMedications,
    List<String>? recentTopics,
    this.activeTopic,
    this.activeDomain = MedicalTopicDomain.general,
    this.reportedDuration,
  })  : knownConditions = knownConditions ?? <String>{},
        currentSymptoms = currentSymptoms ?? <String>{},
        mentionedMedications = mentionedMedications ?? <String>{},
        recentTopics = recentTopics ?? <String>[];

  bool get isEmpty =>
      knownConditions.isEmpty &&
      currentSymptoms.isEmpty &&
      mentionedMedications.isEmpty &&
      recentTopics.isEmpty &&
      (activeTopic == null || activeTopic!.isEmpty);

  /// تنسيق السياق الطبي المنظم لتمريره إلى النموذج اللغوي مع فصل الحقائق المصرح بها عن الاستنتاجات
  String formatForPrompt({required bool inEnglish}) {
    if (isEmpty) return '';
    if (inEnglish) {
      return 'Conversation Context (User-Stated Facts Only — Do NOT assume unstated causation):\n'
          '- Known conditions: ${knownConditions.isEmpty ? "Not stated" : knownConditions.join(", ")}\n'
          '- Current symptoms: ${currentSymptoms.isEmpty ? "Not stated" : currentSymptoms.join(", ")}\n'
          '- Medication information: ${mentionedMedications.isEmpty ? "Not provided" : mentionedMedications.join(", ")}\n'
          '- Duration: ${reportedDuration ?? "Unknown"}\n'
          '- Relevant previous topics: ${recentTopics.isEmpty ? "None" : recentTopics.take(3).join(" | ")}';
    }
    return 'سياق المحادثة الطبية (حقائق ذكرها المستخدم فقط — لا تفترض سبباً غير مؤكد):\n'
        '- الأمراض المذكورة: ${knownConditions.isEmpty ? "غير مذكورة" : knownConditions.join("، ")}\n'
        '- الأعراض الحالية: ${currentSymptoms.isEmpty ? "غير مذكورة" : currentSymptoms.join("، ")}\n'
        '- الأدوية المذكورة: ${mentionedMedications.isEmpty ? "لم تُذكر بعد" : mentionedMedications.join("، ")}\n'
        '- المدة: ${reportedDuration ?? "غير محددة"}\n'
        '- المواضيع السابقة ذات الصلة: ${recentTopics.isEmpty ? "لا يوجد" : recentTopics.take(3).join(" | ")}';
  }
}

class ConversationContextService {
  ConversationContextService._();
  static final ConversationContextService instance = ConversationContextService._();

  final Map<String, StructuredMedicalContext> _sessions = {};

  static final RegExp _durationRx = RegExp(
    r'(?:منذ\s+\d+\s*(?:يوم|ايام|أيام|اسبوع|أسابيع|اسابيع|شهر|اشهر|أشهر|ساعة|ساعات)|(?:for|since)\s+\d+\s*(?:day|days|week|weeks|month|months|hour|hours))',
    caseSensitive: false,
  );

  static final RegExp _drugCausationFollowUpRx = RegExp(
    r'(?:بسبب\s+الدواء|من\s+الدواء|من\s+العلاج|عرض\s+جانبي|اعراض\s+جانبيه|due\s+to\s+(?:the\s+)?med|side\s+effect\s+of\s+(?:the\s+)?med|could\s+it\s+be\s+(?:my|the)\s+med)',
    caseSensitive: false,
  );

  StructuredMedicalContext getContext(String sessionId) {
    return _sessions.putIfAbsent(sessionId, () => StructuredMedicalContext());
  }

  void clearSession(String sessionId) {
    _sessions.remove(sessionId);
  }

  /// عزل سياق السؤال الجديد عن الموضوع السابق ما لم توجد علاقة متابعة واضحة (v2.4.0)
  IsolatedQueryContext resolveContextForQuery(String sessionId, String query) {
    final ctx = _sessions[sessionId];
    final cls = MedicalIntentClassifier.classify(query);

    if (ctx == null || ctx.isEmpty) {
      return IsolatedQueryContext(
        isFollowUp: false,
        effectiveTopic: cls.topicDomain == MedicalTopicDomain.general ? null : cls.canonicalTopicAr,
        effectiveDomain: cls.topicDomain,
      );
    }

    final previousTopic = ctx.activeTopic ?? (ctx.recentTopics.isNotEmpty ? ctx.recentTopics.first : null);
    final isFollowUp = MedicalQueryRelevanceGuard.isFollowUpToPreviousTopic(
          query: query,
          previousTopic: previousTopic,
        ) ||
        (cls.topicDomain == MedicalTopicDomain.general && isContextDependentFollowUp(sessionId, query));

    if (isFollowUp) {
      return IsolatedQueryContext(
        isFollowUp: true,
        effectiveTopic: previousTopic,
        effectiveDomain: ctx.activeDomain,
        personalConditions: Set<String>.from(ctx.knownConditions),
        personalMedications: Set<String>.from(ctx.mentionedMedications),
        reportedDuration: ctx.reportedDuration,
      );
    }

    // Independent new medical topic: DO NOT inherit previousTopic or unrelated past symptoms!
    return IsolatedQueryContext(
      isFollowUp: false,
      effectiveTopic: cls.topicDomain == MedicalTopicDomain.general ? null : cls.canonicalTopicAr,
      effectiveDomain: cls.topicDomain,
      personalConditions: Set<String>.from(ctx.knownConditions),
      personalMedications: Set<String>.from(ctx.mentionedMedications),
    );
  }

  /// تحديث السياق المنظم من رسالة المستخدم الجديدة (حقائق صريحة فقط)
  StructuredMedicalContext updateFromUserMessage(
    String sessionId,
    String message, {
    String? resolvedTopic,
  }) {
    final ctx = getContext(sessionId);
    final cls = MedicalIntentClassifier.classify(message);

    // If user switched to a new independent medical domain, reset transient symptoms from previous topic
    if (cls.topicDomain != MedicalTopicDomain.general &&
        ctx.activeDomain != MedicalTopicDomain.general &&
        cls.topicDomain != ctx.activeDomain) {
      ctx.currentSymptoms.clear();
      ctx.reportedDuration = null;
    }

    final entries = MedicalDictionary.matchEntries(message);
    for (final e in entries) {
      if (e.category == 'condition') {
        ctx.knownConditions.add('${e.canonicalAr} (${e.canonicalEn})');
      } else if (e.category == 'symptom') {
        ctx.currentSymptoms.add('${e.canonicalAr} (${e.canonicalEn})');
      } else if (e.category == 'drug') {
        ctx.mentionedMedications.add('${e.canonicalAr} (${e.canonicalEn})');
      }
    }

    final dur = _durationRx.firstMatch(message);
    if (dur != null) {
      ctx.reportedDuration = dur.group(0)?.trim();
    }

    final effectiveTopic = (resolvedTopic != null && resolvedTopic.trim().isNotEmpty)
        ? resolvedTopic.trim()
        : (cls.topicDomain != MedicalTopicDomain.general ? cls.canonicalTopicAr : null);

    if (effectiveTopic != null) {
      ctx.activeTopic = effectiveTopic;
      if (cls.topicDomain != MedicalTopicDomain.general) {
        ctx.activeDomain = cls.topicDomain;
      }
      ctx.recentTopics.remove(effectiveTopic);
      ctx.recentTopics.insert(0, effectiveTopic);
      if (ctx.recentTopics.length > 5) {
        ctx.recentTopics.removeRange(5, ctx.recentTopics.length);
      }
    }
    return ctx;
  }

  /// هل يربط السؤال الحالي عرضاً سابقاً بالدواء دون ذكر اسم المرض أو العرض في الجملة الحالية؟
  bool isContextDependentFollowUp(String sessionId, String message) {
    final ctx = _sessions[sessionId];
    if (ctx == null || ctx.isEmpty) return false;
    final norm = ArabicNormalizer.normalizeForSearch(message);
    return _drugCausationFollowUpRx.hasMatch(norm);
  }

  /// بناء استعلام بحث مُعزز بالسياق عندما يعتمد السؤال على جولات سابقة فقط (مع عزل المواضيع المستقلة)
  String buildContextAwareSearchQuery(String sessionId, String message) {
    final ctx = _sessions[sessionId];
    if (ctx == null || ctx.isEmpty) return message;
    final isolated = resolveContextForQuery(sessionId, message);
    if (!isolated.isFollowUp) return message;

    final parts = <String>[message];
    if (isolated.effectiveTopic != null && isolated.effectiveTopic!.isNotEmpty) {
      parts.add(isolated.effectiveTopic!);
    }
    if (isContextDependentFollowUp(sessionId, message)) {
      if (ctx.knownConditions.isNotEmpty && !parts.contains(ctx.knownConditions.first)) {
        parts.add(ctx.knownConditions.first);
      }
      if (ctx.currentSymptoms.isNotEmpty && !parts.contains(ctx.currentSymptoms.first)) {
        parts.add(ctx.currentSymptoms.first);
      }
      if (ctx.mentionedMedications.isNotEmpty && !parts.contains(ctx.mentionedMedications.first)) {
        parts.add(ctx.mentionedMedications.first);
      }
    } else if ((isolated.effectiveTopic == null || isolated.effectiveTopic!.isEmpty) &&
        ctx.knownConditions.isNotEmpty) {
      parts.add(ctx.knownConditions.first);
    }
    return parts.join(' ');
  }
}
