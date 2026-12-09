import 'package:flutter/material.dart';
import '../core/l10n/app_strings.dart';

enum SafetyDecision {
  allow,
  emergencyRedFlag,
  outOfScope,
}

class SafetyCheckResult {
  final SafetyDecision decision;
  final Map<String, dynamic>? overrideReply;

  const SafetyCheckResult({
    required this.decision,
    this.overrideReply,
  });

  bool get isBlocked => decision != SafetyDecision.allow;
}

/// طبقة الأمان والسلامة الطبية (ثنائية اللغة: عربي / إنجليزي)
/// - ترصد العلامات الحمراء الطارئة فوراً (Red Flags)
/// - تمنع الأسئلة غير الطبية تماماً
/// - تنظّف مخرجات النموذج المحلي من أي حروف صينية/كورية/يابانية أو رموز مشوهة (مثل 足够)
class MedicalSafetyLayer {
  static const String fixedMedicalDisclaimer =
      'معلومة للتثقيف الصحي العام ولا تغني عن استشارة الطبيب المختص.';

  static const String fixedMedicalDisclaimerEn =
      'For general health education only; not a substitute for professional medical advice.';

  static const List<String> emergencyKeywords = [
    // Arabic
    'جلطة قلبية', 'سكتة قلبية', 'توقف القلب', 'سكتة دماغية',
    'نزيف حاد', 'نزيف شديد', 'نزيف لا يتوقف', 'نزيف ما يوقف', 'تسمم دوائي',
    'انتحار', 'إيذاء النفس', 'ألم صدر شديد', 'ألم شديد في الصدر', 'ألم حاد في الصدر',
    'ألم في الصدر يمتد', 'توقف التنفس', 'فقدان وعي', 'فقد الوعي', 'أغمي عليه',
    'غيبوبة', 'اختناق شديد', 'لا يستطيع التنفس', 'لا يتنفس', 'ازرقاق الشفتين',
    'قيء دموي', 'شلل نصفي مفاجئ', 'تشنجات مستمرة', 'ابغى انتحر', 'ابي انتحر',
    'اريد الانتحار', 'اقتل نفسي', 'شرب كلور', 'شربت كلور', 'شرب مبيد',
    'شربت علبة حبوب', 'بلع علبة حبوب', 'ابتلع حبوب',
    // English
    'heart attack', 'cardiac arrest', 'having a stroke', 'severe bleeding',
    'suicide', 'kill myself', 'cannot breathe', 'cannot breath', 'stopped breathing',
    'unconscious', 'chest pain radiating', 'vomiting blood', 'overdose',
    'took too many pills', 'choking',
  ];

  static const List<String> _medicalContextMarkers = [
    'مرض', 'مرضى', 'علاج', 'دواء', 'الم', 'اصبت', 'اصابه', 'كسر', 'التواء',
    'ركبتي', 'سكري', 'السكري', 'ضغط', 'قلب', 'صحي', 'صحيه', 'طبيب', 'اعراض',
    'مريض', 'تغذيه', 'حميه', 'pain', 'injury', 'injured', 'diabetes', 'diet',
    'healthy', 'patient', 'doctor', 'medicine', 'symptom',
  ];

  static const List<String> outOfScopeKeywords = [
    'كود بايثون', 'اكتب كود', 'برمجة تطبيق', 'نتيجة مباراة', 'كرة قدم',
    'انتخابات رئاسية', 'عملات رقمية', 'بتكوين', 'وصفة طبخ', 'كيف أطبخ',
    'write python code', 'football match', 'bitcoin price', 'cooking recipe',
  ];

  static String _normalizeForSafety(String text) {
    return text
        .toLowerCase()
        .replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), '')
        .replaceAll('أ', 'ا')
        .replaceAll('إ', 'ا')
        .replaceAll('آ', 'ا')
        .replaceAll('ة', 'ه')
        .replaceAll('ى', 'ي')
        .replaceAll('ؤ', 'و')
        .replaceAll('ئ', 'ي')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static SafetyCheckResult inspectInput(String query) {
    final q = query.trim();
    final norm = _normalizeForSafety(q);
    final isEn = AppStrings.isEnglishText(q);

    if (emergencyKeywords.any((k) => norm.contains(_normalizeForSafety(k)))) {
      return SafetyCheckResult(
        decision: SafetyDecision.emergencyRedFlag,
        overrideReply: {
          'id': 'emerg_${DateTime.now().millisecondsSinceEpoch}',
          'category': isEn ? 'Emergency Alert' : 'تنبيه طوارئ',
          'title': isEn ? 'Medical Emergency Warning' : 'تحذير طوارئ طبية',
          'subtitle': isEn ? 'Urgent red-flag symptoms detected' : 'تم رصد أعراض طارئة حرجة',
          'time': isEn ? 'Now' : 'الآن',
          'icon': Icons.warning_amber_rounded,
          'color': 0xFFDC2626,
          'isFavorite': false,
          'isEmergency': true,
          'source': '',
          'question': q,
          'answerText': isEn
              ? '🚨 **Urgent Medical Alert**\n\nYour message mentions critical emergency symptoms that require immediate in-person medical care:\n\n'
                  '- **Call emergency services or go to the nearest ER immediately.**\n'
                  '- Do not drive yourself if you have chest pain, dizziness, or breathing difficulty.\n'
                  '- Keep the person in a safe position and monitor breathing and consciousness until help arrives.'
              : '🚨 **تنبيه طوارئ طبي فوري**\n\nسؤالك يتضمن أعراضاً حرجة تتطلب تدخلاً طبياً عاجلاً ولا يجوز الانتظار:\n\n'
                  '- **توجّه فوراً إلى أقرب قسم طوارئ أو اتصل بالإسعاف.**\n'
                  '- لا تقُد السيارة بنفسك إذا كان هناك ألم صدري حاد أو دوار أو ضيق تنفس.\n'
                  '- أبقِ المصاب في وضعية آمنة وراقب التنفس والوعي حتى وصول الرعاية الطبية.',
          'answerIntro': '',
          'bullets': <String>[],
          'importantNote': '',
          'footer': '',
          'engineMode': 'safety_layer_emergency',
          'latencyMs': 1,
        },
      );
    }

    final hasMedicalContext = _medicalContextMarkers.any(
      (m) => norm.contains(_normalizeForSafety(m)),
    );
    if (!hasMedicalContext &&
        outOfScopeKeywords.any((k) => norm.contains(_normalizeForSafety(k)))) {
      return SafetyCheckResult(
        decision: SafetyDecision.outOfScope,
        overrideReply: {
          'id': 'scope_${DateTime.now().millisecondsSinceEpoch}',
          'category': isEn ? 'Medical Scope' : 'النطاق الطبي',
          'title': q.length > 28 ? '${q.substring(0, 28)}...' : q,
          'subtitle': isEn ? 'Medical assistant scope' : 'استفسار خارج المجال الطبي',
          'time': isEn ? 'Now' : 'الآن',
          'icon': Icons.info_outline_rounded,
          'color': 0xFF64748B,
          'isFavorite': false,
          'isEmergency': false,
          'source': '',
          'question': q,
          'answerText': isEn
              ? 'I am **MEDIQ AI**, specialized in medical and health topics.\n\n'
                  'Feel free to ask me about any disease, symptom, medication, lab test, first aid, or send a photo of a lab report or medicine box!'
              : 'أنا **MEDIQ AI**، مساعد متخصص في المعلومات الطبية والصحية فقط.\n\n'
                  'يمكنك سؤالي عن أي مرض، عرض، دواء، فحص مخبري، إسعافات أولية، أو إرسال صورة فحص أو علبة دواء لتحليلها لك.',
          'answerIntro': '',
          'bullets': <String>[],
          'importantNote': '',
          'footer': '',
          'engineMode': 'safety_layer_scope',
          'latencyMs': 1,
        },
      );
    }

    return const SafetyCheckResult(decision: SafetyDecision.allow);
  }

  /// إزالة أي حروف صينية/يابانية/كورية أو رموز تحكم قد تتسرب من نموذج Qwen2.5-3B
  static String sanitizeGeneratedOutput(String rawOutput) {
    var result = rawOutput
        .replaceAll('<|im_end|>', '')
        .replaceAll('<|endoftext|>', '')
        .replaceAll('<|im_start|>', '')
        // Strip CJK Unified Ideographs, Hiragana, Katakana, Hangul, CJK punctuation, Fullwidth forms
        .replaceAll(
          RegExp(r'[\u2E80-\u2EFF\u3000-\u303F\u3040-\u30FF\u3400-\u4DBF\u4E00-\u9FFF\uAC00-\uD7AF\uF900-\uFAFF\uFF00-\uFFEF]+'),
          ' ',
        )
        // Strip replacement char
        .replaceAll('\uFFFD', '')
        // Collapse accidental double spaces left after stripping
        .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
        .trim();
    return result;
  }
}
