import '../core/utils/arabic_normalizer.dart';
import 'medical_safety_layer.dart';

/// تصنيف نية السؤال الطبي (MEDIQ AI v2.4.0)
enum MedicalQueryIntent {
  definition,
  causes,
  symptoms,
  management,
  prevention,
  generalTreatment,
  medications,
  labInterpretation,
  comparison,
  firstAid,
  emergency,
  general,
}

/// المجال / الموضوع الطبي الرئيسي للسؤال (Topic Domain)
enum MedicalTopicDomain {
  hypertension,
  hypotension,
  diabetes,
  hypoglycemia,
  diarrhea,
  gastritis,
  headache,
  anemia,
  kidney,
  fever,
  hairLoss,
  allergyAsthma,
  cardiology,
  respiratory,
  neurology,
  dermatology,
  medications,
  labs,
  firstAid,
  pregnancyPediatrics,
  general,
}

class MedicalIntentClassification {
  final MedicalQueryIntent primaryIntent;
  final Set<MedicalQueryIntent> secondaryIntents;
  final MedicalTopicDomain topicDomain;
  final String canonicalTopicAr;
  final String canonicalTopicEn;
  final Set<String> extractedEntities;
  final Set<MedicalTopicDomain> detectedDomains;
  final double confidence;
  final bool isAmbiguous;
  final bool isEmergency;

  const MedicalIntentClassification({
    required this.primaryIntent,
    this.secondaryIntents = const {},
    required this.topicDomain,
    required this.canonicalTopicAr,
    required this.canonicalTopicEn,
    this.extractedEntities = const {},
    this.detectedDomains = const {},
    required this.confidence,
    this.isAmbiguous = false,
    this.isEmergency = false,
  });

  bool get isMultiDisease => detectedDomains.length >= 2;
}

class _DomainRule {
  final MedicalTopicDomain domain;
  final String canonicalAr;
  final String canonicalEn;
  final List<String> strongTerms;
  final List<String> supportTerms;

  const _DomainRule({
    required this.domain,
    required this.canonicalAr,
    required this.canonicalEn,
    required this.strongTerms,
    this.supportTerms = const [],
  });
}

/// مصنّف نية وموضوع السؤال الطبي متعدد اللغات واللهجات (MEDIQ AI v2.4.0)
/// يجمع بين القواعد الطبية المحلية، تطبيع اللهجات العربية (بما فيها اليمنية)،
/// تصحيح الأخطاء الإملائية الشائعة، وحساب التشابه الدلالي للمفردات.
class MedicalIntentClassifier {
  MedicalIntentClassifier._();

  /// تصحيح الأخطاء الإملائية واللهجات العربية الشائعة قبل التصنيف
  static final Map<String, String> _typoAndDialectMap = {
    'ظغط': 'ضغط',
    'الظغط': 'الضغط',
    'ضغطي طالع': 'ارتفاع ضغط الدم',
    'ضغطي مرتفع': 'ارتفاع ضغط الدم',
    'ضغطي عالي': 'ارتفاع ضغط الدم',
    'ضغطي نازل': 'انخفاض ضغط الدم',
    'ضغطي هابط': 'انخفاض ضغط الدم',
    'ضغطي واطي': 'انخفاض ضغط الدم',
    'اسحال': 'اسهال',
    'الاسحال': 'الاسهال',
    'بطني يمشيني': 'اسهال',
    'بطني تمشيني': 'اسهال',
    'مغص واسهال': 'اسهال',
    'سحري': 'سكري',
    'السكر نازل': 'انخفاض السكر',
    'سكري هابط': 'انخفاض السكر',
    'هبوط السكر': 'انخفاض السكر',
    'فقر الظم': 'فقر الدم',
    'فقر دم': 'فقر الدم',
    'انيميا': 'فقر الدم',
    'كرياتنين': 'كرياتينين',
    'كرياتين': 'كرياتينين',
    'صخونه': 'ارتفاع الحراره',
    'سخونه': 'ارتفاع الحراره',
    'حمي': 'ارتفاع الحراره',
    'حراره': 'ارتفاع الحراره',
    'راسي يوجعني': 'صداع',
    'وجع راس': 'صداع',
    'شقيقه': 'صداع',
    'تساقط شعر': 'تساقط الشعر',
    'شعري يتساقط': 'تساقط الشعر',
    'الم الكلي': 'الم الكلى',
    'وجع الكلي': 'الم الكلى',
    'الم في الكلي': 'الم الكلى',
    'التهاب معده': 'التهاب المعده',
    'حرقان معده': 'التهاب المعده',
    'قرحه معده': 'التهاب المعده',
    'كتمه': 'الربو',
    'ضيق نفس': 'ضيق التنفس',
    'حساسيه صدر': 'الحساسيه والربو',
    'hypertention': 'hypertension',
    'diarhea': 'diarrhea',
    'diarrhoea': 'diarrhea',
    'diabetis': 'diabetes',
    'creatinin': 'creatinine',
    'headach': 'headache',
    'anaemia': 'anemia',
  };

  static const List<_DomainRule> _domainRules = [
    _DomainRule(
      domain: MedicalTopicDomain.hypertension,
      canonicalAr: 'ارتفاع ضغط الدم',
      canonicalEn: 'Hypertension',
      strongTerms: [
        'ارتفاع ضغط الدم',
        'ارتفاع الضغط',
        'ضغط الدم المرتفع',
        'ضغط الدم',
        'الضغط المرتفع',
        'فرط ضغط الدم',
        'ضغطي مرتفع',
        'ضغطي طالع',
        'hypertension',
        'high blood pressure',
        'blood pressure',
      ],
      supportTerms: [
        'انقباضي',
        'انبساطي',
        'ضغط',
        'dash',
        'املوديبين',
        'amlodipine',
        'لوزارتان',
        'losartan',
        'هيدروكلوروثيازيد',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.hypotension,
      canonicalAr: 'انخفاض ضغط الدم',
      canonicalEn: 'Hypotension',
      strongTerms: [
        'انخفاض ضغط الدم',
        'هبوط ضغط الدم',
        'هبوط الضغط',
        'انخفاض الضغط',
        'ضغط منخفض',
        'hypotension',
        'low blood pressure',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.diarrhea,
      canonicalAr: 'الإسهال',
      canonicalEn: 'Diarrhea',
      strongTerms: [
        'اسهال',
        'الاسهال',
        'اسهال مائي',
        'كوليرا',
        'الكوليرا',
        'diarrhea',
        'cholera',
        'watery stool',
        'loose stool',
      ],
      supportTerms: [
        'محلول الارواء',
        'ors',
        'لوبيراميد',
        'loperamide',
        'جفاف',
        'تبرز متكرر',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.hypoglycemia,
      canonicalAr: 'انخفاض سكر الدم',
      canonicalEn: 'Hypoglycemia',
      strongTerms: [
        'انخفاض السكر',
        'انخفاض سكر الدم',
        'هبوط السكر',
        'هبوط سكر الدم',
        'نقص السكر',
        'hypoglycemia',
        'low blood sugar',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.diabetes,
      canonicalAr: 'داء السكري',
      canonicalEn: 'Diabetes Mellitus',
      strongTerms: [
        'السكري',
        'سكري',
        'مرض السكر',
        'داء السكري',
        'السكر النوع الاول',
        'السكر النوع الثاني',
        'ارتفاع السكر',
        'سكر الدم',
        'diabetes',
        'hyperglycemia',
        'hba1c',
      ],
      supportTerms: [
        'انسولين',
        'ميتفورمين',
        'جلوكوفاج',
        'تراكمي',
        'insulin',
        'metformin',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.headache,
      canonicalAr: 'الصداع',
      canonicalEn: 'Headache',
      strongTerms: [
        'صداع',
        'الصداع',
        'صداع نصفي',
        'الشقيقه',
        'الم الراس',
        'وجع الراس',
        'headache',
        'migraine',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.anemia,
      canonicalAr: 'فقر الدم',
      canonicalEn: 'Anemia',
      strongTerms: [
        'فقر الدم',
        'الانيميا',
        'انيميا',
        'نقص الحديد',
        'نقص الهيموجلوبين',
        'anemia',
        'iron deficiency',
        'hemoglobin',
        'ferritin',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.kidney,
      canonicalAr: 'الكلى ووظائفها',
      canonicalEn: 'Kidney & Renal Function',
      strongTerms: [
        'الم الكلى',
        'الم الكلي',
        'الكلى',
        'الكلي',
        'وظائف الكلى',
        'وظائف الكلي',
        'كرياتينين',
        'الكرياتينين',
        'حصى الكلى',
        'حصوات الكلى',
        'التهاب المسالك',
        'kidney',
        'renal',
        'creatinine',
        'egfr',
        'urea',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.fever,
      canonicalAr: 'ارتفاع الحرارة والحمى',
      canonicalEn: 'Fever',
      strongTerms: [
        'ارتفاع الحراره',
        'ارتفاع درجه الحراره',
        'الحمى',
        'الحمي',
        'حمى',
        'سخونه',
        'حراره مرتفعه',
        'fever',
        'high temperature',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.hairLoss,
      canonicalAr: 'تساقط الشعر',
      canonicalEn: 'Hair Loss',
      strongTerms: [
        'تساقط الشعر',
        'سقوط الشعر',
        'الصلع',
        'الثعلبه',
        'hair loss',
        'alopecia',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.gastritis,
      canonicalAr: 'التهاب المعدة',
      canonicalEn: 'Gastritis & GERD',
      strongTerms: [
        'التهاب المعده',
        'قرحه المعده',
        'جرثومه المعده',
        'ارتجاع المريء',
        'حموضه المعده',
        'الم المعده',
        'gastritis',
        'peptic ulcer',
        'gerd',
        'h pylori',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.allergyAsthma,
      canonicalAr: 'الحساسية والربو',
      canonicalEn: 'Allergy & Asthma',
      strongTerms: [
        'الحساسيه والربو',
        'الربو',
        'ربو',
        'حساسيه الصدر',
        'حساسيه الانف',
        'الحساسيه',
        'asthma',
        'allergy',
        'allergic rhinitis',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.cardiology,
      canonicalAr: 'القلب والأوعية الدموية',
      canonicalEn: 'Cardiology',
      strongTerms: [
        'الم الصدر',
        'ذبحه صدريه',
        'نوبه قلبيه',
        'خفقان',
        'تسرع القلب',
        'الكوليسترول',
        'chest pain',
        'heart attack',
        'palpitations',
        'cholesterol',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.respiratory,
      canonicalAr: 'الجهاز التنفسي',
      canonicalEn: 'Respiratory',
      strongTerms: [
        'التهاب رئوي',
        'السعال',
        'كحه',
        'التهاب الشعب',
        'ضيق التنفس',
        'pneumonia',
        'cough',
        'bronchitis',
        'shortness of breath',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.neurology,
      canonicalAr: 'الأعصاب',
      canonicalEn: 'Neurology',
      strongTerms: [
        'الصرع',
        'التشنجات',
        'سكته دماغيه',
        'تنميل',
        'دوار',
        'دوخه',
        'epilepsy',
        'seizure',
        'stroke',
        'vertigo',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.dermatology,
      canonicalAr: 'الأمراض الجلدية',
      canonicalEn: 'Dermatology',
      strongTerms: [
        'اكزيما',
        'صدفيه',
        'طفح جلدي',
        'حب الشباب',
        'فطريات الجلد',
        'eczema',
        'psoriasis',
        'skin rash',
        'acne',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.medications,
      canonicalAr: 'الأدوية والتداخلات',
      canonicalEn: 'Medications & Interactions',
      strongTerms: [
        'تداخل دوائي',
        'تعارض الادويه',
        'الاثار الجانبيه للدواء',
        'باراسيتامول',
        'ايبوبروفين',
        'اموكسيسيلين',
        'اسبرين',
        'drug interaction',
        'paracetamol',
        'ibuprofen',
        'amoxicillin',
        'aspirin',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.labs,
      canonicalAr: 'التحاليل الطبية',
      canonicalEn: 'Laboratory Tests',
      strongTerms: [
        'تحليل دم',
        'صوره دم',
        'cbc',
        'tsh',
        'فيتامين د',
        'وظائف الكبد',
        'alt',
        'ast',
        'vitamin d',
        'blood test',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.firstAid,
      canonicalAr: 'الإسعافات الأولية',
      canonicalEn: 'First Aid',
      strongTerms: [
        'اسعاف اولي',
        'الاسعافات الاوليه',
        'حروق',
        'نزيف',
        'اختناق',
        'اغماء',
        'انعااش قلبي',
        'first aid',
        'burn',
        'choking',
        'bleeding',
        'cpr',
      ],
    ),
    _DomainRule(
      domain: MedicalTopicDomain.pregnancyPediatrics,
      canonicalAr: 'الحمل والأطفال',
      canonicalEn: 'Pregnancy & Pediatrics',
      strongTerms: [
        'تسمم الحمل',
        'حامل',
        'الحمل',
        'رضيع',
        'preeclampsia',
        'pregnancy',
      ],
    ),
  ];

  /// تطبيع السؤال وتصحيح اللهجات والأخطاء الإملائية الشائعة
  static String normalizeQueryForClassification(String query) {
    var norm = ArabicNormalizer.normalizeForSearch(query);
    _typoAndDialectMap.forEach((wrong, right) {
      final normWrong = ArabicNormalizer.normalizeForSearch(wrong);
      final normRight = ArabicNormalizer.normalizeForSearch(right);
      if (normWrong.isNotEmpty && norm.contains(normWrong)) {
        norm = norm.replaceAll(normWrong, normRight);
      }
    });
    return norm.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// تصنيف شامل للسؤال الطبي: الموضوع، النية، الكيانات، الطوارئ، والغموض
  static MedicalIntentClassification classify(String query) {
    final norm = normalizeQueryForClassification(query);
    final risk = MedicalSafetyLayer.evaluateClinicalRisk(query);
    final isEmergency = risk.level == ClinicalRiskLevel.level4EmergencyImmediate;

    // 1. Detect intents
    final intents = <MedicalQueryIntent>{};
    if (isEmergency) {
      intents.add(MedicalQueryIntent.emergency);
    }
    if (RegExp(r'(?:ما الفرق|الفرق بين|مقارنه|قارن|difference between|compare|versus|\bvs\b)', caseSensitive: false).hasMatch(norm)) {
      intents.add(MedicalQueryIntent.comparison);
    }
    if (RegExp(r'(?:اسعاف|اسعافات اوليه|طوارئ|اختناق|نزيف|حرق|first aid|cpr|choking)', caseSensitive: false).hasMatch(norm)) {
      intents.add(MedicalQueryIntent.firstAid);
    }
    if (RegExp(r'(?:تحليل|فحص|قراءه|قراءه|نسبه|مستوي|مستوى|كرياتينين|هيموجلوبين|تراكمي|ماذا يعني ارتفاع|ماذا يعني انخفاض|lab|test result|creatinine|hba1c|cbc|tsh)', caseSensitive: false).hasMatch(norm)) {
      intents.add(MedicalQueryIntent.labInterpretation);
    }
    if (RegExp(r'(?:كيف اتعامل|التعامل مع|التحكم في|اداره|كيف اخفض|كيف ارفع|نصائح ل|how to manage|how to deal|how to control|management)', caseSensitive: false).hasMatch(norm)) {
      intents.add(MedicalQueryIntent.management);
    }
    if (RegExp(r'(?:اسباب|ما سبب|لماذا يحدث|ليش يصير|causes|why does|reason for)', caseSensitive: false).hasMatch(norm)) {
      intents.add(MedicalQueryIntent.causes);
    }
    if (RegExp(r'(?:اعراض|علامات|مؤشرات|symptoms|signs of)', caseSensitive: false).hasMatch(norm)) {
      intents.add(MedicalQueryIntent.symptoms);
    }
    if (RegExp(r'(?:وقايه|الوقايه|كيف اقي|تجنب|منع حدوث|prevent|prevention|avoid)', caseSensitive: false).hasMatch(norm)) {
      intents.add(MedicalQueryIntent.prevention);
    }
    if (RegExp(r'(?:كيف اعالج|علاج|العلاج|يعالج|treat|treatment|cure|remedy)', caseSensitive: false).hasMatch(norm)) {
      intents.add(MedicalQueryIntent.generalTreatment);
    }
    if (RegExp(r'(?:دواء|ادويه|حبوب|مضاد|جرعه|تداخل|تعارض|اثار جانبيه|medication|drug|medicine|pill|dose|interaction|side effect)', caseSensitive: false).hasMatch(norm)) {
      intents.add(MedicalQueryIntent.medications);
    }
    if (RegExp(r'(?:ما هو|ما هي|ماهو|ماهي|عرف|تعريف|ماذا يقصد|what is|what are|define)', caseSensitive: false).hasMatch(norm)) {
      intents.add(MedicalQueryIntent.definition);
    }

    // Priority ordering for primary intent
    MedicalQueryIntent primaryIntent = MedicalQueryIntent.general;
    const priorityOrder = [
      MedicalQueryIntent.emergency,
      MedicalQueryIntent.comparison,
      MedicalQueryIntent.firstAid,
      MedicalQueryIntent.labInterpretation,
      MedicalQueryIntent.management,
      MedicalQueryIntent.causes,
      MedicalQueryIntent.symptoms,
      MedicalQueryIntent.prevention,
      MedicalQueryIntent.medications,
      MedicalQueryIntent.generalTreatment,
      MedicalQueryIntent.definition,
    ];
    for (final p in priorityOrder) {
      if (intents.contains(p)) {
        primaryIntent = p;
        break;
      }
    }

    // 2. Score medical topic domains
    final domainScores = <MedicalTopicDomain, double>{};
    final matchedEntities = <String>{};
    final ruleByDomain = <MedicalTopicDomain, _DomainRule>{};

    for (final rule in _domainRules) {
      ruleByDomain[rule.domain] = rule;
      double score = 0.0;
      for (final term in rule.strongTerms) {
        final nt = ArabicNormalizer.normalizeForSearch(term);
        if (nt.isNotEmpty && norm.contains(nt)) {
          score += nt.split(' ').length >= 2 ? 3.5 : 2.2;
          matchedEntities.add(term);
        }
      }
      for (final term in rule.supportTerms) {
        final nt = ArabicNormalizer.normalizeForSearch(term);
        if (nt.isNotEmpty && norm.contains(nt)) {
          score += 1.0;
          matchedEntities.add(term);
        }
      }
      if (score > 0) {
        domainScores[rule.domain] = score;
      }
    }

    // Disambiguate hypotension vs hypertension explicitly
    if (domainScores.containsKey(MedicalTopicDomain.hypotension) &&
        (norm.contains('انخفاض ضغط') || norm.contains('هبوط الضغط') || norm.contains('hypotension') || norm.contains('low blood pressure'))) {
      domainScores.remove(MedicalTopicDomain.hypertension);
    }

    // Disambiguate hypoglycemia vs diabetes explicitly
    if (domainScores.containsKey(MedicalTopicDomain.hypoglycemia) &&
        (norm.contains('انخفاض السكر') || norm.contains('هبوط السكر') || norm.contains('hypoglycemia') || norm.contains('low blood sugar'))) {
      domainScores[MedicalTopicDomain.hypoglycemia] = (domainScores[MedicalTopicDomain.hypoglycemia] ?? 0) + 3.0;
    }

    MedicalTopicDomain bestDomain = MedicalTopicDomain.general;
    double bestScore = 0.0;
    domainScores.forEach((domain, score) {
      if (score > bestScore) {
        bestScore = score;
        bestDomain = domain;
      }
    });

    final detectedDomains = domainScores.entries
        .where((e) => e.value >= 2.0)
        .map((e) => e.key)
        .toSet();

    final bestRule = ruleByDomain[bestDomain];
    final canonicalAr = bestRule?.canonicalAr ?? 'سؤال طبي عام';
    final canonicalEn = bestRule?.canonicalEn ?? 'General Medical Query';

    // Detect genuinely ambiguous queries (very short / generic without medical entity and not emergency)
    final words = norm.split(' ').where((w) => w.length >= 2).toList();
    final isAmbiguous = !isEmergency &&
        bestDomain == MedicalTopicDomain.general &&
        matchedEntities.isEmpty &&
        (words.length <= 4 ||
            RegExp(r'^(?:عندي الم|احس بتعب|تعبان|مريض|الدواء ما نفع|ما العمل|ماذا افعل|i feel sick|i have pain)$')
                .hasMatch(norm));

    final confidence = bestScore >= 3.5
        ? 0.95
        : (bestScore >= 2.0 ? 0.85 : (bestScore > 0 ? 0.65 : 0.30));

    return MedicalIntentClassification(
      primaryIntent: primaryIntent,
      secondaryIntents: intents.where((i) => i != primaryIntent).toSet(),
      topicDomain: bestDomain,
      canonicalTopicAr: canonicalAr,
      canonicalTopicEn: canonicalEn,
      extractedEntities: matchedEntities,
      detectedDomains: detectedDomains,
      confidence: confidence,
      isAmbiguous: isAmbiguous,
      isEmergency: isEmergency,
    );
  }

  /// استنتاج المجال الطبي لمقطع مسترجع من قاعدة المعرفة لفحص توافق الموضوع
  static Set<MedicalTopicDomain> inferChunkDomains({
    required String title,
    required String englishTerm,
    required String content,
    String category = '',
  }) {
    final headerNorm = normalizeQueryForClassification('$title $englishTerm');
    final domains = <MedicalTopicDomain>{};

    for (final rule in _domainRules) {
      for (final term in rule.strongTerms) {
        final nt = ArabicNormalizer.normalizeForSearch(term);
        if (nt.isNotEmpty && headerNorm.contains(nt)) {
          domains.add(rule.domain);
          break;
        }
      }
    }

    // If header didn't match strongly, inspect first 220 chars of content
    if (domains.isEmpty) {
      final snippet = content.length > 220 ? content.substring(0, 220) : content;
      final bodyNorm = normalizeQueryForClassification(snippet);
      for (final rule in _domainRules) {
        int hits = 0;
        for (final term in rule.strongTerms) {
          final nt = ArabicNormalizer.normalizeForSearch(term);
          if (nt.isNotEmpty && bodyNorm.contains(nt)) {
            hits++;
          }
        }
        if (hits >= 1) {
          domains.add(rule.domain);
        }
      }
    }

    return domains;
  }
}
