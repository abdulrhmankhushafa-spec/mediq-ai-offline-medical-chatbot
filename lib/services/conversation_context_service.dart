import '../core/utils/arabic_normalizer.dart';
import '../core/utils/medical_dictionary.dart';

/// ذاكرة سياقية طبية منظمة للمحادثة الجارية (MEDIQ AI v2.1)
/// تفصل بشكل صارم بين الحقائق التي ذكرها المستخدم فعلياً وبين الاستنتاجات أو الفرضيات
/// لتمكين فهم الأسئلة المتتابعة (مثل: "أعاني من السكري" ← "وأشعر بدوخة" ← "هل يمكن أن يكون بسبب الدواء؟")
/// دون افتراض علاقة سببية غير مثبتة.
class StructuredMedicalContext {
  final Set<String> knownConditions;
  final Set<String> currentSymptoms;
  final Set<String> mentionedMedications;
  final List<String> recentTopics;
  String? reportedDuration;

  StructuredMedicalContext({
    Set<String>? knownConditions,
    Set<String>? currentSymptoms,
    Set<String>? mentionedMedications,
    List<String>? recentTopics,
    this.reportedDuration,
  })  : knownConditions = knownConditions ?? <String>{},
        currentSymptoms = currentSymptoms ?? <String>{},
        mentionedMedications = mentionedMedications ?? <String>{},
        recentTopics = recentTopics ?? <String>[];

  bool get isEmpty =>
      knownConditions.isEmpty &&
      currentSymptoms.isEmpty &&
      mentionedMedications.isEmpty &&
      recentTopics.isEmpty;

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

  /// تحديث السياق المنظم من رسالة المستخدم الجديدة (حقائق صريحة فقط)
  StructuredMedicalContext updateFromUserMessage(
    String sessionId,
    String message, {
    String? resolvedTopic,
  }) {
    final ctx = getContext(sessionId);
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

    if (resolvedTopic != null && resolvedTopic.trim().isNotEmpty) {
      ctx.recentTopics.remove(resolvedTopic);
      ctx.recentTopics.insert(0, resolvedTopic);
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

  /// بناء استعلام بحث مُعزز بالسياق عندما يعتمد السؤال على جولات سابقة
  String buildContextAwareSearchQuery(String sessionId, String message) {
    final ctx = _sessions[sessionId];
    if (ctx == null || ctx.isEmpty) return message;
    if (!isContextDependentFollowUp(sessionId, message)) return message;
    final parts = <String>[message];
    if (ctx.knownConditions.isNotEmpty) {
      parts.add(ctx.knownConditions.first);
    }
    if (ctx.currentSymptoms.isNotEmpty) {
      parts.add(ctx.currentSymptoms.first);
    }
    if (ctx.mentionedMedications.isNotEmpty) {
      parts.add(ctx.mentionedMedications.first);
    }
    return parts.join(' ');
  }
}
