import 'dart:convert';
import '../data/database/mediq_database.dart';

/// الملف الصحي الشخصي الذكي (محفوظ محلياً بالكامل في SQLite)
/// يُستخدم تلقائياً لتخصيص النصائح الطبية وتحذير المستخدم عند تعارض دواء مع حساسيته أو أمراضه المزمنة.
class SmartHealthProfile {
  final String age;
  final String gender; // 'male' | 'female' | ''
  final List<String> chronicConditions;
  final List<String> drugAllergies;
  final String currentMeds;
  final bool isPregnant;

  const SmartHealthProfile({
    this.age = '',
    this.gender = '',
    this.chronicConditions = const [],
    this.drugAllergies = const [],
    this.currentMeds = '',
    this.isPregnant = false,
  });

  bool get isConfigured =>
      age.isNotEmpty ||
      chronicConditions.isNotEmpty ||
      drugAllergies.isNotEmpty ||
      currentMeds.isNotEmpty ||
      isPregnant;

  Map<String, dynamic> toJson() => {
        'age': age,
        'gender': gender,
        'chronicConditions': chronicConditions,
        'drugAllergies': drugAllergies,
        'currentMeds': currentMeds,
        'isPregnant': isPregnant,
      };

  factory SmartHealthProfile.fromJson(Map<String, dynamic> j) => SmartHealthProfile(
        age: j['age']?.toString() ?? '',
        gender: j['gender']?.toString() ?? '',
        chronicConditions: (j['chronicConditions'] as List?)?.map((e) => e.toString()).toList() ?? const [],
        drugAllergies: (j['drugAllergies'] as List?)?.map((e) => e.toString()).toList() ?? const [],
        currentMeds: j['currentMeds']?.toString() ?? '',
        isPregnant: j['isPregnant'] == true,
      );

  /// سطر سياق مضغوط جداً للنموذج المحلي (~20 توكن فقط) دون إبطاء الاستجابة
  String compactPromptNote({required bool inEnglish}) {
    if (!isConfigured) return '';
    final parts = <String>[];
    if (age.isNotEmpty) parts.add(inEnglish ? 'Age $age' : 'العمر $age');
    if (isPregnant) parts.add(inEnglish ? 'Pregnant' : 'حامل');
    if (chronicConditions.isNotEmpty) {
      parts.add(inEnglish
          ? 'Conditions: ${chronicConditions.join(", ")}'
          : 'أمراض مزمنة: ${chronicConditions.join("، ")}');
    }
    if (drugAllergies.isNotEmpty) {
      parts.add(inEnglish
          ? 'Allergies: ${drugAllergies.join(", ")}'
          : 'حساسية دوائية: ${drugAllergies.join("، ")}');
    }
    if (currentMeds.trim().isNotEmpty) {
      parts.add(inEnglish ? 'Meds: $currentMeds' : 'أدوية حالية: $currentMeds');
    }
    return inEnglish
        ? 'Patient profile: ${parts.join(" | ")}.'
        : 'ملف المستخدم الصحي: ${parts.join(" | ")}.';
  }

  /// فحص فوري لتعارض أي دواء مع حساسية المستخدم أو أمراضه المزمنة أو الحمل
  List<String> checkPersonalWarnings(String textOrDrugName, {required bool inEnglish}) {
    if (!isConfigured) return const [];
    final lower = textOrDrugName.toLowerCase();
    final warnings = <String>[];

    // 1. Penicillin allergy check
    final hasPenAllergy = drugAllergies.any((a) => a.contains('البنسلين') || a.toLowerCase().contains('penicillin'));
    if (hasPenAllergy &&
        (lower.contains('amoxicillin') ||
            lower.contains('augmentin') ||
            lower.contains('penicillin') ||
            lower.contains('اموكسيسيلين') ||
            lower.contains('أوجمنتين'))) {
      warnings.add(
        inEnglish
            ? '🚨 **Allergy Alert (Your Profile):** You listed a **Penicillin allergy** — avoid Amoxicillin/Augmentin and consult your doctor immediately.'
            : '🚨 **تنبيه حساسية (من ملفك الصحي):** لديك **حساسية للبنسلين** — يُمنع استخدام أموكسيسيلين/أوجمنتين ويجب إبلاغ الطبيب.',
      );
    }

    // 2. NSAID / Aspirin allergy or Stomach Ulcer / Kidney / Hypertension
    final isNsaid = lower.contains('ibuprofen') ||
        lower.contains('brufen') ||
        lower.contains('diclofenac') ||
        lower.contains('voltaren') ||
        lower.contains('cataflam') ||
        lower.contains('aspirin') ||
        lower.contains('إيبوبروفين') ||
        lower.contains('ديكلوفيناك') ||
        lower.contains('بروفين') ||
        lower.contains('فولتارين');

    if (isNsaid) {
      final hasNsaidAllergy = drugAllergies.any((a) => a.contains('مسكنات') || a.toLowerCase().contains('nsaid') || a.contains('أسبرين'));
      final hasUlcer = chronicConditions.any((c) => c.contains('قرحة') || c.toLowerCase().contains('ulcer'));
      final hasKidney = chronicConditions.any((c) => c.contains('كلى') || c.toLowerCase().contains('kidney'));
      final hasHtn = chronicConditions.any((c) => c.contains('ضغط') || c.toLowerCase().contains('hypertension'));

      if (hasNsaidAllergy) {
        warnings.add(
          inEnglish
              ? '🚨 **Allergy Alert:** Your profile lists **NSAID/Aspirin allergy** — avoid this painkiller.'
              : '🚨 **تنبيه حساسية:** لديك **حساسية لمسكنات NSAIDs/الأسبرين** — تجنب هذا الدواء.',
        );
      } else if (hasUlcer || hasKidney || hasHtn) {
        warnings.add(
          inEnglish
              ? '⚠️ **Health Profile Caution:** NSAIDs (Ibuprofen/Diclofenac) require caution with your listed condition (ulcer/kidney/blood pressure).'
              : '⚠️ **تنبيه من ملفك الصحي:** مسكنات NSAIDs (إيبوبروفين/ديكلوفيناك) قد تؤثر على المعدة أو الكلى أو ترفع ضغط الدم — استشر طبيبك قبل تناولها.',
        );
      }
    }

    // 3. Pregnancy caution
    if (isPregnant &&
        (isNsaid ||
            lower.contains('ciprofloxacin') ||
            lower.contains('atorvastatin') ||
            lower.contains('rosuvastatin') ||
            lower.contains('doxycycline') ||
            lower.contains('isotretinoin') ||
            lower.contains('سيبروفلوكساسين'))) {
      warnings.add(
        inEnglish
            ? '🚨 **Pregnancy Alert (Your Profile):** This medication may be unsafe during pregnancy — consult your OB/GYN before use.'
            : '🚨 **تنبيه حمل (من ملفك الصحي):** هذا الدواء قد لا يكون آمناً أثناء الحمل — استشيري طبيبتك قبل استخدامه.',
      );
    }

    return warnings;
  }
}

class HealthProfileService {
  HealthProfileService._();
  static final HealthProfileService instance = HealthProfileService._();

  static const String _settingKey = 'smart_health_profile';
  SmartHealthProfile current = const SmartHealthProfile();

  Future<SmartHealthProfile> load() async {
    try {
      final raw = await MediqDatabase.instance.getSetting(_settingKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        current = SmartHealthProfile.fromJson(decoded);
      }
    } catch (_) {}
    return current;
  }

  Future<void> save(SmartHealthProfile profile) async {
    current = profile;
    await MediqDatabase.instance.setSetting(_settingKey, jsonEncode(profile.toJson()));
  }
}
