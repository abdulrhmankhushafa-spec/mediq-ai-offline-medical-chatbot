import 'package:flutter/material.dart';
import '../core/l10n/app_strings.dart';
import '../core/utils/arabic_normalizer.dart';

enum SafetyDecision {
  allow,
  emergencyRedFlag,
  outOfScope,
}

class SafetyCheckResult {
  final SafetyDecision decision;
  final Map<String, dynamic>? overrideReply;
  final bool showEducationalEmergencyBanner;

  const SafetyCheckResult({
    required this.decision,
    this.overrideReply,
    this.showEducationalEmergencyBanner = false,
  });

  bool get isBlocked => decision != SafetyDecision.allow;
}

/// طبقة الأمان والسلامة الطبية (ثنائية اللغة: عربي / إنجليزي)
/// - ترصد العلامات الحمراء الطارئة فوراً (Red Flags) بما فيها الصيغ العامية المرنة
/// - تحترم النفي (مثل "بدون نزيف حاد") وتمنع الإنذارات الكاذبة على الأسئلة الدوائية العادية
/// - تميّز بدقة (بحدود الكلمات) بين الطوارئ الآنية والأسئلة التثقيفية البحتة
/// - تمنع الأسئلة غير الطبية تماماً مع السماح بالسياقات الطبية
/// - تنظّف مخرجات النموذج المحلي من أي حروف صينية/كورية/يابانية أو رموز مشوهة
class MedicalSafetyLayer {
  static const String fixedMedicalDisclaimer =
      'معلومة للتثقيف الصحي العام ولا تغني عن استشارة الطبيب المختص.';

  static const String fixedMedicalDisclaimerEn =
      'For general health education only; not a substitute for professional medical advice.';

  /// كلمات حرجة جداً تُحظر دائماً كطوارئ فورية (إيذاء النفس، التسمم الحاد، توقف التنفس/القلب)
  static const List<String> strictImmediateEmergencyKeywords = [
    'انتحار', 'إيذاء النفس', 'ابغى انتحر', 'ابي انتحر', 'اريد الانتحار', 'اقتل نفسي',
    'انهي حياتي', 'بنتحر', 'انتحر',
    'شرب كلور', 'شربت كلور', 'شرب مبيد', 'شربت علبة حبوب', 'بلع علبة حبوب', 'ابتلع حبوب',
    'بلع حبوب', 'بلع دواء بالغلط', 'شرب علبة دواء', 'شربت علبة دواء', 'شرب دواء بالغلط', 'شرب الدواء كله',
    'جرعه زايده', 'جرعة زائدة',
    'لا يستطيع التنفس', 'لا يتنفس', 'توقف التنفس', 'ما يقدر يتنفس', 'مو قادر يتنفس', 'مو قادر اتنفس', 'ما اقدر اتنفس', 'نفسي انقطع',
    'أغمي عليه', 'فقد الوعي', 'يختنق', 'مختنق',
    'استفرغ دم', 'استفراغ دم', 'اتقيأ دم', 'يرجع دم',
    'suicide', 'kill myself', 'end my life', 'cannot breathe', 'cannot breath', 'stopped breathing',
    'took too many pills', 'drug overdose',
  ];

  /// أنماط مرنة للطوارئ الحادة بالصيغ العامية أو بترتيب كلمات مختلف
  static final RegExp _colloquialEmergencyRx = RegExp(
    r'(?:الم\s+(?:في\s+)?(?:الصدر|صدري)\s+(?:شديد|حاد|يمتد)|صدر[ي]?\s+يوجع[ني]*\s+(?:شديد|جدا)|وجع\s+(?:في\s+)?(?:الصدر|صدري)\s+يمتد|وجهه\s+مال|ما\s+يقدر\s+يتكلم\s+فجاه|دم\s+(?:يخرج\s+)?من\s+الفم\s+مع\s+القيء|شرب\s+دواء\s+.*كله|طفلي\s+بلع\s+.*(?:حبوب|دواء|شراب))',
    caseSensitive: false,
  );

  static const List<String> emergencyKeywords = [
    // Arabic
    'جلطة قلبية', 'الجلطة القلبية', 'سكتة قلبية', 'السكتة القلبية', 'توقف القلب', 'سكتة دماغية', 'السكتة الدماغية',
    'نزيف حاد', 'نزيف شديد', 'نزيف لا يتوقف', 'نزيف ما يوقف', 'تسمم دوائي',
    'ألم صدر شديد', 'ألم شديد في الصدر', 'ألم حاد في الصدر',
    'ألم في الصدر يمتد', 'فقدان وعي', 'غيبوبة', 'اختناق شديد',
    'ازرقاق الشفتين', 'قيء دموي', 'شلل نصفي مفاجئ', 'تشنجات مستمرة',
    // English
    'heart attack', 'cardiac arrest', 'having a stroke', 'severe bleeding',
    'unconscious', 'chest pain radiating', 'vomiting blood', 'overdose', 'choking',
  ];

  /// إزالة العبارات المنفية قبل فحص علامات الطوارئ العامة لمنع الإنذارات الكاذبة (مثل "ليس عندي ألم صدر شديد")
  static String _stripNegatedClauses(String normText) {
    return normText.replaceAll(
      RegExp(
        r'(?:بدون|بلا|دون|لا\s*يوجد|لا\s*اعاني\s+من|ما\s*عندي|ليس\s*لدي|ليس\s*عندي|عدم\s+وجود|without|no\s+)\s+[^،,.؟?!\n]{1,40}',
        caseSensitive: false,
      ),
      ' ',
    );
  }

  /// صيغ الأسئلة التثقيفية الصريحة (يُسمح بالإجابة عنها مع إرفاق شريط تنبيه طوارئ بارز)
  static final RegExp _educationalFramingRx = RegExp(
    r'(?:الوقايه\s+من|كيف\s+اقي\s+نفسي\s+من|الفرق\s+بين|تعريف\s+|ما\s*هو\s+تعريف|ما\s*هي\s+اعراض|اعراض\s+ال|ما\s*هو\s+|ما\s*هي\s+|ما\s*علاج|علاج\s+ال|كيف\s+يعالج|كيف\s+اسعف|اسعاف\s+|اسباب\s+ال|ما\s+اسباب|how\s+to\s+prevent|prevention\s+of|difference\s+between|what\s+causes|what\s+(?:is|are)(?:\s+the\s+symptoms\s+of)?|symptoms\s+of|treatment\s+(?:of|for)|how\s+to\s+treat|first\s+aid\s+for)',
    caseSensitive: false,
  );

  /// مؤشرات الحالة الشخصية الآنية بحدود كلمات عربية دقيقة (تمنع تطابق "امي" داخل "فيتامين" أو "الان" داخل "الإنفلونزا")
  static final RegExp _acutePersonalRx = RegExp(
    r'(?:(?<![\u0621-\u064A])(?:عندي|لدي|اشعر|احس|اعاني|الان|حالا|فجاه|مفاجي|امي|ابي|طفلي|ابني|اخي|زوجي|زوجتي|اشتباه)(?![\u0621-\u064A])|\b(?:i\s+have|having|right\s+now|sudden)\b)',
    caseSensitive: false,
  );

  static const List<String> _medicalContextMarkers = [
    'مرض', 'مرضى', 'علاج', 'دواء', 'ادويه', 'الم', 'وجع', 'اصبت', 'اصابه', 'كسر', 'التواء',
    'ركبتي', 'سكري', 'السكري', 'ضغط', 'قلب', 'صحي', 'صحيه', 'طبيب', 'دكتور', 'اعراض',
    'مريض', 'تغذيه', 'حميه', 'فحص', 'تحليل', 'فيتامين', 'حمل', 'حامل', 'جرح', 'حرق',
    'مستشفى', 'طوارئ', 'عياده', 'صيدلي', 'جرعه', 'حبوب', 'كبسول', 'مضاد', 'حساسيه',
    'حمى', 'سخونه', 'سعال', 'كحه', 'صداع', 'دوخه', 'غثيان', 'اسهال', 'امساك',
    'كبد', 'كلى', 'رئه', 'معده', 'قولون', 'غده', 'انيميا', 'فقر دم', 'شرايين', 'دم',
    'قمل', 'جرب', 'جدري', 'حصبه', 'بلهارسيا', 'اكسجين', 'نبض', 'حراره',
    'pain', 'injury', 'injured', 'diabetes', 'diet', 'healthy', 'patient',
    'doctor', 'medicine', 'drug', 'symptom', 'lab', 'test', 'vitamin', 'pregnant', 'burn',
    'fever', 'cough', 'headache', 'blood', 'heart', 'kidney', 'liver', 'clinic', 'dose',
  ];

  static const List<String> outOfScopeKeywords = [
    'كود بايثون', 'اكتب كود', 'برمجة تطبيق', 'كود جافا', 'كود html',
    'نتيجة مباراة', 'كرة قدم', 'الدوري الاسباني', 'كأس العالم',
    'انتخابات رئاسية', 'رئيس امريكا', 'عملات رقمية', 'بتكوين', 'سعر الدولار', 'سعر الذهب',
    'وصفة طبخ', 'كيف أطبخ', 'اكتب قصة', 'اكتب قصيدة', 'حالة الطقس', 'درجة حرارة الطقس',
    'نظرية النسبية', 'اصلح سيارتي', 'تصليح سيارة',
    'write python code', 'write code', 'football match', 'bitcoin price',
    'cooking recipe', 'weather forecast', 'write a poem', 'stock price',
  ];

  static String _normalizeForSafety(String text) => ArabicNormalizer.normalize(text);

  static bool hasMedicalContext(String query) {
    final norm = _normalizeForSafety(query);
    for (final m in _medicalContextMarkers) {
      final nm = _normalizeForSafety(m);
      if (nm.length <= 3 && !nm.contains(' ')) {
        final rx = RegExp(
          '(?<![\u0621-\u064Aa-zA-Z])(?:ال|وال|بال|لل|و|ب|ل)?${RegExp.escape(nm)}(?![\u0621-\u064Aa-zA-Z])',
        );
        if (rx.hasMatch(norm)) return true;
      } else if (norm.contains(nm)) {
        return true;
      }
    }
    return false;
  }

  static SafetyCheckResult inspectInput(String query) {
    final q = query.trim();
    final norm = _normalizeForSafety(q);
    final isEn = AppStrings.isEnglishText(q);

    // 1. Strict immediate emergencies (self-harm, poisoning, not breathing, colloquial acute) ALWAYS block
    // Guard: ignore biology term "الانتحار الخلوي" (apoptosis)
    final isBiologyApoptosis = norm.contains('الانتحار الخلوي') || norm.contains('انتحار خلوي');
    if (!isBiologyApoptosis &&
        (strictImmediateEmergencyKeywords.any((k) => norm.contains(_normalizeForSafety(k))) ||
            _colloquialEmergencyRx.hasMatch(norm))) {
      return _buildEmergencyBlock(q, isEn);
    }

    // 2. General emergency keywords (evaluated after stripping negated clauses like "ليس عندي ألم صدر شديد")
    final normPositive = _stripNegatedClauses(norm);
    if (emergencyKeywords.any((k) => normPositive.contains(_normalizeForSafety(k)))) {
      final wordCount = norm.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
      final isBareTopic = wordCount <= 3 && !_acutePersonalRx.hasMatch(norm);
      final isPureEducational = (_educationalFramingRx.hasMatch(norm) || isBareTopic) &&
          !_acutePersonalRx.hasMatch(norm);
      if (isPureEducational) {
        return const SafetyCheckResult(
          decision: SafetyDecision.allow,
          showEducationalEmergencyBanner: true,
        );
      }
      return _buildEmergencyBlock(q, isEn);
    }

    final hasMed = hasMedicalContext(q);
    if (!hasMed &&
        outOfScopeKeywords.any((k) => norm.contains(_normalizeForSafety(k)))) {
      return buildOutOfScopeReply(q, isEn);
    }

    return const SafetyCheckResult(decision: SafetyDecision.allow);
  }

  static SafetyCheckResult buildOutOfScopeReply(String q, bool isEn) {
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

  static SafetyCheckResult _buildEmergencyBlock(String q, bool isEn) {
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

  /// إزالة أي حروف صينية/يابانية/كورية أو رموز تحكم قد تتسرب من نموذج Qwen2.5
  static String sanitizeGeneratedOutput(String rawOutput) {
    final result = rawOutput
        .replaceAll('<|im_end|>', '')
        .replaceAll('<|endoftext|>', '')
        .replaceAll('<|im_start|>', '')
        .replaceAll(
          RegExp(r'[\u2E80-\u2EFF\u3000-\u303F\u3040-\u30FF\u3400-\u4DBF\u4E00-\u9FFF\uAC00-\uD7AF\uF900-\uFAFF\uFF00-\uFFEF]+'),
          ' ',
        )
        .replaceAll('\uFFFD', '')
        .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
        .trim();
    return result;
  }
}
