import 'dart:convert';
import '../core/utils/arabic_normalizer.dart';
import '../data/database/mediq_database.dart';
import 'drug_interaction_service.dart';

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

  static String _norm(String s) => ArabicNormalizer.normalize(s);

  String get cacheFingerprint =>
      '${age}_${gender}_${isPregnant}_${chronicConditions.join(",")}_${drugAllergies.join(",")}_$currentMeds';

  /// فحص فوري لتعارض أي دواء مع حساسية المستخدم أو أمراضه المزمنة أو الحمل
  List<String> checkPersonalWarnings(String textOrDrugName, {required bool inEnglish}) {
    if (!isConfigured) return const [];
    final lower = _norm(textOrDrugName);
    final normAllergies = drugAllergies.map(_norm).toList();
    final normConditions = chronicConditions.map(_norm).toList();
    final warnings = <String>[];

    // 1. Penicillin allergy check
    final hasPenAllergy = normAllergies.any((a) => a.contains('بنسلين') || a.contains('penicillin'));
    if (hasPenAllergy &&
        (lower.contains('amoxicillin') ||
            lower.contains('augmentin') ||
            lower.contains('penicillin') ||
            lower.contains('اموكسيسيلين') ||
            lower.contains('اوجمنتين') ||
            lower.contains('بنسلين'))) {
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
        lower.contains('اسبرين') ||
        lower.contains('ايبوبروفين') ||
        lower.contains('ديكلوفيناك') ||
        lower.contains('بروفين') ||
        lower.contains('فولتارين') ||
        lower.contains('كتافلام');

    if (isNsaid) {
      final hasNsaidAllergy = normAllergies.any(
        (a) => a.contains('مسكنات') || a.contains('nsaid') || a.contains('اسبرين'),
      );
      final hasUlcer = normConditions.any((c) => c.contains('قرحه') || c.contains('ulcer'));
      final hasKidney = normConditions.any((c) => c.contains('كلي') || c.contains('kidney'));
      final hasHtn = normConditions.any((c) => c.contains('ضغط') || c.contains('hypertension'));

      if (hasNsaidAllergy) {
        warnings.add(
          inEnglish
              ? '🚨 **Allergy Alert:** Your profile lists **NSAID/Aspirin allergy** — avoid this painkiller.'
              : '🚨 **تنبيه حساسية:** لديك **حساسية لمسكنات NSAIDs/الأسبرين** — تجنب هذا الدواء.',
        );
      } else if (hasUlcer || hasKidney || hasHtn) {
        warnings.add(
          inEnglish
              ? '⚠️ **Health Profile Caution:** NSAIDs (Ibuprofen/Diclofenac/Aspirin) require caution with your listed condition (ulcer/kidney/blood pressure).'
              : '⚠️ **تنبيه من ملفك الصحي:** مسكنات NSAIDs (إيبوبروفين/ديكلوفيناك/أسبرين) قد تؤثر على المعدة أو الكلى أو ترفع ضغط الدم — استشر طبيبك قبل تناولها.',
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
            lower.contains('warfarin') ||
            lower.contains('سيبروفلوكساسين') ||
            lower.contains('اتورفاستاتين') ||
            lower.contains('روسوفاستاتين') ||
            lower.contains('ليبيتور') ||
            lower.contains('كريستور') ||
            lower.contains('دوكسيسيكلين') ||
            lower.contains('ايزوتريتينوين') ||
            lower.contains('روكوتان') ||
            lower.contains('وارفارين'))) {
      warnings.add(
        inEnglish
            ? '🚨 **Pregnancy Alert (Your Profile):** This medication may be unsafe during pregnancy — consult your OB/GYN before use.'
            : '🚨 **تنبيه حمل (من ملفك الصحي):** هذا الدواء قد لا يكون آمناً أثناء الحمل — استشيري طبيبتك قبل استخدامه.',
      );
    }

    // 4. Automatic Drug-Drug Interaction check against the user's saved currentMeds
    if (currentMeds.trim().isNotEmpty) {
      final interactions = DrugInteractionService.checkPair(currentMeds, textOrDrugName);
      for (final inter in interactions) {
        final icon = inter.severity == 'high' ? '🚨' : '⚠️';
        warnings.add(
          inEnglish
              ? '$icon **Interaction With Your Current Meds (${inter.drugA} + ${inter.drugB}):** ${inter.summaryEn} ${inter.actionEn}'
              : '$icon **تداخل مع أدويتك الحالية (${inter.drugA} + ${inter.drugB}):** ${inter.summaryAr} ${inter.actionAr}',
        );
      }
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
