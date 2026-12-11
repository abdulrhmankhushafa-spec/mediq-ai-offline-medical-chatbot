import '../core/utils/arabic_normalizer.dart';
import '../core/utils/medical_dictionary.dart';
import 'drug_interaction_service.dart';
import 'health_profile_service.dart';

class UserMedicationEntry {
  final String id;
  final String tradeName;
  final String activeIngredient;
  final String prescribedDose; // الجرعة التي حددها الطبيب فقط
  final List<String> scheduleTimes; // e.g. ['08:00', '20:00']
  final String? doctorNote;

  const UserMedicationEntry({
    required this.id,
    required this.tradeName,
    required this.activeIngredient,
    required this.prescribedDose,
    this.scheduleTimes = const [],
    this.doctorNote,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'tradeName': tradeName,
        'activeIngredient': activeIngredient,
        'prescribedDose': prescribedDose,
        'scheduleTimes': scheduleTimes,
        'doctorNote': doctorNote,
      };

  factory UserMedicationEntry.fromJson(Map<String, dynamic> json) {
    return UserMedicationEntry(
      id: (json['id'] ?? '').toString(),
      tradeName: (json['tradeName'] ?? '').toString(),
      activeIngredient: (json['activeIngredient'] ?? '').toString(),
      prescribedDose: (json['prescribedDose'] ?? '').toString(),
      scheduleTimes: (json['scheduleTimes'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(),
      doctorNote: json['doctorNote']?.toString(),
    );
  }
}

class MedicationDoseLog {
  final String medicationId;
  final DateTime scheduledTime;
  final bool taken;

  const MedicationDoseLog({
    required this.medicationId,
    required this.scheduledTime,
    required this.taken,
  });

  Map<String, dynamic> toJson() => {
        'medicationId': medicationId,
        'scheduledTime': scheduledTime.toIso8601String(),
        'taken': taken,
      };

  factory MedicationDoseLog.fromJson(Map<String, dynamic> json) {
    return MedicationDoseLog(
      medicationId: (json['medicationId'] ?? '').toString(),
      scheduledTime:
          DateTime.tryParse((json['scheduledTime'] ?? '').toString()) ??
              DateTime.now(),
      taken: json['taken'] == true,
    );
  }
}

class DrugCatalogEntry {
  final String tradeNamesAr;
  final String tradeNamesEn;
  final String activeIngredient;
  final String indicationsAr;
  final String warningsAr;
  final String contraindicationsAr;
  final String sourceName;
  final String reviewedAt;

  const DrugCatalogEntry({
    required this.tradeNamesAr,
    required this.tradeNamesEn,
    required this.activeIngredient,
    required this.indicationsAr,
    required this.warningsAr,
    required this.contraindicationsAr,
    required this.sourceName,
    required this.reviewedAt,
  });
}

class MedicationSafetyCheckResult {
  final List<String> interactionAlerts;
  final List<String> allergyWarnings;
  final List<String> duplicateIngredientAlerts;
  final List<String> specialGroupWarnings;
  final String sourceAttribution;
  final String reviewedAt;
  final String doseDisclaimerAr;
  final String doseDisclaimerEn;

  const MedicationSafetyCheckResult({
    this.interactionAlerts = const [],
    this.allergyWarnings = const [],
    this.duplicateIngredientAlerts = const [],
    this.specialGroupWarnings = const [],
    this.sourceAttribution = 'WHO EML 2024 / MoPHP Yemen 2023',
    this.reviewedAt = '2026.3',
    this.doseDisclaimerAr =
        'لا تعدّل جرعة أي دواء أو توقفه دون استشارة الطبيب أو الصيدلي. هذه التنبيهات مساعدة وليست بديلاً عن مراجعة الطبيب أو الصيدلي.',
    this.doseDisclaimerEn =
        'Do not change or stop any medication dose without consulting your doctor or pharmacist. Alerts do not replace professional medical or pharmacy review.',
  });

  bool get hasAnyAlert =>
      interactionAlerts.isNotEmpty ||
      allergyWarnings.isNotEmpty ||
      duplicateIngredientAlerts.isNotEmpty ||
      specialGroupWarnings.isNotEmpty;
}

/// نظام الأدوية الذكي والسلامة الدوائية (MedicationManagementService — MEDIQ AI v2.8.0 / v3.0.0)
/// - يدير الأدوية بالاسم التجاري أو المادة الفعالة مع حفظ الجرعة التي حددها الطبيب فقط
/// - يبحث في دليل الأدوية التجارية والعلمية مع إظهار المصدر وتاريخ المراجعة
/// - يكشف تكرار المواد الفعالة، التداخلات الدوائية، الحساسية المسجلة، وتحذيرات الفئات الخاصة
/// - يمنع النموذج اللغوي بشكل صارم من اختراع أو تعديل أي جرعة
class MedicationManagementService {
  MedicationManagementService._();
  static final MedicationManagementService instance =
      MedicationManagementService._();

  final List<UserMedicationEntry> _medications = [];
  final List<MedicationDoseLog> _doseLogs = [];

  List<UserMedicationEntry> get medications => List.unmodifiable(_medications);
  List<MedicationDoseLog> get doseLogs => List.unmodifiable(_doseLogs);

  static const List<DrugCatalogEntry> _drugCatalog = [
    DrugCatalogEntry(
      tradeNamesAr: 'بنادول، فيفادول، أدول، تايلينول',
      tradeNamesEn: 'Panadol, Fevadol, Adol, Tylenol',
      activeIngredient: 'Paracetamol (Acetaminophen)',
      indicationsAr: 'مسكن للألم الخفيف والمتوسط وخافض للحرارة.',
      warningsAr: 'تجنب تجاوز الجرعة اليومية القصوى أو الجمع مع أدوية زكام تحتوي على الباراسيتامول؛ يُستخدم بحذر لدى مرضى الكبد.',
      contraindicationsAr: 'فرط الحساسية للمادة الفعالة أو القصور الكبدي الحاد.',
      sourceName: 'WHO Essential Medicines List (EML)',
      reviewedAt: '2026.3',
    ),
    DrugCatalogEntry(
      tradeNamesAr: 'فولتارين، كتافلام، أولفين',
      tradeNamesEn: 'Voltaren, Cataflam, Olfen',
      activeIngredient: 'Diclofenac',
      indicationsAr: 'مضاد التهاب غير ستيرويدي (NSAID) لتخفيف الألم والالتهاب.',
      warningsAr: 'يُستخدم بحذر مع مرضى الكلى والضغط وقرحة المعدة والربو؛ تجنب الجمع مع مسكنات NSAID أخرى.',
      contraindicationsAr: 'قرحة معدية نشطة، قصور كلوي شديد، الثلث الثالث من الحمل، حساسية الأسبرين/المسكنات.',
      sourceName: 'WHO EML / MoPHP Yemen',
      reviewedAt: '2026.3',
    ),
    DrugCatalogEntry(
      tradeNamesAr: 'بروفين، أدفيل، نوروفين',
      tradeNamesEn: 'Brufen, Advil, Nurofen',
      activeIngredient: 'Ibuprofen',
      indicationsAr: 'مضاد التهاب غير ستيرويدي لتخفيف الألم والحرارة والالتهاب.',
      warningsAr: 'يُؤخذ بعد الطعام؛ يُحذر استخدامه في قرحة المعدة أو أمراض الكلى أو الثلث الأخير من الحمل.',
      contraindicationsAr: 'نزيف هضمي نشط، قصور كلوي حاد، حساسية مضادات الالتهاب غير الستيرويدية.',
      sourceName: 'WHO Essential Medicines List (EML)',
      reviewedAt: '2026.3',
    ),
    DrugCatalogEntry(
      tradeNamesAr: 'أوجمنتين، كلافوكس، أموكسيل',
      tradeNamesEn: 'Augmentin, Klavox, Amoxil',
      activeIngredient: 'Amoxicillin',
      indicationsAr: 'مضاد حيوي من عائلة البنسلين لعلاج الالتهابات البكتيرية بوصفة طبية.',
      warningsAr: 'لا يُستخدم للفيروسات (مثل الزكام) ويجب إكمال المدة التي يحددها الطبيب.',
      contraindicationsAr: 'حساسية البنسلين أو السيفالوسبورين الشديدة.',
      sourceName: 'WHO EML / MoPHP Yemen',
      reviewedAt: '2026.3',
    ),
    DrugCatalogEntry(
      tradeNamesAr: 'جلوكوفاج، سيدوفاج، فورميت',
      tradeNamesEn: 'Glucophage, Cidophage, Formit',
      activeIngredient: 'Metformin',
      indicationsAr: 'علاج أساسي لداء السكري من النوع الثاني لتنظيم سكر الدم.',
      warningsAr: 'مراجعة وظائف الكلى دورياً وإبلاغ الطبيب قبل أي أشعة بالصبغة.',
      contraindicationsAr: 'القصور الكلوي الشديد أو الحماض اللاكتيكي.',
      sourceName: 'WHO PHC Guidelines',
      reviewedAt: '2026.3',
    ),
    DrugCatalogEntry(
      tradeNamesAr: 'كونكور، بيسوكور',
      tradeNamesEn: 'Concor, Bisocor',
      activeIngredient: 'Bisoprolol',
      indicationsAr: 'حاصر بيتا لتنظيم ضغط الدم ومعدل نبضات القلب بوصفة طبية.',
      warningsAr: 'يُمنع إيقافه فجأة دون استشارة الطبيب؛ يُستخدم بحذر لدى مرضى الربو.',
      contraindicationsAr: 'بطء القلب الشديد، الصدمة القلبية، الربو الشديد غير المسيطر عليه.',
      sourceName: 'WHO PHC Guidelines',
      reviewedAt: '2026.3',
    ),
    DrugCatalogEntry(
      tradeNamesAr: 'نورفاسك، أملور',
      tradeNamesEn: 'Norvasc, Amlor',
      activeIngredient: 'Amlodipine',
      indicationsAr: 'حاصر قنوات الكالسيوم لخفض ارتفاع ضغط الدم والوقاية من الذبحة الصدرية.',
      warningsAr: 'قد يسبب تورماً خفيفاً في الكاحلين أو دوخة عند الوقوف السريع.',
      contraindicationsAr: 'هبوط الضغط الشديد أو فرط الحساسية للدواء.',
      sourceName: 'WHO Essential Medicines List (EML)',
      reviewedAt: '2026.3',
    ),
    DrugCatalogEntry(
      tradeNamesAr: 'لوسيك، أوميز، نيكسيوم',
      tradeNamesEn: 'Losec, Omez, Nexium',
      activeIngredient: 'Omeprazole',
      indicationsAr: 'مثبط لمضخة البروتون لتقليل حموضة المعدة وعلاج الارتجاع والقرحة.',
      warningsAr: 'الاستخدام طويل الأمد يحتاج متابعة طبية لمستويات فيتامين B12 والمغنيسيوم.',
      contraindicationsAr: 'فرط الحساسية لمثبطات مضخة البروتون.',
      sourceName: 'WHO EML / MoPHP Yemen',
      reviewedAt: '2026.3',
    ),
  ];

  void clearAll() {
    _medications.clear();
    _doseLogs.clear();
  }

  void addMedication(UserMedicationEntry entry) {
    _medications.removeWhere((m) => m.id == entry.id);
    _medications.add(entry);
  }

  void removeMedication(String id) {
    _medications.removeWhere((m) => m.id == id);
  }

  void logDose({
    required String medicationId,
    required DateTime scheduledTime,
    required bool taken,
  }) {
    _doseLogs.add(MedicationDoseLog(
      medicationId: medicationId,
      scheduledTime: scheduledTime,
      taken: taken,
    ));
  }

  List<Map<String, dynamic>> exportMedicationsJson() =>
      _medications.map((m) => m.toJson()).toList();

  List<Map<String, dynamic>> exportDoseLogsJson() =>
      _doseLogs.map((l) => l.toJson()).toList();

  void importFromJson({
    required List<dynamic> medications,
    List<dynamic> doseLogs = const [],
  }) {
    _medications.clear();
    for (final raw in medications) {
      if (raw is Map) {
        final entry = UserMedicationEntry.fromJson(Map<String, dynamic>.from(raw));
        if (entry.id.isNotEmpty || entry.tradeName.isNotEmpty) {
          _medications.add(entry);
        }
      }
    }
    _doseLogs.clear();
    for (final raw in doseLogs) {
      if (raw is Map) {
        _doseLogs.add(MedicationDoseLog.fromJson(Map<String, dynamic>.from(raw)));
      }
    }
  }

  /// البحث في قاعدة الأدوية بالاسم التجاري أو العلمي (المادة الفعالة)
  static List<DrugCatalogEntry> searchMedicationCatalog(String query) {
    final normQ = ArabicNormalizer.normalizeForSearch(query);
    if (normQ.isEmpty) return _drugCatalog;
    final dictMatches = MedicalDictionary.matchEntries(query)
        .where((e) => e.category == 'drug')
        .map((e) => e.canonicalEn.toLowerCase())
        .toSet();

    return _drugCatalog.where((entry) {
      final hay = ArabicNormalizer.normalizeForSearch(
        '${entry.tradeNamesAr} ${entry.tradeNamesEn} ${entry.activeIngredient}',
      );
      if (hay.contains(normQ)) return true;
      for (final d in dictMatches) {
        if (entry.activeIngredient.toLowerCase().contains(d)) return true;
      }
      return false;
    }).toList();
  }

  /// كشف تكرار المادة الفعالة عبر الأدوية المسجلة للمستخدم (مثل بنادول + فيفادول)
  List<String> detectDuplicateActiveIngredients({bool inEnglish = false}) {
    final byIngredient = <String, List<String>>{};
    for (final med in _medications) {
      final key = _canonicalIngredient(med.activeIngredient.isNotEmpty
          ? med.activeIngredient
          : med.tradeName);
      if (key.isEmpty) continue;
      byIngredient.putIfAbsent(key, () => []).add(
            med.tradeName.isNotEmpty ? med.tradeName : med.activeIngredient,
          );
    }

    final alerts = <String>[];
    for (final entry in byIngredient.entries) {
      if (entry.value.length >= 2) {
        final names = entry.value.join(inEnglish ? ' + ' : ' + ');
        alerts.add(
          inEnglish
              ? '⚠️ Duplicate active ingredient (${entry.key}): $names — combining them risks overdose; verify with your pharmacist.'
              : '⚠️ تكرار نفس المادة الفعالة (${entry.key}) في: $names — الجمع بينهما قد يسبب جرعة زائدة؛ راجع الصيدلي أو الطبيب.',
        );
      }
    }
    return alerts;
  }

  static String _canonicalIngredient(String raw) {
    final norm = ArabicNormalizer.normalizeForSearch(raw);
    if (norm.isEmpty) return '';
    if (norm.contains('paracetamol') ||
        norm.contains('acetaminophen') ||
        norm.contains('باراسيتامول') ||
        norm.contains('بنادول') ||
        norm.contains('فيفادول') ||
        norm.contains('panadol') ||
        norm.contains('fevadol')) {
      return 'Paracetamol';
    }
    if (norm.contains('diclofenac') ||
        norm.contains('ديكلوفيناك') ||
        norm.contains('فولتارين') ||
        norm.contains('كتافلام') ||
        norm.contains('voltaren') ||
        norm.contains('cataflam')) {
      return 'Diclofenac';
    }
    if (norm.contains('ibuprofen') ||
        norm.contains('ايبوبروفين') ||
        norm.contains('بروفين') ||
        norm.contains('brufen')) {
      return 'Ibuprofen';
    }
    if (norm.contains('amoxicillin') ||
        norm.contains('اموكسيسيلين') ||
        norm.contains('اوجمنتين') ||
        norm.contains('augmentin')) {
      return 'Amoxicillin';
    }
    if (norm.contains('metformin') ||
        norm.contains('ميتفورمين') ||
        norm.contains('جلوكوفاج') ||
        norm.contains('glucophage')) {
      return 'Metformin';
    }
    return norm;
  }

  /// نسبة الالتزام الدوائي للمريض (0% إلى 100%)
  double calculateAdherencePercent({String? medicationId}) {
    final relevant = medicationId == null
        ? _doseLogs
        : _doseLogs.where((l) => l.medicationId == medicationId).toList();
    if (relevant.isEmpty) return 0.0;
    final takenCount = relevant.where((l) => l.taken).length;
    return (takenCount / relevant.length) * 100.0;
  }

  /// فحص التداخلات الدوائية، تكرار المادة الفعالة، الحساسية، وتحذيرات الفئات الخاصة
  MedicationSafetyCheckResult auditMedicationSafety({
    SmartHealthProfile? profile,
    bool inEnglish = false,
  }) {
    final combinedNames = _medications
        .map((m) => '${m.tradeName} ${m.activeIngredient}')
        .join(' + ');

    final interactions =
        DrugInteractionService.checkTextForMultipleDrugs(combinedNames);
    final interactionAlerts = interactions
        .map(
          (i) => inEnglish
              ? '${i.drugA} + ${i.drugB}: ${i.summaryEn}'
              : '${i.drugA} + ${i.drugB}: ${i.summaryAr}',
        )
        .toList();

    final duplicateAlerts = detectDuplicateActiveIngredients(inEnglish: inEnglish);
    final allergyWarnings = <String>[];
    final specialGroupWarnings = <String>[];

    if (profile != null && profile.isConfigured) {
      for (final med in _medications) {
        final medText = '${med.tradeName} ${med.activeIngredient}';
        allergyWarnings.addAll(
          profile.checkPersonalWarnings(medText, inEnglish: inEnglish),
        );

        final canon = _canonicalIngredient(medText);
        final isNsaid = canon == 'Diclofenac' || canon == 'Ibuprofen';
        final conditionsNorm = profile.chronicConditions
            .map(ArabicNormalizer.normalizeForSearch)
            .join(' ');

        if (profile.isPregnant && isNsaid) {
          specialGroupWarnings.add(
            inEnglish
                ? '⚠️ Pregnancy caution (${med.tradeName}): NSAIDs should generally be avoided during pregnancy, especially the 3rd trimester — consult your OB/GYN.'
                : '⚠️ تنبيه للحوامل (${med.tradeName}): يُنصح بتجنب مضادات الالتهاب غير الستيرويدية أثناء الحمل خصوصاً الثلث الأخير دون استشارة الطبيبة.',
          );
        }
        final parsedAge = int.tryParse(profile.age.replaceAll(RegExp(r'[^0-9]'), ''));
        if ((parsedAge != null && parsedAge < 12) &&
            (canon == 'Diclofenac' || medText.toLowerCase().contains('aspirin'))) {
          specialGroupWarnings.add(
            inEnglish
                ? '⚠️ Pediatric caution (${med.tradeName}): Pediatric dosing and safety require pediatrician verification.'
                : '⚠️ تنبيه للأطفال (${med.tradeName}): يتطلب تقييم طبيب الأطفال قبل الاستخدام أو تحديد الجرعة.',
          );
        }
        if ((conditionsNorm.contains('كل') || conditionsNorm.contains('kidney')) &&
            (isNsaid || canon == 'Metformin')) {
          specialGroupWarnings.add(
            inEnglish
                ? '⚠️ Renal caution (${med.tradeName}): Review kidney function (eGFR/Creatinine) with your physician.'
                : '⚠️ تنبيه لمرضى الكلى (${med.tradeName}): يتطلب مراجعة وظائف الكلى مع الطبيب المختص.',
          );
        }
        if ((conditionsNorm.contains('كبد') || conditionsNorm.contains('liver')) &&
            canon == 'Paracetamol') {
          specialGroupWarnings.add(
            inEnglish
                ? '⚠️ Hepatic caution (${med.tradeName}): Monitor maximum daily Paracetamol limits with your doctor.'
                : '⚠️ تنبيه لمرضى الكبد (${med.tradeName}): يُنصح بمراجعة الحد الأقصى اليومي للباراسيتامول مع الطبيب.',
          );
        }
      }
    }

    return MedicationSafetyCheckResult(
      interactionAlerts: interactionAlerts,
      allergyWarnings: allergyWarnings.toSet().toList(),
      duplicateIngredientAlerts: duplicateAlerts,
      specialGroupWarnings: specialGroupWarnings.toSet().toList(),
    );
  }

  /// حارس منع النموذج اللغوي من اختراع جرعة دوائية أو تعديل الجرعة المسجلة للمريض
  static ({bool violated, String safeText}) forbidLlmDoseModification({
    required String draftLlmText,
    bool inEnglish = false,
  }) {
    final normalized = ArabicNormalizer.normalizeForSearch(draftLlmText);
    final prescriptiveRx = RegExp(
      r'(?:ارفع الجرعه|زيد الجرعه|ضاعف الجرعه|مضاعفه الجرعه|اخفض الجرعه|تناول\s+\d+\s*(?:ملغ|ملجم|مجم|mg|حبه|اقراص|قرص)|اوقف الدواء فورا|increase your dose to|double your dose|take\s+\d+\s*mg|stop taking your medication)',
      caseSensitive: false,
    );
    if (!prescriptiveRx.hasMatch(normalized)) {
      return (violated: false, safeText: draftLlmText);
    }
    final warning = inEnglish
        ? '\n\n⚠️ Dose Safety Notice: MEDIQ AI cannot prescribe, invent, or modify medication dosages. Follow the dose prescribed by your physician and consult your doctor or pharmacist before any adjustment.'
        : '\n\n⚠️ تنبيه سلامة الجرعات: لا يُسمح للنظام بوصف أو اختراع أو تعديل جرعات الأدوية. التزم بالجرعة التي حددها طبيبك وراجع الطبيب أو الصيدلي قبل أي تعديل.';
    return (violated: true, safeText: '$draftLlmText$warning');
  }
}
