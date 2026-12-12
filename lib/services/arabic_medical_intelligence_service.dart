import '../core/utils/arabic_normalizer.dart';

/// نتيجة تحليل وتوسيع الاستعلام الطبي العربي والإنجليزي
class ExpandedMedicalQuery {
  final String originalQuery;
  final String normalizedQuery;
  final String expandedQuery;
  final List<String> detectedDialects;
  final List<String> correctedTypos;
  final List<String> canonicalMedicalTerms;
  final List<String> englishEquivalents;

  const ExpandedMedicalQuery({
    required this.originalQuery,
    required this.normalizedQuery,
    required this.expandedQuery,
    this.detectedDialects = const [],
    this.correctedTypos = const [],
    this.canonicalMedicalTerms = const [],
    this.englishEquivalents = const [],
  });
}

/// خدمة الذكاء الطبي العربي (ArabicMedicalIntelligenceService — MEDIQ AI v4.1)
///
/// تغطي المرحلة الخامسة من خارطة التطوير:
/// - الفهم الدقيق للأسئلة العربية الفصحى والعامية (اليمنية، الخليجية، المصرية، الشامية)
/// - تصحيح الأخطاء الإملائية الشائعة عربياً وإنجليزياً دون تخمين عشوائي
/// - قاموس مرادفات طبية ثنائي اللغة (عربي ↔ إنجليزي) لتوسيع الاستعلام في Hybrid Medical RAG
/// - لا تضيف أي حقائق طبية غير موجودة في قاعدة المعرفة، بل تقتصر على توحيد المصطلحات للاسترجاع الدقيق
class ArabicMedicalIntelligenceService {
  ArabicMedicalIntelligenceService._();

  /// خريطة تصحيح الأخطاء الإملائية الشائعة (عربية وإنجليزية)
  static const Map<String, String> _commonTypos = {
    'ليد': 'لدي',
    'سدر': 'صدر',
    'السدر': 'الصدر',
    'السطر': 'الصدر',
    'مغس': 'مغص',
    'صداء': 'صداع',
    'ضغت': 'ضغط',
    'الضغت': 'الضغط',
    'ضقط': 'ضغط',
    'الضقط': 'الضغط',
    'بارسيتامول': 'باراسيتامول',
    'براسيتامول': 'باراسيتامول',
    'اموكسسلين': 'أموكسيسيلين',
    'اموكسيسلين': 'أموكسيسيلين',
    'ايبوبروفين': 'إيبوبروفين',
    'بروفين': 'إيبوبروفين',
    'ميتفورمين': 'ميتفورمين',
    'متفورمين': 'ميتفورمين',
    'انسولين': 'أنسولين',
    'انيميه': 'أنيميا',
    'الهيموجلوبين': 'هيموجلوبين',
    'هيموغلوبين': 'هيموجلوبين',
    'كولسترول': 'كوليسترول',
    'كلسترول': 'كوليسترول',
    'ثلاثيه': 'ثلاثية',
    'جرثومه': 'جرثومة',
    'حساسيه': 'حساسية',
    'التهاب المسالك': 'التهاب المسالك البولية',
    'diabetis': 'diabetes',
    'diabtes': 'diabetes',
    'hypertention': 'hypertension',
    'hipertension': 'hypertension',
    'paracetmol': 'paracetamol',
    'amoxicilin': 'amoxicillin',
    'ibuprofin': 'ibuprofen',
    'pnumonia': 'pneumonia',
    'diarhea': 'diarrhea',
    'diarrhoea': 'diarrhea',
    'anemia': 'anemia',
    'anaemia': 'anemia',
    'cholesterol': 'cholesterol',
    'cholestrol': 'cholesterol',
  };

  /// خريطة اللهجات العربية الطبية (اليمنية، الخليجية، المصرية، الشامية) → الفصحى السريرية
  static const Map<String, String> _dialectToClinicalAr = {
    // لهجة يمنية وخليجية
    'بطني يمشيني': 'إسهال',
    'بطني يمشي': 'إسهال',
    'طراش': 'قيء غثيان',
    'طرش': 'قيء غثيان',
    'تطريش': 'قيء غثيان',
    'استفراغ': 'قيء غثيان',
    'بوصفار': 'يرقان ارتفاع البيليروبين',
    'صفار العين': 'يرقان ارتفاع البيليروبين',
    'صفار الجلد': 'يرقان ارتفاع البيليروبين',
    'المكرفس': 'حمى شيكونغونيا آلام المفاصل',
    'المكرفص': 'حمى شيكونغونيا آلام المفاصل',
    'ابو الوجيه': 'شلل العصب السابع بيل',
    'خشمي مسدود': 'احتقان الأنف التهاب الجيوب',
    'خشمي ينزف': 'رعاف نزيف الأنف',
    'خشمي': 'أنفي',
    'وجع في السطر': 'ألم الصدر',
    'الم في السطر': 'ألم الصدر',
    'نغزه في الصدر': 'ألم الصدر',
    'نغزه بالصدر': 'ألم الصدر',
    'كتمه في الصدر': 'ضيق التنفس الربو',
    'كتمه': 'ضيق التنفس الربو',
    'ضيق نفس': 'ضيق التنفس',
    'لويه بطن': 'مغص ألم البطن',
    'بطني يمغصني': 'مغص ألم البطن',
    'حمو': 'حموضة ارتجاع المريء',
    'حرقان فم المعده': 'ارتجاع المريء التهاب المعدة',
    'تقطيع في البول': 'التهاب المسالك البولية',
    'تقطيع بول': 'التهاب المسالك البولية',
    'حرقان بول': 'التهاب المسالك البولية',
    'حرقان في البول': 'التهاب المسالك البولية',
    'ضغطي طالع': 'ارتفاع ضغط الدم',
    'ضغطي مرتفع': 'ارتفاع ضغط الدم',
    'ضغطي نازل': 'انخفاض ضغط الدم',
    'ضغطي هابط': 'انخفاض ضغط الدم',
    'سكر نازل': 'انخفاض سكر الدم',
    'هبوط سكر': 'انخفاض سكر الدم',
    'سكر طالع': 'ارتفاع سكر الدم السكري',
    'سخونه ورعشه': 'حمى ارتفاع الحرارة قشعريرة',
    'سخونه': 'حمى ارتفاع الحرارة',
    'كحه': 'سعال',
    'بلغم': 'سعال منتج للبلغم التهاب الشعب الهوائية',
    'كسل غده': 'قصور الغدة الدرقية',
    'نشاط غده': 'فرط نشاط الغدة الدرقية',
    // لهجة مصرية وشامية
    'صداع نصفي': 'الشقيقة الصداع النصفي',
    'راسي بتوجعني': 'صداع',
    'راسي يوجعني': 'صداع',
    'وجع راس': 'صداع',
    'بطني بتوجعني': 'ألم البطن',
    'بطني توجعني': 'ألم البطن',
    'عندي برد': 'نزلة برد زكام',
    'رشح وزكام': 'نزلة برد التهاب الجيوب الأنفية',
    'زوري بيوجعني': 'التهاب الحلق اللوزتين',
    'وجع حلق': 'التهاب الحلق اللوزتين',
    'التهاب اللوز': 'التهاب اللوزتين',
    'قلبي بيدق بسرعه': 'خفقان تسارع ضربات القلب',
    'خفقان': 'تسارع ضربات القلب خفقان',
    'دايخ': 'دوار دوخة',
    'دوخه وهبوط': 'دوخة انخفاض ضغط الدم',
    'حاسس بهبوط': 'إعياء انخفاض ضغط الدم انخفاض سكر الدم',
    'تنميل في الايد': 'خدر تنميل الأعصاب الطرفية',
    'وجع ضهر': 'ألم الظهر',
    'وجع ظهر': 'ألم الظهر',
    'هرش': 'حكة طفح جلدي حساسية',
    'حكه': 'حكة طفح جلدي حساسية',
    'امساك': 'الإمساك',
    'اسهال': 'الإسهال',
    'تلبك معوي': 'عسر الهضم التهاب المعدة',
    'قولون عصبي': 'متلازمة القولون العصبي',
    // عبارات عامية إضافية (يمنية، خليجية، مصرية، شامية)
    'بستفرغ دم': 'تقيؤ دم نزيف هضمي',
    'بطرش دم': 'تقيؤ دم نزيف هضمي',
    'بكح دم': 'سعال دموي نفث دم',
    'بزوع': 'قيء غثيان',
    'ترجيع': 'قيء غثيان',
    'صدري يعورني': 'ألم الصدر',
    'صدري يوجعني': 'ألم الصدر',
    'بطني يعورني': 'ألم البطن مغص',
    'راسي يعورني': 'صداع',
    'راسي مصدع': 'صداع',
    'مصدع': 'صداع',
    'مسخن': 'حمى ارتفاع الحرارة',
    'مزكم': 'زكام نزلة برد',
    'نهجان': 'ضيق التنفس',
    'كتمة نفس': 'ضيق التنفس',
    'ما اقدر اتنفس': 'لا أستطيع التنفس ضيق تنفس شديد',
    'زغللة': 'تشوش الرؤية',
    'نزلة معوية': 'التهاب المعدة والأمعاء إسهال وقيء',
    'رعشة وبرد': 'قشعريرة حمى',
  };

  /// قاموس مرادفات طبية ثنائي اللغة (عربي ↔ إنجليزي واختصارات سريرية)
  static const Map<String, List<String>> _medicalSynonyms = {
    'ارتفاع ضغط الدم': ['hypertension', 'htn', 'high blood pressure', 'bp', 'ضغط الدم المرتفع'],
    'انخفاض ضغط الدم': ['hypotension', 'low blood pressure', 'هبوط الضغط'],
    'السكري': ['diabetes', 'dm', 'blood sugar', 'glucose', 'hba1c', 'السكر التراكمي', 'ارتفاع السكر'],
    'انخفاض سكر الدم': ['hypoglycemia', 'low blood sugar', 'هبوط السكر'],
    'فقر الدم': ['anemia', 'hemoglobin', 'hb', 'ferritin', 'الأنيميا', 'نقص الحديد'],
    'الربو': ['asthma', 'bronchial asthma', 'wheezing', 'حساسية الصدر', 'ضيق التنفس'],
    'التهاب المسالك البولية': ['uti', 'urinary tract infection', 'dysuria', 'التهاب البول'],
    'ارتجاع المريء': ['gerd', 'acid reflux', 'heartburn', 'الحموضة', 'حرقان المعدة'],
    'جرثومة المعدة': ['h pylori', 'helicobacter pylori', 'الملوية البوابية'],
    'قصور الغدة الدرقية': ['hypothyroidism', 'tsh', 'كسل الغدة الدرقية'],
    'فرط نشاط الغدة الدرقية': ['hyperthyroidism', 'tsh', 't3', 't4', 'نشاط الغدة الدرقية'],
    'الصداع النصفي': ['migraine', 'الشقيقة'],
    'التهاب رئوي': ['pneumonia', 'ذات الرئة'],
    'التهاب الكبد': ['hepatitis', 'alt', 'ast', 'bilirubin'],
    'الفشل الكلوي': ['renal failure', 'ckd', 'creatinine', 'egfr', 'قصور الكلى'],
    'تعداد الدم الكامل': ['cbc', 'complete blood count', 'wbc', 'rbc', 'platelets', 'hct', 'mcv'],
    'باراسيتامول': ['paracetamol', 'acetaminophen', 'panadol', 'بنادول', 'أدول'],
    'إيبوبروفين': ['ibuprofen', 'brufen', 'advil', 'بروفين', 'nsaid'],
    'أموكسيسيلين': ['amoxicillin', 'augmentin', 'أوجمنتين', 'كلافوكس'],
    'ميتفورمين': ['metformin', 'glucophage', 'جلوكوفاج', 'منظم السكر'],
    'أسبرين': ['aspirin', 'acetylsalicylic acid', 'أسبيرين'],
    'أملوديبين': ['amlodipine', 'norvasc', 'دواء ضغط'],
    'أوميبرازول': ['omeprazole', 'ppi', 'دواء حموضة'],
    'حمى الضنك': ['dengue', 'dengue fever', 'الضنك'],
    'الملاريا': ['malaria', 'ملاريا'],
    'الكوليرا': ['cholera', 'كوليرا', 'إسهال مائي حاد'],
  };

  /// اختصارات طبية إنجليزية شائعة → التوسيع العربي والإنجليزي
  static const Map<String, String> _englishAbbreviations = {
    'htn': 'hypertension ارتفاع ضغط الدم',
    'dm': 'diabetes mellitus السكري',
    'uti': 'urinary tract infection التهاب المسالك البولية',
    'gerd': 'acid reflux ارتجاع المريء الحموضة',
    'cbc': 'complete blood count تعداد الدم الكامل',
    'hba1c': 'glycated hemoglobin السكر التراكمي',
    'tsh': 'thyroid stimulating hormone الغدة الدرقية',
    'bp': 'blood pressure ضغط الدم',
    'sob': 'shortness of breath ضيق التنفس',
    'uri': 'upper respiratory infection التهاب الجهاز التنفسي العلوي',
    'nsaid': 'anti-inflammatory مضاد التهاب غير ستيرويدي إيبوبروفين',
    'ppi': 'proton pump inhibitor أوميبرازول حموضة المعدة',
    'ckd': 'chronic kidney disease مرض الكلى المزمن',
    'mi': 'myocardial infarction جلطة قلبية ألم الصدر',
    'ors': 'oral rehydration salts محلول معالجة الجفاف',
  };

  /// تحليل وتطبيع وتوسيع الاستعلام الطبي (فصحى + عامية + إنجليزي + أخطاء إملائية)
  static ExpandedMedicalQuery analyzeAndExpand(String rawQuery) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) {
      return const ExpandedMedicalQuery(
        originalQuery: '',
        normalizedQuery: '',
        expandedQuery: '',
      );
    }

    var working = ArabicNormalizer.normalizeForSearch(trimmed);
    final detectedDialects = <String>[];
    final correctedTypos = <String>[];
    final canonicalTerms = <String>{};
    final englishEquivs = <String>{};

    // 1. تصحيح الأخطاء الإملائية الشائعة على مستوى الكلمة
    final tokens = working.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final fixedTokens = <String>[];
    for (final tok in tokens) {
      final direct = _commonTypos[tok];
      if (direct != null) {
        correctedTypos.add('$tok → $direct');
        fixedTokens.add(ArabicNormalizer.normalizeForSearch(direct));
      } else if (tok.length >= 4 &&
          (tok.startsWith('و') || tok.startsWith('ب') || tok.startsWith('ل')) &&
          _commonTypos.containsKey(tok.substring(1))) {
        final prefix = tok.substring(0, 1);
        final stemReplacement = _commonTypos[tok.substring(1)]!;
        correctedTypos.add('$tok → $prefix$stemReplacement');
        fixedTokens.add('$prefix${ArabicNormalizer.normalizeForSearch(stemReplacement)}');
      } else {
        fixedTokens.add(tok);
      }
    }
    working = fixedTokens.join(' ');

    // 2. توسيع الاختصارات الإنجليزية الشائعة
    for (final tok in fixedTokens) {
      final abbr = _englishAbbreviations[tok.toLowerCase()];
      if (abbr != null) {
        canonicalTerms.add(abbr);
        englishEquivs.add(tok.toUpperCase());
      }
    }

    // 3. تحويل العبارات العامية إلى مصطلحات سريرية فصحى
    final sortedDialects = _dialectToClinicalAr.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final dialectPhrase in sortedDialects) {
      final normDialect = ArabicNormalizer.normalizeForSearch(dialectPhrase);
      if (working.contains(normDialect)) {
        final clinical = _dialectToClinicalAr[dialectPhrase]!;
        detectedDialects.add('$dialectPhrase → $clinical');
        canonicalTerms.add(clinical);
        working = working.replaceAll(normDialect, ArabicNormalizer.normalizeForSearch(clinical));
      }
    }

    // 4. توسيع المرادفات الطبية الثنائية (عربي ↔ إنجليزي)
    for (final entry in _medicalSynonyms.entries) {
      final normCanon = ArabicNormalizer.normalizeForSearch(entry.key);
      bool matched = working.contains(normCanon);
      if (!matched) {
        for (final syn in entry.value) {
          final normSyn = ArabicNormalizer.normalizeForSearch(syn);
          if (normSyn.length >= 2 && working.contains(normSyn)) {
            matched = true;
            break;
          }
        }
      }
      if (matched) {
        canonicalTerms.add(entry.key);
        for (final syn in entry.value) {
          if (RegExp(r'^[a-zA-Z0-9\s\-]+$').hasMatch(syn)) {
            englishEquivs.add(syn);
          }
        }
      }
    }

    // 5. بناء الاستعلام الموسّع للبحث الهجين (بدون تكرار مفرط)
    final expansionParts = <String>[working];
    for (final c in canonicalTerms.take(3)) {
      final nc = ArabicNormalizer.normalizeForSearch(c);
      if (!working.contains(nc)) {
        expansionParts.add(nc);
      }
    }
    for (final en in englishEquivs.take(2)) {
      final nen = en.toLowerCase();
      if (!working.contains(nen)) {
        expansionParts.add(nen);
      }
    }

    return ExpandedMedicalQuery(
      originalQuery: trimmed,
      normalizedQuery: working,
      expandedQuery: expansionParts.join(' ').trim(),
      detectedDialects: detectedDialects,
      correctedTypos: correctedTypos,
      canonicalMedicalTerms: canonicalTerms.toList(growable: false),
      englishEquivalents: englishEquivs.toList(growable: false),
    );
  }

  /// اختصار سريع لإرجاع النص الموحّد والمصحّح لاستخدامه داخل محرك البحث
  static String normalizeClinicalQuery(String query) {
    return analyzeAndExpand(query).expandedQuery;
  }
}
