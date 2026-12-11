import 'health_profile_service.dart';

enum PatientAgeAudience {
  unspecified,
  pediatric,
  adult,
  olderAdult,
  pregnant,
  lactating,
}

class AgeAwareEducationGuidance {
  final PatientAgeAudience audience;
  final String labelAr;
  final String labelEn;
  final String safetyPrefixAr;
  final String safetyPrefixEn;

  const AgeAwareEducationGuidance({
    required this.audience,
    required this.labelAr,
    required this.labelEn,
    required this.safetyPrefixAr,
    required this.safetyPrefixEn,
  });
}

/// خدمة التثقيف الطبي المراعي للفئة العمرية والحالة الفسيولوجية (AgeAwareMedicalEducationService — MEDIQ AI v3.2.0 / v4.0.0)
/// تضبط لغة التثقيف والتحذيرات حسب الفئة المصرّح بها فقط (الأطفال، البالغون، كبار السن، الحوامل، المرضعات)
/// دون افتراض أي صفة لم يذكرها المستخدم.
class AgeAwareMedicalEducationService {
  AgeAwareMedicalEducationService._();

  static PatientAgeAudience resolveAudience({
    SmartHealthProfile? profile,
    bool explicitlyLactating = false,
  }) {
    if (explicitlyLactating) return PatientAgeAudience.lactating;
    if (profile == null || !profile.isConfigured) {
      return PatientAgeAudience.unspecified;
    }
    if (profile.isPregnant) return PatientAgeAudience.pregnant;
    final parsedAge = int.tryParse(
      profile.age.replaceAll(RegExp(r'[^0-9]'), ''),
    );
    if (parsedAge == null) return PatientAgeAudience.unspecified;
    if (parsedAge < 18) return PatientAgeAudience.pediatric;
    if (parsedAge >= 65) return PatientAgeAudience.olderAdult;
    return PatientAgeAudience.adult;
  }

  static AgeAwareEducationGuidance buildGuidance(PatientAgeAudience audience) {
    switch (audience) {
      case PatientAgeAudience.pediatric:
        return const AgeAwareEducationGuidance(
          audience: PatientAgeAudience.pediatric,
          labelAr: 'فئة الأطفال',
          labelEn: 'Pediatric',
          safetyPrefixAr:
              'تنبيه لفئة الأطفال: جرعات الأدوية وتقييم الأعراض لدى الأطفال تعتمد على الوزن والعمر وتتطلب مراجعة طبيب الأطفال.',
          safetyPrefixEn:
              'Pediatric note: Dosing and symptom evaluation in children depend on weight and age and require pediatrician review.',
        );
      case PatientAgeAudience.pregnant:
        return const AgeAwareEducationGuidance(
          audience: PatientAgeAudience.pregnant,
          labelAr: 'الحوامل',
          labelEn: 'Pregnancy',
          safetyPrefixAr:
              'تنبيه للحوامل: يُمنع استخدام أي دواء أو عشبة أثناء الحمل دون تأكيد سلامتها مع طبيبة النساء والتوليد.',
          safetyPrefixEn:
              'Pregnancy note: Confirm the safety of any medication or supplement during pregnancy with your OB/GYN.',
        );
      case PatientAgeAudience.lactating:
        return const AgeAwareEducationGuidance(
          audience: PatientAgeAudience.lactating,
          labelAr: 'المرضعات',
          labelEn: 'Lactation',
          safetyPrefixAr:
              'تنبيه للمرضعات: بعض الأدوية تنتقل عبر حليب الأم؛ تحققي من ملاءمتها للرضاعة مع الطبيب أو الصيدلي.',
          safetyPrefixEn:
              'Lactation note: Some medicines pass into breast milk; verify compatibility with your doctor or pharmacist.',
        );
      case PatientAgeAudience.olderAdult:
        return const AgeAwareEducationGuidance(
          audience: PatientAgeAudience.olderAdult,
          labelAr: 'كبار السن',
          labelEn: 'Older Adults',
          safetyPrefixAr:
              'تنبيه لكبار السن: يُنصح بمراجعة تعدد الأدوية ووظائف الكلى وضغط الدم عند تقييم أي عرض جديد.',
          safetyPrefixEn:
              'Older adult note: Review polypharmacy, kidney function, and blood pressure when evaluating new symptoms.',
        );
      case PatientAgeAudience.adult:
        return const AgeAwareEducationGuidance(
          audience: PatientAgeAudience.adult,
          labelAr: 'البالغون',
          labelEn: 'Adults',
          safetyPrefixAr:
              'محتوى تثقيفي عام للبالغين ولا يغني عن الفحص السريري لدى الطبيب.',
          safetyPrefixEn:
              'General adult health education; does not replace in-person clinical evaluation.',
        );
      case PatientAgeAudience.unspecified:
        return const AgeAwareEducationGuidance(
          audience: PatientAgeAudience.unspecified,
          labelAr: 'تثقيف عام',
          labelEn: 'General',
          safetyPrefixAr:
              'معلومات تثقيفية عامة دون افتراض العمر أو الحالة الصحية؛ يُنصح بمراجعة الطبيب للتقييم الفردي.',
          safetyPrefixEn:
              'General medical information without assuming age or health status; consult a physician for individualized advice.',
        );
    }
  }
}
