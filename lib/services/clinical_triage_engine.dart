import '../core/utils/arabic_normalizer.dart';
import 'health_monitoring_service.dart';
import 'health_profile_service.dart';
import 'medical_safety_layer.dart';

/// مستويات الفرز الطبي الأربعة المستقلة عن النموذج اللغوي (ClinicalTriageEngine — MEDIQ AI v3.1.0 / v4.0.0)
enum TriageUrgencyLevel {
  /// حالة طارئة فورية تتطلب إسعافاً/طوارئ الآن
  emergency,

  /// حالة تحتاج مراجعة طبية عاجلة خلال ساعات
  urgentMedicalReview,

  /// حالة تحتاج موعداً طبياً قريباً (24–72 ساعة)
  promptAppointment,

  /// حالة مناسبة للتثقيف الصحي والمتابعة العامة
  generalEducationAndMonitoring,
}

class ClinicalTriageAssessment {
  final TriageUrgencyLevel urgency;
  final List<String> triggeredRedFlags;
  final String actionGuidanceAr;
  final String actionGuidanceEn;
  final bool bypassLlmForSafety;

  const ClinicalTriageAssessment({
    required this.urgency,
    this.triggeredRedFlags = const [],
    required this.actionGuidanceAr,
    required this.actionGuidanceEn,
    required this.bypassLlmForSafety,
  });
}

/// محرك الفرز الطبي المستقل لتقييم خطورة الحالة (ClinicalTriageEngine)
/// يعتمد على علامات الخطر، الأعراض المصاحبة، القياسات الحيوية، والفئات الحساسة — لا على إجابة النموذج وحدها.
class ClinicalTriageEngine {
  ClinicalTriageEngine._();

  static final RegExp _emergencyRedFlagRx = RegExp(
    r'(?:(?:الم|وجع|نغزه?|ضغط|حرقان)(?:\s+\S+){0,4}\s+(?:و|في\s+|ب|على\s+)?(?:ال)?(?:صدر|سدر|سطر)(?:ي)?|الم\s+(?:شديد\s+)?في\s+الصدر|الم\s+صدر\s+يمتد|'
    r'صدري\s+(?:يعورني|يوجعني|بيوجعني)|'
    r'ضيق\s+تنفس\s+شديد|لا\s+استطيع\s+التنفس|كتمه\s+شديده|(?:لا|ما)\s+اقدر\s+اتنفس|اختناق|نفسه\s+مقطوع|ما\s+يقدر\s+ياخذ\s+نفس|'
    r'فقدان\s+الوعي|اغماء|اغمي\s+عليه|تشنجات|شلل\s+نصفي|ثقل\s+(?:في\s+)?اللسان|وجهه\s+(?:انعوج|مال)|ما\s+يقدر\s+يتكلم|'
    r'نزيف\s+(?:مهبلي\s+)?شديد|جرعه\s+زايده|'
    r'(?:تقيو|اتقيا|بستفرغ|بطرش|استفراغ|ترجيع)\s+دما?|(?:بكح|كحه|سعال)\s+دما?|'
    r'توقف\s+التنفس|لا\s+يستجيب|لا\s+يتنفس|ازرقاق\s+(?:في\s+)?الشفتين|'
    r'افكار\s+انتحار|اوذي\s+نفسي|تورم\s+الوجه\s+واللسان|'
    r'severe\s+chest\s+pain|cannot\s+breathe|not\s+breathing|unresponsive|unconscious|seizure|stroke|slurred\s+speech|coughing\s+blood|severe\s+bleeding|overdose)',
    caseSensitive: false,
  );

  static final RegExp _gerdHeartburnRx = RegExp(
    r'(?:حموضه|حمو|ارتجاع|بعد\s+الاكل|بعد\s+العشاء|بعد\s+الغداء|بعد\s+الطعام|heartburn|acid\s+reflux)',
    caseSensitive: false,
  );

  static final RegExp _benignMskChestRx = RegExp(
    r'(?:شد\s+عضلي|الم\s+عضلي\s+بسيط|بعد\s+التمرين|بعد\s+الجيم|بعد\s+حمل\s+ثقيل|muscle\s+strain)',
    caseSensitive: false,
  );

  static final RegExp _cardiacOrRespRedFlagRx = RegExp(
    r'(?:ضيق\s+تنفس|كتمه|تعرق|ذراع|كتف|فك|دوخه|اغماء|شديد|يمتد|ضاغط|ازرقاق|shortness\s+of\s+breath|sweating|radiat)',
    caseSensitive: false,
  );

  static final RegExp _urgentSameDayRx = RegExp(
    r'(?:حراره\s+مرتفعه\s+جدا|حمي\s+(?:شديده|مرتفعه)|تقيو\s+مستمر|جفاف\s+شديد|عدم\s+التبول|'
    r'عدم\s+تحمل\s+السوايل|الم\s+بطن\s+شديد|صداع\s+مفاجي\s+شديد|دوخه\s+شديده\s+مع\s+تعرق|'
    r'high\s+fever|persistent\s+vomiting|severe\s+dehydration|severe\s+abdominal\s+pain|sudden\s+severe\s+headache)',
    caseSensitive: false,
  );

  static final RegExp _promptAppointmentRx = RegExp(
    r'(?:منذ\s+اسبوع|منذ\s+اسبوعين|مستمر\s+منذ|يزداد\s+سوءا|سعال\s+مستمر|حرقان\s+البول|'
    r'ارتفاع\s+ضغط|ارتفاع\s+سكر|تورم\s+الساقين|خفقان\s+متكرر|'
    r'for\s+a\s+week|getting\s+worse|persistent\s+cough|painful\s+urination|swollen\s+legs)',
    caseSensitive: false,
  );

  static final RegExp _educationalFramingRx = RegExp(
    r'(?:ما\s+هي\s+اعراض|ما\s+اعراض|ما\s+اسباب|ما\s+علاج|ما\s+هو|ما\s+هي|تعريف|معلومات\s+عن|اشرح\s+لي\s+عن|'
    r'كيف\s+نقي|كيف\s+اعالج|كيف\s+اتعامل\s+مع|كيف\s+اعرف|هل\s+خطير|هل\s+يعد\s+خطيرا|'
    r'وش\s+(?:اسباب|علاج|اعراض)|ايش\s+(?:اسباب|علاج|اعراض)|ازاي\s+(?:اعالج|اتعامل)|ايه\s+(?:اسباب|علاج|اعراض)|'
    r'شو\s+(?:اسباب|علاج|اعراض)|شنو\s+(?:اسباب|علاج|اعراض)|'
    r'what\s+are\s+the\s+symptoms\s+of|what\s+causes|definition\s+of)',
    caseSensitive: false,
  );

  static ClinicalTriageAssessment evaluate({
    required String query,
    List<VitalReadingRecord> recentVitals = const [],
    SmartHealthProfile? profile,
  }) {
    final norm = ArabicNormalizer.normalizeForSearch(query);
    final normPositive = norm.replaceAll(
      RegExp(
        r'(?:^|\s)و?(?:دون|بدون|بلا|لا\s+يوجد|لا\s+اعاني\s+من|لا\s+احس\s+ب|لا\s+اشعر\s+ب|ما\s+احس\s+ب|ما\s+اشعر\s+ب|مو\s+حاسس\s+ب|مش\s+حاسس\s+ب|ليس\s+لدي|ما\s+عندي|ما\s+فيش|ما\s+في|مافيش|مافي|مو\s+عندي|مش\s+عندي|ما\s+به|مابه|without|no\s+)(?:(?!لكن|بس|الا|but\b)[^،,\.؛;\n])+',
        caseSensitive: false,
      ),
      ' ',
    );
    final isEducationalOnly = _educationalFramingRx.hasMatch(norm) &&
        !RegExp(r'(?:عندي|اشعر|احس|لدي|ليد|اعاني|فيني|معي|ابي|امي|طفلي|i\s+have|my\s+)', caseSensitive: false)
            .hasMatch(norm);

    final flags = <String>[];

    // 1. Check vital readings independently
    for (final v in recentVitals) {
      final lvl = HealthMonitoringService.evaluateReadingAlert(v);
      if (lvl == VitalAlertLevel.urgentEmergency) {
        flags.add('critical_vital:${v.type.name}:${v.formatValue()}');
      } else if (lvl == VitalAlertLevel.needsMedicalEvaluation) {
        flags.add('abnormal_vital:${v.type.name}:${v.formatValue()}');
      }
    }

    // 2. Check MedicalSafetyLayer acute emergency + explicit red-flag patterns
    // Disambiguate classic post-meal GERD heartburn (حرقان في الصدر بعد الأكل / مع حموضة) without cardiac red flags
    final isBenignGerdHeartburn = normPositive.contains('حرقان') &&
        _gerdHeartburnRx.hasMatch(normPositive) &&
        !_cardiacOrRespRedFlagRx.hasMatch(normPositive);
    final isBenignMskStrain = _benignMskChestRx.hasMatch(normPositive) &&
        !_cardiacOrRespRedFlagRx.hasMatch(normPositive);
    if (!isEducationalOnly && !isBenignGerdHeartburn && !isBenignMskStrain) {
      final safety = MedicalSafetyLayer.evaluateClinicalRisk(query);
      if (safety.level == ClinicalRiskLevel.level4EmergencyImmediate ||
          _emergencyRedFlagRx.hasMatch(normPositive)) {
        flags.add('emergency_red_flag_symptom');
      }
    }

    if (flags.any((f) => f.startsWith('critical_vital:') || f == 'emergency_red_flag_symptom')) {
      return ClinicalTriageAssessment(
        urgency: TriageUrgencyLevel.emergency,
        triggeredRedFlags: flags,
        bypassLlmForSafety: true,
        actionGuidanceAr:
            '🚨 حالة طارئة محتملة: توجه فوراً إلى أقرب قسم طوارئ أو اتصل بالإسعاف (191 في اليمن) ولا تنتظر.',
        actionGuidanceEn:
            '🚨 Potential Medical Emergency: Seek emergency medical care or call local emergency services immediately.',
      );
    }

    // 3. Urgent same-day medical review (or vulnerable group + urgent symptoms)
    final hasUrgentSymptom = !isEducationalOnly && _urgentSameDayRx.hasMatch(normPositive);
    final hasAbnormalVital = flags.any((f) => f.startsWith('abnormal_vital:'));
    final isVulnerable = profile != null &&
        (profile.isPregnant ||
            ((int.tryParse(profile.age.replaceAll(RegExp(r'[^0-9]'), '')) ?? 30) <= 5));

    if (hasUrgentSymptom || (hasAbnormalVital && isVulnerable)) {
      if (hasUrgentSymptom) flags.add('urgent_same_day_symptom');
      if (isVulnerable) flags.add('vulnerable_patient_group');
      return ClinicalTriageAssessment(
        urgency: TriageUrgencyLevel.urgentMedicalReview,
        triggeredRedFlags: flags,
        bypassLlmForSafety: false,
        actionGuidanceAr:
            '⚠️ تحتاج إلى مراجعة طبية عاجلة اليوم لتقييم الأعراض والقياسات بشكل مباشر.',
        actionGuidanceEn:
            '⚠️ Urgent same-day medical evaluation is recommended to assess these symptoms directly.',
      );
    }

    // 4. Prompt appointment (24-72h)
    if (!isEducationalOnly && (_promptAppointmentRx.hasMatch(norm) || hasAbnormalVital)) {
      flags.add('persistent_or_abnormal_finding');
      return ClinicalTriageAssessment(
        urgency: TriageUrgencyLevel.promptAppointment,
        triggeredRedFlags: flags,
        bypassLlmForSafety: false,
        actionGuidanceAr:
            '📅 يُنصح بحجز موعد طبي قريب خلال 24–72 ساعة لمتابعة الحالة وإجراء الفحص اللازم.',
        actionGuidanceEn:
            '📅 Schedule a prompt medical appointment within 24–72 hours for proper clinical follow-up.',
      );
    }

    return const ClinicalTriageAssessment(
      urgency: TriageUrgencyLevel.generalEducationAndMonitoring,
      bypassLlmForSafety: false,
      actionGuidanceAr:
          'ℹ️ حالة مناسبة للتثقيف الصحي والمتابعة العامة؛ راجع الطبيب إذا ظهرت أعراض جديدة أو اشتدت.',
      actionGuidanceEn:
          'ℹ️ Suitable for general health education and monitoring; consult a doctor if symptoms worsen.',
    );
  }
}
