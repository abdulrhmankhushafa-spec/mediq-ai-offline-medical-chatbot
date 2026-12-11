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
    r'(?:(?:الم|وجع|نغزه?|ضغط|حرقان)(?:\s+\S+){0,4}\s+(?:و|في\s+)?(?:ال)?صدر(?:ي)?|الم\s+(?:شديد\s+)?في\s+الصدر|الم\s+صدر\s+يمتد|ضيق\s+تنفس\s+شديد|لا\s+استطيع\s+التنفس|'
    r'فقدان\s+الوعي|اغماء|تشنجات|شلل\s+نصفي|ثقل\s+(?:في\s+)?اللسان|نزيف\s+شديد|(?:تقيو|اتقيا)\s+دما?|'
    r'توقف\s+التنفس|لا\s+يستجيب|لا\s+يتنفس|ازرقاق\s+(?:في\s+)?الشفتين|'
    r'افكار\s+انتحار|اوذي\s+نفسي|تورم\s+الوجه\s+واللسان|'
    r'severe\s+chest\s+pain|cannot\s+breathe|not\s+breathing|unresponsive|unconscious|seizure|stroke|slurred\s+speech|coughing\s+blood|severe\s+bleeding)',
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
    r'(?:ما\s+هي\s+اعراض|ما\s+هو|تعريف|معلومات\s+عن|كيف\s+نقي|what\s+are\s+the\s+symptoms\s+of|definition\s+of)',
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
        r'(?:^|\s)(?:دون|بدون|بلا|لا\s+يوجد|لا\s+اعاني\s+من|ليس\s+لدي|ما\s+عندي|without|no\s+)(?:(?!لكن|بس|الا|but\b)[^،,\.؛;\n])+',
        caseSensitive: false,
      ),
      ' ',
    );
    final isEducationalOnly = _educationalFramingRx.hasMatch(norm) &&
        !RegExp(r'(?:عندي|اشعر|احس|لدي|اعاني|ابي|امي|طفلي|i\s+have|my\s+)', caseSensitive: false)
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
    if (!isEducationalOnly) {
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
