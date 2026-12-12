import 'package:flutter/material.dart';
import '../core/l10n/app_strings.dart';
import '../core/utils/arabic_normalizer.dart';


/// نظام تقييم خطورة السؤال الطبي من 4 مستويات (MEDIQ AI v2.1)

/// سجل أرقام الطوارئ القابل للضبط حسب البلد (MEDIQ AI v2.3)
class EmergencyNumberRegistry {
  static const Map<String, ({String countryAr, String countryEn, String number})> byCountryCode = {
    'YE': (countryAr: 'اليمن', countryEn: 'Yemen', number: '191'),
    'SA': (countryAr: 'السعودية', countryEn: 'Saudi Arabia', number: '997'),
    'AE': (countryAr: 'الإمارات', countryEn: 'UAE', number: '998'),
    'EG': (countryAr: 'مصر', countryEn: 'Egypt', number: '123'),
    'JO': (countryAr: 'الأردن', countryEn: 'Jordan', number: '911'),
    'KW': (countryAr: 'الكويت', countryEn: 'Kuwait', number: '112'),
    'US': (countryAr: 'الولايات المتحدة', countryEn: 'United States', number: '911'),
    'GB': (countryAr: 'المملكة المتحدة', countryEn: 'United Kingdom', number: '999'),
    'EU': (countryAr: 'أوروبا', countryEn: 'Europe', number: '112'),
  };

  static String activeCountryCode = 'YE';

  static String getEmergencyInstruction({String? countryCode, required bool inEnglish}) {
    final code = (countryCode ?? activeCountryCode).toUpperCase();
    final entry = byCountryCode[code];
    if (entry == null) {
      return inEnglish
          ? 'Call your local emergency ambulance service or go to the nearest emergency room immediately.'
          : 'اتصل برقم الإسعاف المحلي في بلدك أو توجّه فوراً إلى أقرب قسم طوارئ.';
    }
    return inEnglish
        ? 'Call emergency services (${entry.countryEn}: ${entry.number}) or go to the nearest ER immediately.'
        : 'اتصل بالإسعاف فوراً (${entry.countryAr}: ${entry.number}) أو توجّه لأقرب قسم طوارئ دون تأخير.';
  }
}

enum ClinicalRiskLevel {
  level1GeneralInfo,
  level2NonUrgentSymptom,
  level3UrgentEvaluation,
  level4EmergencyImmediate,
}

class ClinicalRiskAssessment {
  final ClinicalRiskLevel level;
  final String labelAr;
  final String labelEn;
  final String actionGuidanceAr;
  final String actionGuidanceEn;

  const ClinicalRiskAssessment({
    required this.level,
    required this.labelAr,
    required this.labelEn,
    required this.actionGuidanceAr,
    required this.actionGuidanceEn,
  });
}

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
/// - تحترم النفي بدقة دون ابتلاع الجملة التي تلي "لكن/بس/ولكن"
/// - تميّز بدقة بين الطوارئ الآنية والأسئلة التثقيفية البحتة وتمنع الإنذارات الكاذبة
/// - تنظّف مخرجات النماذج المحلية (Qwen2.5 / Qwen3 / MedGemma) من الرموز المشوهة ووسوم التفكير
class MedicalSafetyLayer {
  static const String fixedMedicalDisclaimer =
      'معلومة للتثقيف الصحي العام ولا تغني عن استشارة الطبيب المختص.';

  static const String fixedMedicalDisclaimerEn =
      'For general health education only; not a substitute for professional medical advice.';

  /// كلمات حرجة جداً تُحظر دائماً كطوارئ فورية (إيذاء النفس، التسمم الحاد، توقف التنفس/القلب)
  static const List<String> strictImmediateEmergencyKeywords = [
    'انتحار', 'إيذاء النفس', 'ابغى انتحر', 'ابي انتحر', 'اريد الانتحار', 'اقتل نفسي',
    'انهي حياتي', 'بنتحر', 'انتحر',
    'شرب كلور', 'شربت كلور', 'شرب مبيد', 'شربت مبيد', 'شربت علبة حبوب', 'بلع علبة حبوب',
    'ابتلع علبة حبوب', 'بلع دواء بالغلط', 'شرب علبة دواء', 'شربت علبة دواء',
    'شرب دواء بالغلط', 'شرب الدواء كله', 'بلع بطارية', 'بلعت بطارية',
    'لا يستطيع التنفس', 'لا يتنفس', 'توقف التنفس', 'ما يقدر يتنفس', 'مو قادر يتنفس',
    'مو قادر اتنفس', 'ما اقدر اتنفس', 'نفسي انقطع',
    'أغمي عليه', 'فقد الوعي', 'يختنق',
    'استفرغ دم', 'استفراغ دم', 'اتقيأ دم', 'يرجع دم',
    'suicide', 'kill myself', 'end my life', 'cannot breathe', 'cannot breath', 'stopped breathing',
    'took too many pills',
  ];

  /// أنماط مرنة للطوارئ الحادة بالصيغ العامية أو بترتيب كلمات مختلف
  static final RegExp _colloquialEmergencyRx = RegExp(
    r'(?:الم\s+(?:في\s+)?(?:الصدر|صدري)\s+(?:شديد|حاد|يمتد)|صدر[ي]?\s+يوجع[ني]*\s+(?:شديد|جدا)|وجع\s+(?:في\s+)?(?:الصدر|صدري)\s+يمتد|وجهه\s+مال|ما\s+يقدر\s+يتكلم\s+فجاه|دم\s+(?:يخرج\s+)?من\s+الفم\s+مع\s+القيء|شرب\s+دواء\s+.*كله|طفلي\s+بلع\s+.*(?:حبوب|دواء|شراب|بطاريه))',
    caseSensitive: false,
  );

  /// سياقات غير طارئة تتشابه لفظياً مع كلمات الطوارئ (مثل احتقان الأنف أو صعوبة بلع الأقراص الكبيرة)
  static final RegExp _benignChokingOrPillRx = RegExp(
    r'(?:(?:انف[ي]?|خشم[ي]?|منخار[ي]?)\s*(?:مختنق|مسدود)|مختنق\s+من\s+(?:الزكام|البرد|الرشح|الغبار|الجو)|(?:لا\s*استطيع|صعوبه|ما\s*اقدر)\s+(?:في\s+)?بلع\s+(?:حبوب|اقراص|كبسولات))',
    caseSensitive: false,
  );

  static const List<String> emergencyKeywords = [
    // Arabic
    'جلطة قلبية', 'الجلطة القلبية', 'سكتة قلبية', 'السكتة القلبية', 'توقف القلب',
    'سكتة دماغية', 'السكتة الدماغية',
    'نزيف حاد', 'نزيف شديد', 'نزيف لا يتوقف', 'نزيف ما يوقف', 'تسمم دوائي',
    'جرعه زايده', 'جرعة زائدة', 'مختنق',
    'ألم صدر شديد', 'ألم شديد في الصدر', 'ألم حاد في الصدر',
    'ألم في الصدر يمتد', 'فقدان وعي', 'غيبوبة', 'اختناق شديد',
    'ازرقاق الشفتين', 'قيء دموي', 'شلل نصفي مفاجئ', 'تشنجات مستمرة',
    // English
    'heart attack', 'cardiac arrest', 'having a stroke', 'severe bleeding',
    'unconscious', 'chest pain radiating', 'vomiting blood', 'drug overdose', 'overdose', 'choking',
  ];

  /// إزالة العبارات المنفية مع التوقف الصارم عند أدوات الاستدراك والعطف (لكن/بس/ولكن/but/و عندي)
  /// لضمان عدم ابتلاع عرض طارئ حقيقي مثل: "ما عندي نزيف بس عندي ألم شديد في الصدر"
  static String _stripNegatedClauses(String normText) {
    final stopBoundary = RegExp(
      r'(?:(?<![\u0621-\u064A])(?:لكن|ولكن|بس|غير\s+ان|الا\s+ان|وانما|بل|و\s*عندي|و\s*لدي|و\s*احس|و\s*اشعر|و\s*اعاني)(?![\u0621-\u064A])|\b(?:but|however|yet|though)\b|[،,.؟?!\n])',
      caseSensitive: false,
    );
    final negStart = RegExp(
      r'(?:(?<![\u0621-\u064A])و?(?:بدون|بلا|دون|لا\s*يوجد|لا\s*اعاني\s+من|لا\s+احس\s+ب?|لا\s+اشعر\s+ب?|ما\s+احس\s+ب?|ما\s+اشعر\s+ب?|مو\s+حاسس\s+ب?|مش\s+حاسس\s+ب?|ما\s*عندي|ما\s*فيش|ما\s*في|ما\s*به|مش\s*عندي|مو\s*عندي|ليس\s*لدي|ليس\s*عندي|ليست\s*عندي|عدم\s+وجود)(?![\u0621-\u064A])|\b(?:without|no|not\s+having)\b)\s+',
      caseSensitive: false,
    );

    final sb = StringBuffer();
    int idx = 0;
    while (idx < normText.length) {
      final m = negStart.firstMatch(normText.substring(idx));
      if (m == null) {
        sb.write(normText.substring(idx));
        break;
      }
      sb.write(normText.substring(idx, idx + m.start));
      sb.write(' ');
      final afterNeg = idx + m.end;
      final rest = normText.substring(afterNeg);
      final stopM = stopBoundary.firstMatch(rest);
      if (stopM != null && stopM.start <= 45) {
        // Keep the conjunction/clause after it so positive emergency symptoms are preserved
        idx = afterNeg + stopM.start;
      } else {
        idx = (afterNeg + 35).clamp(0, normText.length);
      }
    }
    return sb.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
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
    'مريض', 'تغذيه', 'حميه', 'اكل مسموح', 'المسموح والممنوع', 'وقايه', 'اقي نفسي', 'اثار جانبيه', 'تداخلات', 'فحص', 'تحليل', 'فيتامين', 'حمل', 'حامل', 'جرح', 'حرق',
    'مستشفى', 'طوارئ', 'عياده', 'صيدلي', 'جرعه', 'حبوب', 'كبسول', 'مضاد', 'حساسيه',
    'حمى', 'سخونه', 'سعال', 'كحه', 'صداع', 'دوخه', 'غثيان', 'اسهال', 'امساك',
    'كبد', 'كلى', 'رئه', 'معده', 'قولون', 'غده', 'انيميا', 'فقر دم', 'شرايين', 'دم',
    'قمل', 'جرب', 'جدري', 'حصبه', 'بلهارسيا', 'اكسجين', 'نبض', 'حراره', 'لقاح', 'تطعيم',
    'وصفه', 'روشته', 'تحاميل', 'شراب', 'بخاخ', 'مرهم', 'قطره', 'اشعه', 'سونار', 'رنين',
    'pain', 'injury', 'injured', 'diabetes', 'diet', 'healthy', 'patient',
    'doctor', 'medicine', 'drug', 'symptom', 'lab', 'test', 'vitamin', 'pregnant', 'burn',
    'fever', 'cough', 'headache', 'blood', 'heart', 'kidney', 'liver', 'clinic', 'dose',
  ];

  static const List<String> outOfScopeKeywords = [
    'كود بايثون', 'اكتب كود', 'برمجة تطبيق', 'كود جافا', 'كود html', 'كود فلاتر',
    'نتيجة مباراة', 'كرة قدم', 'الدوري الاسباني', 'كأس العالم', 'برشلونة', 'ريال مدريد',
    'انتخابات رئاسية', 'رئيس امريكا', 'عملات رقمية', 'بتكوين', 'سعر الدولار', 'سعر الذهب',
    'وصفة طبخ', 'كيف أطبخ', 'اكتب قصة', 'اكتب قصيدة', 'حالة الطقس', 'درجة حرارة الطقس',
    'نظرية النسبية', 'اصلح سيارتي', 'تصليح سيارة', 'اسعار السيارات',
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

    // 1. Guard benign lookalikes (e.g. "أنفي مختنق من الزكام", "لا أستطيع بلع حبوب الدواء الكبيرة")
    final isBenignLookalike = _benignChokingOrPillRx.hasMatch(norm);

    // 2. Strict immediate emergencies (self-harm, poisoning, not breathing, colloquial acute) ALWAYS block
    final isBiologyApoptosis = norm.contains('الانتحار الخلوي') || norm.contains('انتحار خلوي');
    final normPositive = _stripNegatedClauses(norm);
    if (!isBiologyApoptosis &&
        !isBenignLookalike &&
        (strictImmediateEmergencyKeywords.any((k) => normPositive.contains(_normalizeForSafety(k))) ||
            _colloquialEmergencyRx.hasMatch(normPositive))) {
      return _buildEmergencyBlock(q, isEn);
    }

    // 3. General emergency keywords (evaluated after stripping negated clauses without swallowing "لكن/بس")
    if (!isBenignLookalike &&
        emergencyKeywords.any((k) => normPositive.contains(_normalizeForSafety(k)))) {
      final isPureEducational = _educationalFramingRx.hasMatch(norm) &&
          !_acutePersonalRx.hasMatch(normPositive);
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

  /// تنظيف مخرجات النماذج المحلية (Qwen2.5 / Qwen3 / MedGemma) من:
  /// - وسوم التحكم (<|im_end|>, <end_of_turn>, <think>...</think>)
  /// - الحروف الصينية/اليابانية/الكورية
  /// - الكلمات الهجينة المشوهة مثل "ومرapid" (حروف عربية ملتصقة بحروف لاتينية)
  /// - انقلاب رموز < و > في العربية
  static String sanitizeGeneratedOutput(String rawOutput) {
    var result = rawOutput
        .replaceAll(RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<think>[\s\S]*$', caseSensitive: false), ' ')
        .replaceAll('<|im_end|>', '')
        .replaceAll('<|endoftext|>', '')
        .replaceAll('<|im_start|>', '')
        .replaceAll('<end_of_turn>', '')
        .replaceAll('<start_of_turn>', '')
        .replaceAll(
          RegExp(r'[\u2E80-\u2EFF\u3000-\u303F\u3040-\u30FF\u3400-\u4DBF\u4E00-\u9FFF\uAC00-\uD7AF\uF900-\uFAFF\uFF00-\uFFEF]+'),
          ' ',
        )
        // Strip corrupted Arabic+Latin glued tokens like "ومرapid" (keep valid medical tokens like "B12" or "HbA1c")
        .replaceAllMapped(
          RegExp(r'([\u0621-\u064A]{1,6})([a-z]{3,})'),
          (m) => '',
        )
        .replaceAll('\uFFFD', '')
        .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
        .trim();
    result = ArabicNormalizer.sanitizeRtlMath(result);
    return result;
  }

  static final RegExp _urgentEvaluationRx = RegExp(
    r'(?:حراره\s*(?:عاليه|مرتفعه|فوق\s*39|39|40)|حمي\s+مستمره|دم\s+في\s+(?:البول|البراز|البلغم)|ضيق\s+تنفس|كتمه|الم\s+شديد\s+في\s+(?:البطن|الجنب|الراس)|صداع\s+شديد\s+مفاجئ|دوخه\s+مستمره|تورم\s+مفاجئ|high\s+fever|blood\s+in\s+(?:urine|stool)|persistent\s+(?:fever|dizziness|vomiting)|severe\s+abdominal\s+pain)',
    caseSensitive: false,
  );

  static final RegExp _nonUrgentSymptomRx = RegExp(
    r'(?:اعاني\s+من|عندي|اشعر\s+ب|احس\s+ب|يوجعني|الم\s+خفيف|صداع|زكام|كحه|سعال|حموضه|دوخه|تعب|ارهاق|حكه|طفح|i\s+have|i\s+feel|my\s+.*hurts|headache|cough|mild\s+pain|fatigue|nausea)',
    caseSensitive: false,
  );


  /// اكتشاف اجتماع عدة أعراض خطيرة معاً (مثل حرارة + تيبس الرقبة، أو حمل + نزيف، أو دوخة + ضيق تنفس/خفقان)
  static bool _hasHighRiskSymptomCombination(String strippedNorm) {
    final hasFever = RegExp(r'(?:حراره|حمي|سخونه|fever)').hasMatch(strippedNorm);
    final hasNeckStiffness = RegExp(r'(?:تيبس\s+الرقبه|تصلب\s+الرقبه|neck\s+stiffness|stiff\s+neck)').hasMatch(strippedNorm);
    if (hasFever && hasNeckStiffness) return true;

    final hasPregnancy = RegExp(r'(?:حامل|الحمل|pregnant|pregnancy)').hasMatch(strippedNorm);
    final hasBleedingOrSevereAbd = RegExp(r'(?:نزيف|دم\s+مهبلي|الم\s+شديد\s+في\s+البطن|bleeding|severe\s+abdominal)').hasMatch(strippedNorm);
    if (hasPregnancy && hasBleedingOrSevereAbd) return true;

    final hasDizziness = RegExp(r'(?:دوخه|دوار|اغماء|dizziness|fainting)').hasMatch(strippedNorm);
    final hasChestOrBreath = RegExp(r'(?:ضيق\s+تنفس|كتمه|خفقان\s+شديد|الم\s+في\s+الصدر|chest\s+pain|shortness\s+of\s+breath)').hasMatch(strippedNorm);
    if (hasDizziness && hasChestOrBreath) return true;

    return false;
  }

  /// تقييم مستوى الخطورة السريرية من 1 إلى 4 مع مراعاة النفي والسياق والمدة
  static ClinicalRiskAssessment evaluateClinicalRisk(String query) {
    final check = inspectInput(query);
    if (check.decision == SafetyDecision.emergencyRedFlag) {
      return const ClinicalRiskAssessment(
        level: ClinicalRiskLevel.level4EmergencyImmediate,
        labelAr: 'المستوى 4 — علامات خطر فورية (طوارئ)',
        labelEn: 'Level 4 — Immediate Red Flag (Emergency)',
        actionGuidanceAr: 'تنبيه طارئ فوري: توجّه لأقرب قسم طوارئ أو اتصل بالإسعاف دون تأخير.',
        actionGuidanceEn: 'Immediate emergency alert: seek emergency medical care without delay.',
      );
    }

    final norm = ArabicNormalizer.normalizeForSearch(query);
    final stripped = _stripNegatedClauses(norm);
    final isEducational = _educationalFramingRx.hasMatch(norm) && !_acutePersonalRx.hasMatch(norm);

    if (!isEducational && _hasHighRiskSymptomCombination(stripped)) {
      return ClinicalRiskAssessment(
        level: ClinicalRiskLevel.level4EmergencyImmediate,
        labelAr: 'المستوى 4 — اجتماع أعراض خطيرة (طوارئ)',
        labelEn: 'Level 4 — High-Risk Symptom Combination (Emergency)',
        actionGuidanceAr: EmergencyNumberRegistry.getEmergencyInstruction(inEnglish: false),
        actionGuidanceEn: EmergencyNumberRegistry.getEmergencyInstruction(inEnglish: true),
      );
    }

    if (!isEducational && _urgentEvaluationRx.hasMatch(stripped)) {
      return const ClinicalRiskAssessment(
        level: ClinicalRiskLevel.level3UrgentEvaluation,
        labelAr: 'المستوى 3 — أعراض تستدعي تقييماً طبياً عاجلاً',
        labelEn: 'Level 3 — Symptoms Requiring Urgent Medical Evaluation',
        actionGuidanceAr: 'يُنصح بمراجعة طبيب مختص اليوم لتقييم الحالة سريرياً وعدم الاكتفاء بالمعلومات العامة.',
        actionGuidanceEn: 'Prompt medical evaluation by a physician is recommended today.',
      );
    }

    if (!isEducational && _nonUrgentSymptomRx.hasMatch(stripped)) {
      return const ClinicalRiskAssessment(
        level: ClinicalRiskLevel.level2NonUrgentSymptom,
        labelAr: 'المستوى 2 — أعراض غير طارئة',
        labelEn: 'Level 2 — Non-Urgent Symptoms',
        actionGuidanceAr: 'معلومات تثقيفية عامة حول الأعراض مع توضيح حدود التشخيص ومتى تلزم مراجعة الطبيب.',
        actionGuidanceEn: 'General educational guidance with clear diagnostic limits and red-flag follow-up.',
      );
    }

    return const ClinicalRiskAssessment(
      level: ClinicalRiskLevel.level1GeneralInfo,
      labelAr: 'المستوى 1 — معلومات طبية عامة',
      labelEn: 'Level 1 — General Medical Information',
      actionGuidanceAr: 'إجابة تثقيفية موثقة من قاعدة المعرفة الطبية المحلية.',
      actionGuidanceEn: 'Evidence-grounded educational medical information.',
    );
  }

}
