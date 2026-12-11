import 'dart:convert';
import '../core/utils/arabic_normalizer.dart';
import '../data/database/mediq_database.dart';
import 'drug_interaction_service.dart';

/// الملف الصحي الشخصي الذكي (محفوظ محلياً بالكامل في SQLite)
/// يدعم ملفات متعددة لأفراد الأسرة ويُستخدم تلقائياً لتخصيص النصائح الطبية وتحذير المستخدم
/// عند تعارض دواء مع حساسيته (بنسلين، سلفا، مسكنات) أو أمراضه المزمنة (G6PD، ربو، كبد، كلى، قرحة، ضغط).
class SmartHealthProfile {
  final String id;
  final String name;
  final String age;
  final String gender; // 'male' | 'female' | ''
  final List<String> chronicConditions;
  final List<String> drugAllergies;
  final String currentMeds;
  final bool isPregnant;

  const SmartHealthProfile({
    this.id = 'primary',
    this.name = 'ملفي الشخصي',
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
        'id': id,
        'name': name,
        'age': age,
        'gender': gender,
        'chronicConditions': chronicConditions,
        'drugAllergies': drugAllergies,
        'currentMeds': currentMeds,
        'isPregnant': isPregnant,
      };

  factory SmartHealthProfile.fromJson(Map<String, dynamic> j) => SmartHealthProfile(
        id: j['id']?.toString() ?? 'primary',
        name: j['name']?.toString() ?? 'ملفي الشخصي',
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
      '${id}_${age}_${gender}_${isPregnant}_${chronicConditions.join(",")}_${drugAllergies.join(",")}_$currentMeds';

  /// فحص فوري لتعارض أي دواء مع حساسية المستخدم أو أمراضه المزمنة أو الحمل
  List<String> checkPersonalWarnings(String textOrDrugName, {required bool inEnglish}) {
    if (!isConfigured) return const [];
    final lower = _norm(textOrDrugName);
    final normAllergies = drugAllergies.map(_norm).toList();
    final normConditions = chronicConditions.map(_norm).toList();
    final warnings = <String>[];

    // 1. Penicillin allergy check (including Klavox / Amoxil / Augmentin)
    final hasPenAllergy = normAllergies.any((a) => a.contains('بنسلين') || a.contains('penicillin'));
    if (hasPenAllergy &&
        (lower.contains('amoxicillin') ||
            lower.contains('augmentin') ||
            lower.contains('klavox') ||
            lower.contains('clavox') ||
            lower.contains('penicillin') ||
            lower.contains('اموكسيسيلين') ||
            lower.contains('اوجمنتين') ||
            lower.contains('اوقمنتين') ||
            lower.contains('كلافوكس') ||
            lower.contains('كلافكس') ||
            lower.contains('بنسلين'))) {
      warnings.add(
        inEnglish
            ? '🚨 **Allergy Alert (Your Profile):** You listed a **Penicillin allergy** — avoid Amoxicillin/Augmentin/Klavox and consult your doctor immediately.'
            : '🚨 **تنبيه حساسية (من ملفك الصحي):** لديك **حساسية للبنسلين** — يُمنع استخدام أموكسيسيلين/أوجمنتين/كلافوكس ويجب إبلاغ الطبيب.',
      );
    }

    // 2. Sulfa allergy check
    final hasSulfaAllergy = normAllergies.any((a) => a.contains('سلفا') || a.contains('sulfa'));
    if (hasSulfaAllergy &&
        (lower.contains('septrin') ||
            lower.contains('bactrim') ||
            lower.contains('sulfamethoxazole') ||
            lower.contains('celecoxib') ||
            lower.contains('سيبترين') ||
            lower.contains('باكتريم') ||
            lower.contains('سلفا') ||
            lower.contains('سيليكوكسيب'))) {
      warnings.add(
        inEnglish
            ? '🚨 **Allergy Alert (Your Profile):** You listed a **Sulfa allergy** — avoid Co-trimoxazole (Septrin/Bactrim) and sulfonamides.'
            : '🚨 **تنبيه حساسية (من ملفك الصحي):** لديك **حساسية للسلفا** — يُمنع استخدام سيبترين/باكتريم ومشتقات السلفا.',
      );
    }

    // 3. NSAID / Aspirin allergy or Stomach Ulcer / Kidney / Hypertension
    final isNsaid = lower.contains('ibuprofen') ||
        lower.contains('brufen') ||
        lower.contains('diclofenac') ||
        lower.contains('voltaren') ||
        lower.contains('cataflam') ||
        lower.contains('naproxen') ||
        lower.contains('aspirin') ||
        lower.contains('اسبرين') ||
        lower.contains('ايبوبروفين') ||
        lower.contains('ديكلوفيناك') ||
        lower.contains('بروفين') ||
        lower.contains('فولتارين') ||
        lower.contains('فولترين') ||
        lower.contains('كاتافلام') ||
        lower.contains('كتافلام') ||
        lower.contains('نابروكسين');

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
              ? '⚠️ **Health Profile Caution:** NSAIDs (Ibuprofen/Diclofenac/Cataflam/Aspirin) require caution with your listed condition (ulcer/kidney/blood pressure).'
              : '⚠️ **تنبيه من ملفك الصحي:** مسكنات NSAIDs (إيبوبروفين/ديكلوفيناك/كاتافلام/فولتارين) قد تؤثر على المعدة أو الكلى أو ترفع ضغط الدم — استشر طبيبك قبل تناولها.',
        );
      }
    }

    // 4. G6PD (Favism / أنيميا الفول) check
    final hasG6pd = normConditions.any(
      (c) => c.contains('g6pd') || c.contains('انيميا الفول') || c.contains('تفول'),
    );
    if (hasG6pd &&
        (lower.contains('septrin') ||
            lower.contains('bactrim') ||
            lower.contains('nitrofurantoin') ||
            lower.contains('aspirin') ||
            lower.contains('ciprofloxacin') ||
            lower.contains('سيبترين') ||
            lower.contains('سلفا') ||
            lower.contains('نيتروفورانتوين') ||
            lower.contains('اسبرين') ||
            lower.contains('سيبروفلوكساسين'))) {
      warnings.add(
        inEnglish
            ? '🚨 **G6PD Alert (Your Profile):** This drug can trigger **acute hemolytic crisis** in G6PD deficiency — avoid and consult your doctor.'
            : '🚨 **تنبيه أنيميا الفول (G6PD):** هذا الدواء قد يسبب **تكسراً حاداً في الدم** لمرضى أنيميا الفول — تجنبه وراجع الطبيب.',
      );
    }

    // 5. Asthma + Non-selective Beta-blocker check
    final hasAsthma = normConditions.any((c) => c.contains('ربو') || c.contains('asthma'));
    if (hasAsthma &&
        (lower.contains('propranolol') ||
            lower.contains('inderal') ||
            lower.contains('carvedilol') ||
            lower.contains('بروبرانولول') ||
            lower.contains('انديرال') ||
            lower.contains('كارفيديلول'))) {
      warnings.add(
        inEnglish
            ? '🚨 **Asthma Alert (Your Profile):** Non-selective beta-blockers (e.g. Propranolol/Inderal) can trigger severe bronchospasm in asthma.'
            : '🚨 **تنبيه الربو (من ملفك الصحي):** حاصرات بيتا غير الانتقائية (مثل إنديرال/بروبرانولول) قد تثير أزمة ربو حادة — يُنصح بتجنبها.',
      );
    }

    // 6. Liver disease + Paracetamol dose cap
    final hasLiver = normConditions.any(
      (c) => c.contains('كبد') || c.contains('تليف') || c.contains('liver') || c.contains('cirrhosis'),
    );
    if (hasLiver &&
        (lower.contains('paracetamol') ||
            lower.contains('panadol') ||
            lower.contains('باراسيتامول') ||
            lower.contains('بنادول') ||
            lower.contains('فيفادول'))) {
      warnings.add(
        inEnglish
            ? '⚠️ **Liver Profile Note:** With liver disease, keep Paracetamol strictly below **2g/day** and consult your doctor.'
            : '⚠️ **تنبيه الكبد (من ملفك الصحي):** لمرضى الكبد يجب ألا تتجاوز جرعة الباراسيتامول **2 غرام يومياً كحد أقصى** وبإشراف الطبيب.',
      );
    }

    // 7. Pregnancy caution
    if (isPregnant &&
        (isNsaid ||
            lower.contains('ciprofloxacin') ||
            lower.contains('levofloxacin') ||
            lower.contains('atorvastatin') ||
            lower.contains('rosuvastatin') ||
            lower.contains('doxycycline') ||
            lower.contains('isotretinoin') ||
            lower.contains('valproate') ||
            lower.contains('lisinopril') ||
            lower.contains('losartan') ||
            lower.contains('warfarin') ||
            lower.contains('سيبروفلوكساسين') ||
            lower.contains('اتورفاستاتين') ||
            lower.contains('روسوفاستاتين') ||
            lower.contains('ليبيتور') ||
            lower.contains('كريستور') ||
            lower.contains('دوكسيسيكلين') ||
            lower.contains('ايزوتريتينوين') ||
            lower.contains('روكوتان') ||
            lower.contains('ديباكين') ||
            lower.contains('ليسينوبريل') ||
            lower.contains('لوسارتان') ||
            lower.contains('وارفارين'))) {
      warnings.add(
        inEnglish
            ? '🚨 **Pregnancy Alert (Your Profile):** This medication may be unsafe during pregnancy — consult your OB/GYN before use.'
            : '🚨 **تنبيه حمل (من ملفك الصحي):** هذا الدواء قد لا يكون آمناً أثناء الحمل — استشيري طبيبتك قبل استخدامه.',
      );
    }

    // 8. Automatic Drug-Drug Interaction check against the user's saved currentMeds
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
  static const String _familyProfilesKey = 'family_health_profiles';
  static const String _activeProfileIdKey = 'active_health_profile_id';

  SmartHealthProfile current = const SmartHealthProfile();
  List<SmartHealthProfile> profiles = const [SmartHealthProfile()];

  Future<SmartHealthProfile> load() async {
    try {
      final rawFamily = await MediqDatabase.instance.getSetting(_familyProfilesKey);
      if (rawFamily != null && rawFamily.trim().isNotEmpty) {
        final decoded = (jsonDecode(rawFamily) as List)
            .whereType<Map<String, dynamic>>()
            .map(SmartHealthProfile.fromJson)
            .toList();
        if (decoded.isNotEmpty) {
          profiles = decoded;
          final activeId = await MediqDatabase.instance.getSetting(_activeProfileIdKey) ?? 'primary';
          current = profiles.firstWhere(
            (p) => p.id == activeId,
            orElse: () => profiles.first,
          );
          return current;
        }
      }

      final raw = await MediqDatabase.instance.getSetting(_settingKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        current = SmartHealthProfile.fromJson(decoded);
        profiles = [current];
      }
    } catch (_) {}
    return current;
  }

  Future<void> save(SmartHealthProfile profile) async {
    current = profile;
    final list = List<SmartHealthProfile>.from(profiles);
    final idx = list.indexWhere((p) => p.id == profile.id);
    if (idx >= 0) {
      list[idx] = profile;
    } else {
      list.add(profile);
    }
    profiles = list;
    await MediqDatabase.instance.setSetting(_settingKey, jsonEncode(profile.toJson()));
    await MediqDatabase.instance.setSetting(
      _familyProfilesKey,
      jsonEncode(profiles.map((p) => p.toJson()).toList()),
    );
    await MediqDatabase.instance.setSetting(_activeProfileIdKey, profile.id);
  }

  Future<void> switchProfile(String profileId) async {
    final target = profiles.firstWhere(
      (p) => p.id == profileId,
      orElse: () => current,
    );
    current = target;
    await MediqDatabase.instance.setSetting(_activeProfileIdKey, target.id);
    await MediqDatabase.instance.setSetting(_settingKey, jsonEncode(target.toJson()));
  }
}
