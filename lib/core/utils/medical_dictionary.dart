import 'arabic_normalizer.dart';

/// قاموس طبي عربي-إنجليزي متقدم لـ MEDIQ AI v2.1
/// يربط المصطلحات السريرية القياسية بمرادفاتها العربية والإنجليزية، الأسماء التجارية والمواد الفعالة،
/// والمصطلحات المكتوبة بالعربية صوتياً — لتوسيع البحث دون طمس المعنى الأصلي للسؤال.
class MedicalDictionaryEntry {
  final String canonicalEn;
  final String canonicalAr;
  final List<String> synonyms;
  final List<String> phoneticVariants;
  final String category; // 'condition', 'symptom', 'drug', 'lab'

  const MedicalDictionaryEntry({
    required this.canonicalEn,
    required this.canonicalAr,
    required this.synonyms,
    this.phoneticVariants = const [],
    required this.category,
  });
}

class MedicalDictionary {
  static const List<MedicalDictionaryEntry> entries = [
    // Conditions
    MedicalDictionaryEntry(
      canonicalEn: 'Myocardial Infarction',
      canonicalAr: 'احتشاء عضلة القلب',
      synonyms: ['جلطة القلب', 'النوبة القلبية', 'heart attack', 'mi', 'acute coronary syndrome'],
      phoneticVariants: ['مايوكارديال انفاركشن', 'مايوكارديال', 'انفاركشن'],
      category: 'condition',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Hypertension',
      canonicalAr: 'ارتفاع ضغط الدم',
      synonyms: ['ارتفاع الضغط', 'ضغط الدم المرتفع', 'الضغط العالي', 'high blood pressure', 'htn'],
      phoneticVariants: ['هايبرتنشن', 'هايبر تنشن'],
      category: 'condition',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Diabetes Mellitus',
      canonicalAr: 'داء السكري',
      synonyms: ['السكري', 'مرض السكر', 'ارتفاع السكر', 'diabetes', 'dm', 'type 2 diabetes'],
      phoneticVariants: ['ديابيتس', 'دايابيتس'],
      category: 'condition',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Renal Failure',
      canonicalAr: 'الفشل الكلوي',
      synonyms: ['قصور الكلى', 'قصور كلوي', 'chronic kidney disease', 'ckd', 'kidney failure'],
      phoneticVariants: ['رينال فيلير', 'رينال'],
      category: 'condition',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Hypoglycemia',
      canonicalAr: 'هبوط السكر',
      synonyms: ['انخفاض السكر', 'نقص سكر الدم', 'low blood sugar', 'sugar drop'],
      phoneticVariants: ['هايبوجلايسيميا', 'هايبوغلايسيميا', 'هايبوجليسيميا'],
      category: 'condition',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Anemia',
      canonicalAr: 'فقر الدم',
      synonyms: ['الأنيميا', 'الانيميا', 'نقص الحديد', 'نقص الهيموجلوبين', 'iron deficiency'],
      phoneticVariants: ['انيميا'],
      category: 'condition',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'GERD',
      canonicalAr: 'ارتجاع المريء',
      synonyms: ['الارتجاع المعدي المريئي', 'حموضة المعدة', 'حرقان المعدة', 'acid reflux', 'heartburn'],
      phoneticVariants: ['جيرد', 'قيرد'],
      category: 'condition',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Asthma',
      canonicalAr: 'الربو',
      synonyms: ['حساسية الصدر', 'أزمة الربو', 'ازمة ربو', 'bronchial asthma'],
      phoneticVariants: ['ازما', 'أزما'],
      category: 'condition',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Stroke',
      canonicalAr: 'السكتة الدماغية',
      synonyms: ['جلطة الدماغ', 'الجلطة الدماغية', 'cva', 'cerebrovascular accident'],
      phoneticVariants: ['ستروك'],
      category: 'condition',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Urinary Tract Infection',
      canonicalAr: 'التهاب المسالك البولية',
      synonyms: ['التهاب البول', 'حرقان البول', 'uti', 'cystitis'],
      phoneticVariants: ['يو تي اي'],
      category: 'condition',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Migraine',
      canonicalAr: 'الصداع النصفي',
      synonyms: ['الشقيقة', 'صداع نصفي'],
      phoneticVariants: ['مايجرين', 'مايغرين'],
      category: 'condition',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Hypothyroidism',
      canonicalAr: 'قصور الغدة الدرقية',
      synonyms: ['خمول الغدة الدرقية', 'كسل الغدة الدرقية', 'underactive thyroid'],
      phoneticVariants: ['هايبوثيرويديزم'],
      category: 'condition',
    ),
    // Symptoms
    MedicalDictionaryEntry(
      canonicalEn: 'Dyspnea',
      canonicalAr: 'ضيق التنفس',
      synonyms: ['الكتمة', 'كتمة الصدر', 'صعوبة التنفس', 'shortness of breath', 'sob'],
      phoneticVariants: ['ديسبنيا', 'دسبنيا'],
      category: 'symptom',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Vertigo',
      canonicalAr: 'الدوخة والدوار',
      synonyms: ['دوخة', 'دوار', 'عدم اتزان', 'dizziness', 'lightheadedness'],
      phoneticVariants: ['فيرتيجو', 'فيرتيغو'],
      category: 'symptom',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Tachycardia',
      canonicalAr: 'تسارع ضربات القلب',
      synonyms: ['خفقان القلب', 'دقات القلب السريعة', 'palpitations', 'fast heart rate'],
      phoneticVariants: ['تاكيكارديا'],
      category: 'symptom',
    ),
    // Drugs (Brand ↔ Generic)
    MedicalDictionaryEntry(
      canonicalEn: 'Paracetamol',
      canonicalAr: 'باراسيتامول',
      synonyms: ['acetaminophen', 'panadol', 'بنادول', 'أدول', 'ادول', 'فيفادول', 'تايلينول', 'tylenol'],
      phoneticVariants: ['باراستمول', 'باراسيتامول', 'اسيتامينوفين'],
      category: 'drug',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Amoxicillin Clavulanate',
      canonicalAr: 'أموكسيسيلين كلافولانات',
      synonyms: ['augmentin', 'أوجمنتين', 'اوجمنتين', 'كلافوكس', 'klavox', 'amoxicillin', 'اموكسيسيلين'],
      phoneticVariants: ['اموكسلين', 'اوجمنت'],
      category: 'drug',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Metformin',
      canonicalAr: 'ميتفورمين',
      synonyms: ['glucophage', 'جلوكوفاج', 'غلوكوفاج', 'منظم السكر', 'سيدوفاج'],
      phoneticVariants: ['متفورمين', 'ميتفورمن'],
      category: 'drug',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Ibuprofen',
      canonicalAr: 'إيبوبروفين',
      synonyms: ['brufen', 'بروفين', 'أدفيل', 'ادفيل', 'advil', 'نوروفين'],
      phoneticVariants: ['ايبوبروفن', 'ابوبروفين'],
      category: 'drug',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Omeprazole',
      canonicalAr: 'أوميبرازول',
      synonyms: ['losec', 'لوسيك', 'أوميز', 'اوميز', 'نيكسيوم', 'esomeprazole', 'بانتوبرازول'],
      phoneticVariants: ['اوميبرازول', 'اميبرازول'],
      category: 'drug',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Bisoprolol',
      canonicalAr: 'بيسوبرولول',
      synonyms: ['concor', 'كونكور', 'beta blocker'],
      phoneticVariants: ['بيسوبرول'],
      category: 'drug',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Atorvastatin',
      canonicalAr: 'أتورفاستاتين',
      synonyms: ['lipitor', 'ليبيتور', 'ليبتور', 'دواء الكوليسترول', 'statin'],
      phoneticVariants: ['اتورفاستاتين'],
      category: 'drug',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Diclofenac',
      canonicalAr: 'ديكلوفيناك',
      synonyms: ['voltaren', 'فولتارين', 'كاتافلام', 'cataflam', 'أولفين'],
      phoneticVariants: ['دكلوفيناك', 'فولتارين'],
      category: 'drug',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Aspirin',
      canonicalAr: 'الأسبرين',
      synonyms: ['acetylsalicylic acid', 'جوسبرين', 'jusprin', 'أسبرين الأطفال', 'اسبرين'],
      phoneticVariants: ['اسبيرين'],
      category: 'drug',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'Warfarin',
      canonicalAr: 'الوارفارين',
      synonyms: ['coumadin', 'كومادين', 'ماريفان', 'marevan', 'مسيل الدم'],
      phoneticVariants: ['ورفارين'],
      category: 'drug',
    ),
    // Labs
    MedicalDictionaryEntry(
      canonicalEn: 'Liver Function Tests',
      canonicalAr: 'إنزيمات الكبد',
      synonyms: ['alt', 'ast', 'lft', 'وظائف الكبد', 'انزيمات الكبد', 'sgpt', 'sgot'],
      phoneticVariants: ['ليفر فانكشن'],
      category: 'lab',
    ),
    MedicalDictionaryEntry(
      canonicalEn: 'HbA1c',
      canonicalAr: 'السكر التراكمي',
      synonyms: ['التراكمي', 'المخزون التراكمي', 'glycated hemoglobin', 'a1c'],
      phoneticVariants: ['اتش بي ايه ون سي'],
      category: 'lab',
    ),
  ];

  /// استخراج المصطلحات القياسية المطابقة من النص دون تعديل النص الأصلي
  static List<MedicalDictionaryEntry> matchEntries(String query) {
    final norm = ArabicNormalizer.normalizeForSearch(query);
    if (norm.isEmpty) return const [];
    final hits = <MedicalDictionaryEntry>[];
    for (final entry in entries) {
      if (_matchesEntry(norm, entry)) {
        hits.add(entry);
      }
    }
    return hits;
  }

  static bool _matchesEntry(String normQuery, MedicalDictionaryEntry entry) {
    final allForms = <String>[
      entry.canonicalEn,
      entry.canonicalAr,
      ...entry.synonyms,
      ...entry.phoneticVariants,
    ];
    for (final form in allForms) {
      final nf = ArabicNormalizer.normalizeForSearch(form);
      if (nf.isEmpty) continue;
      if (nf.length <= 3) {
        // Short acronyms/codes require strict token boundaries
        if (RegExp('(?:^|\\s)${RegExp.escape(nf)}(?:\\s|\$)').hasMatch(normQuery)) {
          return true;
        }
      } else if (normQuery.contains(nf)) {
        return true;
      }
    }
    return false;
  }

  /// توسيع الاستعلام للبحث الهجين مع الإبقاء على نص المستخدم الأصلي في المقدمة
  static String expandQueryForSearch(String query) {
    final matched = matchEntries(query);
    if (matched.isEmpty) return query;
    final norm = ArabicNormalizer.normalizeForSearch(query);
    final additions = <String>{};
    for (final e in matched.take(3)) {
      final arNorm = ArabicNormalizer.normalizeForSearch(e.canonicalAr);
      final enNorm = ArabicNormalizer.normalizeForSearch(e.canonicalEn);
      if (!norm.contains(arNorm)) additions.add(e.canonicalAr);
      if (!norm.contains(enNorm)) additions.add(e.canonicalEn);
    }
    if (additions.isEmpty) return query;
    return '$query ${additions.join(' ')}';
  }
}
