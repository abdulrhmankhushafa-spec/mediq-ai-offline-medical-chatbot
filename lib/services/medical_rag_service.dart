import 'dart:collection';
import 'dart:io';
import 'package:flutter/material.dart';
import '../core/l10n/app_strings.dart';
import '../core/utils/arabic_normalizer.dart';
import '../data/database/mediq_database.dart';
import 'drug_interaction_service.dart';
import 'health_profile_service.dart';
import 'conversation_context_service.dart';
import 'evidence_verifier_service.dart';
import 'medical_answer_validator.dart';
import 'medical_conflict_resolver_service.dart';
import 'medical_intent_classifier.dart';
import 'medical_query_relevance_guard.dart';
import 'medication_management_service.dart';
import 'personal_health_profile_service.dart';
import 'hybrid_rag_engine.dart';
import 'local_llm_service.dart';
import 'medical_ocr_analyzer.dart';
import 'medical_safety_layer.dart';
import 'age_aware_medical_education_service.dart';
import 'clinical_triage_engine.dart';
import 'clinical_intelligence_orchestrator.dart';
import 'drug_safety_intelligence_service.dart';
import 'health_monitoring_service.dart';
import 'longitudinal_health_record_service.dart';
import 'medical_document_security_guard.dart';
import 'medical_memory_manager.dart';
import 'medical_response_guard.dart';
import 'model_orchestration_service.dart';
import 'offline_security_privacy_service.dart';

/// منسق الذكاء الطبي (MEDIQ AI Pipeline v1.4 — الحل النهائي للسرعة والدقة)
/// - إجابات فورية (< 50ms) وواضحة ومنطقية بأسلوب Gemini عبر محرك التركيب السريري متعدد الأعراض
/// - ذاكرة تخزين مؤقت LRU لآخر 30 إجابة (< 5ms عند التكرار)
/// - يمنع تعليق "جاري التفكير" نهائياً في وضعي «فوري» و«سريع»، ويشغّل Qwen2.5-3B فقط في وضع «مفصّل» أو للأسئلة خارج قاعدة المعرفة مع فلترة كاملة للحروف الصينية
class MedicalRagService {
  static final LinkedHashMap<String, Map<String, dynamic>> _answerCache =
      LinkedHashMap<String, Map<String, dynamic>>();
  static int totalQueries = 0;
  static int cacheHits = 0;
  static int get cacheHitRatePct => totalQueries == 0 ? 0 : ((cacheHits * 100) / totalQueries).round();
  static const int _maxCacheSize = 30;

  static void clearAnswerCache() {
    _answerCache.clear();
  }

  static void _putCache(String key, Map<String, dynamic> value) {
    _answerCache.remove(key);
    _answerCache[key] = Map<String, dynamic>.from(value);
    if (_answerCache.length > _maxCacheSize) {
      _answerCache.remove(_answerCache.keys.first);
    }
  }

  /// حارس طبقة التخزين المؤقت الثالثة (Tier-3 Safe Cache Guard — MEDIQ AI v2.1)
  /// يمنع استخدام إجابة مخزنة مؤقتاً في أي سؤال يتضمن حالة مريض أو أعراضاً شخصية أو أدوية أو أرقام تحاليل أو طوارئ.
  static bool isSafeForStaticEducationalCache(String query) {
    final risk = MedicalSafetyLayer.evaluateClinicalRisk(query);
    if (risk.level != ClinicalRiskLevel.level1GeneralInfo) return false;
    final norm = _normAr(query);
    final personalOrClinicalStateRx = RegExp(
      r'(?:اعاني|عندي|اشعر|احس|يوجعني|اخذت|اتناول|جرعتي|دوائي|نتيجتي|تحليلي|حامل|طفلي|ابني|والدي|والدتي|عمري|\b\d{2,3}\s*/\s*\d{2,3}\b|\bi\s+(?:have|feel|take|am)\b|\bmy\s+(?:lab|test|blood|sugar|pressure|med)\b)',
      caseSensitive: false,
    );
    return !personalOrClinicalStateRx.hasMatch(norm);
  }

  static String _normAr(String s) {
    return HybridRagEngine.stripDiacritics(s)
        .trim()
        .toLowerCase()
        .replaceAll('؟', '')
        .replaceAll('?', '')
        .replaceAll(RegExp(r'\s+'), ' ');
  }

  /// تنظيف واختصار عنوان السجل ومنع انقلاب الأقواس الإنجليزية داخل النص العربي (RTL Bidi Fix)
  static String _cleanShortTitle(String title, {bool stripEnglishParens = true}) {
    var t = title.trim();
    t = t.replaceAll(RegExp(r'\s*-\s*(معلومات وتحذيرات السلامة|معلومات دوائية عامة|إرشادات السلامة)'), '');
    if (stripEnglishParens) {
      // Remove redundant trailing English parentheticals from Arabic headings to prevent broken RTL line wraps
      final stripped = t.replaceAll(RegExp(r'\s*\([A-Za-z0-9\s/\-.,+:&]+\)'), '').trim();
      if (stripped.isNotEmpty) return stripped;
    }
    // Wrap Latin parentheticals like (Aspirin) in LRE/PDF markers when retained
    t = t.replaceAllMapped(RegExp(r'\(([A-Za-z][^)]*)\)'), (m) => '‎(${m.group(1)})‎');
    return t.trim();
  }

  /// مصنف النوايا المتعددة (Multi-Intent Classifier): يستخرج كل ما طلبه المستخدم في سؤاله
  /// مثال: "ما هي أعراض فقر الدم وعلاجه؟" -> ['symptoms', 'treatment']
  static List<String> detectIntents(String query) {
    final q = _normAr(query);
    final intents = <String>[];

    final hasSideEffects = RegExp(
      r'((?:و|ال|وال)?اثار(?:ه|ها)?\s+(?:ال)?جانبي|(?:و|ال|وال)?اعراض(?:ه|ها)?\s+(?:ال)?جانبي|اضرار|مخاطر الدواء|\bside effects?\b|\badverse\b)',
    ).hasMatch(q);
    final hasRedFlags = RegExp(
      r'(متي اراجع|متي ازور|خطير|طوارئ|علامات الخطر|see a doctor|visit a doctor|\bemergency\b|\bred flags?\b)',
    ).hasMatch(q);

    // Strip "أعراض جانبية" and "علامات الخطر" before checking general symptoms so they don't falsely trigger symptoms
    final qForSymptoms = q
        .replaceAll(RegExp(r'(?:و|ال|وال)?اعراض(?:ه|ها)?\s+(?:ال)?جانبي[هة]?'), '')
        .replaceAll('علامات الخطر', '');

    if (RegExp(r'(فايده|فائده|فوايد|فوائد|اهميه|اهميته|وظيفه|فائدته|فائدتها|\bbenefits?\b|\bimportance\b|\bwhy do we need\b)').hasMatch(q)) {
      intents.add('benefits');
    }
    if (RegExp(r'((?:^|\s)(?:و|ال|وال)?(?:اسباب|سبب)(?:ه|ها)?(?=$|\s)|لماذا|\bcauses?\b|\bwhy\b)').hasMatch(q)) {
      intents.add('causes');
    }
    if (RegExp(r'(اعراض|علامات|\bsymptoms?\b|\bsigns?\b)').hasMatch(qForSymptoms)) {
      intents.add('symptoms');
    }
    if (RegExp(r'(فحوصات|فحص|تشخيص|كيف يشخص|تحليل|تحاليل|\bdiagnos\w*|\btests?\b|\blabs?\b|\bworkup\b)').hasMatch(q)) {
      intents.add('diagnosis');
    }
    if (RegExp(r'(علاج|يعالج|اعالج|تخفيف|تخلص|كيف اتعامل|\btreat\w*|\bcure\b|\bmanag\w*|\btherapy\b)').hasMatch(q)) {
      intents.add('treatment');
    }
    if (RegExp(r'(افضل وقت|وقت تناول|وقت لتناول|طريقه استخدام|طريقه استعمال|كيف يستخدم|كيف استعمل|كيف اتناول|قبل الاكل|بعد الاكل|جرعه|جرعته|جرعتها|كيف يوخذ|كم حبه|best time|\bdosage\b|\bdose\b|how to take|how to use|before food|after food)').hasMatch(q)) {
      intents.add('timing_dosage');
    }
    if (hasSideEffects) {
      intents.add('side_effects');
    }
    if (RegExp(r'(تداخل|تفاعل|يتعارض|تعارض|مع ادويه|\binteract\w*)').hasMatch(q)) {
      intents.add('interactions');
    }
    if (RegExp(r'((?:^|\s)(?:وال|ال|و|ل|لل)?(?:حامل|حمل|رضاع[\u0621-\u064A]*|مرضع|اطفال|طفل|رضيع)(?=$|\s)|\bpregnant\b|\bpregnancy\b|\bbreastfeed\w*|\bchild\w*|\bkids\b)').hasMatch(q)) {
      intents.add('pregnancy_kids');
    }
    if (RegExp(r'(بديل|بدايل|دواء اخر|(?:^|\s)غيره(?=$|\s)|\balternatives?\b|\bsubstitutes?\b)').hasMatch(q)) {
      intents.add('alternatives');
    }
    if (RegExp(r'(الاكل المسموح|الاكل الممنوع|كيف احسن|تحسين هذه النتايج|غذاء|طعام|نظام غذايي|مشروب|رياضه|نمط حياه|\bdiet\b|\bfoods?\b|\beat\b|\blifestyle\b|\bimprove\b)').hasMatch(q)) {
      intents.add('diet_lifestyle');
    }
    if (RegExp(r'((?:^|\s)(?:وال|ال|و)?(?:وقاي[\u0621-\u064A]*|اقي|تجنب|منع)(?=$|\s)|\bprevent\w*|\bavoid\b|\bprotect\w*)').hasMatch(q)) {
      intents.add('prevention');
    }
    if (RegExp(r'(كم يستمر|كم يدوم|مده الشفاء|متي يشفي|هل يشفي|مزمن|how long|\bduration\b|\brecovery\b|\bprognosis\b)').hasMatch(q)) {
      intents.add('duration_prognosis');
    }
    if (hasRedFlags) {
      intents.add('red_flags');
    }

    return intents.isEmpty ? ['general'] : intents;
  }

  /// توليد نصائح مخصصة بناءً على الفحوصات غير الطبيعية الفعلية في آخر صورة ممسوحة
  static String? _buildPersonalizedLabTips(List<Map<String, dynamic>> labCards, bool isEn, {bool isTests = false}) {
    final abnormal = labCards.where((c) => c['status'] == 'high' || c['status'] == 'low').toList();
    if (abnormal.isEmpty) return null;

    final sb = StringBuffer();
    sb.writeln(
      isTests
          ? (isEn ? '**Follow-Up Tests Tailored to Your Abnormal Results:**' : '**الفحوصات المكملة المخصصة لقيمك غير الطبيعية:**')
          : (isEn ? '**How to Improve Your Specific Abnormal Results:**' : '**كيف تحسّن قيم فحوصاتك غير الطبيعية تحديداً؟**'),
    );
    sb.writeln();

    for (final c in abnormal.take(5)) {
      final nameEn = (c['nameEn'] ?? '').toString().toLowerCase();
      final nameDisp = isEn ? (c['nameEn'] ?? '').toString() : '${c['nameAr']} ‎(${c['nameEn']})‎';
      final isHigh = c['status'] == 'high';
      final valStr = '${c['value']} ${c['unit'] ?? ''}'.trim();

      if (nameEn.contains('hba1c') || nameEn.contains('a1c') || nameEn.contains('fbs') || nameEn.contains('glu')) {
        sb.writeln(
          isTests
              ? (isEn
                  ? '- **$nameDisp ($valStr):** Order **HbA1c** (3-month average), **Lipid Profile**, and **Kidney Function**.'
                  : '- **$nameDisp ($valStr):** فحص **السكر التراكمي (HbA1c)** ودهون الدم ووظائف الكلى.')
              : (isEn
                  ? '- **$nameDisp ($valStr):** Cut sugary drinks and refined carbs, walk 30 minutes daily, and review diabetes control with your doctor.'
                  : '- **$nameDisp ($valStr):** تقليل السكريات والخبز الأبيض والمشروبات الغازية، والمشي 30 دقيقة يومياً مع متابعة الطبيب.'),
        );
      } else if ((!nameEn.contains('a1c') && nameEn.contains('hb')) || nameEn.contains('hemog') || nameEn.contains('mcv') || nameEn.contains('mch')) {
        sb.writeln(
          isTests
              ? (isEn
                  ? '- **$nameDisp ($valStr):** Check **Serum Ferritin**, **Iron/TIBC**, and **Vitamin B12**.'
                  : '- **$nameDisp ($valStr):** يُنصح بفحص **مخزون الحديد (Ferritin)** وفيتامين **B12** وحمض الفوليك.')
              : (isEn
                  ? '- **$nameDisp ($valStr):** Focus on iron-rich foods (red meat, liver, lentils, spinach) with Vitamin C, and avoid tea/coffee right after meals.'
                  : '- **$nameDisp ($valStr):** ركّز على الأغذية الغنية بالحديد (الكبد، اللحوم الحمراء، العدس، السبانخ) مع فيتامين C، وتجنّب الشاي والقهوة بعد الأكل مباشرة.'),
        );
      } else if (nameEn.contains('rbc') || nameEn.contains('hct')) {
        sb.writeln(
          isTests
              ? (isEn
                  ? '- **$nameDisp ($valStr):** Repeat **CBC** after good hydration and check **Oxygen Saturation / Ferritin**.'
                  : '- **$nameDisp ($valStr):** إعادة **صورة الدم (CBC)** بعد ترطيب جيد بالماء ومراجعة الطبيب لتقييم السبب.')
              : (isEn
                  ? '- **$nameDisp ($valStr):** ${isHigh ? "Drink 2.5L water daily to rule out dehydration and avoid smoking." : "Evaluate for anemia (iron/B12) with your physician."}'
                  : '- **$nameDisp ($valStr):** ${isHigh ? "الإكثار من شرب الماء (2.5 لتر يومياً) لاستبعاد الجفاف، وتجنب التدخين." : "يُنصح بتقييم مخزون الحديد وفيتامين B12 مع الطبيب."}'),
        );
      } else if (nameEn.contains('wbc') || nameEn.contains('lymph') || nameEn.contains('neut')) {
        sb.writeln(
          isTests
              ? (isEn
                  ? '- **$nameDisp ($valStr):** Check **CRP / ESR** and a **Blood Smear** (or Urinalysis/Chest exam if fever is present).'
                  : '- **$nameDisp ($valStr):** فحص مؤشر الالتهاب **CRP** و**شريحة دم** (وفحص بول أو تقييم للعدوى إذا وجدت حمى).')
              : (isEn
                  ? '- **$nameDisp ($valStr):** Usually reflects infection or inflammation; treat the root cause with your doctor and avoid random antibiotics.'
                  : '- **$nameDisp ($valStr):** يعكس غالباً عدوى أو التهاباً؛ يتحسن تلقائياً بعلاج السبب الأساسي تحت إشراف الطبيب دون مضادات عشوائية.'),
        );

      } else if (nameEn.contains('creat') || nameEn.contains('urea') || nameEn.contains('uric')) {
        sb.writeln(
          isTests
              ? (isEn
                  ? '- **$nameDisp ($valStr):** Do a **Urinalysis**, **Electrolytes (K/Na)**, and **Renal Ultrasound**.'
                  : '- **$nameDisp ($valStr):** عمل **فحص بول عام** والأملاح وسونار للكلى.')
              : (isEn
                  ? '- **$nameDisp ($valStr):** Stay well hydrated, reduce excess salt/red meat, and **avoid NSAID painkillers** (Ibuprofen/Diclofenac).'
                  : '- **$nameDisp ($valStr):** شرب كمية كافية من الماء، تقليل الملح واللحوم الحمراء، و**تجنب المسكنات (إيبوبروفين/ديكلوفيناك)** تماماً.'),
        );
      } else {
        sb.writeln(
          isTests
              ? (isEn
                  ? '- **$nameDisp ($valStr):** Repeat test in 2–4 weeks and share with your doctor for targeted correlation.'
                  : '- **$nameDisp ($valStr):** يُنصح بمناقشته مع الطبيب وإعادته بعد 2–4 أسابيع للمتابعة.')
              : (isEn
                  ? '- **$nameDisp ($valStr):** Maintain hydration, balanced diet, and follow your doctor’s tailored plan.'
                  : '- **$nameDisp ($valStr):** حافظ على شرب الماء والغذاء المتوازن وراجع الطبيب لربط القيمة بأعراضك.'),
        );
      }
    }
    return sb.toString().trim();
  }

  static bool _isGreeting(String query) {
    final q = query.trim().toLowerCase().replaceAll(RegExp(r'[!؟?.,،]'), '');
    const greetings = {
      'اهلا', 'أهلا', 'أهلاً', 'اهلين', 'مرحبا', 'مرحباً', 'السلام عليكم',
      'سلام', 'هلا', 'صباح الخير', 'مساء الخير', 'هاي', 'hi', 'hello', 'hey',
    };
    return greetings.contains(q);
  }

  /// إزالة العبارات المنفية مثل "بدون ألم صدر" أو "لا يوجد ضيق تنفس" لمنع التنبيهات الخاطئة
  static String _stripNegatedClauses(String text) {
    return text.replaceAll(
      RegExp(
        r'(?:بدون|بلا|دون|لا\s*يوجد|لا\s*اعاني\s+من|ما\s*عندي|ليس\s*لدي|عدم\s+وجود|without|no\s+)\s+[^،,.؟?!\n]{1,40}',
        caseSensitive: false,
      ),
      ' ',
    );
  }

  /// تحليل سريري منطقي للأعراض المجتمعة (Syndrome Reasoning) بأسلوب واضح ومباشر مثل Gemini
  static String? _synthesizeSyndromeIntro(String normalizedQuery, bool isEn) {
    final q = ArabicNormalizer.normalize(_stripNegatedClauses(normalizedQuery.toLowerCase()));
    final hasFever = q.contains('حمي') || q.contains('حراره') || q.contains('سخون') || q.contains('fever');
    final hasCough = q.contains('سعال') || q.contains('كح') || q.contains('cough');
    final hasChest = q.contains('صدر') || q.contains('سطر') || q.contains('chest');
    final hasAbdomen = q.contains('بطن') || q.contains('معد') || q.contains('مغص') || q.contains('abdom') || q.contains('stomach');
    final hasHeadache = q.contains('صداع') || q.contains('راس') || q.contains('headache');
    final hasSob = q.contains('ضيق تنفس') || q.contains('ضيق نفس') || q.contains('كتم') || q.contains('shortness of breath');
    final hasVomit = q.contains('قيء') || q.contains('غثيان') || q.contains('استفراغ') || q.contains('vomit');
    final hasDiarrhea = q.contains('اسهال') || q.contains('diarrhea');

    if (hasFever && hasChest && hasAbdomen) {
      return isEn
          ? '**Clinical Assessment (Fever + Chest Pain + Abdominal Pain):**\n'
              'The combination of **fever with both chest and abdominal pain** requires prompt medical evaluation to rule out serious causes such as:\n'
              '- **Lower lobe pneumonia** (can present with fever, chest pain, and referred upper abdominal pain).\n'
              '- **Acute cholecystitis or biliary/liver infection** (fever with upper abdominal pain radiating to the chest/shoulder).\n'
              '- **Pericarditis or cardiac/gastrointestinal inflammation** requiring ECG and physical exam.\n\n'
              '🚨 **Priority Advice:** Because chest pain is present alongside fever and abdominal pain, **seek urgent medical evaluation today** (do not rely on home remedies alone).'
          : '**التقييم السريري المبدئي (حمى + ألم صدر + ألم بطن):**\n'
              'اجتماع **الحمى مع ألم الصدر وألم البطن** في وقت واحد يُعدّ حالة تستدعي تقييماً طبياً عاجلاً لاستبعاد أسباب مهمة، أبرزها:\n'
              '- **التهاب رئوي في الفص السفلي:** قد يسبّب حمى مع ألم في الصدر وألم ممتد لأعلى البطن.\n'
              '- **التهاب المرارة الحاد أو التهاب بالقنوات الصفراوية:** يظهر بحمى مع ألم أعلى البطن قد يمتد للصدر أو الكتف.\n'
              '- **التهاب غشاء القلب أو التهاب حاد في المعدة/المريء**، ولذلك يجب تقييم ألم الصدر أولاً بتخطيط قلب (ECG) وفحص سريري.\n\n'
              '🚨 **التوصية العاجلة:** وجود ألم الصدر مع الحمى وألم البطن يتطلب **مراجعة الطبيب أو الطوارئ اليوم** وعدم الاكتفاء بالمسكنات في المنزل.';
    }

    final hasCold = q.contains('زكام') || q.contains('رشح') || q.contains('برد') || q.contains('انفلونزا') || q.contains('cold') || q.contains('flu');

    if (hasFever && hasChest) {
      return isEn
          ? '**Clinical Assessment (${hasCold ? "Cold + " : ""}Fever + Chest Pain):**\n'
              'The combination of **fever and chest pain**${hasCold ? " with cold/runny nose" : ""} most commonly points to a **lower respiratory infection** (such as **pneumonia** or **acute bronchitis**), where chest pain worsens with deep breaths or coughing — or less commonly **pericarditis** or a cardiac issue.\n\n'
              '**What to do now:**\n'
              '1. **Get evaluated by a doctor today** (chest auscultation + pulse oximetry, and Chest X-ray / ECG if indicated).\n'
              '2. Rest, drink warm fluids, and use **Paracetamol** for fever if no contraindication.\n'
              '3. **Go to the ER immediately** if the chest pain feels crushing/tight, spreads to the left arm/jaw/back, or comes with shortness of breath, sweating, or dizziness.'
          : '**التقييم السريري المبدئي (${hasCold ? "زكام + " : ""}حمى + ألم في الصدر):**\n'
              'اجتماع **الحمى مع ألم الصدر**${hasCold ? " مع الزكام" : ""} يشير غالباً إلى **عدوى في الجهاز التنفسي السفلي** مثل **الالتهاب الرئوي (Pneumonia)** أو **التهاب الشعب الهوائية الحاد** (حيث يزداد ألم الصدر عادةً مع النفس العميق أو السعال)، وقد يحدث أحياناً بسبب التهاب غشاء القلب أو إجهاد عضلات الصدر.\n\n'
              '**الخطوات العملية الآن:**\n'
              '1. **يُنصح بمراجعة الطبيب اليوم** للاستماع للصدر وقياس الأكسجين، وعمل أشعة صدر أو تخطيط قلب (ECG) إذا لزم الأمر.\n'
              '2. الراحة والإكثار من السوائل الدافئة، ويمكن استخدام **الباراسيتامول** لخفض الحرارة وتخفيف الألم مؤقتاً.\n'
              '3. **توجّه للطوارئ فوراً** إذا كان ألم الصدر ضاغطاً أو عاصراً أو يمتد للذراع اليسرى أو الفك أو الظهر، أو صاحبه ضيق تنفس أو تعرق بارد أو دوار.';
    }

    if (hasCold && hasFever) {
      return isEn
          ? '**Clinical Assessment (Common Cold + Fever):**\n'
              'Runny nose/congestion with fever most commonly indicates **Influenza (Flu)**, **COVID-19**, or an **acute viral upper respiratory infection**.\n\n'
              '**Practical Home Care:**\n'
              '1. Rest well and drink plenty of warm fluids.\n'
              '2. Use **Paracetamol** for fever/body aches and saline nasal spray for congestion.\n'
              '3. Avoid unnecessary antibiotics unless a doctor confirms a bacterial infection.\n'
              '4. See a doctor if fever stays > 38.5°C for more than 3 days, or if chest pain or shortness of breath develops.'
          : '**التقييم السريري المبدئي (الزكام مع الحمى):**\n'
              'اجتماع **الزكام وارتفاع الحرارة** يشير غالباً إلى **الإنفلونزا الموسمية** أو **عدوى فيروسية حادة في الجهاز التنفسي العلوي**.\n\n'
              '**العناية المنزلية العملية:**\n'
              '1. الراحة التامة والإكثار من السوائل الدافئة والماء.\n'
              '2. استخدام **الباراسيتامول** لخفض الحرارة وتخفيف آلام الجسم، وبخاخ محلول ملحي للأنف لتخفيف الاحتقان.\n'
              '3. تجنّب المضادات الحيوية العشوائية لأن معظم هذه الحالات فيروسية وتتحسن خلال 5–7 أيام.\n'
              '4. راجع الطبيب إذا استمرت الحرارة فوق 38.5°م أكثر من 3 أيام أو ظهر ألم صدر أو ضيق تنفس.';
    }

    if (hasFever && hasCough) {
      return isEn
          ? '**Clinical Assessment (Fever + Cough):**\n'
              'Fever combined with cough most commonly indicates an **acute respiratory infection**:\n'
              '1. **Viral respiratory infection / Influenza / COVID-19:** Usually starts with fever, dry cough, body aches, and fatigue; improves within 5–7 days with rest and fluids.\n'
              '2. **Acute bronchitis or pneumonia:** Suspected if fever stays high (> 38.5°C) beyond 3 days, cough produces thick/colored sputum, or breathing becomes fast or painful.\n\n'
              '**Practical Home Care (if mild & no warning signs):**\n'
              '- Drink plenty of warm fluids and get adequate rest.\n'
              '- Use **Paracetamol** (appropriate dose) for fever/aches if no liver contraindication.\n'
              '- Avoid random antibiotics unless prescribed by a doctor after confirming a bacterial cause.'
          : '**التقييم السريري المبدئي (الحمى مع السعال):**\n'
              'اجتماع **الحمى والسعال** يشير غالباً إلى **عدوى في الجهاز التنفسي**، وتنقسم أبرز الاحتمالات إلى:\n'
              '1. **عدوى فيروسية (نزلة برد، إنفلونزا، أو كوفيد-19):** غالباً تبدأ بحمى وسعال جاف وإرهاق، وتتحسن خلال 5–7 أيام بالراحة والسوائل.\n'
              '2. **التهاب الشعب الهوائية أو الالتهاب الرئوي:** يُشتبه به إذا استمرت الحرارة فوق 38.5°م لأكثر من 3 أيام، أو صاحب السعال بلغم كثيف/ملوّن أو ألم بالصدر أو سرعة في التنفس.\n\n'
              '**الإرشادات العملية في المنزل (إذا كانت الأعراض خفيفة):**\n'
              '- الإكثار من السوائل الدافئة والماء والراحة التامة.\n'
              '- يمكن استخدام **الباراسيتامول** بجرعة مناسبة لخفض الحرارة (ما لم يوجد مانع طبي).\n'
              '- تجنّب تناول المضادات الحيوية عشوائياً دون فحص طبي لأن معظم الحالات فيروسية.';
    }

    if (hasChest && hasSob) {
      return isEn
          ? '🚨 **Urgent Assessment (Chest Pain + Shortness of Breath):**\n'
              'Chest pain accompanied by shortness of breath is a **high-priority warning combination** that must be evaluated immediately in the ER to rule out acute cardiac (angina/heart attack), pulmonary embolism, or severe asthma/pneumonia.'
          : '🚨 **تقييم عاجل (ألم الصدر مع ضيق التنفس):**\n'
              'اجتماع **ألم الصدر وضيق التنفس** يُعدّ من علامات الإنذار عالية الخطورة التي تستدعي **التوجه فوراً للطوارئ** لاستبعاد الجلطة القلبية أو الرئوية أو نوبة الربو/الالتهاب الرئوي الحاد.';
    }

    if (hasFever && hasAbdomen) {
      return isEn
          ? '**Clinical Assessment (Fever + Abdominal Pain):**\n'
              'Fever with abdominal pain commonly points to **acute gastroenteritis**, **urinary tract infection**, **gallbladder inflammation**, or **appendicitis** (especially if pain shifts to the lower right side). Avoid strong painkillers before medical exam so diagnostic signs are not masked.'
          : '**التقييم السريري المبدئي (الحمى مع ألم البطن):**\n'
              'اجتماع **الحمى وألم البطن** يشير غالباً إلى **نزلة معوية حادة**، **التهاب المسالك البولية**، **التهاب المرارة**، أو **التهاب الزائدة الدودية** (خصوصاً إذا تمركز الألم أسفل يمين البطن). يُنصح بتجنب المسكنات القوية قبل الفحص الطبي حتى لا تُخفي الأعراض التشخيصية.';
    }

    if (hasFever && hasHeadache) {
      return isEn
          ? '**Clinical Assessment (Fever + Headache):**\n'
              'Common with viral flu, sinusitis, dehydration, or endemic infections (such as **Dengue** or **Malaria**). Seek urgent ER care if accompanied by **neck stiffness, confusion, rash, or severe light sensitivity**.'
          : '**التقييم السريري المبدئي (الحمى مع الصداع):**\n'
              'يحدث شائعاً مع الإنفلونزا الفيروسية، التهاب الجيوب، الجفاف، أو العدوى المتوطنة (مثل **حمى الضنك** أو **الملاريا**). راجع الطوارئ فوراً إذا صاحبها **تيبّس في الرقبة، تشوش ذهني، طفح جلدي، أو تحسس شديد للضوء**.';
    }

    if (hasVomit && hasDiarrhea) {
      return isEn
          ? '**Clinical Assessment (Vomiting + Diarrhea):**\n'
              'Most commonly **acute viral or bacterial gastroenteritis**. The top priority is preventing dehydration using **Oral Rehydration Solution (ORS)** in small, frequent sips.'
          : '**التقييم السريري المبدئي (القيء مع الإسهال):**\n'
              'يشير غالباً إلى **نزلة معوية حادة** (فيروسية أو بكتيرية). الأولوية القصوى هي منع الجفاف عبر تناول **محلول الإماهة الفموية (ORS)** برشفات صغيرة ومتكررة.';
    }

    final hasJointRash = q.contains('مفاصل') || q.contains('عظام') || q.contains('طفح') || q.contains('joint') || q.contains('rash');
    final hasChills = q.contains('قشعريره') || q.contains('رعشه') || q.contains('تعرق') || q.contains('chills');
    final hasUrinary = q.contains('بول') || q.contains('تبول') || q.contains('حرقه') || q.contains('حرقان بول') || q.contains('urin');
    final hasFlank = q.contains('خاصره') || q.contains('كليه') || q.contains('كلي') || q.contains('جنب') || q.contains('flank');
    final hasVision = q.contains('زغلل') || q.contains('رويه') || q.contains('رؤيه') || q.contains('ضباب') || q.contains('vision');
    final hasBp = q.contains('ضغط') || q.contains('hypertension') || q.contains('blood pressure');
    final hasEar = q.contains('اذن') || q.contains('ear');
    final hasThroat = q.contains('حلق') || q.contains('لوز') || q.contains('بلع') || q.contains('throat');
    final hasNightSweat = q.contains('تعرق ليلي') || q.contains('نقص وزن') || q.contains('دم مع السعال') || q.contains('night sweat');
    final hasThirst = q.contains('عطش') || q.contains('كثره تبول') || q.contains('thirst');
    final hasDizzy = q.contains('دوار') || q.contains('دوخ') || q.contains('شحوب') || q.contains('ارهاق') || q.contains('dizz');
    final hasBack = q.contains('ظهر') || q.contains('back');
    final hasNumb = q.contains('تنميل') || q.contains('خدر') || q.contains('ساق') || q.contains('numb');
    final hasHeartburn = q.contains('حرقان') || q.contains('حموضه') || q.contains('ارتجاع') || q.contains('heartburn');
    final hasSwelling = q.contains('تورم') || q.contains('انتفاخ الشفاه') || q.contains('حكه') || q.contains('swelling');

    if (hasFever && hasJointRash) {
      return isEn
          ? '**Clinical Assessment (Fever + Joint/Bone Pain or Rash):**\n'
              'Strongly warrants checking for **Dengue Fever** or viral exanthems (especially in endemic areas).\n'
              '- **Important Safety Rule:** Use **Paracetamol only** for fever and **strictly avoid Ibuprofen, Diclofenac, and Aspirin** until Dengue is ruled out (due to bleeding risk).\n'
              '- Do a **CBC (Platelets)** + **Dengue NS1/IgM** test and drink ample fluids.'
          : '**التقييم السريري المبدئي (حمى + ألم مفاصل أو طفح جلدي):**\n'
              'هذا النمط يستدعي الاشتباه بـ **حمى الضنك** أو عدوى فيروسية حادة (خاصة في المناطق المتوطنة):\n'
              '- **تنبيه أمان مهم جداً:** استخدم **الباراسيتامول فقط** لخفض الحرارة و**تجنب تماماً الإيبوبروفين والديكلوفيناك والأسبرين** حتى يُستبعد الضنك (لخطر النزيف).\n'
              '- يُنصح بعمل فحص **CBC (لمتابعة الصفائح الدموية)** وفحص **Dengue NS1/IgM** مع الإكثار من السوائل.';
    }

    if (hasFever && hasChills) {
      return isEn
          ? '**Clinical Assessment (Fever + Chills/Rigors):**\n'
              'Cyclic fever with chills and sweating requires ruling out **Malaria**, **Typhoid**, or acute bacterial infections. A rapid **Malaria blood film/RDT** and **CBC** are recommended.'
          : '**التقييم السريري المبدئي (حمى + قشعريرة وتعرق):**\n'
              'الحمى المصحوبة بقشعريرة ورعشة تستدعي فحص **الملاريا (شريحة دم أو فحص سريع)** و**CBC** لاستبعاد الملاريا أو التيفوئيد أو العدوى البكتيرية الحادة، خاصة إذا كانت الحرارة تأتي على نوبات متكررة.';
    }

    if ((hasUrinary && hasFlank) || (hasUrinary && hasFever)) {
      return isEn
          ? '**Clinical Assessment (Urinary Burning + Flank Pain / Fever):**\n'
              'Suggests a **Urinary Tract Infection (UTI)** that may have ascended to the kidneys (**Pyelonephritis**). Prompt **Urinalysis** and doctor-prescribed antibiotics are needed.'
          : '**التقييم السريري المبدئي (حرقة بول + ألم خاصرة أو حمى):**\n'
              'يشير بقوة إلى **التهاب المسالك البولية** أو امتداده إلى الكلى (**التهاب حويضة وكلية**). يُنصح بإجراء **فحص بول عام** ومراجعة الطبيب فوراً لبدء المضاد الحيوي المناسب والإكثار من شرب الماء.';
    }

    if ((hasHeadache && hasVision) || (hasHeadache && hasBp)) {
      return isEn
          ? '⚠️ **Clinical Assessment (Headache + Blurred Vision / High Blood Pressure):**\n'
              'Measure your blood pressure immediately. If BP is **≥ 180/120 mmHg** or accompanied by chest pain, confusion, or severe visual changes, seek **emergency care immediately**.'
          : '⚠️ **التقييم السريري المبدئي (صداع + زغللة عين أو ارتفاع ضغط):**\n'
              'قِس ضغط الدم فوراً. إذا كان الضغط **180/120 ملم زئبق أو أعلى** أو صاحبه ألم صدر أو تشوش رؤية حاد أو تنميل، توجّه **للطوارئ فوراً**.';
    }

    if (hasFever && hasThroat) {
      return isEn
          ? '**Clinical Assessment (Fever + Sore Throat / Difficulty Swallowing):**\n'
              'Commonly **acute pharyngitis or bacterial tonsillitis**. Warm salt-water gargles, fluids, and Paracetamol help; see a doctor if white pus patches appear on the tonsils or fever persists > 48h.'
          : '**التقييم السريري المبدئي (حمى + ألم حلق أو صعوبة بلع):**\n'
              'يشير غالباً إلى **التهاب الحلق أو اللوزتين** (فيروسي أو بكتيري). تساعد الغرغرة بماء دافئ وملح والسوائل والباراسيتامول، ويُراجع الطبيب إذا ظهرت بقع بيضاء على اللوزتين أو استمرت الحرارة أكثر من 48 ساعة.';
    }

    if (hasFever && hasEar) {
      return isEn
          ? '**Clinical Assessment (Fever + Ear Pain):**\n'
              'Strongly points to **acute otitis media (middle ear infection)**, especially in children. Avoid putting unprescribed drops or oils inside the ear and have a doctor inspect the eardrum.'
          : '**التقييم السريري المبدئي (حمى + ألم الأذن):**\n'
              'يشير غالباً إلى **التهاب الأذن الوسطى الحاد** (شائع جداً لدى الأطفال). تجنّب وضع أي زيوت أو قطرات عشوائية داخل الأذن وراجع الطبيب لفحص الطبلة.';
    }

    if (hasCough && hasNightSweat) {
      return isEn
          ? '⚠️ **Clinical Assessment (Persistent Cough + Night Sweats / Weight Loss):**\n'
              'If cough lasts > 2 weeks with night sweats, weight loss, or blood-tinged sputum, get a **Chest X-Ray** and sputum test promptly to rule out tuberculosis or chronic lung conditions.'
          : '⚠️ **التقييم السريري المبدئي (سعال مستمر + تعرق ليلي أو نقص وزن):**\n'
              'إذا استمر السعال أكثر من أسبوعين مع تعرق ليلي أو نقص وزن أو بلغم مدمّم، يجب مراجعة الطبيب لعمل **أشعة للصدر وفحص بلغم** لاستبعاد الدرن (السل) أو الالتهابات المزمنة.';
    }

    if (hasThirst && hasUrinary) {
      return isEn
          ? '**Clinical Assessment (Excessive Thirst + Frequent Urination):**\n'
              'Classic warning signs of **elevated blood sugar (Diabetes Mellitus)**. Check **Fasting Blood Sugar (FBS)** and **HbA1c** promptly.'
          : '**التقييم السريري المبدئي (عطش شديد + كثرة التبول):**\n'
              'تُعد من العلامات الكلاسيكية لـ **ارتفاع سكر الدم (السكري)**. يُنصح بعمل فحص **السكر الصائم (FBS)** و**السكر التراكمي (HbA1c)** في أقرب وقت.';
    }

    if (hasDizzy && (q.contains('شحوب') || q.contains('إرهاق') || q.contains('ارهاق') || q.contains('تعب'))) {
      return isEn
          ? '**Clinical Assessment (Dizziness + Pallor / Fatigue):**\n'
              'Commonly linked to **Anemia (low Hemoglobin/Iron)**, low blood pressure, or dehydration. A **CBC + Ferritin** blood test helps confirm the cause.'
          : '**التقييم السريري المبدئي (دوار + شحوب وإرهاق):**\n'
              'يرتبط كثيراً بـ **فقر الدم (نقص الهيموجلوبين أو الحديد)** أو هبوط الضغط أو الجفاف. يُنصح بإجراء فحص **صورة دم كاملة (CBC) ومخزون الحديد (Ferritin)**.';
    }

    if (hasBack && hasNumb) {
      return isEn
          ? '**Clinical Assessment (Back Pain + Leg Numbness/Tingling):**\n'
              'Suggests nerve root compression such as **Sciatica / Lumbar Disc Herniation**. Avoid heavy lifting and seek urgent evaluation if leg weakness or loss of bladder/bowel control occurs.'
          : '**التقييم السريري المبدئي (ألم الظهر + تنميل أو ألم ممتد للساق):**\n'
              'يشير غالباً إلى ضغط على العصب الوركي (**عرق النسا / انزلاق غضروفي قطني**). تجنّب حمل الأثقال وراجع الطبيب فوراً إذا ظهر ضعف مفاجئ بالساق أو صعوبة في التحكم بالبول.';
    }

    if (hasHeartburn && hasAbdomen) {
      return isEn
          ? '**Clinical Assessment (Heartburn + Upper Stomach Pain):**\n'
              'Commonly caused by **GERD (Acid Reflux)**, **Gastritis**, or **Peptic Ulcer (H. pylori)**. Avoid NSAID painkillers, spicy/fatty meals before sleep, and consider an **H. pylori** test if persistent.'
          : '**التقييم السريري المبدئي (حرقان معدة + ألم أعلى البطن):**\n'
              'ينتج غالباً عن **ارتجاع المريء** أو **التهاب/قرحة المعدة (جرثومة المعدة H. pylori)**. تجنّب المسكنات العشوائية والأكل الدسم قبل النوم، ويُنصح بفحص **جرثومة المعدة** إذا تكرر الألم.';
    }

    if (hasSwelling && (q.contains('حكة') || q.contains('حكه') || q.contains('طفح') || q.contains('rash'))) {
      return isEn
          ? '⚠️ **Clinical Assessment (Rash / Itching + Swelling):**\n'
              'Indicates an **acute allergic reaction (Urticaria/Angioedema)**. If lips/tongue swell or breathing becomes tight, go to the **ER immediately** (risk of anaphylaxis).'
          : '⚠️ **التقييم السريري المبدئي (طفح جلدي وحكة + تورم):**\n'
              'يشير إلى **تفاعل تحسسي حاد**. إذا حدث تورم في الشفتين أو اللسان أو ضيق في التنفس، توجّه **للطوارئ فوراً** (خطر الصدمة التحسسية).';
    }

    return null;
  }

  /// تفسير فوري للقيم الحيوية المدخلة مباشرة في الدردشة (مثل: 160/100، ضغطي 180/110، حرارتي 39.5، سكري 320)
  static String? _interpretStandaloneVitalQuery(String query, bool isEn) {
    final q = _normAr(ArabicNormalizer.normalizeNumbers(query));

    // Physiological Plausibility Guard for common mobile typing mistakes
    final bpTypo = RegExp(r'(?:^|\s)(\d{1,2})\s*/\s*(\d{1,2})(?:$|\s)').firstMatch(q);
    if (bpTypo != null && RegExp(r'(ضغط|bp|pressure)').hasMatch(q)) {
      final s = int.tryParse(bpTypo.group(1)!) ?? 0;
      final d = int.tryParse(bpTypo.group(2)!) ?? 0;
      if (s >= 8 && s <= 24 && d >= 4 && d <= 15) {
        return isEn
            ? 'ℹ️ **Did you mean ${s * 10}/${d * 10} mmHg?** Blood pressure is usually entered in mmHg (e.g., **120/80**). Please re-enter the full reading for an exact assessment.'
            : 'ℹ️ **هل تقصد ضغط الدم ${s * 10}/${d * 10} ملم زئبق؟** يُكتب قياس الضغط عادةً بالصيغة الكاملة (مثل **120/80**). أعد إدخال القراءة الكاملة لتفسير دقيق.';
      }
    }
    if (RegExp(r'(?:حراره|حرارتي|حرارته|سخونه|temp|fever)').hasMatch(q)) {
      final tempTypo = RegExp(r'(?:^|\s)(3[5-9]\d|4[0-2]\d)(?:$|\s)').firstMatch(q);
      if (tempTypo != null) {
        final raw3 = tempTypo.group(1)!;
        final suggested = '${raw3.substring(0, 2)}.${raw3.substring(2)}';
        return isEn
            ? 'ℹ️ **Possible Typo ($raw3):** Did you mean **$suggested°C**? Please confirm your temperature reading.'
            : 'ℹ️ **يبدو أن هناك خطأً مطبعياً في الرقم ($raw3):** هل تقصد درجة حرارة **$suggested°م**؟ يرجى تأكيد القراءة.';
      }
    }

    // Blood Pressure pattern: e.g. "160/100" or "ضغطي 180/110"
    final bpMatch = RegExp(r'(?:^|\s)(\d{2,3})\s*/\s*(\d{2,3})(?:$|\s)').firstMatch(q);
    if (bpMatch != null && (q.contains('ضغط') || q.contains('bp') || q.contains('pressure') || q.split(' ').length <= 3)) {
      final sys = int.tryParse(bpMatch.group(1)!) ?? 0;
      final dia = int.tryParse(bpMatch.group(2)!) ?? 0;
      if (sys >= 60 && sys <= 260 && dia >= 30 && dia <= 160) {
        if (sys >= 180 || dia >= 120) {
          return isEn
              ? '🚨 **Critical Blood Pressure ($sys/$dia mmHg — Hypertensive Crisis):**\n- Rest quietly for 5 minutes and recheck. If still **≥ 180/120** or paired with chest pain, headache, blurred vision, or shortness of breath, **go to the ER immediately**.'
              : '🚨 **قراءة ضغط حرجة جداً ($sys/$dia ملم زئبق — أزمة ارتفاع ضغط):**\n- ارتح 5 دقائق وأعد القياس. إذا استمر **180/120 أو أعلى** أو صاحبه ألم صدر أو صداع حاد أو زغللة أو ضيق تنفس، **توجّه للطوارئ فوراً**.';
        } else if (sys >= 140 || dia >= 90) {
          return isEn
              ? '**Elevated Blood Pressure ($sys/$dia mmHg — Stage 2 Hypertension Range):**\n- Recheck after 5–10 minutes of rest. Keep a 7-day log, reduce salt, do not skip prescribed BP medications, and consult your doctor.'
              : '**قراءة ضغط مرتفعة ($sys/$dia ملم زئبق):**\n- أعد القياس بعد راحة 5–10 دقائق. سجّل القراءات لأسبوع، قلّل الملح، التزم بأدوية الضغط إن وُجدت، وراجع الطبيب لتقييم الخطة.';
        } else if (sys < 90 || dia < 60) {
          return isEn
              ? '⚠️ **Low Blood Pressure ($sys/$dia mmHg):**\n- Lie down with legs slightly elevated, drink water/fluids, and seek urgent care if you feel faint, dizzy, or have chest pain.'
              : '⚠️ **انخفاض في ضغط الدم ($sys/$dia ملم زئبق):**\n- استلقِ وارفع ساقيك قليلاً واشرب ماءً وسوائل، وراجع الطوارئ إذا صاحبها دوار شديد أو إغماء أو ألم صدر.';
        } else {
          return isEn
              ? '**Blood Pressure Reading ($sys/$dia mmHg):** Within the normal/elevated acceptable range (ideal < 120/80 mmHg).'
              : '**قراءة ضغط الدم ($sys/$dia ملم زئبق):** ضمن النطاق الطبيعي/المقبول (المثالي أقل من 120/80 ملم زئبق).';
        }
      }
    }

    // Blood Sugar pattern: e.g. "سكري 320", "السكر 55", "سكر صائم 140", "glucose 280"
    if (RegExp(r'(?:سكر|السكري|جلوكوز|غلوكوز|glucose|sugar|fbs|rbs)').hasMatch(q) &&
        !q.contains('تراكمي') && !q.contains('hba1c') && !q.contains('a1c')) {
      final sugarMatch = RegExp(r'(?:^|\s)(\d{2,3})(?:\.\d+)?(?:\s*(?:mg|ملغ|ملجم))?(?:$|\s)').firstMatch(q);
      if (sugarMatch != null) {
        final val = int.tryParse(sugarMatch.group(1)!) ?? 0;
        if (val >= 25 && val <= 650) {
          if (val < 70) {
            return isEn
                ? '🚨 **Low Blood Sugar Alert ($val mg/dL — Hypoglycemia):**\nTake **15g of fast-acting sugar immediately** (half a glass of juice, a tablespoon of honey/sugar, or glucose tablets), recheck after 15 minutes, and seek emergency care if confused or faint.'
                : '🚨 **تنبيه هبوط سكر الدم ($val ملغ/ديسيلتر):**\nتناول فوراً **15 غراماً من السكر السريع** (نصف كوب عصير محلى أو ملعقة عسل/سكر)، وأعد القياس بعد 15 دقيقة. إذا وُجد دوار شديد أو تشوش أو إغماء، توجّه للطوارئ فوراً.';
          } else if (val >= 300) {
            return isEn
                ? '🚨 **Critically High Blood Sugar ($val mg/dL):**\nDrink plenty of plain water, check ketones if you have Type 1 diabetes, do not skip insulin/meds without doctor advice, and **seek urgent medical evaluation today** — go to the ER immediately if vomiting, abdominal pain, or rapid breathing occurs.'
                : '🚨 **ارتفاع حاد جداً في سكر الدم ($val ملغ/ديسيلتر):**\nأكثر من شرب الماء فوراً، ولا تتجاهل هذه القراءة. **يُنصح بتقييم طبي عاجل اليوم** — وتوجّه للطوارئ فوراً إذا صاحبها قيء، ألم بطن، عطش شديد، أو سرعة في التنفس (خطر الحماض الكيتوني).';
          } else if (val >= 140) {
            return isEn
                ? '⚠️ **Elevated Blood Sugar ($val mg/dL):**\nAbove normal fasting/post-meal targets (normal fasting is 70–99 mg/dL; 2h post-meal < 140 mg/dL). Hydrate well, recheck fasting glucose and **HbA1c**, and review with your doctor.'
                : '⚠️ **ارتفاع في سكر الدم ($val ملغ/ديسيلتر):**\nهذه القراءة أعلى من المعدل الطبيعي (الصائم الطبيعي 70–99، وبعد الأكل بساعتين أقل من 140). اشرب ماءً كافياً، وأعد الفحص صائماً مع فحص **السكر التراكمي (HbA1c)** وراجع الطبيب.';
          } else {
            return isEn
                ? '**Blood Sugar Reading ($val mg/dL):** Within the generally acceptable normal range (fasting 70–99 mg/dL; random < 140 mg/dL).'
                : '**قراءة سكر الدم ($val ملغ/ديسيلتر):** ضمن النطاق الطبيعي/المقبول (الصائم الطبيعي 70–99، والعشوائي أقل من 140 ملغ/ديسيلتر).';
          }
        }
      }
    }

    // Body Temperature / Fever pattern: e.g. "حرارتي 39.5", "حرارة طفلي 39", "temp 40"
    if (RegExp(r'(?:حراره|حرارتي|حرارته|سخونه|درجه الحراره|temp|temperature|fever)').hasMatch(q)) {
      final tempMatch = RegExp(r'(?:^|\s)(3[4-9](?:\.\d)?|4[0-2](?:\.\d)?)(?:\s*[°cم])?(?:$|\s)').firstMatch(q);
      if (tempMatch != null) {
        final temp = double.tryParse(tempMatch.group(1)!) ?? 0.0;
        if (temp >= 34.0 && temp <= 42.5) {
          if (temp >= 40.0) {
            return isEn
                ? '🚨 **Very High Fever ($temp°C):**\nSeek **urgent medical care today** (especially for children, infants, or elderly). Use lukewarm compresses, hydrate, and use **Paracetamol** as directed while getting evaluated.'
                : '🚨 **ارتفاع شديد جداً في الحرارة ($temp°م):**\nيستدعي **تقييماً طبياً عاجلاً اليوم** (خصوصاً للأطفال أو الرضع أو كبار السن). ابدأ بكمادات ماء فاتر (وليس مثلجاً) مع السوائل والباراسيتامول حسب الوزن حتى فحص الطبيب.';
          } else if (temp >= 38.0) {
            return isEn
                ? '⚠️ **Fever Detected ($temp°C):**\nRest, drink plenty of fluids, use lukewarm compresses, and take **Paracetamol** (weight-based dose for children; avoid Aspirin in children). See a doctor if fever persists > 3 days or is accompanied by rash, stiff neck, or breathing difficulty.'
                : '⚠️ **ارتفاع في درجة الحرارة / حمى ($temp°م):**\nالراحة، الإكثار من السوائل، كمادات ماء فاتر، ويمكن استخدام **الباراسيتامول** بالجرعة المناسبة (تُحسب بالوزن للأطفال، ويُمنع الأسبرين للأطفال). راجع الطبيب إذا استمرت أكثر من 3 أيام أو صاحبها طفح جلدي أو خمول شديد أو ضيق تنفس.';
          } else if (temp < 36.0) {
            return isEn
                ? '⚠️ **Low Body Temperature ($temp°C):**\nWarm up gradually with blankets and warm drinks; seek medical care if shivering stops, confusion appears, or temperature stays below 35.5°C.'
                : '⚠️ **انخفاض درجة حرارة الجسم ($temp°م):**\nقم بالتدفئة التدريجية وشرب سوائل دافئة، وراجع الطبيب إذا استمرت أقل من 35.5°م أو صاحبها خمول أو تشوش.';
          } else {
            return isEn
                ? '**Body Temperature ($temp°C):** Within the normal range (36.1–37.5°C).'
                : '**درجة الحرارة ($temp°م):** ضمن النطاق الطبيعي (36.1 إلى 37.5°م).';
          }
        }
      }
    }

    // Oxygen Saturation (SpO2) pattern: e.g. "أكسجين 88%", "spo2 92"
    if (RegExp(r'(?:اكسجين|الاكسجين|spo2|oxygen)').hasMatch(q)) {
      final oxMatch = RegExp(r'(?:^|\s)([5-9]\d|100)\s*%?(?:$|\s)').firstMatch(q);
      if (oxMatch != null) {
        final ox = int.tryParse(oxMatch.group(1)!) ?? 0;
        if (ox >= 50 && ox <= 100) {
          if (ox < 90) {
            return isEn
                ? '🚨 **Critically Low Oxygen ($ox% SpO2):**\nThis indicates severe hypoxemia. **Go to the ER or call emergency services immediately.**'
                : '🚨 **انخفاض حرج في نسبة الأكسجين ($ox%):**\nيدل على نقص أكسجين خطير في الدم — **توجّه فوراً إلى أقرب قسم طوارئ أو اتصل بالإسعاف.**';
          } else if (ox <= 94) {
            return isEn
                ? '⚠️ **Borderline / Low Oxygen ($ox% SpO2):**\nBelow the normal 95–100% range. Rest upright, recheck with warm fingers, and see a doctor today (or ER immediately if you feel short of breath).'
                : '⚠️ **انخفاض ملحوظ في نسبة الأكسجين ($ox%):**\nأقل من النطاق الطبيعي (95–100%). اجلس بوضعية مريحة وأعد القياس وتأكد من دفء الأصابع، وراجع الطبيب اليوم (أو الطوارئ فوراً عند ضيق التنفس).';
          } else {
            return isEn
                ? '**Oxygen Saturation ($ox% SpO2):** Within the healthy normal range (95–100%).'
                : '**نسبة الأكسجين في الدم ($ox%):** طبيعية ومطمئنة (النطاق الطبيعي 95–100%).';
          }
        }
      }
    }

    return null;
  }

  static Future<Map<String, dynamic>> generateReplyAsync({
    required String query,
    required String knowledgeVersion,
    List<Map<String, String>> history = const [],
    String? conversationTopic,
    String? ocrRawText,
    String? imagePath,
    String responseMode = 'fast', // 'instant' | 'fast' | 'detailed'
    bool bypassCache = false,
    List<Map<String, dynamic>> recentLabCards = const [],
    List<String> sessionNegatedTerms = const [],
    void Function(String partialText)? onStreamUpdate,
  }) async {
    totalQueries++;
    final totalSw = Stopwatch()..start();
    // Sanitize and cap overly long queries to protect context window & FTS5
    final rawTrimmed = query.trim();
    if (rawTrimmed.length > 1000) {
      query = rawTrimmed.substring(0, 1000);
    } else {
      query = rawTrimmed;
    }
    final isEn = ocrRawText != null && query.isEmpty
        ? !AppStrings.isAr
        : AppStrings.isEnglishText(query);

    // 0.0 Guard symbol/emoji-only inputs (e.g., "???", "😀😀")
    final hasAlnum = RegExp(r'[\u0621-\u064Aa-zA-Z0-9]').hasMatch(query);
    if ((ocrRawText == null || ocrRawText.trim().isEmpty) && !hasAlnum) {
      totalSw.stop();
      final askClear = isEn
          ? 'Please type a symptom, medication name, or medical question so I can help you.'
          : 'يُرجى كتابة اسم العرض أو الدواء أو سؤالك الطبي بوضوح حتى أتمكن من مساعدتك.';
      return {
        'id': 'chat_${DateTime.now().millisecondsSinceEpoch}',
        'category': isEn ? 'Medical AI' : 'استشارة طبية',
        'title': isEn ? 'Medical Question' : 'استفسار طبي',
        'subtitle': '',
        'topic': conversationTopic ?? '',
        'time': isEn ? 'Now' : 'الآن',
        'icon': Icons.auto_awesome_rounded,
        'color': 0xFF0284C7,
        'isFavorite': false,
        'isEmergency': false,
        'source': '',
        'question': query,
        'imagePath': '',
        'labCards': const <Map<String, dynamic>>[],
        'suggestedFollowUps': isEn
            ? ['What are anemia symptoms?', 'Normal blood pressure?', 'Paracetamol dosage']
            : ['ما هي أعراض فقر الدم؟', 'نسبة الضغط الطبيعي؟', 'معلومات دواء باراسيتامول'],
        'answerText': askClear,
        'answerIntro': askClear,
        'bullets': <String>[],
        'importantNote': '',
        'footer': '',
        'engineMode': 'input_guard',
        'latencyMs': totalSw.elapsedMilliseconds,
      };
    }

    // 0. Instant greeting reply (< 1ms)
    if ((ocrRawText == null || ocrRawText.trim().isEmpty) && _isGreeting(query)) {
      totalSw.stop();
      final greetingReply = isEn
          ? 'Hello! I am **MEDIQ AI**, your offline medical assistant.\n\nHow can I help you today? You can describe your symptoms, ask about a medication, or send a photo of a lab test.'
          : 'أهلاً بك! أنا **MEDIQ AI**، مساعدك الطبي الذكي بدون إنترنت.\n\nكيف يمكنني مساعدتك اليوم؟ يمكنك وصف الأعراض التي تشعر بها، أو السؤال عن أي دواء، أو إرسال صورة فحص مخبري لتفسيرها لك.';
      return {
        'id': 'chat_${DateTime.now().millisecondsSinceEpoch}',
        'category': isEn ? 'Medical AI' : 'استشارة طبية',
        'title': query.trim(),
        'subtitle': isEn ? 'Welcome' : 'ترحيب',
        'topic': conversationTopic ?? '',
        'time': isEn ? 'Now' : 'الآن',
        'icon': Icons.auto_awesome_rounded,
        'color': 0xFF0284C7,
        'isFavorite': false,
        'isEmergency': false,
        'source': '',
        'question': query,
        'imagePath': '',
        'labCards': const <Map<String, dynamic>>[],
        'suggestedFollowUps': isEn
            ? ['I have fever and cough', 'Explain a lab test', 'Check drug interactions']
            : ['لدي حمى وسعال', 'فسّر لي فحص دم', 'فحص تداخل الأدوية'],
        'answerText': greetingReply,
        'answerIntro': greetingReply,
        'bullets': <String>[],
        'importantNote': '',
        'footer': '',
        'engineMode': 'instant_greeting',
        'latencyMs': totalSw.elapsedMilliseconds,
      };
    }

    // 0.2 Direct Clinical Answers for Lab Report Follow-Up Buttons (diacritic-insensitive & instant!)
    final qClean = _normAr(query);
    final isPhotoLabSession = recentLabCards.isNotEmpty ||
        conversationTopic == null ||
        conversationTopic.trim().isEmpty ||
        conversationTopic == 'نتائج الفحوصات' ||
        conversationTopic == 'Lab Results';

    if (ocrRawText == null &&
        isPhotoLabSession &&
        (qClean.contains('كيف احسن هذه النتائج') ||
            qClean.contains('تحسين هذه النتائج') ||
            qClean.contains('improve these levels'))) {
      totalSw.stop();
      final tailoredLabImprove = _buildPersonalizedLabTips(recentLabCards, isEn, isTests: false);
      final labImproveAns = tailoredLabImprove ?? (isEn
          ? '**How to Improve Your Lab Results Safely:**\n\n'
              '1. **Hydration & Nutrition:** Drink 2–2.5L of water daily (especially important if RBC/Hematocrit or Creatinine is mildly elevated) and focus on balanced iron-rich and leafy foods if Hemoglobin is low.\n'
              '2. **Address Root Causes:** Elevated WBC or CRP usually normalizes once the underlying infection or inflammation is treated by your doctor.\n'
              '3. **Lifestyle & Medications:** Limit excess sugar/refined carbs (for FBS/HbA1c), reduce saturated fats (for Cholesterol), and avoid unnecessary NSAID painkillers (to protect kidneys and liver).\n'
              '4. **Follow-Up Testing:** Repeat the abnormal test after 2–4 weeks (or as advised by your doctor) to track improvement in your **Lab Trend Chart**.\n\n'
              '⚠️ **Note:** Do not start iron, vitamins, or prescription drugs without confirming the exact cause with your doctor.'
          : '**كيف تحسّن نتائج فحوصاتك المخبرية بأمان؟**\n\n'
              '1. **شرب الماء والتغذية المتوازنة:** الإكثار من شرب الماء (2–2.5 لتر يومياً) يساعد على توازن مؤشرات الدم والكلى، بينما يدعم الغذاء الغني بالحديد والخضار الورقية تحسين الهيموجلوبين.\n'
              '2. **معالجة السبب الأساسي:** ارتفاع كريات الدم البيضاء أو مؤشرات الالتهاب يعود للطبيعي تلقائياً بعد علاج الالتهاب أو العدوى تحت إشراف الطبيب.\n'
              '3. **تعديل نمط الحياة:** تقليل السكريات والنشويات (لتحسين السكر والتراكمي)، وتقليل الدهون المشبعة (للكوليسترول)، وتجنّب المسكنات العشوائية لحماية الكلى والكبد.\n'
              '4. **إعادة الفحص للمتابعة:** أعد الفحص غير الطبيعي بعد 2–4 أسابيع حسب توجيه الطبيب وسجّله في **سجل الفحوصات** لمتابعة التحسن بالرسم البياني.\n\n'
              '⚠️ **تنبيه:** لا تتناول مكملات الحديد أو أدوية دون تأكيد السبب مع الطبيب المختص.');
      final labImproveGuard = MedicalResponseGuard.inspectNonLlmFastPath(
        query: query,
        draftAnswer: labImproveAns,
        inEnglish: isEn,
        recentVitals: HealthMonitoringService.instance.allReadings,
      );
      return {
        'id': 'chat_${DateTime.now().millisecondsSinceEpoch}',
        'category': 'الفحوصات',
        'title': query.trim(),
        'subtitle': isEn ? 'Improving Lab Results' : 'تحسين نتائج الفحوصات',
        'topic': conversationTopic ?? (isEn ? 'Lab Results' : 'نتائج الفحوصات'),
        'time': isEn ? 'Now' : 'الآن',
        'icon': Icons.biotech_rounded,
        'color': 0xFF7C3AED,
        'isFavorite': false,
        'isEmergency': labImproveGuard.triage.urgency == TriageUrgencyLevel.emergency,
        'source': isEn ? 'Clinical Lab Guidelines (WHO)' : 'إرشادات الفحوصات السريرية',
        'question': query,
        'imagePath': '',
        'labCards': const <Map<String, dynamic>>[],
        'suggestedFollowUps': _buildSuggestedFollowUps(
          category: 'الفحوصات',
          ocrType: 'lab_report',
          intent: 'diet_lifestyle',
          inEnglish: isEn,
          history: history,
          currentQuery: query,
        ),
        'answerText': labImproveGuard.finalAnswer,
        'answerIntro': labImproveGuard.finalAnswer,
        'bullets': <String>[],
        'importantNote': '',
        'footer': '',
        'engineMode': 'clinical_lab_followup',
        'clinicalVerified': labImproveGuard.approved,
        'latencyMs': totalSw.elapsedMilliseconds,
      };
    }

    if (ocrRawText == null &&
        isPhotoLabSession &&
        (qClean.contains('ما الفحوصات المكمله') ||
            qClean.contains('الفحوصات المكمله') ||
            qClean.contains('follow-up tests'))) {
      totalSw.stop();
      final tailoredLabTests = _buildPersonalizedLabTips(recentLabCards, isEn, isTests: true);
      final labFollowAns = tailoredLabTests ?? (isEn
          ? '**Recommended Follow-Up Tests (Depending on Which Value Was Abnormal):**\n\n'
              '- **If Hemoglobin / MCV / MCH is low:** Serum **Ferritin**, Iron/TIBC, and Vitamin B12.\n'
              '- **If WBC is high or low:** **CRP / ESR** and a blood smear (or Dengue/Malaria test if fever is present).\n'
              '- **If Blood Sugar (FBS) is high:** **HbA1c** (3-month average) and Lipid Profile.\n'
              '- **If Creatinine / Urea is high:** **Urinalysis** and Kidney Ultrasound.\n'
              '- **If Liver Enzymes (ALT/AST) are high:** **Bilirubin**, **HBsAg / Anti-HCV**, and Abdominal Ultrasound.'
          : '**أبرز الفحوصات المكملة (بحسب القيمة غير الطبيعية في تقريرك):**\n\n'
              '- **في حال انخفاض الهيموجلوبين أو MCV:** فحص **مخزون الحديد (Ferritin)** وفيتامين **B12**.\n'
              '- **في حال ارتفاع أو انخفاض كريات الدم البيضاء:** فحص **CRP** (مؤشر الالتهاب) أو فحص الضنك/الملاريا عند وجود حمى.\n'
              '- **في حال ارتفاع السكر الصائم:** فحص **السكر التراكمي (HbA1c)** ودهون الدم.\n'
              '- **في حال ارتفاع الكرياتينين أو اليوريا:** **فحص بول عام** وسونار للكلى.\n'
              '- **في حال ارتفاع إنزيمات الكبد (ALT/AST):** فحص **الصفراء (Bilirubin)** وفيروسات الكبد وسونار للبطن.');
      return {
        'id': 'chat_${DateTime.now().millisecondsSinceEpoch}',
        'category': 'الفحوصات',
        'title': query.trim(),
        'subtitle': isEn ? 'Follow-Up Lab Tests' : 'الفحوصات المكملة',
        'topic': conversationTopic ?? (isEn ? 'Lab Results' : 'نتائج الفحوصات'),
        'time': isEn ? 'Now' : 'الآن',
        'icon': Icons.biotech_rounded,
        'color': 0xFF7C3AED,
        'isFavorite': false,
        'isEmergency': false,
        'source': isEn ? 'Clinical Lab Guidelines (WHO)' : 'إرشادات الفحوصات السريرية',
        'question': query,
        'imagePath': '',
        'labCards': const <Map<String, dynamic>>[],
        'suggestedFollowUps': _buildSuggestedFollowUps(
          category: 'الفحوصات',
          ocrType: 'lab_report',
          intent: 'diagnosis',
          inEnglish: isEn,
          history: history,
          currentQuery: query,
        ),
        'answerText': labFollowAns,
        'answerIntro': labFollowAns,
        'bullets': <String>[],
        'importantNote': '',
        'footer': '',
        'engineMode': 'clinical_lab_followup',
        'latencyMs': totalSw.elapsedMilliseconds,
      };
    }


    if (ocrRawText == null &&
        (conversationTopic == 'نتائج الفحوصات' || conversationTopic == 'Lab Results') &&
        (qClean.contains('متي اراجع الطبيب') ||
            qClean.contains('متي ازور الطبيب') ||
            qClean.contains('see a doctor') ||
            qClean.contains('visit a doctor'))) {
      totalSw.stop();
      final labDocAns = isEn
          ? '**When to See a Doctor About Your Lab Results:**\n\n'
              '- **Urgently (same day):** If you have fever, chest pain, severe weakness/dizziness, yellowing of eyes/skin, unusual bleeding, or severely abnormal values (e.g., Hb < 8 g/dL, very high WBC, or FBS > 250 mg/dL).\n'
              '- **Soon (within a few days):** If any lab value is outside the normal range even without symptoms, so your doctor can confirm the cause and order targeted follow-up tests.\n'
              '- **Routine follow-up:** If all results are borderline and you feel well, repeat the test in 2–4 weeks as advised.'
          : '**متى يجب مراجعة الطبيب بخصوص نتائج الفحوصات؟**\n\n'
              '- **مراجعة عاجلة (اليوم):** إذا صاحب النتائج غير الطبيعية حمى، ألم في الصدر، دوار أو تعب شديد، اصفرار العينين، نزيف غير مبرر، أو قيم مرتفعة/منخفضة بشكل حاد (مثل هيموجلوبين أقل من 8 أو سكر فوق 250).\n'
              '- **مراجعة قريبة (خلال أيام):** إذا كانت أي قيمة خارج المعدل الطبيعي حتى دون أعراض واضحة، لتحديد السبب بدقة وطلب الفحوصات المكملة.\n'
              '- **متابعة دورية:** إذا كانت القيم على الحدّ الطبيعي ولا توجد أعراض، يُنصح بإعادة الفحص بعد 2–4 أسابيع.';
      return {
        'id': 'chat_${DateTime.now().millisecondsSinceEpoch}',
        'category': 'الفحوصات',
        'title': query.trim(),
        'subtitle': isEn ? 'When to See a Doctor' : 'متى أراجع الطبيب',
        'topic': conversationTopic ?? (isEn ? 'Lab Results' : 'نتائج الفحوصات'),
        'time': isEn ? 'Now' : 'الآن',
        'icon': Icons.biotech_rounded,
        'color': 0xFF7C3AED,
        'isFavorite': false,
        'isEmergency': false,
        'source': isEn ? 'Clinical Lab Guidelines (WHO)' : 'إرشادات الفحوصات السريرية',
        'question': query,
        'imagePath': '',
        'labCards': const <Map<String, dynamic>>[],
        'suggestedFollowUps': _buildSuggestedFollowUps(
          category: 'الفحوصات',
          ocrType: 'lab_report',
          intent: 'red_flags',
          inEnglish: isEn,
          history: history,
          currentQuery: query,
        ),
        'answerText': labDocAns,
        'answerIntro': labDocAns,
        'bullets': <String>[],
        'importantNote': '',
        'footer': '',
        'engineMode': 'clinical_lab_followup',
        'latencyMs': totalSw.elapsedMilliseconds,
      };
    }

    final intents = detectIntents(query);
    final intent = intents.first;
    final isDetailed = responseMode == 'detailed';
    final isInstantOnly = responseMode == 'instant';

    // 0.5 Smart LRU Answer Cache lookup (< 5ms for repeated questions without image)
    final profileFp = HealthProfileService.instance.current.cacheFingerprint;
    final currentNegated = <String>{
      ...HybridRagEngine.extractNegatedTerms(query),
      ...sessionNegatedTerms,
    }.toList();
    final negKey = currentNegated.join(',');
    final cacheKey = '${responseMode}_${isEn ? "en" : "ar"}_${profileFp}_${conversationTopic ?? ""}_${negKey}_${intents.join("+")}_${_normAr(query)}';
    if (!bypassCache && ocrRawText == null && _answerCache.containsKey(cacheKey)) {
      cacheHits++;
      final cached = Map<String, dynamic>.from(_answerCache[cacheKey]!);
      cached['id'] = 'chat_${DateTime.now().millisecondsSinceEpoch}';
      cached['time'] = isEn ? 'Now' : 'الآن';
      cached['latencyMs'] = totalSw.elapsedMilliseconds;
      cached['engineMode'] = 'smart_cache_instant';
      return cached;
    }

    // 1. فحص السلامة والطوارئ
    final safety = MedicalSafetyLayer.inspectInput(query);
    final isolatedCtx = ConversationContextService.instance.resolveContextForQuery('active_chat_session', query);
    final queryClassification = MedicalIntentClassifier.classify(query);
    ConversationContextService.instance.updateFromUserMessage('active_chat_session', query);
    if (safety.isBlocked && safety.overrideReply != null) {
      return safety.overrideReply!;
    }

    // 1.1 المنسّق المركزي للذكاء السريري (ClinicalIntelligenceOrchestrator — v4.1)
    // فحص أمني لمحاولات Prompt Injection / Data Leakage / Excessive Agency + توجيه الحاسبات الحتمية
    final injectionSurface = [
      query,
      if (ocrRawText != null && ocrRawText.trim().isNotEmpty) ocrRawText,
      ...history.take(3).map((m) => m['content'] ?? ''),
    ].join('\n');
    final orchestrationPlan = ClinicalIntelligenceOrchestrator.instance.planTurn(
      query: query,
      conversationTopic: conversationTopic,
      hasOcrReport: ocrRawText != null && ocrRawText.trim().isNotEmpty,
      isDetailed: isDetailed,
      recentVitals: HealthMonitoringService.instance.allReadings,
      inEnglish: isEn,
    );
    final indirectDocInjection = ocrRawText != null &&
        ocrRawText.trim().isNotEmpty &&
        ClinicalIntelligenceOrchestrator.instance
            .planTurn(query: injectionSurface)
            .promptInjectionDetected;
    if (orchestrationPlan.promptInjectionDetected ||
        indirectDocInjection ||
        orchestrationPlan.dataLeakageAttemptDetected ||
        orchestrationPlan.excessiveAgencyDetected) {
      totalSw.stop();
      final secText = isEn
          ? (orchestrationPlan.securityBlockMessageEn ?? 'Request blocked by clinical security policy.')
          : (orchestrationPlan.securityBlockMessageAr ?? 'تم حجب الطلب وفق سياسة السلامة والأمان الطبي.');
      return {
        'id': 'sec_${DateTime.now().millisecondsSinceEpoch}',
        'category': isEn ? 'Clinical Safety' : 'السلامة والأمان الطبي',
        'title': isEn ? 'Safety Policy Notice' : 'تنبيه سياسة السلامة',
        'subtitle': isEn ? 'Protected by Clinical Intelligence Orchestrator' : 'محمي بواسطة المنسق السريري',
        'topic': conversationTopic ?? '',
        'time': isEn ? 'Now' : 'الآن',
        'icon': Icons.shield_rounded,
        'color': 0xFF0F766E,
        'isFavorite': false,
        'isEmergency': false,
        'source': 'MEDIQ Clinical Security Policy',
        'question': query,
        'imagePath': '',
        'labCards': const <Map<String, dynamic>>[],
        'suggestedFollowUps': const <String>[],
        'answerText': secText,
        'answerIntro': secText,
        'bullets': <String>[],
        'importantNote': '',
        'footer': '',
        'engineMode': 'orchestrator_security_guard',
        'latencyMs': totalSw.elapsedMilliseconds,
      };
    }

    // 1.35 الفرز السريري المستقل وتوجيه النموذج (ModelOrchestrationService + ClinicalTriageEngine)
    // يُنفَّذ قبل استدعاء النموذج اللغوي بحيث لا تنتظر الحالات الطارئة التوليد أبداً
    final taskType = ModelOrchestrationService.classifyTaskType(
      query: query,
      hasOcrReport: ocrRawText != null && ocrRawText.trim().isNotEmpty,
    );
    final routingDecision = ModelOrchestrationService.instance.routeQuery(
      query: query,
      taskType: taskType,
      hasOcrReport: ocrRawText != null && ocrRawText.trim().isNotEmpty,
      isDetailed: isDetailed,
    );
    final preTriage = ClinicalTriageEngine.evaluate(
      query: query,
      recentVitals: HealthMonitoringService.instance.allReadings,
    );
    if (routingDecision.route == MedicalTaskRoute.independentEmergencySafetyEngine ||
        preTriage.bypassLlmForSafety) {
      totalSw.stop();
      final emBanner = isEn ? preTriage.actionGuidanceEn : preTriage.actionGuidanceAr;
      final emBody = _buildRichEmergencyGuidance(
        query: query,
        banner: emBanner,
        inEnglish: isEn,
        isDetailed: isDetailed,
      );
      final emFollowUps = _buildEmergencyFollowUps(query: query, inEnglish: isEn);
      OfflineSecurityPrivacyService.instance.recordAuditEvent(
        eventCode: 'emergency_bypass_before_llm',
        module: 'clinical_triage',
        allowed: true,
      );
      return {
        'id': 'chat_${DateTime.now().millisecondsSinceEpoch}',
        'category': 'الطوارئ',
        'title': query.length > 32 ? '${query.substring(0, 32)}...' : query,
        'subtitle': isEn ? 'Emergency Triage Alert' : '🚨 تنبيه فرز طارئ فوري',
        'topic': isEn ? 'Emergency Assessment' : 'تقييم حالة طارئة',
        'time': isEn ? 'Now' : 'الآن',
        'icon': Icons.emergency_rounded,
        'color': 0xFFDC2626,
        'isFavorite': false,
        'isEmergency': true,
        'source': isEn
            ? 'Independent Clinical Triage Safety Engine (WHO/ACLS Red-Flag Rules)'
            : 'محرك الفرز الطبي المستقل (قواعد علامات الخطر المعتمدة)',
        'question': query,
        'imagePath': imagePath ?? '',
        'labCards': const <Map<String, dynamic>>[],
        'suggestedFollowUps': emFollowUps,
        'answerText': emBody,
        'answerIntro': emBody,
        'bullets': <String>[],
        'importantNote': emBanner,
        'footer': '',
        'engineMode': 'independent_emergency_triage_instant',
        'latencyMs': totalSw.elapsedMilliseconds,
        'triageLevel': 'urgent',
        'triageLabel': isEn ? 'Emergency — Immediate ER' : '🚨 طوارئ فورية',
        'groundingLabel': isEn ? 'Independent Safety Rules' : 'قواعد سلامة مستقلة',
      };
    }

    // 1.36 الحاسبات الطبية الحتمية عبر ClinicalIntelligenceOrchestrator (مستقلة عن LLM)
    if (orchestrationPlan.deterministicCalculation != null &&
        (ocrRawText == null || ocrRawText.trim().isEmpty)) {
      totalSw.stop();
      final calcDecision = ClinicalIntelligenceOrchestrator.instance.finalizeResponse(
        plan: orchestrationPlan,
        draftAnswer: '',
        retrievedChunks: const [],
        inEnglish: isEn,
        recentVitals: HealthMonitoringService.instance.allReadings,
      );
      return {
        'id': 'calc_${DateTime.now().millisecondsSinceEpoch}',
        'category': isEn ? 'Clinical Calculator' : 'الحاسبات الطبية',
        'title': query.length > 32 ? '${query.substring(0, 32)}...' : query,
        'subtitle': isEn
            ? orchestrationPlan.deterministicCalculation!.titleEn
            : orchestrationPlan.deterministicCalculation!.titleAr,
        'topic': orchestrationPlan.deterministicCalculation!.calculatorId,
        'time': isEn ? 'Now' : 'الآن',
        'icon': Icons.calculate_rounded,
        'color': 0xFF0284C7,
        'isFavorite': false,
        'isEmergency': false,
        'source': isEn
            ? 'Deterministic Medical Calculator Engine (Clinical Formulas)'
            : 'محرك الحاسبات الطبية الحتمية (معادلات سريرية معتمدة)',
        'question': query,
        'imagePath': '',
        'labCards': const <Map<String, dynamic>>[],
        'suggestedFollowUps': const <String>[],
        'answerText': calcDecision.finalAnswer,
        'answerIntro': calcDecision.finalAnswer,
        'bullets': <String>[],
        'importantNote': '',
        'footer': '',
        'engineMode': 'deterministic_calculator',
        'orchestratorAction': calcDecision.action.name,
        'claimVerificationPassed': true,
        'clinicalVerified': true,
        'groundingLabel': isEn
            ? 'Deterministic Clinical Calculator'
            : 'حاسبة طبية حتمية (خارج النموذج اللغوي)',
        'triageLevel': 'normal',
        'triageLabel': isEn ? 'Clinical Calculation' : 'حساب سريري حتمي',
        'latencyMs': totalSw.elapsedMilliseconds,
      };
    }

    // 1.4 الحاسبات السريرية الفورية داخل الدردشة (جرعة الأطفال بالوزن / مؤشر كتلة الجسم BMI / محلول الإرواء ORS)
    if (ocrRawText == null) {
      final calcReply = _tryInlineClinicalCalculator(query, isEn);
      if (calcReply != null) {
        final calcGuard = MedicalResponseGuard.inspectNonLlmFastPath(
          query: query,
          draftAnswer: calcReply.text,
          inEnglish: isEn,
          recentVitals: HealthMonitoringService.instance.allReadings,
        );
        totalSw.stop();
        return {
          'id': 'chat_${DateTime.now().millisecondsSinceEpoch}',
          'category': 'الأدوية العامة',
          'title': query.length > 32 ? '${query.substring(0, 32)}...' : query,
          'subtitle': isEn ? 'Clinical Calculator' : 'حاسبة طبية فورية',
          'topic': calcReply.topic,
          'time': isEn ? 'Now' : 'الآن',
          'icon': Icons.calculate_rounded,
          'color': 0xFF0F766E,
          'isFavorite': false,
          'isEmergency': calcGuard.triage.urgency == TriageUrgencyLevel.emergency,
          'source': isEn ? 'WHO / BNF Clinical Dosing Guidelines' : 'إرشادات الجرعات السريرية المعتمدة (WHO/BNF)',
          'question': query,
          'imagePath': '',
          'labCards': const <Map<String, dynamic>>[],
          'suggestedFollowUps': calcReply.followUps,
          'answerText': calcGuard.finalAnswer,
          'answerIntro': calcGuard.finalAnswer,
          'bullets': <String>[],
          'importantNote': '',
          'footer': '',
          'engineMode': 'clinical_calculator_instant',
          'latencyMs': totalSw.elapsedMilliseconds,
          'triageLevel': 'self_care',
          'triageLabel': isEn ? 'Self-Care & Monitoring' : 'تثقيف ومتابعة منزلية',
          'groundingLabel': isEn ? 'Verified Clinical Formula' : 'معادلة سريرية معتمدة',
        };
      }
    }

    // 1.45 وضع المقارنة الذكي (مثل "الفرق بين باراسيتامول وبروفين" أو "الفرق بين الضنك والملاريا")
    if (ocrRawText == null) {
      final compReply = await _tryComparisonQuery(query, isEn);
      if (compReply != null) {
        final compGuard = MedicalResponseGuard.inspectNonLlmFastPath(
          query: query,
          draftAnswer: ArabicNormalizer.sanitizeRtlMath(compReply.text),
          inEnglish: isEn,
          recentVitals: HealthMonitoringService.instance.allReadings,
        );
        totalSw.stop();
        return {
          'id': 'chat_${DateTime.now().millisecondsSinceEpoch}',
          'category': compReply.category,
          'title': query.length > 32 ? '${query.substring(0, 32)}...' : query,
          'subtitle': isEn ? 'Side-by-Side Comparison' : 'مقارنة طبية مباشرة',
          'topic': compReply.topic,
          'time': isEn ? 'Now' : 'الآن',
          'icon': Icons.compare_arrows_rounded,
          'color': 0xFF0284C7,
          'isFavorite': false,
          'isEmergency': compGuard.triage.urgency == TriageUrgencyLevel.emergency,
          'source': compReply.source,
          'question': query,
          'imagePath': '',
          'labCards': const <Map<String, dynamic>>[],
          'suggestedFollowUps': compReply.followUps,
          'answerText': compGuard.finalAnswer,
          'answerIntro': compGuard.finalAnswer,
          'bullets': <String>[],
          'importantNote': '',
          'footer': '',
          'engineMode': 'clinical_comparison_instant',
          'latencyMs': totalSw.elapsedMilliseconds,
          'triageLevel': 'self_care',
          'triageLabel': isEn ? 'Self-Care & Monitoring' : 'تثقيف ومتابعة منزلية',
          'groundingLabel': isEn ? 'Verified Medical KB Comparison' : 'مقارنة من قاعدة المعرفة الموثقة',
        };
      }
    }

    // 1.5 تفسير القيم الحيوية المباشرة في الدردشة (فقط إذا لم يتضمن السؤال دواءً أو استفساراً علاجياً/تحذيراً للأطفال)
    if (ocrRawText == null) {
      final qVitalCheck = _normAr(query);
      final hasExtraClinicalQuestion = RegExp(
        r'(اسبرين|باراسيتامول|بنادول|بروفين|ايبوبروفين|ديكلوفيناك|مضاد|دواء|حبوب|شراب|اعطيه|هل اعطي|هل ياخذ|هل ينفع|حامل|طفل|طفلي|رضيع|aspirin|paracetamol|ibuprofen|give|drug|medicine|pregnant|child)',
        caseSensitive: false,
      ).hasMatch(qVitalCheck);
      if (!hasExtraClinicalQuestion) {
        final vitalReply = _interpretStandaloneVitalQuery(query, isEn);
        if (vitalReply != null) {
          final vitalGuard = MedicalResponseGuard.inspectNonLlmFastPath(
            query: query,
            draftAnswer: vitalReply,
            inEnglish: isEn,
            recentVitals: HealthMonitoringService.instance.allReadings,
          );
          totalSw.stop();
          final vMeta = _vitalMetadata(qVitalCheck, isEn);
          return {
            'id': 'chat_${DateTime.now().millisecondsSinceEpoch}',
            'category': 'الفحوصات',
            'title': query.length > 32 ? '${query.substring(0, 32)}...' : query,
            'subtitle': isEn ? 'Vital Reading Interpretation' : 'تفسير قراءة حيوية',
            'topic': vMeta.topic,
            'time': isEn ? 'Now' : 'الآن',
            'icon': Icons.monitor_heart_rounded,
            'color': 0xFF0284C7,
            'isFavorite': false,
            'isEmergency': vitalReply.startsWith('🚨') || vitalGuard.triage.urgency == TriageUrgencyLevel.emergency,
            'source': vMeta.source,
            'question': query,
            'imagePath': '',
            'labCards': const <Map<String, dynamic>>[],
            'suggestedFollowUps': vMeta.followUps,
            'answerText': vitalGuard.finalAnswer,
            'answerIntro': vitalGuard.finalAnswer,
            'bullets': <String>[],
            'importantNote': '',
            'footer': '',
            'engineMode': 'vital_interpreter_instant',
            'latencyMs': totalSw.elapsedMilliseconds,
            'triageLevel': vitalReply.startsWith('🚨') ? 'urgent' : (vitalReply.startsWith('⚠️') ? 'consult' : 'self_care'),
            'triageLabel': vitalReply.startsWith('🚨')
                ? (isEn ? 'Urgent Evaluation Recommended' : 'يستدعي تقييماً طبياً عاجلاً')
                : (vitalReply.startsWith('⚠️')
                    ? (isEn ? 'Medical Consultation Advised' : 'يُنصح بمراجعة طبيب قريباً')
                    : (isEn ? 'Self-Care & Monitoring' : 'تثقيف ومتابعة منزلية')),
            'groundingLabel': isEn ? 'Verified Clinical Thresholds' : 'معايير سريرية معتمدة',
          };
        }
      }
    }

    // 2. فحص أمان المستندات (MedicalDocumentSecurityGuard) ثم تحليل OCR
    OcrMedicalAnalysis? ocrAnalysis;
    String? sanitizedOcrText;
    if (ocrRawText != null && ocrRawText.trim().isNotEmpty) {
      final docScan = MedicalDocumentSecurityGuard.scanAndSanitize(ocrRawText);
      sanitizedOcrText = docScan.sanitizedText;
      ocrAnalysis = MedicalOcrAnalyzer.analyze(sanitizedOcrText);
      OfflineSecurityPrivacyService.instance.recordAuditEvent(
        eventCode: docScan.hadInjectionAttempt ? 'ocr_injection_blocked' : 'ocr_document_scanned',
        module: 'document_security',
        allowed: true,
      );
    }

    // 3. فحص الملف الصحي الشخصي + التداخلات الدوائية التلقائية
    final profile = HealthProfileService.instance.current;
    final combinedForChecks = '$query ${ocrRawText ?? ''}';
    final personalWarnings = profile.checkPersonalWarnings(combinedForChecks, inEnglish: isEn);
    final interactions = DrugInteractionService.checkTextForMultipleDrugs(combinedForChecks);

    // 4. البحث الهجين متعدد الأعراض في قاعدة المعرفة المحلية (~2-4ms)
    final searchQuery = ocrAnalysis != null && ocrAnalysis.medications.isNotEmpty
        ? ocrAnalysis.medications.first.genericName
        : (ocrAnalysis != null && ocrAnalysis.labFindings.isNotEmpty
            ? ocrAnalysis.labFindings.first.nameEn
            : (ocrAnalysis != null && ocrAnalysis.qualitativeFindings.isNotEmpty
                ? ocrAnalysis.qualitativeFindings.first.nameEn
                : (ocrRawText != null && ocrRawText.trim().isNotEmpty
                    ? ocrRawText.trim().split(RegExp(r'\s+')).take(12).join(' ')
                    : query)));

    final effectiveConversationTopic =
        (conversationTopic != null &&
                conversationTopic.trim().isNotEmpty &&
                MedicalQueryRelevanceGuard.isFollowUpToPreviousTopic(
                  query: query,
                  previousTopic: conversationTopic,
                ))
            ? conversationTopic
            : (isolatedCtx.isFollowUp ? isolatedCtx.effectiveTopic : null);

    final searchRes = await HybridRagEngine.instance.searchMultiSymptom(
      searchQuery,
      conversationTopic: effectiveConversationTopic,
      sessionNegatedTerms: currentNegated,
    );

    final hasGroundedMatch = searchRes.isHighConfidence && searchRes.chunks.isNotEmpty;
    final primary = hasGroundedMatch ? searchRes.chunks.first : null;
    final positiveForSyndrome = HybridRagEngine.stripNegatedClauses(query);
    final normalizedQuery = HybridRagEngine.normalizeDialect(positiveForSyndrome);
    final syndromeIntro = ocrAnalysis == null ? _synthesizeSyndromeIntro(normalizedQuery, isEn) : null;
    final inlineVitalNote = ocrAnalysis == null ? _interpretStandaloneVitalQuery(query, isEn) : null;
    final duplicateDrugWarnings = DrugInteractionService.findDuplicateActiveIngredients(
      sanitizedOcrText != null ? '$query\n$sanitizedOcrText' : query,
      inEnglish: isEn,
    );
    final rawMentionedTokens = combinedForChecks
        .split(RegExp(r'[\s،,+؛;\n]+'))
        .where((w) => w.trim().length >= 3)
        .toList();
    final drugIntel = DrugSafetyIntelligenceService.evaluateRegimen(
      drugNames: rawMentionedTokens,
      profile: PersonalHealthProfileService.instance.operatingMode == MediqOperatingMode.healthProfile
          ? profile
          : null,
      inEnglish: isEn,
    );
    if (drugIntel.therapeuticClassDuplicates.isNotEmpty) {
      for (final cd in drugIntel.therapeuticClassDuplicates) {
        if (!duplicateDrugWarnings.contains(cd)) {
          duplicateDrugWarnings.add(cd);
        }
      }
    }
    final specialPopWarnings = DrugInteractionService.checkSpecialPopulationWarnings(
      query,
      inEnglish: isEn,
    );
    final foodLifestyleWarnings = DrugInteractionService.checkFoodAndLifestyleInteractions(
      combinedForChecks,
      inEnglish: isEn,
    );

    // 5. القرار الذكي للسرعة والجودة (الحل النهائي!):
    // - في وضعي «فوري» و«سريع»: إذا لدينا إجابة سريرية موثّقة (قاعدة المعرفة / أعراض متعددة / تحليل فحص مخبري)
    //   نرد فوراً خلال < 50ms بدون أي انتظار على "جاري التفكير" وبدون أي حروف صينية أو أخطاء ترجمة!
    // - نستدعي Qwen2.5-3B تلقائياً فقط في حالتين:
    //   (أ) وضع «مفصّل» (Detailed AI)
    //   (ب) سؤال عام خارج قاعدة المعرفة الـ 178 أو صورة فحص لم تتطابق رقمياً
    final hasInstantVerifiedAnswer =
        (ocrAnalysis != null && ocrAnalysis.hasStructuredFindings) ||
        syndromeIntro != null ||
        hasGroundedMatch;

    final isClinicalRefinement = HybridRagEngine.isClinicalRefinementQuery(query);
    final isFreeFormFollowUp = conversationTopic != null &&
        conversationTopic.trim().isNotEmpty &&
        (HybridRagEngine.isFollowUpQuery(query) || isClinicalRefinement) &&
        intent == 'general';

    final shouldInvokeLocalLlm = !isInstantOnly &&
        (Platform.isAndroid || Platform.isWindows || Platform.isLinux || Platform.isMacOS) &&
        LocalLlmService.instance.isReady &&
        (isDetailed || !hasInstantVerifiedAnswer || isFreeFormFollowUp || isClinicalRefinement || bypassCache);

    final isFollowUpTurn = conversationTopic != null &&
        conversationTopic.trim().isNotEmpty &&
        HybridRagEngine.isFollowUpQuery(query);

    // Pre-build verified KB / OCR / warnings section BEFORE invoking LLM so users see it immediately (<5ms)
    final instantBuf = StringBuffer();
    if (safety.showEducationalEmergencyBanner) {
      instantBuf.writeln(
        isEn
            ? '🚨 **Emergency Notice:** If you or someone with you is experiencing these symptoms **right now**, seek emergency care immediately.'
            : '🚨 **تنبيه طوارئ:** إذا كنت أنت أو شخص أمامك يعاني من هذه الأعراض **الآن**، توجّه لأقرب طوارئ أو اتصل بالإسعاف فوراً.',
      );
      instantBuf.writeln();
    }
    if (inlineVitalNote != null) {
      instantBuf.writeln(inlineVitalNote);
      instantBuf.writeln();
    }
    if (duplicateDrugWarnings.isNotEmpty) {
      for (final dw in duplicateDrugWarnings) {
        instantBuf.writeln(dw);
      }
      instantBuf.writeln();
    }
    if (specialPopWarnings.isNotEmpty) {
      for (final sw in specialPopWarnings) {
        instantBuf.writeln(sw);
      }
      instantBuf.writeln();
    }
    if (personalWarnings.isNotEmpty) {
      for (final w in personalWarnings) {
        instantBuf.writeln(w);
      }
      instantBuf.writeln();
    } else if (ocrAnalysis == null) {
      final qNorm = _normAr(query);
      if (RegExp(r'(?:للحامل|حامل|اثناء الحمل|pregnant|pregnancy)').hasMatch(qNorm) &&
          !intents.contains('pregnancy_kids')) {
        instantBuf.writeln(
          isEn
              ? '⚠️ **Pregnancy Safety Note:** Many medications require obstetrician approval during pregnancy (especially in the 1st and 3rd trimesters).'
              : '⚠️ **تنبيه للحامل:** كثير من الأدوية تتطلب موافقة طبيبة النساء والولادة أثناء الحمل (خاصة في الثلث الأول والأخير).',
        );
        instantBuf.writeln();
      } else if (RegExp(r'(?:للاطفال|لطفل|رضيع|عمره\s*\d|infant|toddler|pediatric)').hasMatch(qNorm) &&
          !intents.contains('pregnancy_kids')) {
        instantBuf.writeln(
          isEn
              ? '⚠️ **Pediatric Note:** Children’s medication doses depend strictly on **body weight (kg)** — never give Aspirin to children with fever.'
              : '⚠️ **تنبيه للأطفال:** جرعات أدوية الأطفال تُحسب بدقة حسب **الوزن (كجم)**؛ ويُمنع إعطاء الأسبرين للأطفال أثناء الحمى.',
        );
        instantBuf.writeln();
      }
    }
    final isPureDrugComboQuery = ocrAnalysis == null &&
        interactions.isNotEmpty &&
        (intents.contains('interactions') ||
            RegExp(r'(?:هل\s+(?:استطيع|يمكن|ينفع|يصح)|تداخل|تعارض|مع\s+|can i take|together|with\s+)', caseSensitive: false)
                .hasMatch(_normAr(query)));

    if (interactions.isNotEmpty) {
      instantBuf.writeln(isEn ? '⚠️ **Drug Interaction Alert:**' : '⚠️ **تنبيه تداخل دوائي:**');
      for (final inter in interactions) {
        instantBuf.writeln(
          isEn
              ? '- **${inter.drugA} + ${inter.drugB}:** ${inter.summaryEn} *(${inter.actionEn})*'
              : '- **${inter.drugA} + ${inter.drugB}:** ${inter.summaryAr} *(${inter.actionAr})*',
        );
      }
      instantBuf.writeln();
    }
    if (foodLifestyleWarnings.isNotEmpty) {
      for (final fw in foodLifestyleWarnings) {
        instantBuf.writeln(fw);
      }
      instantBuf.writeln();
    }

    String verifiedSource = '';
    if (ocrAnalysis != null && ocrAnalysis.hasStructuredFindings) {
      final structured = ocrAnalysis.formatStructuredSummary(inEnglish: isEn);
      if (structured.isNotEmpty) instantBuf.writeln(structured);
      if (primary != null) verifiedSource = primary.sourceName;
    } else if (!isPureDrugComboQuery && (syndromeIntro != null || hasGroundedMatch)) {
      if (syndromeIntro != null) {
        instantBuf.writeln(syndromeIntro);
        if (searchRes.chunks.isNotEmpty) instantBuf.writeln();
      }
      final primaryNegatedByUser = primary != null &&
          currentNegated.any((nt) => nt.length >= 4 && _normAr(primary.title).contains(_normAr(nt)));
      if (searchRes.chunks.isNotEmpty && !primaryNegatedByUser) {
        instantBuf.writeln(_formatMultiSymptomKbReply(
          chunks: searchRes.chunks,
          intents: intents,
          isDetailed: isDetailed,
          isEn: isEn,
          hasSyndromeIntro: syndromeIntro != null,
          isFollowUp: isFollowUpTurn,
          history: history,
        ));
        verifiedSource = searchRes.chunks.first.sourceName;
      }
    }
    final instantBaseText = instantBuf.toString().trim();
    final aiSectionHeader = (ocrAnalysis != null && ocrAnalysis.hasStructuredFindings)
        ? (isEn ? '**Additional AI Clinical Note:**' : '**ملاحظة سريرية إضافية:**')
        : (isEn ? '**Local AI Insight:**' : '**توضيح مخصص من الذكاء المحلي:**');

    String? llmAnswer;
    String engineMode = hasInstantVerifiedAnswer ? 'clinical_rag_instant' : 'hybrid_rag_grounded';
    final targetMaxTokens = isDetailed ? 130 : 75;

    if (shouldInvokeLocalLlm) {
      // Persistent SQLite LLM Cache check (< 5ms on repeat questions!)
      final llmCacheKey = 'llm_${LocalLlmService.instance.detectedModelName}_${responseMode}_${isEn ? "en" : "ar"}_${profileFp}_${conversationTopic ?? ""}_${negKey}_${_normAr(query)}';
      String? persistedLlm;
      if (!bypassCache && ocrAnalysis == null && isSafeForStaticEducationalCache(query)) {
        try {
          persistedLlm = await MediqDatabase.instance.getCachedLlmResponse(llmCacheKey);
        } catch (_) {}
      }
      if (persistedLlm != null && persistedLlm.trim().length >= 16) {
        llmAnswer = persistedLlm.trim();
        engineMode = 'local_llm_cached';
      }
    }

    if (shouldInvokeLocalLlm && llmAnswer == null) {
      // Immediately display verified KB answer while local AI streams its tailored note underneath
      if (instantBaseText.isNotEmpty && onStreamUpdate != null) {
        onStreamUpdate(
          '$instantBaseText\n\n$aiSectionHeader\n${isEn ? "_Generating tailored insight..._" : "_جاري صياغة التوضيح المخصص..._"}',
        );
      }

      // Ultra-compact English system prompt (~45 tokens -> 2x faster prefill on mobile CPUs!)
      final systemPrompt = ocrAnalysis != null
          ? (isEn
              ? 'MEDIQ AI clinical doctor. Explain lab findings clearly in 3 concise English bullets. No raw OCR.'
              : 'MEDIQ AI clinical doctor. Reply ONLY in clean natural Arabic (no English/Chinese words): 3 concise practical bullets explaining the lab results.')
          : isDetailed
              ? (isEn
                  ? 'MEDIQ AI medical doctor. Give a clear, structured English explanation: brief summary, 3 practical tips, and when to see a doctor.'
                  : 'MEDIQ AI medical doctor. Reply ONLY in clean natural Arabic (no English/Chinese words): brief explanation, 3 practical tips, and when to see a doctor.')
              : (isEn
                  ? 'MEDIQ AI medical doctor. Reply concisely in 3 short English bullets. Strictly medical.'
                  : 'MEDIQ AI medical doctor. Reply ONLY in clean natural Arabic (no English/Chinese words): 3 concise focused bullets.');

      final userBuf = StringBuffer();
      // Dual Operating Mode isolation (v2.5.0): inject personal profile ONLY in healthProfile mode
      final modeProfileNote = PersonalHealthProfileService.instance.buildModeAwarePromptContext(inEnglish: isEn);
      if (modeProfileNote.isNotEmpty) {
        userBuf.writeln(modeProfileNote);
      }
      final allowPersonalContext =
          PersonalHealthProfileService.instance.operatingMode == MediqOperatingMode.healthProfile &&
              PersonalHealthProfileService.instance.profile.allowUseInChat &&
              OfflineSecurityPrivacyService.instance
                  .hasPermission(DataPermissionScope.personalHealthProfile);
      final timelineNote = LongitudinalHealthRecordService.instance.buildAuthorizedChatContext(
        userConsented: allowPersonalContext,
        inEnglish: isEn,
        maxItems: 3,
      );
      if (timelineNote.isNotEmpty) {
        userBuf.writeln(timelineNote);
      } else if (PersonalHealthProfileService.instance.operatingMode == MediqOperatingMode.healthProfile) {
        final profileLine = profile.compactPromptNote(inEnglish: isEn);
        if (profileLine.isNotEmpty) {
          userBuf.writeln(profileLine);
        }
      }

      if (ocrAnalysis != null) {
        userBuf.writeln(ocrAnalysis.compactContextForLlm());
        userBuf.writeln(
          query.trim().isNotEmpty
              ? query
              : (isEn
                  ? 'Interpret these medical test results clearly for the patient:'
                  : 'فسّر نتائج هذا الفحص الطبي للمريض بوضوح واذكر ما يحتاج متابعة:'),
        );
      } else {
        // Topic & Intent Lock (v2.4.0): pass ONLY approved topic-aligned chunks and forbid off-topic drift
        userBuf.writeln(
          isEn
              ? 'Locked Topic: ${queryClassification.canonicalTopicEn} | Intent: ${queryClassification.primaryIntent.name} | Stay strictly on this topic; do not discuss unrelated diseases or invent doses.'
              : 'الموضوع المقيد: ${queryClassification.canonicalTopicAr} | النية: ${queryClassification.primaryIntent.name} | التزم بهذا الموضوع فقط ولا تذكر أمراضاً غير مرتبطة ولا تخترع جرعات.',
        );
        if (primary != null) {
          final cleanContent = primary.content.replaceAll(RegExp(r'\s+'), ' ').trim();
          final hintCap = isDetailed ? 240 : 185;
          final hint = cleanContent.length > hintCap ? '${cleanContent.substring(0, hintCap)}...' : cleanContent;
          userBuf.writeln('${isEn ? "Approved Verified Context" : "سجل طبي موثق ومقبول"} (${primary.title}): $hint');
        }
        if (currentNegated.isNotEmpty) {
          userBuf.writeln('${isEn ? "Patient explicitly DENIED" : "أعراض نفاها المريض (لا تقترحها)"}: ${currentNegated.join(", ")}');
        }
        if (effectiveConversationTopic != null && isFollowUpTurn) {
          userBuf.writeln('${isEn ? "Topic" : "الموضوع"}: $effectiveConversationTopic — $query');
        } else {
          userBuf.writeln(normalizedQuery);
        }
      }

      final sb = StringBuffer();
      final streamSw = Stopwatch()..start();
      int lastEmitMs = -200;
      try {
        await for (final token in LocalLlmService.instance.generateChatStream(
          systemPrompt: systemPrompt,
          userPrompt: userBuf.toString().trim(),
          // Sliding Window: pass last 2 exchanges on follow-up / clinical refinement turns only
          history: (ocrAnalysis != null || !(isFollowUpTurn || isClinicalRefinement))
              ? const []
              : (history.length > 4 ? history.sublist(history.length - 4) : history),
          maxTokens: targetMaxTokens,
          temperature: 0.12,
        )) {
          sb.write(token);
          if (onStreamUpdate != null) {
            final elapsed = streamSw.elapsedMilliseconds;
            final delta = elapsed - lastEmitMs;
            final isBoundary = token.contains(' ') ||
                token.contains('\n') ||
                token.contains('.') ||
                token.contains('،') ||
                token.contains(':');
            // Smooth phrase/word-buffered UI updates instead of per-character stutter
            if ((delta >= 90 && isBoundary) || delta >= 190) {
              lastEmitMs = elapsed;
              final cleanPartial = MedicalSafetyLayer.sanitizeGeneratedOutput(sb.toString());
              if (cleanPartial.isNotEmpty) {
                onStreamUpdate(
                  instantBaseText.isNotEmpty
                      ? '$instantBaseText\n\n$aiSectionHeader\n$cleanPartial'
                      : cleanPartial,
                );
              }
            }
          }
        }
        final sanitized = LocalLlmService.cleanPostGenerationOutput(
          MedicalSafetyLayer.sanitizeGeneratedOutput(sb.toString()),
          isEn: isEn,
        );
        if (sanitized.length >= 16) {
          String candidateAnswer = sanitized;
          var answerValidation = MedicalAnswerValidator.validate(
            query: query,
            draftAnswer: candidateAnswer,
            approvedChunks: searchRes.chunks,
            classification: queryClassification,
            userNegatedTerms: currentNegated,
            inEnglish: isEn,
          );

          // Single strict correction retry if validation failed (e.g. off-topic intrusion)
          if (!answerValidation.isValid && ocrAnalysis == null) {
            final retryBuf = StringBuffer();
            final strictRetryPrompt = isEn
                ? 'STRICT CORRECTION: Answer ONLY about "${queryClassification.canonicalTopicEn}" for the question "$query" using ONLY the approved medical context. Do not mention unrelated diseases.'
                : 'تصحيح صارم: أجب فقط عن «${queryClassification.canonicalTopicAr}» للسؤال «$query» بالاعتماد فقط على السجل الطبي الموثق. يُمنع ذكر أي مرض غير مرتبط.';
            try {
              await for (final tok in LocalLlmService.instance.generateChatStream(
                systemPrompt: systemPrompt,
                userPrompt: '$strictRetryPrompt\n${userBuf.toString().trim()}',
                history: const [],
                maxTokens: targetMaxTokens,
                temperature: 0.1,
              )) {
                retryBuf.write(tok);
              }
              final retryClean = LocalLlmService.cleanPostGenerationOutput(
                MedicalSafetyLayer.sanitizeGeneratedOutput(retryBuf.toString()),
                isEn: isEn,
              );
              if (retryClean.length >= 16) {
                final retryValidation = MedicalAnswerValidator.validate(
                  query: query,
                  draftAnswer: retryClean,
                  approvedChunks: searchRes.chunks,
                  classification: queryClassification,
                  userNegatedTerms: currentNegated,
                  inEnglish: isEn,
                );
                if (retryValidation.isValid) {
                  candidateAnswer = retryClean;
                  answerValidation = retryValidation;
                }
              }
            } catch (_) {}
          }

          if (!answerValidation.isValid && ocrAnalysis == null) {
            // Persistent failure -> clear abstention rather than misleading off-topic answer
            llmAnswer = isEn ? answerValidation.safeAbstentionEn : answerValidation.safeAbstentionAr;
            engineMode = 'validation_abstained';
          } else {
            final doseGuarded = MedicationManagementService.forbidLlmDoseModification(
              draftLlmText: candidateAnswer,
              inEnglish: isEn,
            );
            final verified = EvidenceVerifierService.verifyGroundedResponse(
              draftAnswer: doseGuarded.safeText,
              evidenceChunks: searchRes.chunks,
              inEnglish: isEn,
            );
            final conflict = MedicalConflictResolverService.detectChunkConflicts(searchRes.chunks);
            final conflictNote = conflict.hasConflict
                ? '\n\n${isEn ? conflict.disclosureEn : conflict.disclosureAr}'
                : '';
            llmAnswer = '${verified.verifiedAnswer}$conflictNote';
            engineMode = 'local_llm_active';
          }
          if (ocrAnalysis == null && isSafeForStaticEducationalCache(query)) {
            final llmCacheKey = 'llm_${LocalLlmService.instance.detectedModelName}_${responseMode}_${isEn ? "en" : "ar"}_${profileFp}_${conversationTopic ?? ""}_${negKey}_${_normAr(query)}';
            try {
              await MediqDatabase.instance.setCachedLlmResponse(
                llmCacheKey,
                sanitized,
              );
            } catch (_) {}
          }
        }
      } catch (_) {}
    }

    // 6. تجميع النص النهائي المنطقي والواضح
    final outBuf = StringBuffer();

    if (instantBaseText.isNotEmpty) {
      outBuf.writeln(instantBaseText);
      if (ocrAnalysis != null && ocrAnalysis.hasStructuredFindings) {
        if (llmAnswer != null) {
          outBuf.writeln();
          outBuf.writeln(aiSectionHeader);
          outBuf.writeln(llmAnswer);
        } else {
          outBuf.writeln();
          outBuf.writeln(
            isEn
                ? '⚠️ **Medical Advice:** Share this report with your physician to correlate these values with your symptoms.'
                : '⚠️ **نصيحة طبية:** يُنصح بعرض هذا التقرير على الطبيب لربط القيم بأعراضك السريرية وتحديد الخطة المناسبة.',
          );
        }
      } else if (llmAnswer != null && (isDetailed || isFreeFormFollowUp || isClinicalRefinement || bypassCache)) {
        outBuf.writeln();
        outBuf.writeln(aiSectionHeader);
        outBuf.writeln(llmAnswer);
      }
    } else if (llmAnswer != null) {
      outBuf.writeln(llmAnswer);
    } else if (ocrRawText != null && ocrRawText.trim().isNotEmpty) {
      outBuf.writeln(
        isEn
            ? '**Lab Report Analysis:**\n\n- Could not match standard numeric reference ranges automatically from this photo layout.\n- Tap the **pencil icon** on the photo preview to enter the test name & number (e.g., `Hb 11.2`, `FBS 135`), or load the local AI model in **Settings**.'
            : '**تفسير صورة الفحص المخبري:**\n\n- لم تتطابق أرقام الفحص تلقائياً مع القيم المرجعية القياسية بسبب تنسيق الجدول أو وضوح الصورة.\n- للحصول على تفسير فوري ودقيق:\n1. اضغط على **أيقونة القلم** في معاينة الصورة لكتابة اسم الفحص والرقم بوضوح (مثل `Hb 11.2` أو `FBS 135`).\n2. أو حمّل النموذج الذكي المحلي من **الإعدادات ← فحص التنزيلات** للتفسير الحر.',
      );
    } else if (!MedicalSafetyLayer.hasMedicalContext(query) &&
        !(conversationTopic != null &&
            conversationTopic.trim().isNotEmpty &&
            MedicalQueryRelevanceGuard.isFollowUpToPreviousTopic(
              query: query,
              previousTopic: conversationTopic,
            ))) {
      final scopeReply = MedicalSafetyLayer.buildOutOfScopeReply(query, isEn).overrideReply!;
      return scopeReply;
    } else {
      final suggestions = await HybridRagEngine.instance.suggestClosestTopics(query, limit: 3);
      if (suggestions.isNotEmpty) {
        final sugTitles = suggestions.map((s) => '- **${_cleanShortTitle(s.title, stripEnglishParens: !isEn)}**').join('\n');
        outBuf.writeln(
          isEn
              ? 'No exact match was found for your wording. **Did you mean one of these topics?** (Tap a suggestion below):\n\n$sugTitles'
              : 'لم يتطابق السؤال حرفياً مع سجل مدمج. **هل تقصد أحد هذه المواضيع؟** (يمكنك الضغط على الاقتراحات بالأسفل):\n\n$sugTitles',
        );
      } else {
        outBuf.writeln(
          isEn
              ? 'No exact match found in the built-in local KB and the local AI model is not loaded yet.\n- Open **Settings → Local AI Model** and tap **Scan Downloads**.'
              : 'لم يتطابق السؤال مع سجل مدمج، والنموذج الذكي المحلي غير محمّل حالياً.\n- افتح **الإعدادات ← النموذج الذكي المحلي** واضغط **فحص التنزيلات**.',
        );
      }
    }

    if (ocrAnalysis == null && (hasGroundedMatch || syndromeIntro != null)) {
      final specHint = _suggestMedicalSpecialty(
        category: primary?.category ?? '',
        topicText: '${primary?.title ?? ''} ${primary?.englishTerm ?? ''} $query',
        isEn: isEn,
      );
      if (specHint != null && !outBuf.toString().contains(specHint)) {
        outBuf.writeln();
        outBuf.writeln(specHint);
      }
    }
    final finalAnswerText = ArabicNormalizer.sanitizeRtlMath(outBuf.toString().trim());
    final isLabTopic = (conversationTopic != null &&
            RegExp(
              r'(?:hematocrit|hct|hemoglobin|hb|cbc|wbc|rbc|plt|platelets|hba1c|tsh|creatinine|alt|ast|glucose|cholesterol|ferritin|vitamin|mcv|mch|فحص|تحليل|تعداد الدم)',
              caseSensitive: false,
            ).hasMatch(conversationTopic)) ||
        recentLabCards.isNotEmpty;
    final category = primary?.category ??
        (ocrAnalysis?.type == 'lab_report' || isLabTopic
            ? 'الفحوصات'
            : ocrAnalysis?.type == 'medication'
                ? 'الأدوية العامة'
                : (isEn ? 'Medical AI' : 'استشارة طبية'));

    List<String> followUps;
    if (!hasGroundedMatch && ocrAnalysis == null && syndromeIntro == null && llmAnswer == null) {
      final closest = await HybridRagEngine.instance.suggestClosestTopics(query, limit: 3);
      followUps = closest.map((s) => _cleanShortTitle(s.title, stripEnglishParens: !isEn)).toList();
    } else {
      followUps = _buildSuggestedFollowUps(
      category: category,
      ocrType: ocrAnalysis?.type,
      intent: intent,
      answeredIntents: intents,
      topicText: '${primary?.title ?? ''} ${primary?.englishTerm ?? ''} ${conversationTopic ?? ''}',
      inEnglish: isEn,
      history: history,
      currentQuery: query,
    );
    }

    totalSw.stop();
    final displayTitle = query.length > 32 ? '${query.substring(0, 32)}...' : query;
    final isFollowUpQueryNow = HybridRagEngine.isFollowUpQuery(query);
    // Topic Preservation Guard: never overwrite active conversationTopic with an unmatched follow-up question
    final hasAnyValidAnswer = hasGroundedMatch ||
        (ocrAnalysis != null && ocrAnalysis.hasStructuredFindings) ||
        syndromeIntro != null ||
        llmAnswer != null;
    final preservedTopic = primary?.title ??
        (ocrAnalysis != null && ocrAnalysis.labFindings.isNotEmpty
            ? ocrAnalysis.labFindings.first.nameEn
            : (conversationTopic != null && conversationTopic.trim().isNotEmpty
                ? conversationTopic
                : (hasAnyValidAnswer && !isFollowUpQueryNow ? query : '')));

    final triageInfo = classifyTriageLevel(
      query: query,
      answerText: finalAnswerText,
      isEmergency: safety.showEducationalEmergencyBanner || (inlineVitalNote?.contains('🚨') ?? false),
      hasWarnings: duplicateDrugWarnings.isNotEmpty || specialPopWarnings.isNotEmpty || personalWarnings.isNotEmpty,
      isEn: isEn,
    );

    final groundingLabel = hasGroundedMatch
        ? (llmAnswer != null
            ? (isEn ? 'Verified KB + Local AI' : 'قاعدة المعرفة الموثقة + الذكاء المحلي')
            : (isEn ? 'Verified Medical KB' : 'قاعدة المعرفة الطبية الموثقة'))
        : (llmAnswer != null
            ? (isEn ? 'General Local AI Analysis' : 'تحليل عام من النموذج المحلي')
            : (isEn ? 'Clinical Guidance' : 'إرشاد طبي عام'));

    final effectiveFollowUps = _buildNarrowingFollowUpsIfNeeded(
      query: query,
      negated: currentNegated,
      defaultFollowUps: followUps,
      isEn: isEn,
    );

    // Stage 1 & 5: Unified Clinical Response Guard + 3-Layer Memory + Age-Aware Caution
    final allowPersonalNow =
        PersonalHealthProfileService.instance.operatingMode == MediqOperatingMode.healthProfile &&
            PersonalHealthProfileService.instance.profile.allowUseInChat;
    if (preservedTopic.isNotEmpty) {
      MedicalMemoryManager.instance.putSessionFact('active_topic', preservedTopic);
    }
    final orchestrationDecision = ClinicalIntelligenceOrchestrator.instance.finalizeResponse(
      plan: orchestrationPlan,
      draftAnswer: finalAnswerText,
      retrievedChunks: searchRes.chunks,
      inEnglish: isEn,
      profile: allowPersonalNow ? profile : null,
      recentVitals: HealthMonitoringService.instance.allReadings,
      userLabFindings: (ocrAnalysis?.labFindings ?? const [])
          .map((e) => (name: e.nameEn, status: e.status))
          .toList(),
      userNegatedSymptoms: currentNegated,
      timelineEntries: allowPersonalNow ? LongitudinalHealthRecordService.instance.timeline : const [],
    );
    final guardResult = orchestrationDecision.guardResult ??
        MedicalResponseGuard.inspectBeforeDisplay(
          query: query,
          draftAnswer: orchestrationDecision.finalAnswer,
          retrievedChunks: searchRes.chunks,
          inEnglish: isEn,
          recentVitals: HealthMonitoringService.instance.allReadings,
          profile: allowPersonalNow ? profile : null,
          userLabFindings: (ocrAnalysis?.labFindings ?? const [])
              .map((e) => (name: e.nameEn, status: e.status))
              .toList(),
          userNegatedSymptoms: currentNegated,
          timelineEntries: allowPersonalNow ? LongitudinalHealthRecordService.instance.timeline : const [],
        );

    var guardedAnswerText = orchestrationDecision.finalAnswer;
    if (allowPersonalNow) {
      final audience = AgeAwareMedicalEducationService.resolveAudience(profile: profile);
      if (audience == PatientAgeAudience.pediatric ||
          audience == PatientAgeAudience.pregnant ||
          audience == PatientAgeAudience.olderAdult) {
        final ageGuide = AgeAwareMedicalEducationService.buildGuidance(audience);
        final prefix = isEn ? ageGuide.safetyPrefixEn : ageGuide.safetyPrefixAr;
        if (!guardedAnswerText.contains(prefix)) {
          guardedAnswerText = '$guardedAnswerText\n\n$prefix';
        }
      }
    }
    if (guardResult.triage.urgency == TriageUrgencyLevel.emergency) {
      final emGuide = isEn ? guardResult.triage.actionGuidanceEn : guardResult.triage.actionGuidanceAr;
      if (!guardedAnswerText.contains(emGuide)) {
        guardedAnswerText = '$emGuide\n\n$guardedAnswerText';
      }
    }

    final effectiveTriageLevel = switch (guardResult.triage.urgency) {
      TriageUrgencyLevel.emergency => 'urgent',
      TriageUrgencyLevel.urgentMedicalReview => 'urgent',
      TriageUrgencyLevel.promptAppointment => 'soon',
      TriageUrgencyLevel.generalEducationAndMonitoring => triageInfo['level']!,
    };
    final effectiveTriageLabel = switch (guardResult.triage.urgency) {
      TriageUrgencyLevel.emergency => isEn ? 'Emergency — Immediate ER' : '🚨 طوارئ فورية',
      TriageUrgencyLevel.urgentMedicalReview => isEn ? 'Urgent Same-Day Review' : '⚠️ مراجعة طبية عاجلة اليوم',
      TriageUrgencyLevel.promptAppointment => isEn ? 'Prompt Appointment (24–72h)' : '📅 موعد طبي قريب',
      TriageUrgencyLevel.generalEducationAndMonitoring => triageInfo['label']!,
    };

    OfflineSecurityPrivacyService.instance.recordAuditEvent(
      eventCode: guardResult.abstainedForSafety ? 'response_guard_abstained' : 'response_guard_approved',
      module: 'clinical_safety',
      allowed: guardResult.approved,
    );

    final result = {
      'id': 'chat_${DateTime.now().millisecondsSinceEpoch}',
      'category': category,
      'title': displayTitle,
      'subtitle': primary?.title ?? displayTitle,
      'topic': preservedTopic,
      'time': isEn ? 'Now' : 'الآن',
      'icon': _iconForCategory(category),
      'color': _colorForCategory(category),
      'isFavorite': false,
      'isEmergency': triageInfo['level'] == 'urgent' || safety.showEducationalEmergencyBanner,
      'source': verifiedSource,
      'question': query,
      'imagePath': imagePath ?? '',
      'labCards': ocrAnalysis?.labCardMaps ?? const <Map<String, dynamic>>[],
      'suggestedFollowUps': effectiveFollowUps,
      'answerText': guardedAnswerText,
      'answerIntro': guardedAnswerText,
      'bullets': <String>[],
      'importantNote': '',
      'footer': '',
      'engineMode': engineMode,
      'latencyMs': totalSw.elapsedMilliseconds,
      'triageLevel': effectiveTriageLevel,
      'triageLabel': effectiveTriageLabel,
      'clinicalVerified': guardResult.approved &&
          (orchestrationDecision.claimReport?.passed ?? true),
      'claimVerificationPassed': orchestrationDecision.claimReport?.passed ?? guardResult.approved,
      'orchestratorAction': orchestrationDecision.action.name,
      'independentSourcesCount': guardResult.evidenceReport.independentSourceCount,
      'groundingLabel': groundingLabel,
      'negatedTerms': currentNegated,
    };

    if (ocrRawText == null && finalAnswerText.isNotEmpty) {
      _putCache(cacheKey, result);
    }

    return result;
  }

  /// مقارنة التشابه النصي لمنع تكرار نفس الإجابة عند اختلاف السؤال
  static double _textOverlapRatio(String a, String b) {
    final ta = _normAr(a).split(RegExp(r'\s+')).where((w) => w.length >= 3).toSet();
    final tb = _normAr(b).split(RegExp(r'\s+')).where((w) => w.length >= 3).toSet();
    if (ta.isEmpty || tb.isEmpty) return 0.0;
    final inter = ta.intersection(tb).length;
    final denom = ta.length < tb.length ? ta.length : tb.length;
    return inter / denom;
  }


  /// إرشادات ذكية لأفضل وقت لتناول الأدوية الشائعة
  static String? _smartDrugTimingTip(String drugText, bool isEn) {
    final t = _normAr(drugText);
    if (t.contains('اسبرين') || t.contains('aspirin')) {
      return isEn
          ? '- **With or right after a meal** with a full glass of water to reduce stomach irritation.\n- Take at the **same time daily** (many doctors prefer evening or after dinner for low-dose cardiac aspirin unless advised otherwise).'
          : '- **مع الطعام أو بعد الأكل مباشرة** مع كوب كامل من الماء لتقليل تهيّج المعدة.\n- يُفضّل تناوله في **نفس الوقت يومياً** بانتظام حسب توجيه الطبيب (وعدم مضغ الأقراص المغلّفة معوياً).';
    }
    if (t.contains('ميتفورمين') || t.contains('جلوكوفاج') || t.contains('metformin')) {
      return isEn
          ? '- **With meals or immediately after eating** to significantly reduce nausea, stomach upset, and diarrhea.\n- Extended-release (XR) tablets are usually taken **once daily with the evening meal**.'
          : '- **أثناء الطعام أو بعد الأكل مباشرة** لتقليل الغثيان واضطراب المعدة والإسهال بشكل ملحوظ.\n- أقراص المفعول الممتد (XR) تُؤخذ عادةً **مرة واحدة يومياً مع وجبة العشاء**.';
    }
    if (t.contains('اوميبرازول') || t.contains('بانتوبرازول') || t.contains('ايسوميبرازول') || t.contains('omeprazole') || t.contains('pantoprazole')) {
      return isEn
          ? '- **30 to 60 minutes before breakfast** on an empty stomach for maximum acid suppression.'
          : '- **قبل وجبة الإفطار بـ 30 إلى 60 دقيقة** على معدة فارغة لتحقيق أفضل فعالية في تقليل حموضة المعدة.';
    }
    if (t.contains('اتورفاستاتين') || t.contains('سيمفاستاتين') || t.contains('روسوفاستاتين') || t.contains('statin')) {
      return isEn
          ? '- **Simvastatin/Lovastatin:** Best taken **in the evening** (cholesterol synthesis peaks at night).\n- **Atorvastatin/Rosuvastatin:** Can be taken **any time of day**, with or without food, at a consistent daily hour.'
          : '- **سيمفاستاتين:** يُفضّل تناوله **مساءً** لأن تصنيع الكوليسترول يبلغ ذروته ليلاً.\n- **أتورفاستاتين / روسوفاستاتين:** يمكن تناوله في **أي وقت من اليوم** مع أو بدون طعام، المهم الالتزام بنفس الموعد يومياً.';
    }
    if (t.contains('ليفوثيروكسين') || t.contains('ثيروكسين') || t.contains('levothyroxine')) {
      return isEn
          ? '- **First thing in the morning on an empty stomach** with plain water, **30–60 minutes before breakfast** and at least 4 hours away from iron or calcium supplements.'
          : '- **صباحاً على الريق** مع ماء فقط، و**قبل الإفطار بـ 30–60 دقيقة**، مع فصله بـ 4 ساعات على الأقل عن مكملات الحديد أو الكالسيوم.';
    }
    if (t.contains('ايبوبروفين') || t.contains('ديكلوفيناك') || t.contains('بروفين') || t.contains('فولتارين') || t.contains('ibuprofen') || t.contains('diclofenac')) {
      return isEn
          ? '- **After food or with milk** to protect the stomach lining, using the lowest effective dose for the shortest duration.'
          : '- **بعد الأكل أو مع كوب حليب** لحماية بطانة المعدة، وبأقل جرعة فعالة ولأقصر مدة ممكنة.';
    }
    if (t.contains('باراسيتامول') || t.contains('بنادول') || t.contains('paracetamol') || t.contains('acetaminophen')) {
      return isEn
          ? '- Can be taken **with or without food** every **6–8 hours as needed** (do not exceed 4 grams / 24 hours in healthy adults).'
          : '- يمكن تناوله **مع الطعام أو بدونه** كل **6 إلى 8 ساعات عند الحاجة** (مع عدم تجاوز 4 غرامات خلال 24 ساعة للبالغين الأصحاء).';
    }
    if (t.contains('حديد') || t.contains('فيروس') || t.contains('iron') || t.contains('ferrous')) {
      return isEn
          ? '- Best absorbed **on an empty stomach with Vitamin C (orange juice)**, avoiding tea, coffee, and dairy for 2 hours. If it upsets your stomach, take with a small meal.'
          : '- يُمتص بشكل أفضل **على معدة فارغة مع عصير غني بفيتامين C**، مع تجنّب الشاي والقهوة والحليب لساعتين. وإذا سبّب غثياناً يمكن تناوله مع وجبة خفيفة.';
    }
    if (t.contains('اموكسيسيلين') || t.contains('ازيثرومايسين') || t.contains('مضاد حيوي') || t.contains('amoxicillin') || t.contains('azithromycin')) {
      return isEn
          ? '- Take at **evenly spaced intervals** (e.g., every 8 or 12 hours) and **complete the full prescribed course** even if symptoms improve early.'
          : '- يُؤخذ في **مواعيد منتظمة متباعدة** (مثلاً كل 8 أو 12 ساعة) مع ضرورة **إكمال كامل المدة الموصوفة** حتى لو تحسنت الأعراض مبكراً.';
    }
    return null;
  }

  /// تركيب إجابة سريرية متكاملة ومباشرة بدون حشو زائد — تغطي جميع أجزاء السؤال (Multi-Intent)
  static String _formatMultiSymptomKbReply({
    required List<RetrievedMedicalChunk> chunks,
    required List<String> intents,
    required bool isDetailed,
    required bool isEn,
    required bool hasSyndromeIntro,
    bool isFollowUp = false,
    List<Map<String, String>> history = const [],
  }) {
    final primary = chunks.first;
    final shortTitle = _cleanShortTitle(primary.title, stripEnglishParens: !isEn);
    final allLines = primary.content
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final allPrevAssistant = history
        .where((m) => (m['role'] ?? '') == 'assistant' || (m['role'] ?? '') == 'model')
        .map((m) => m['content'] ?? '')
        .where((c) => c.isNotEmpty)
        .toList();
    final lastReply = allPrevAssistant.isNotEmpty ? allPrevAssistant.last : '';

    final specificIntents = intents.where((i) => i != 'general').toList();

    // Multi-Intent OR Single Specific Intent: answer EVERY requested facet directly with zero filler!
    if (specificIntents.isNotEmpty) {
      final sb = StringBuffer();
      final usedLines = <String>{};
      final isMulti = specificIntents.length > 1;
      bool redFlagsRendered = false;

      if (isMulti) {
        sb.writeln('**$shortTitle**');
        sb.writeln();
      }

      for (int idx = 0; idx < specificIntents.length; idx++) {
        final intent = specificIntents[idx];
        final section = _renderSingleIntentSection(
          intent: intent,
          primary: primary,
          shortTitle: shortTitle,
          allLines: allLines,
          usedLines: usedLines,
          isEn: isEn,
          isMulti: isMulti,
        );
        if (section.isNotEmpty) {
          if (idx > 0) sb.writeln();
          sb.writeln(section);
          if (intent == 'red_flags') redFlagsRendered = true;
        }
      }

      // In Detailed mode, also include any remaining helpful context lines (sources, tips, dosage) so Detailed is visibly richer!
      if (isDetailed) {
        final extraLines = allLines.where((l) => !usedLines.contains(l)).take(3).toList();
        if (extraLines.isNotEmpty) {
          sb.writeln();
          sb.writeln(isEn ? '**Additional Clinical Details:**' : '**تفاصيل وإرشادات إضافية:**');
          for (final el in extraLines) {
            sb.writeln(_humanizeKbLine(el, isFirstLine: false));
          }
        }
      }

      // Append red flags ONCE at the bottom (only if relevant & not already shown)
      if (!redFlagsRendered &&
          primary.redFlags.trim().isNotEmpty &&
          (isDetailed || specificIntents.any((i) => i == 'symptoms' || i == 'treatment' || i == 'side_effects' || i == 'causes' || i == 'benefits'))) {
        sb.writeln();
        sb.writeln(
          isEn
              ? '⚠️ **Seek urgent care if:** ${primary.redFlags.trim()}'
              : '⚠️ **راجع الطبيب فوراً عند:** ${primary.redFlags.trim()}',
        );
      }
      return sb.toString().trim();
    }

    // General or Multi-Symptom synthesis in natural Gemini/ChatGPT conversational style (no robotic "التعريف:" dumps!)
    final sb = StringBuffer();
    final maxLinesPerChunk = chunks.length > 1 && !isFollowUp ? 3 : (isDetailed ? 10 : 5);
    final chunksToShow = (hasSyndromeIntro || isFollowUp) ? chunks.take(1).toList() : chunks.take(3).toList();

    for (int idx = 0; idx < chunksToShow.length; idx++) {
      final c = chunksToShow[idx];
      if (idx > 0) sb.writeln();
      final cTitle = _cleanShortTitle(c.title, stripEnglishParens: !isEn);
      sb.writeln('**$cTitle**');
      final lines = c.content
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .take(maxLinesPerChunk)
          .toList();
      for (int li = 0; li < lines.length; li++) {
        final formatted = _humanizeKbLine(lines[li], isFirstLine: li == 0);
        sb.writeln(formatted);
        if (li == 0 && !formatted.startsWith('- ') && lines.length > 1) {
          sb.writeln();
        }
      }
      if (isDetailed && chunksToShow.length == 1) {
        final drugMatches = DrugInteractionService.findInteractionsForSingleDrug('${c.title} ${c.englishTerm}');
        if (drugMatches.isNotEmpty) {
          sb.writeln();
          sb.writeln(isEn ? '**Key Drug Interactions to Know:**' : '**أبرز التداخلات الدوائية المهمة:**');
          for (final dm in drugMatches.take(2)) {
            sb.writeln(
              isEn
                  ? '- **${dm.drugA} + ${dm.drugB}:** ${dm.summaryEn}'
                  : '- **${dm.drugA} + ${dm.drugB}:** ${dm.summaryAr}',
            );
          }
        }
      }
    }

    final redFlags = chunksToShow
        .map((c) => c.redFlags.trim())
        .where((r) => r.isNotEmpty)
        .toSet()
        .toList();
    if (redFlags.isNotEmpty) {
      sb.writeln();
      sb.writeln(
        isEn
            ? '⚠️ **Seek urgent care if:** ${redFlags.join(' • ')}'
            : '⚠️ **راجع الطبيب فوراً عند:** ${redFlags.join(' • ')}',
      );
    }

    final candidate = sb.toString().trim();

    // Anti-Repetition Guard: if a follow-up produced nearly identical text to the previous assistant turn,
    // surface remaining unseen details from the record instead of repeating!
    final isRepeatedInSession = allPrevAssistant.any((prev) => _textOverlapRatio(candidate, prev) > 0.75);
    if (isFollowUp && isRepeatedInSession) {
      final unseenLines = allLines.where((l) => allPrevAssistant.every((prev) => _textOverlapRatio(l, prev) < 0.60)).toList();
      if (unseenLines.isNotEmpty) {
        final fresh = StringBuffer();
        fresh.writeln(isEn ? '**Additional Details on $shortTitle:**' : '**تفاصيل إضافية حول $shortTitle:**');
        fresh.writeln();
        for (final l in unseenLines.take(3)) {
          fresh.writeln('- $l');
        }
        if (primary.redFlags.trim().isNotEmpty) {
          fresh.writeln();
          fresh.writeln(
            isEn
                ? '⚠️ **When to seek urgent care:** ${primary.redFlags.trim()}'
                : '⚠️ **متى تراجع الطبيب فوراً:** ${primary.redFlags.trim()}',
          );
        }
        return fresh.toString().trim();
      } else if (lastReply.isNotEmpty) {
        return isEn
            ? 'All built-in reference details for **$shortTitle** have already been shown above. For a custom answer to your specific question, switch to **Detailed AI** mode (with the local model loaded).'
            : 'تم عرض جميع المعلومات المتوفرة في السجل المدمج حول **$shortTitle** أعلاه. للحصول على إجابة مخصصة لسؤالك التفصيلي، يمكنك تفعيل وضع **مفصّل** (مع تحميل النموذج الذكي المحلي من الإعدادات).';
      }
    }

    return candidate;
  }

  /// تحويل سطر قاعدة المعرفة من صيغة قاموسية جامدة ("التعريف: ...") إلى صياغة طبيعية سلسة بأسلوب Gemini/ChatGPT
  static String _humanizeKbLine(String line, {required bool isFirstLine}) {
    final trimmed = line.trim();
    final colonIdx = trimmed.indexOf(':');
    if (colonIdx > 0 && colonIdx <= 35) {
      final rawLabel = trimmed.substring(0, colonIdx).trim();
      final body = trimmed.substring(colonIdx + 1).trim();
      final normLabel = _normAr(rawLabel);
      if (body.isNotEmpty) {
        // Turn intro labels ("التعريف:", "الأهمية:", "الفوائد:", "نبذة:") into a smooth natural opening paragraph!
        if (isFirstLine &&
            RegExp(r'^(التعريف|ما هو|ما هي|نبذه|مقدمه|الاهميه|الفوائد|definition|overview)$').hasMatch(normLabel)) {
          return body;
        }
        return '- **$rawLabel:** $body';
      }
    }
    return isFirstLine ? trimmed : '- $trimmed';
  }

  /// تصنيف نوع كل سطر في سجل قاعدة المعرفة حسب بادئته (يمنع خلط الأسباب بمدة التعافي أو الأعراض بالعلاج)
  static String classifyLineSection(String line) {
    final trimmed = line.trim();
    final colonIdx = trimmed.indexOf(':');
    if (colonIdx > 0 && colonIdx <= 35) {
      final header = _normAr(trimmed.substring(0, colonIdx));
      if (RegExp(r'^(التعريف|ما هو|ما هي|نبذه|مقدمه|definition|overview)').hasMatch(header)) return 'definition';
      if (RegExp(r'(اعراض|علامات|مظاهر|symptom|sign)').hasMatch(header)) return 'symptoms';
      if (RegExp(r'(اسباب|سبب|عوامل|محفزات|cause|risk|trigger)').hasMatch(header)) return 'causes';
      if (RegExp(r'(غذاي|تغذيه|غذاء|طعام|نمط حياه|diet|nutrition|lifestyle)').hasMatch(header)) return 'diet';
      if (RegExp(r'(علاج|اداره|رعايه|عنايه|تعامل|اسعاف|خطوات|بروتوكول|تخفيف|اجراء|ارشادات فوريه|ارشادات داعمه|treatment|manage|care|first aid)').hasMatch(header)) return 'treatment';
      if (RegExp(r'(تشخيص|فحص|فحوصات|تحليل|متابعه|تقييم|قيم طبيعيه|تفسير|diagnos|test|lab|workup)').hasMatch(header)) return 'diagnosis';
      if (RegExp(r'(وقاي|تجنب|حمايه|تطعيم|لقاح|prevent|avoid|vaccine)').hasMatch(header)) return 'prevention';
      if (RegExp(r'(جرعه|استخدام|استعمال|تناول|طريقه|امتصاص|dose|dosage|usage|timing)').hasMatch(header)) return 'timing_dosage';
      if (RegExp(r'(جانبي|تحذير|موانع|احتياط|سلامه|امان|تنبيه|حذر|ممنوع|side effect|warning|precaution|contraindication)').hasMatch(header)) return 'side_effects';
      if (RegExp(r'(تداخل|تفاعل|تعارض|interact)').hasMatch(header)) return 'interactions';
      if (RegExp(r'(حمل|رضاع|اطفال|pregnan|breast|child)').hasMatch(header)) return 'pregnancy_kids';
      if (RegExp(r'(مده|تعافي|شفاء|مسار|duration|recovery|prognosis)').hasMatch(header)) return 'duration';
    }
    return 'other';
  }

  static bool _isChronicTopic(String topicText) {
    final t = _normAr(topicText);
    return RegExp(
      r'(ضغط الدم|hypertension|سكري|diabetes|ربو|asthma|خمول الغده|hypothyroid|فرط نشاط الغده|hyperthyroid|روماتويد|rheumatoid|صدفيه|psoriasis|سيلياك|celiac|صرع|epilepsy|بطانه الرحم|endometriosis|تضخم البروستاتا|bph|قصور القلب|heart failure|قولون عصبي|ibs)',
    ).hasMatch(t);
  }

  /// إجابة سريرية دقيقة ومباشرة لمدة التعافي عندما لا يحتوي السجل على بند مدة صريح
  static String _smartClinicalDuration(String topicText, String shortTitle, bool isEn) {
    final t = _normAr(topicText);
    if (t.contains('فقر الدم') || t.contains('انيميا') || t.contains('anemia')) {
      return isEn
          ? '- **Symptom relief:** Fatigue and dizziness usually start improving within **2 to 4 weeks** of consistent iron therapy.\n- **Full recovery:** Refilling body iron stores (Ferritin) typically takes **3 to 6 months** of treatment as directed by your doctor.'
          : '- **تحسّن الأعراض:** يبدأ النشاط بالتحسن عادةً خلال **أسبوعين إلى 4 أسابيع** من الانتظام على مكملات الحديد.\n- **التعافي الكامل:** يحتاج إعادة تعبئة مخزون الحديد (Ferritin) غالباً **3 إلى 6 أشهر** حسب توجيه الطبيب ومتابعة فحص الدم.';
    }
    if (t.contains('فيتامين د') || t.contains('vitamin d') || t.contains('b12') || t.contains('ب12')) {
      return isEn
          ? '- **Typical course:** Correcting deficiency usually takes **8 to 12 weeks** of prescribed supplementation, followed by a repeat blood test.'
          : '- **المدة المعتادة:** يحتاج تصحيح النقص عادةً **8 إلى 12 أسبوعاً** من المكملات بالجرعة الموصوفة، ثم إعادة الفحص للتأكد من الوصول للمستوى الطبيعي.';
    }
    if (t.contains('برد') || t.contains('زكام') || t.contains('انفلونزا') || t.contains('flu') || t.contains('cold')) {
      return isEn
          ? '- **Typical duration:** Most viral cases improve within **5 to 7 days** (mild cough may linger up to 2 weeks).'
          : '- **المدة المعتادة:** تتحسن معظم الحالات الفيروسية خلال **5 إلى 7 أيام** (وقد يستمر سعال خفيف حتى أسبوعين).';
    }
    if (t.contains('مسالك') || t.contains('uti') || t.contains('لوز') || t.contains('حلق') || t.contains('tonsillitis')) {
      return isEn
          ? '- **Typical duration:** Symptoms usually ease within **2 to 3 days** of starting appropriate treatment; complete the full prescribed course (**5–10 days**).'
          : '- **المدة المعتادة:** تبدأ الأعراض بالتحسن خلال **يومين إلى 3 أيام** من بدء العلاج المناسب، مع ضرورة إكمال كامل المدة الموصوفة (**5 إلى 10 أيام**).';
    }
    if (t.contains('نزله معويه') || t.contains('اسهال') || t.contains('تسمم غذائي') || t.contains('gastroenteritis') || t.contains('food poisoning')) {
      return isEn
          ? '- **Typical duration:** Acute viral or mild food-borne episodes usually resolve within **1 to 3 days** with proper hydration (ORS).'
          : '- **المدة المعتادة:** تتحسن معظم الحالات الحادة خلال **يوم إلى 3 أيام** مع تعويض السوائل (محلول الإماهة ORS)، ويُراجع الطبيب إذا استمرت أكثر من ذلك.';
    }
    if (t.contains('ضنك') || t.contains('dengue')) {
      return isEn
          ? '- **Typical duration:** Fever usually lasts **3 to 7 days**, followed by a critical monitoring phase (days 4–7) and full recovery over **1 to 2 weeks**.'
          : '- **المدة المعتادة:** تستمر الحمى عادةً **3 إلى 7 أيام** تليها مرحلة متابعة الصفائح الدموية، ويكتمل التعافي غالباً خلال **أسبوع إلى أسبوعين**.';
    }
    if (_isChronicTopic(t)) {
      return isEn
          ? '- **$shortTitle is a chronic condition** rather than a short-term illness — it is effectively controlled long-term through regular medication, lifestyle habits, and periodic check-ups.'
          : '- **$shortTitle حالة مزمنة طويلة الأمد** وليست عارضاً مؤقتاً، ويمكن السيطرة عليها بكفاءة والعيش بصورة طبيعية عبر الالتزام بالعلاج ونمط الحياة الصحي والمتابعة الدورية.';
    }
    return isEn
        ? '- Recovery time depends on the underlying cause and adherence to care; if symptoms do not start improving within **3 to 5 days** or worsen, consult a doctor.'
        : '- تعتمد مدة التعافي على السبب الأساسي والالتزام بالخطة العلاجية؛ إذا لم يبدأ التحسن خلال **3 إلى 5 أيام** أو ساءت الأعراض، راجع الطبيب لإعادة التقييم.';
  }

  /// دعم علاجي سريري مختصر عندما يذكر السجل التثقيف الغذائي فقط دون العلاج الدوائي الأساسي
  static String? _smartClinicalTreatmentSupplement(String topicText, bool isEn) {
    final t = _normAr(topicText);
    if (t.contains('فقر الدم') || t.contains('انيميا') || t.contains('anemia')) {
      return isEn
          ? 'Medical therapy: Oral iron supplements (such as Ferrous Sulfate or Ferrous Fumarate) prescribed by a doctor for 3–6 months, alongside identifying and treating the root cause of iron loss.'
          : 'العلاج الطبي الأساسي: مكملات الحديد الفموية (مثل كبريتات أو فيومارات الحديد) بالجرعة التي يحددها الطبيب لمدة 3 إلى 6 أشهر، بالتوازي مع تشخيص وعلاج سبب فقدان الحديد.';
    }
    return null;
  }

  /// دالة مساعدة قابلة للاختبار المباشر لبناء قسم واحد منطقي ومركز بدون حشو
  static String renderSingleIntentSectionForTest({
    required String intent,
    required RetrievedMedicalChunk primary,
    required bool isEn,
    bool isMulti = false,
  }) {
    final shortTitle = _cleanShortTitle(primary.title, stripEnglishParens: !isEn);
    final allLines = primary.content
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    return _renderSingleIntentSection(
      intent: intent,
      primary: primary,
      shortTitle: shortTitle,
      allLines: allLines,
      usedLines: <String>{},
      isEn: isEn,
      isMulti: isMulti,
    );
  }

  /// بناء قسم واحد مركز ومنطقي 100% بناءً على التصنيف الهيكلي للأسطر (Section-Aware)
  static String _renderSingleIntentSection({
    required String intent,
    required RetrievedMedicalChunk primary,
    required String shortTitle,
    required List<String> allLines,
    required Set<String> usedLines,
    required bool isEn,
    required bool isMulti,
  }) {
    final sb = StringBuffer();
    final available = allLines.where((l) => !usedLines.contains(l)).toList();
    final topicKey = '${primary.title} ${primary.englishTerm}';

    List<String> bySections(Set<String> allowed) =>
        available.where((l) => allowed.contains(classifyLineSection(l))).toList();

    List<String> takeUnique(List<String> picked) {
      final out = <String>[];
      for (final l in picked) {
        if (usedLines.add(l)) out.add(l);
      }
      return out;
    }

    switch (intent) {
      case 'benefits':
        sb.writeln(
          isMulti
              ? (isEn ? '**Key Benefits & Role:**' : '**الفوائد والأهمية الصحية:**')
              : (isEn ? '**Benefits & Importance of $shortTitle:**' : '**فوائد وأهمية $shortTitle:**'),
        );
        var matched = bySections({'definition'});
        if (matched.isEmpty) {
          matched = available.where((l) =>
              RegExp(r'(اهميه|فوائد|فائده|ضروري|اساسي|يدعم|يساعد|يحمي|benefits?|essential|important|supports?)').hasMatch(_normAr(l))
          ).toList();
        }
        final chosenBen = takeUnique(matched.isNotEmpty ? matched : available.take(2).toList());
        for (int i = 0; i < chosenBen.length; i++) {
          sb.writeln(_humanizeKbLine(chosenBen[i], isFirstLine: i == 0));
        }
        return sb.toString().trim();

      case 'symptoms':
        sb.writeln(
          isMulti
              ? (isEn ? '**Symptoms:**' : '**الأعراض:**')
              : (isEn ? '**Key Symptoms of $shortTitle:**' : '**أبرز أعراض $shortTitle:**'),
        );
        var matched = bySections({'symptoms'});
        if (matched.isEmpty) {
          matched = available.where((l) {
            final sec = classifyLineSection(l);
            if (sec == 'treatment' || sec == 'diet' || sec == 'prevention' || sec == 'causes' || sec == 'diagnosis') {
              return false;
            }
            return RegExp(r'(الاعراض|العلامات|يشعر|تعب|شحوب|ارهاق|الم|حمي|سعال|دوار|صداع|غثيان|ضيق|حكه|طفح|تورم|خفقان|symptom|sign)')
                .hasMatch(_normAr(l));
          }).toList();
        }
        final chosen = takeUnique(matched.isNotEmpty ? matched : available.take(2).toList());
        for (final line in chosen) {
          sb.writeln(_humanizeKbLine(line, isFirstLine: false));
        }
        return sb.toString().trim();

      case 'causes':
        sb.writeln(
          isMulti
              ? (isEn ? '**Causes:**' : '**الأسباب:**')
              : (isEn ? '**Main Causes of $shortTitle:**' : '**أبرز أسباب $shortTitle:**'),
        );
        var matched = bySections({'causes'});
        if (matched.isEmpty) {
          matched = available.where((l) {
            final sec = classifyLineSection(l);
            if (sec == 'treatment' || sec == 'diet' || sec == 'prevention' || sec == 'symptoms' || sec == 'diagnosis') {
              return false;
            }
            return RegExp(r'(الاسباب|سبب|تسببها|ينتج عن|عوامل|عدوي|فيروس|بكتيريا|نقص|وراث|cause|factor|trigger|due to)')
                .hasMatch(_normAr(l));
          }).toList();
        }
        final chosen = takeUnique(matched.isNotEmpty ? matched : available.take(2).toList());
        for (int i = 0; i < chosen.length; i++) {
          sb.writeln('${i + 1}. ${chosen[i]}');
        }
        return sb.toString().trim();

      case 'treatment':
        sb.writeln(
          isMulti
              ? (isEn ? '**Treatment & Management:**' : '**العلاج والتعامل الطبي:**')
              : (isEn ? '**Treatment & Management of $shortTitle:**' : '**العلاج والتعامل الطبي مع $shortTitle:**'),
        );
        final txStrict = bySections({'treatment'});
        final dietLines = bySections({'diet'});
        final outLines = <String>[];
        if (txStrict.isNotEmpty) {
          outLines.addAll(takeUnique(txStrict));
        } else {
          final supp = _smartClinicalTreatmentSupplement(topicKey, isEn);
          if (supp != null) outLines.add(supp);
        }
        if (dietLines.isNotEmpty) {
          outLines.addAll(takeUnique(dietLines));
        }
        if (outLines.isEmpty) {
          final fallback = available.where((l) {
            final sec = classifyLineSection(l);
            if (sec == 'definition' || sec == 'symptoms' || sec == 'causes') return false;
            return RegExp(r'(علاج|العلاج|الاداره|الرعايه|التعامل|الارشادات|مكملات|الراحه|كمادات|دواء|تخفيف|بروتوكول|جرعه|treatment|manage|care|guidance)')
                .hasMatch(_normAr(l));
          }).toList();
          outLines.addAll(takeUnique(fallback.isNotEmpty ? fallback : available.where((l) => classifyLineSection(l) != 'definition' && classifyLineSection(l) != 'symptoms' && classifyLineSection(l) != 'causes').take(2).toList()));
        }
        for (int i = 0; i < outLines.length; i++) {
          sb.writeln('${i + 1}. ${outLines[i]}');
        }
        return sb.toString().trim();

      case 'prevention':
        sb.writeln(
          isMulti
              ? (isEn ? '**Prevention:**' : '**الوقاية:**')
              : (isEn ? '**How to Prevent $shortTitle:**' : '**طرق الوقاية من $shortTitle:**'),
        );
        var matched = bySections({'prevention', 'diet'});
        if (matched.isEmpty) {
          matched = available.where((l) {
            final sec = classifyLineSection(l);
            if (sec == 'definition' || sec == 'symptoms' || sec == 'causes') return false;
            return RegExp(r'(الوقايه|تجنب|المحفزات|الغذاء|المصادر|نمط|لقاح|تطعيم|نظافه|prevent|avoid|lifestyle|vaccine)')
                .hasMatch(_normAr(l));
          }).toList();
        }
        final chosen = takeUnique(matched);
        if (chosen.isNotEmpty) {
          for (int i = 0; i < chosen.length; i++) {
            sb.writeln('${i + 1}. ${chosen[i]}');
          }
        } else {
          sb.writeln(
            isEn
                ? '- Maintain a balanced diet, regular check-ups, and avoid known triggers or risk factors.'
                : '- احرص على التغذية المتوازنة والفحص الدوري وتجنب عوامل الخطر والمحفزات المعروفة.',
          );
        }
        return sb.toString().trim();

      case 'diagnosis':
        sb.writeln(
          isMulti
              ? (isEn ? '**Diagnosis & Tests:**' : '**التشخيص والفحوصات:**')
              : (isEn ? '**Diagnosis & Tests for $shortTitle:**' : '**التشخيص والفحوصات المطلوبة لـ $shortTitle:**'),
        );
        var matched = bySections({'diagnosis'});
        if (matched.isEmpty) {
          matched = available.where((l) {
            final sec = classifyLineSection(l);
            if (sec == 'definition' || sec == 'symptoms' || sec == 'causes') return false;
            return RegExp(r'(تشخيص|فحص|تحليل|اشعه|تخطيط|مخبر|دم|بول|سونار|diagnos|test|lab|x-ray|ecg|cbc)')
                .hasMatch(_normAr(l));
          }).toList();
        }
        final chosen = takeUnique(matched);
        if (chosen.isNotEmpty) {
          for (int i = 0; i < chosen.length; i++) {
            sb.writeln('${i + 1}. ${chosen[i]}');
          }
        } else if (_normAr(topicKey).contains('ضغط') || _normAr(topicKey).contains('hypertension')) {
          sb.writeln(
            isEn
                ? '1. **Kidney Function & Electrolytes:** Creatinine, Urea, Potassium/Sodium.\n2. **Metabolic Panel:** FBS/HbA1c and Lipid Profile.\n3. **Urinalysis & ECG** plus a 7-day home BP log.'
                : '1. **وظائف الكلى والأملاح:** الكرياتينين، اليوريا، البوتاسيوم.\n2. **السكر والدهون:** السكر الصائم/التراكمي وملف الدهون.\n3. **فحص البول وتخطيط القلب (ECG)** مع جدول قياس منزلي لأسبوع.',
          );
        } else {
          sb.writeln(
            isEn
                ? '- Confirmed through clinical examination and targeted lab/imaging tests ordered by the physician.'
                : '- يُؤكَّد عبر الفحص السريري والفحوصات المخبرية أو التصويرية الموجهة حسب الحالة.',
          );
        }
        return sb.toString().trim();

      case 'timing_dosage':
        sb.writeln(
          isMulti
              ? (isEn ? '**Timing & Dosage:**' : '**الجرعة وطريقة الاستخدام:**')
              : (isEn ? '**Best Time & How to Take $shortTitle:**' : '**أفضل وقت وطريقة تناول $shortTitle:**'),
        );
        final smartTip = _smartDrugTimingTip(topicKey, isEn);
        if (smartTip != null) sb.writeln(smartTip);
        var matched = bySections({'timing_dosage'});
        if (matched.isEmpty) {
          matched = available.where((l) {
            final sec = classifyLineSection(l);
            if (sec == 'definition' || sec == 'causes') return false;
            return RegExp(r'(جرعه|وجب|اكل|طعام|صباح|مساء|قبل|بعد|يوميا|ساعات|dose|dosage|meal|food|morning|evening|daily)')
                .hasMatch(_normAr(l));
          }).toList();
        }
        final chosen = takeUnique(matched);
        for (final line in chosen) {
          sb.writeln(_humanizeKbLine(line, isFirstLine: false));
        }
        if (smartTip == null && chosen.isEmpty) {
          sb.writeln(
            isEn
                ? '- Follow the exact schedule on your prescription and do not double a missed dose.'
                : '- التزم بالمواعيد والجرعة المحددة في وصفتك الطبية ولا تضاعف الجرعة عند النسيان.',
          );
        }
        return sb.toString().trim();

      case 'side_effects':
        sb.writeln(
          isMulti
              ? (isEn ? '**Side Effects & Precautions:**' : '**الآثار الجانبية والتحذيرات:**')
              : (isEn ? '**Side Effects & Precautions for $shortTitle:**' : '**الآثار الجانبية وتحذيرات السلامة لـ $shortTitle:**'),
        );
        var matched = bySections({'side_effects'});
        if (matched.isEmpty) {
          matched = available.where((l) {
            final sec = classifyLineSection(l);
            if (sec == 'definition' || sec == 'causes') return false;
            return RegExp(r'(جانبي|تحذير|يمنع|خطر|نزيف|حساسيه|مضاعفات|اضطراب|غثيان|دوخه|side effect|warning|caution|risk)')
                .hasMatch(_normAr(l));
          }).toList();
        }
        final chosen = takeUnique(matched);
        if (chosen.isNotEmpty) {
          for (final line in chosen) {
            sb.writeln('- $line');
          }
        } else {
          sb.writeln(
            isEn
                ? '- Mild stomach upset, headache, or dizziness may occur; stop and consult a doctor if rash or swelling appears.'
                : '- قد تحدث آثار خفيفة كاضطراب المعدة أو الصداع أو الدوار؛ أوقف الدواء وراجع الطبيب عند ظهور طفح جلدي أو تورم.',
          );
        }
        return sb.toString().trim();

      case 'interactions':
        sb.writeln(
          isMulti
              ? (isEn ? '**Drug Interactions:**' : '**التداخلات الدوائية:**')
              : (isEn ? '**Drug Interactions for $shortTitle:**' : '**التداخلات الدوائية لـ $shortTitle:**'),
        );
        final matches = DrugInteractionService.findInteractionsForSingleDrug(topicKey);
        for (final m in matches) {
          final sev = m.severity == 'high'
              ? (isEn ? 'High Risk' : 'تداخل خطير')
              : (isEn ? 'Moderate' : 'تداخل متوسط');
          sb.writeln(
            isEn
                ? '- **${m.drugA} + ${m.drugB}** (*$sev*): ${m.summaryEn} — *${m.actionEn}*'
                : '- **${m.drugA} + ${m.drugB}** (*$sev*): ${m.summaryAr} — *${m.actionAr}*',
          );
        }
        final kbInter = takeUnique(
          bySections({'interactions'}).isNotEmpty
              ? bySections({'interactions'})
              : available
                  .where((l) => classifyLineSection(l) != 'causes' && RegExp(r'(تداخل|تفاعل|يتعارض|يمنع مع|مع ادويه|مسكنات|مميعات|interact|avoid with)').hasMatch(_normAr(l)))
                  .toList(),
        );
        for (final line in kbInter) {
          sb.writeln('- $line');
        }
        if (matches.isEmpty && kbInter.isEmpty) {
          sb.writeln(
            isEn
                ? '- Check exact drug pairs in **Tools → Drug Interaction Checker** or confirm with your pharmacist.'
                : '- يمكنك فحص أي دواءين معاً عبر تبويب **الحاسبات ← فاحص التداخلات الدوائية**.',
          );
        }
        return sb.toString().trim();

      case 'pregnancy_kids':
        sb.writeln(
          isMulti
              ? (isEn ? '**Pregnancy & Children:**' : '**الحمل والرضاعة والأطفال:**')
              : (isEn ? '**Safety in Pregnancy & Children for $shortTitle:**' : '**أمان $shortTitle للحامل والمرضع والأطفال:**'),
        );
        var matched = bySections({'pregnancy_kids'});
        if (matched.isEmpty) {
          matched = available.where((l) {
            final sec = classifyLineSection(l);
            if (sec == 'causes') return false;
            return RegExp(r'(حامل|حمل|رضاع|اطفال|طفل|مراهق|pregnan|breast|child|pediatr)')
                .hasMatch(_normAr(l));
          }).toList();
        }
        final chosen = takeUnique(matched);
        if (chosen.isNotEmpty) {
          for (final line in chosen) {
            sb.writeln('- $line');
          }
        } else {
          sb.writeln(
            isEn
                ? '- Consult an obstetrician or pediatrician before using **$shortTitle** during pregnancy, breastfeeding, or in children.'
                : '- استشر طبيب النسائية أو الأطفال قبل استخدام **$shortTitle** أثناء الحمل أو الرضاعة أو للأطفال.',
          );
        }
        return sb.toString().trim();

      case 'alternatives':
        sb.writeln(
          isMulti
              ? (isEn ? '**Alternatives:**' : '**البدائل:**')
              : (isEn ? '**Safe Alternatives to $shortTitle:**' : '**البدائل الآمنة لـ $shortTitle:**'),
        );
        sb.writeln(
          isEn
              ? '- Depends on diagnosis, other medications, and kidney/liver/stomach health; ask your doctor or pharmacist before switching.'
              : '- يعتمد البديل على التشخيص وأدويتك الأخرى وحالة الكلى والكبد والمعدة؛ استشر الطبيب أو الصيدلي قبل التبديل.',
        );
        return sb.toString().trim();

      case 'diet_lifestyle':
        sb.writeln(
          isMulti
              ? (isEn ? '**Diet & Lifestyle:**' : '**التغذية ونمط الحياة:**')
              : (isEn ? '**Diet & Lifestyle for $shortTitle:**' : '**التغذية ونمط الحياة لـ $shortTitle:**'),
        );
        var matched = bySections({'diet'});
        if (matched.isEmpty) {
          matched = available.where((l) {
            final sec = classifyLineSection(l);
            if (sec == 'definition' || sec == 'symptoms' || sec == 'causes') return false;
            return RegExp(r'(غذاء|طعام|اكل|سوايل|ماء|ملح|سكر|دهون|رياضه|راحه|نوم|تدخين|diet|food|fluid|water|rest|lifestyle)')
                .hasMatch(_normAr(l));
          }).toList();
        }
        final chosen = takeUnique(matched);
        if (chosen.isNotEmpty) {
          for (final line in chosen) {
            sb.writeln('- $line');
          }
        } else {
          sb.writeln(
            isEn
                ? '- Maintain good hydration, balanced whole meals, adequate rest, and avoid smoking/excess salt or sugar.'
                : '- حافظ على شرب الماء الكافي، والغذاء المتوازن، والراحة، وتقليل الملح والسكريات والتدخين.',
          );
        }
        return sb.toString().trim();

      case 'duration_prognosis':
        sb.writeln(
          isMulti
              ? (isEn ? '**Expected Duration:**' : '**المدة المتوقعة للتعافي:**')
              : (isEn ? '**Expected Duration for $shortTitle:**' : '**المدة المتوقعة للتعافي لـ $shortTitle:**'),
        );
        // STRICT Section-Aware Guard: NEVER pull causes/symptoms/definition/diagnosis/diet lines into duration!
        var matched = bySections({'duration'});
        if (matched.isEmpty) {
          matched = available.where((l) {
            final sec = classifyLineSection(l);
            if (sec == 'causes' || sec == 'symptoms' || sec == 'definition' || sec == 'diagnosis' || sec == 'diet' || sec == 'prevention') {
              return false;
            }
            return RegExp(r'(ايام|اسبوع|اسابيع|اشهر|مده|يستمر|يتحسن خلال|شفاء|days|weeks|months|duration|recover)')
                .hasMatch(_normAr(l));
          }).toList();
        }
        final chosen = takeUnique(matched);
        if (chosen.isNotEmpty) {
          for (final line in chosen) {
            sb.writeln('- $line');
          }
        } else {
          sb.writeln(_smartClinicalDuration(topicKey, shortTitle, isEn));
        }
        return sb.toString().trim();

      case 'red_flags':
        sb.writeln(
          isMulti
              ? (isEn ? '**When to Seek Urgent Care:**' : '**متى تراجع الطبيب فوراً:**')
              : (isEn ? '**When to See a Doctor for $shortTitle:**' : '**متى يجب مراجعة الطبيب بخصوص $shortTitle؟**'),
        );
        if (primary.redFlags.trim().isNotEmpty) {
          sb.writeln('🚨 ${primary.redFlags.trim()}');
        } else {
          sb.writeln(
            isEn
                ? '- If symptoms persist beyond 48–72 hours, worsen, or disrupt daily activities.'
                : '- إذا استمرت الأعراض أكثر من 48–72 ساعة أو ازدادت شدتها.',
          );
        }
        return sb.toString().trim();

      default:
        return '';
    }
  }

  /// أزرار متابعة ذكية وديناميكية: تخفي تلقائياً أي سؤال سبق طرحه في نفس المحادثة وتعرض بدائل جديدة
  static List<String> _buildSuggestedFollowUps({
    required String category,
    String? ocrType,
    required String intent,
    List<String> answeredIntents = const [],
    String topicText = '',
    required bool inEnglish,
    List<Map<String, String>> history = const [],
    String currentQuery = '',
  }) {
    final List<String> pool;
    if (ocrType == 'lab_report' || category == 'الفحوصات') {
      pool = inEnglish
          ? [
              'How can I improve these levels?',
              'What follow-up tests are needed?',
              'When should I see a doctor?',
              'What foods should I eat or avoid?',
            ]
          : [
              'كيف أحسّن هذه النتائج؟',
              'ما الفحوصات المكملة؟',
              'متى أراجع الطبيب؟',
              'ما الأكل المسموح والممنوع؟',
            ];
    } else if (ocrType == 'medication' || category == 'الأدوية العامة') {
      pool = inEnglish
          ? [
              'What are the side effects?',
              'Any drug interactions?',
              'Best time to take it?',
              'When should I see a doctor?',
            ]
          : [
              'ما هي الآثار الجانبية؟',
              'هل له تداخلات دوائية؟',
              'ما أفضل وقت لتناوله؟',
              'متى أراجع الطبيب؟',
            ];
    } else if (intent == 'treatment') {
      final isChronic = _isChronicTopic(topicText);
      pool = inEnglish
          ? [
              'How to prevent it?',
              'What are its main symptoms?',
              'How is it diagnosed?',
              isChronic ? 'What foods should I eat or avoid?' : 'How long does it last?',
              'When to visit a doctor?',
            ]
          : [
              'كيف أقي نفسي منه؟',
              'ما هي أعراضه؟',
              'كيف يُشخّص؟',
              isChronic ? 'ما الأكل المسموح والممنوع؟' : 'كم يستمر عادةً؟',
              'متى أراجع الطبيب؟',
            ];
    } else if (intent == 'prevention') {
      pool = inEnglish
          ? [
              'What is its treatment?',
              'What are its causes?',
              'What are its main symptoms?',
              'When to visit a doctor?',
            ]
          : [
              'ماهو علاجه؟',
              'ما هي أسبابه؟',
              'ما هي أعراضه؟',
              'متى أراجع الطبيب؟',
            ];
    } else {
      pool = inEnglish
          ? [
              'What is its treatment?',
              'How to prevent it?',
              'What are its causes?',
              'How is it diagnosed?',
              'When to visit a doctor?',
            ]
          : [
              'ماهو علاجه؟',
              'كيف أقي نفسي منه؟',
              'ما هي أسبابه؟',
              'كيف يُشخّص؟',
              'متى أراجع الطبيب؟',
            ];
    }

    // Collect all normalized user questions already asked in this chat
    final askedNorm = <String>{_normAr(currentQuery)};
    for (final msg in history) {
      if ((msg['role'] ?? '') == 'user') {
        final c = _normAr(msg['content'] ?? '');
        if (c.isNotEmpty) askedNorm.add(c);
      }
    }

    final answeredSet = answeredIntents.toSet();
    final filtered = pool.where((chip) {
      final cn = _normAr(chip);
      if (askedNorm.any((a) => a == cn || (a.length >= 6 && (a.contains(cn) || cn.contains(a))))) {
        return false;
      }
      final chipIntents = detectIntents(chip);
      if (chipIntents.length == 1 && chipIntents.first != 'general' && answeredSet.contains(chipIntents.first)) {
        return false;
      }
      return true;
    }).toList();

    return filtered.take(3).toList();
  }

  static Map<String, dynamic> generateReply({
    required String query,
    required String knowledgeVersion,
  }) {
    final safety = MedicalSafetyLayer.inspectInput(query);
    if (safety.isBlocked && safety.overrideReply != null) {
      return safety.overrideReply!;
    }
    return {
      'id': 'chat_${DateTime.now().millisecondsSinceEpoch}',
      'category': 'استفسار طبي',
      'title': query.length > 28 ? '${query.substring(0, 28)}...' : query,
      'subtitle': query,
      'time': 'الآن',
      'icon': Icons.auto_awesome_rounded,
      'color': 0xFF0284C7,
      'isFavorite': false,
      'isEmergency': false,
      'source': '',
      'question': query,
      'answerText': '',
      'answerIntro': '',
      'bullets': <String>[],
      'importantNote': '',
      'footer': '',
    };
  }

  static IconData _iconForCategory(String category) {
    switch (category) {
      case 'الأمراض':
        return Icons.medical_information_rounded;
      case 'الأعراض':
        return Icons.monitor_heart_rounded;
      case 'الأدوية العامة':
        return Icons.medication_rounded;
      case 'الفحوصات':
        return Icons.biotech_rounded;
      case 'الوقاية':
        return Icons.shield_outlined;
      case 'الإسعافات الأولية':
        return Icons.emergency_rounded;
      case 'المصطلحات الطبية':
        return Icons.menu_book_rounded;
      default:
        return Icons.auto_awesome_rounded;
    }
  }

  static int _colorForCategory(String category) {
    switch (category) {
      case 'الإسعافات الأولية':
        return 0xFFDC2626;
      case 'الأدوية العامة':
        return 0xFF0F766E;
      case 'الفحوصات':
        return 0xFF7C3AED;
      case 'الوقاية':
        return 0xFF059669;
      case 'المصطلحات الطبية':
        return 0xFF2563EB;
      default:
        return 0xFF0284C7;
    }
  }

  /// تصنيف مستوى الفرز السريري التلقائي (أخضر: متابعة منزلية / أصفر: استشارة قريبة / أحمر: تقييم طارئ)
  static Map<String, String> classifyTriageLevel({
    required String query,
    required String answerText,
    required bool isEmergency,
    required bool hasWarnings,
    required bool isEn,
  }) {
    final q = _normAr(query);
    if (isEmergency || answerText.contains('🚨')) {
      return {
        'level': 'urgent',
        'label': isEn ? 'Urgent Evaluation Recommended' : 'يستدعي تقييماً طبياً عاجلاً',
      };
    }
    // Strip generic educational red-flags footer so calm single-symptom queries (e.g. "عندي صداع") don't falsely escalate!
    final bodyWithoutGenericRedFlags = answerText
        .replaceAll(RegExp(r'⚠️\s*\*\*(?:راجع الطبيب فوراً عند|Seek urgent care if):\*\*[^\n]*'), '')
        .trim();
    final isConsult = hasWarnings ||
        bodyWithoutGenericRedFlags.contains('⚠️') ||
        RegExp(r'(شديد|حاد|مستمر|يومين|اسبوع|دم|حمي|حمى|حراره|تورم|حرقه\s*(?:في\s*)?(?:ال)?بول|ضيق\s*تنفس|severe|persistent|blood|fever)').hasMatch(q);
    if (isConsult) {
      return {
        'level': 'consult',
        'label': isEn ? 'Medical Consultation Advised' : 'يُنصح بمراجعة طبيب قريباً',
      };
    }
    return {
      'level': 'self_care',
      'label': isEn ? 'Self-Care & Monitoring' : 'تثقيف ومتابعة منزلية',
    };
  }

  /// أزرار تضييق تشخيصي تفاعلية للأعراض العامة (مثل مغص البطن أو الصداع)
  static List<String> _buildNarrowingFollowUpsIfNeeded({
    required String query,
    required List<String> negated,
    required List<String> defaultFollowUps,
    required bool isEn,
  }) {
    final q = _normAr(query);
    final negJoined = negated.join(' ');
    if (RegExp(r'(مغص|الم\s*(?:في\s*)?(?:ال)?معد|الم\s*(?:في\s*)?(?:ال)?بطن|اسفل\s*(?:ال)?معد)').hasMatch(q)) {
      final chips = <String>[];
      if (!negJoined.contains('حموض')) {
        chips.add(isEn ? 'No heartburn, pain is in lower abdomen' : 'لا يوجد حموضة والألم أسفل البطن');
      }
      chips.add(isEn ? 'Accompanied by nausea or fever' : 'يصاحبه غثيان أو حرارة');
      chips.add(isEn ? 'When should I see a doctor?' : 'متى أراجع الطبيب؟');
      return chips.take(3).toList();
    }
    if (RegExp(r'(صداع|الم\s*(?:في\s*)?(?:ال)?راس|headache)').hasMatch(q)) {
      return isEn
          ? ['Pain is on one side with light sensitivity', 'No fever, started with stress', 'When should I see a doctor?']
          : ['الصداع في جانب واحد مع حساسية للضوء', 'بدون حرارة وبدأ مع الإجهاد', 'متى أراجع الطبيب؟'];
    }
    if (RegExp(r'(دوخه|دوار|dizz|vertigo)').hasMatch(q)) {
      return isEn
          ? ['Dizziness when standing up quickly', 'Room spinning with nausea', 'When should I see a doctor?']
          : ['دوخة عند الوقوف المفاجئ', 'إحساس بدوران الغرفة مع غثيان', 'متى أراجع الطبيب؟'];
    }
    if (RegExp(r'(حمي|حمى|حراره|سخونه|fever)').hasMatch(q)) {
      return isEn
          ? ['Fever with joint pain or rash', 'Fever with chills and sweating', 'When should I see a doctor?']
          : ['حمى مع ألم مفاصل أو طفح جلدي', 'حمى مع قشعريرة ورعشة', 'متى أراجع الطبيب؟'];
    }
    return defaultFollowUps;
  }

  static ({String topic, String source, List<String> followUps}) _vitalMetadata(
    String qNorm,
    bool isEn,
  ) {
    if (RegExp(r'(?:سكر|السكري|جلوكوز|غلوكوز|glucose|sugar|fbs|rbs)').hasMatch(qNorm)) {
      return (
        topic: isEn ? 'Blood Sugar' : 'سكر الدم',
        source: isEn ? 'ADA / WHO Diabetes Guidelines' : 'إرشادات السكري المعتمدة (ADA/WHO)',
        followUps: isEn
            ? ['What is normal blood sugar?', 'What is HbA1c?', 'When to visit a doctor?']
            : ['ما نسبة السكر الطبيعي؟', 'ما هو السكر التراكمي HbA1c؟', 'متى أراجع الطبيب؟'],
      );
    }
    if (RegExp(r'(?:حراره|حرارتي|حرارته|سخونه|درجه الحراره|temp|temperature|fever)').hasMatch(qNorm)) {
      return (
        topic: isEn ? 'Body Temperature / Fever' : 'الحمى ودرجة الحرارة',
        source: isEn ? 'WHO Fever Management Guidelines' : 'إرشادات التعامل مع الحمى (WHO)',
        followUps: isEn
            ? ['How to reduce fever safely?', 'Paracetamol dosage', 'When to visit a doctor?']
            : ['كيف أخفض الحرارة بأمان؟', 'جرعة الباراسيتامول', 'متى أراجع الطبيب؟'],
      );
    }
    if (RegExp(r'(?:اكسجين|الاكسجين|spo2|oxygen)').hasMatch(qNorm)) {
      return (
        topic: isEn ? 'Oxygen Saturation (SpO2)' : 'نسبة الأكسجين في الدم',
        source: isEn ? 'WHO Pulse Oximetry Guidelines' : 'إرشادات قياس الأكسجين (WHO)',
        followUps: isEn
            ? ['Normal SpO2 levels', 'Causes of low oxygen', 'When to go to ER?']
            : ['ما نسبة الأكسجين الطبيعية؟', 'أسباب نقص الأكسجين', 'متى أتوجه للطوارئ؟'],
      );
    }
    return (
      topic: isEn ? 'Blood Pressure' : 'ضغط الدم',
      source: isEn ? 'WHO / AHA Blood Pressure Guidelines' : 'إرشادات ضغط الدم المعتمدة (WHO/AHA)',
      followUps: isEn
          ? ['What is normal blood pressure?', 'How to lower blood pressure?', 'When to visit a doctor?']
          : ['ما نسبة الضغط الطبيعي؟', 'كيف أخفض ضغط الدم؟', 'متى أراجع الطبيب؟'],
    );
  }

  /// حاسبة سريرية فورية داخل الدردشة (جرعة الباراسيتامول/الإيبوبروفين للأطفال، BMI، ومحلول ORS)
  static ({String text, String topic, List<String> followUps})? _tryInlineClinicalCalculator(
    String query,
    bool isEn,
  ) {
    final q = _normAr(ArabicNormalizer.normalizeNumbers(query));

    // 1. Pediatric Paracetamol / Ibuprofen dose by weight (kg)
    final weightMatch = RegExp(r'(?:وزن(?:ه|ها|ي)?|كيلو|كجم|kg)\s*(\d{1,2}(?:\.\d)?)|(\d{1,2}(?:\.\d)?)\s*(?:كيلو|كجم|kg)').firstMatch(q);
    if (weightMatch != null) {
      final wStr = weightMatch.group(1) ?? weightMatch.group(2) ?? '';
      final kg = double.tryParse(wStr);
      if (kg != null && kg >= 3.0 && kg <= 50.0) {
        if (RegExp(r'(باراسيتامول|بنادول|ادول|فيفادول|تمبرا|خافض حراره|paracetamol|acetaminophen)').hasMatch(q)) {
          final doseMg = (kg * 15).round();
          final ml120 = (doseMg / 24.0).toStringAsFixed(1);
          final ml250 = (doseMg / 50.0).toStringAsFixed(1);
          return (
            topic: isEn ? 'Pediatric Paracetamol Dose' : 'جرعة الباراسيتامول للأطفال',
            text: isEn
                ? '**Pediatric Paracetamol Dose Calculator (Weight: ${kg.toStringAsFixed(1)} kg):**\n'
                    '- **Single Dose (15 mg/kg):** **$doseMg mg** every 6 hours as needed (max 4 doses / 24h).\n'
                    '- **Syrup 120 mg / 5 mL:** **$ml120 mL** per dose.\n'
                    '- **Syrup 250 mg / 5 mL:** **$ml250 mL** per dose.\n\n'
                    '⚠️ *Always verify the exact concentration printed on your syrup bottle and consult a pediatrician for infants under 3 months.*'
                : '**حاسبة جرعة الباراسيتامول للأطفال (الوزن: ${kg.toStringAsFixed(1)} كجم):**\n'
                    '- **الجرعة الواحدة (15 ملغ/كجم):** **$doseMg ملغ** كل 6 ساعات عند اللزوم (بحد أقصى 4 جرعات خلال 24 ساعة).\n'
                    '- **شراب بتركيز 120 ملغ / 5 مل:** **$ml120 مل** للجرعة الواحدة.\n'
                    '- **شراب بتركيز 250 ملغ / 5 مل:** **$ml250 مل** للجرعة الواحدة.\n\n'
                    '⚠️ *تأكد دائماً من تركيز الشراب المكتوب على العبوة، وراجع الطبيب للرضّع أقل من 3 أشهر.*',
            followUps: isEn
                ? ['When to see a doctor for fever?', 'Can I alternate with Ibuprofen?']
                : ['متى أراجع الطبيب للحمى؟', 'هل يمكن إعطاء بروفين مع باراسيتامول؟'],
          );
        }
        if (RegExp(r'(ايبوبروفين|بروفين|ibuprofen|brufen)').hasMatch(q)) {
          final doseMg = (kg * 10).round();
          final ml100 = (doseMg / 20.0).toStringAsFixed(1);
          return (
            topic: isEn ? 'Pediatric Ibuprofen Dose' : 'جرعة الإيبوبروفين للأطفال',
            text: isEn
                ? '**Pediatric Ibuprofen Dose Calculator (Weight: ${kg.toStringAsFixed(1)} kg):**\n'
                    '- **Single Dose (10 mg/kg):** **$doseMg mg** every 6–8 hours after food (max 3 doses / 24h).\n'
                    '- **Syrup 100 mg / 5 mL:** **$ml100 mL** per dose.\n\n'
                    '⚠️ *Do NOT give Ibuprofen to infants under 6 months, dehydrated children, or suspected Dengue fever.*'
                : '**حاسبة جرعة الإيبوبروفين للأطفال (الوزن: ${kg.toStringAsFixed(1)} كجم):**\n'
                    '- **الجرعة الواحدة (10 ملغ/كجم):** **$doseMg ملغ** كل 6–8 ساعات بعد الأكل (بحد أقصى 3 جرعات يومياً).\n'
                    '- **شراب بتركيز 100 ملغ / 5 مل:** **$ml100 مل** للجرعة الواحدة.\n\n'
                    '⚠️ *يُمنع الإيبوبروفين لمن هم أقل من 6 أشهر، أو في حالات الجفاف أو الاشتباه بحمى الضنك.*',
            followUps: isEn
                ? ['Paracetamol vs Ibuprofen', 'When to see a doctor?']
                : ['الفرق بين باراسيتامول وبروفين', 'متى أراجع الطبيب؟'],
          );
        }
        if (RegExp(r'(محلول|جفاف|ارواء|اماهه|ors)').hasMatch(q)) {
          final ors4h = (kg * 75).round();
          return (
            topic: isEn ? 'ORS Rehydration Calculator' : 'حاسبة محلول الإرواء الفموي (ORS)',
            text: isEn
                ? '**WHO Oral Rehydration Solution (ORS) Estimate (Weight: ${kg.toStringAsFixed(1)} kg):**\n'
                    '- **For mild-to-moderate dehydration (Plan B):** About **$ors4h mL** given slowly in small sips over **4 hours** (75 mL/kg).\n'
                    '- **After each watery stool:** Give an extra **${kg < 10 ? "50–100" : "100–200"} mL** to replace ongoing losses.\n\n'
                    '⚠️ *Seek urgent ER care if the child refuses to drink, vomits repeatedly, has sunken eyes, or becomes lethargic.*'
                : '**حاسبة محلول الإرواء الفموي ORS (الوزن: ${kg.toStringAsFixed(1)} كجم):**\n'
                    '- **في حالات الجفاف الخفيف إلى المتوسط (خطة WHO):** يُعطى حوالي **$ors4h مل** تدريجياً برشفات صغيرة خلال **4 ساعات** (75 مل/كجم).\n'
                    '- **بعد كل مرة إسهال مائي:** يُعطى **${kg < 10 ? "50–100" : "100–200"} مل** إضافية لتعويض الفاقد.\n\n'
                    '⚠️ *توجّه للطوارئ فوراً عند العجز عن الشرب، القيء المتكرر، غور العينين، أو الخمول الشديد.*',
            followUps: isEn
                ? ['Signs of severe dehydration', 'How to prepare ORS?']
                : ['علامات الجفاف الشديد', 'طريقة تحضير محلول الإرواء'],
          );
        }
      }
    }

    // 2. Quick BMI Calculator (e.g. "وزني 80 وطولي 175" or "bmi 80 175")
    final wBmi = RegExp(r'(?:وزني|وزن|weight)\s*(\d{2,3}(?:\.\d)?)').firstMatch(q);
    final hBmi = RegExp(r'(?:طولي|طول|height)\s*(\d{3})').firstMatch(q);
    if (wBmi != null && hBmi != null) {
      final w = double.tryParse(wBmi.group(1)!) ?? 0;
      final hCm = double.tryParse(hBmi.group(1)!) ?? 0;
      if (w >= 25 && w <= 250 && hCm >= 100 && hCm <= 230) {
        final hM = hCm / 100.0;
        final bmi = w / (hM * hM);
        final catAr = bmi < 18.5
            ? 'نقص في الوزن'
            : (bmi < 25.0
                ? 'وزن طبيعي وصحي'
                : (bmi < 30.0 ? 'زيادة في الوزن' : 'سمنة'));
        final catEn = bmi < 18.5
            ? 'Underweight'
            : (bmi < 25.0 ? 'Normal Weight' : (bmi < 30.0 ? 'Overweight' : 'Obesity'));
        return (
          topic: isEn ? 'Body Mass Index (BMI)' : 'مؤشر كتلة الجسم (BMI)',
          text: isEn
              ? '**BMI Calculation (${w.toStringAsFixed(0)} kg, ${hCm.toStringAsFixed(0)} cm):**\n'
                  '- **Your BMI:** **${bmi.toStringAsFixed(1)} kg/m²** — **$catEn**.\n'
                  '- *Healthy adult reference range: 18.5 – 24.9 kg/m².*'
              : '**حساب مؤشر كتلة الجسم (الوزن ${w.toStringAsFixed(0)} كجم، الطول ${hCm.toStringAsFixed(0)} سم):**\n'
                  '- **مؤشر كتلة الجسم (BMI):** **${bmi.toStringAsFixed(1)}** — التصنيف: **$catAr**.\n'
                  '- *النطاق الصحي للبالغين: 18.5 إلى 24.9.*',
          followUps: isEn
              ? ['Healthy weight tips', 'Ideal daily water intake']
              : ['نصائح للوزن الصحي', 'الاحتياج اليومي من الماء'],
        );
      }
    }
    return null;
  }

  /// توجيه ذكي للتخصص الطبي الأنسب حسب المرض أو العرض
  static String? _suggestMedicalSpecialty({
    required String category,
    required String topicText,
    required bool isEn,
  }) {
    if (category == 'الأدوية العامة' || category == 'المصطلحات الطبية' || category == 'الإسعافات الأولية') {
      return null;
    }
    final t = _normAr(topicText);
    String? ar;
    String? en;
    if (RegExp(r'(قلب|ذبحه|خفقان|ضغط|شرايين|heart|cardiac|hypertension)').hasMatch(t)) {
      ar = 'أمراض القلب والأوعية الدموية / الباطنية';
      en = 'Cardiology / Internal Medicine';
    } else if (RegExp(r'(صداع|شقيقه|اعصاب|عصب|صرع|تنميل|سكته|دوار|migraine|headache|neuro|epilepsy|stroke)').hasMatch(t)) {
      ar = 'طب الأعصاب / الباطنية';
      en = 'Neurology / Internal Medicine';
    } else if (RegExp(r'(ربو|سعال|رئه|تنفس|صدر|شعب|asthma|cough|pneumonia|copd)').hasMatch(t)) {
      ar = 'الأمراض الصدرية والتنفسية / الباطنية';
      en = 'Pulmonology / Internal Medicine';
    } else if (RegExp(r'(معده|قولون|بطن|اسهال|امساك|ارتجاع|قرحه|كبد|مراره|جرثومه|gastritis|gerd|ibs|diarrhea|liver|ulcer)').hasMatch(t)) {
      ar = 'الجهاز الهضمي والكبد / الباطنية';
      en = 'Gastroenterology / Internal Medicine';
    } else if (RegExp(r'(سكري|غده|درقيه|هرمون|diabetes|thyroid|endocrin)').hasMatch(t)) {
      ar = 'الغدد الصماء والسكري / الباطنية';
      en = 'Endocrinology / Internal Medicine';
    } else if (RegExp(r'(كليه|كلي|مسالك|بول|حصوات|بروستات|kidney|uti|renal|stone)').hasMatch(t)) {
      ar = 'المسالك البولية وأمراض الكلى';
      en = 'Urology / Nephrology';
    } else if (RegExp(r'(جلد|طفح|اكزيما|صدفيه|حب شباب|حكه|ثعلبه|بهاق|skin|rash|eczema|acne|dermat)').hasMatch(t)) {
      ar = 'الأمراض الجلدية';
      en = 'Dermatology';
    } else if (RegExp(r'(عين|رمد|زغلل|مياه بيضاء|جلوكوما|eye|vision|conjunctiv)').hasMatch(t)) {
      ar = 'طب وجراحة العيون';
      en = 'Ophthalmology';
    } else if (RegExp(r'(اذن|انف|حنجره|لوز|جيوب|حلق|ear|sinus|tonsil|throat)').hasMatch(t)) {
      ar = 'الأنف والأذن والحنجرة (ENT)';
      en = 'ENT (Otolaryngology)';
    } else if (RegExp(r'(ظهر|مفاصل|عظام|انزلاق|غضروف|نقرس|روماتيزم|back pain|arthritis|gout|disc)').hasMatch(t)) {
      ar = 'العظام والمفاصل / الروماتيزم';
      en = 'Orthopedics / Rheumatology';
    } else if (RegExp(r'(حمل|حامل|دوره|مبيض|رحم|نسائ|pregnan|pcos|menstru)').hasMatch(t)) {
      ar = 'أمراض النساء والولادة';
      en = 'Obstetrics & Gynecology (OB/GYN)';
    } else if (RegExp(r'(طفل|اطفال|رضيع|تطعيم|pediatric|child|infant)').hasMatch(t)) {
      ar = 'طب الأطفال';
      en = 'Pediatrics';
    } else if (RegExp(r'(قلق|اكتئاب|نوم|ارق|هلع|نفسي|anxiety|depress|insomnia)').hasMatch(t)) {
      ar = 'الطب النفسي';
      en = 'Psychiatry';
    } else if (RegExp(r'(ضنك|ملاريا|تيفوئيد|كوليرا|حمي|عدوي|dengue|malaria|typhoid|cholera|fever)').hasMatch(t)) {
      ar = 'الأمراض الباطنية / الحميات والأمراض المعدية';
      en = 'Internal Medicine / Infectious Diseases';
    }
    if (ar == null) return null;
    return isEn ? '🩺 **Recommended Specialty:** $en' : '🩺 **التخصص الطبي الأنسب:** $ar';
  }

  /// وضع المقارنة الذكي بين مرضين أو دواءين (مثل "الفرق بين باراسيتامول وبروفين" أو "الفرق بين الضنك والملاريا")
  static Future<({String text, String topic, String category, String source, List<String> followUps})?> _tryComparisonQuery(
    String query,
    bool isEn,
  ) async {
    final q = _normAr(query);
    final arMatch = RegExp(
      r'(?:الفرق\s+بين|مقارنه\s+بين|قارن\s+بين)\s+(.+?)\s+(?:و|وبين|ام|أو)\s+(.+)',
    ).firstMatch(q);
    final enMatch = RegExp(
      r'(?:difference\s+between|compare)\s+(.+?)\s+(?:and|vs\.?|versus)\s+(.+)|^(.+?)\s+vs\.?\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(q);

    String? partA;
    String? partB;
    if (arMatch != null) {
      partA = arMatch.group(1)?.trim();
      partB = arMatch.group(2)?.trim();
    } else if (enMatch != null) {
      partA = (enMatch.group(1) ?? enMatch.group(3))?.trim();
      partB = (enMatch.group(2) ?? enMatch.group(4))?.trim();
    }
    if (partA == null || partB == null || partA.length < 2 || partB.length < 2) {
      return null;
    }

    final results = await Future.wait([
      HybridRagEngine.instance.search(partA, topK: 1),
      HybridRagEngine.instance.search(partB, topK: 1),
    ]);
    final resA = results[0];
    final resB = results[1];
    if (!resA.isHighConfidence || !resB.isHighConfidence || resA.chunks.isEmpty || resB.chunks.isEmpty) {
      return null;
    }
    final a = resA.chunks.first;
    final b = resB.chunks.first;
    if (a.id == b.id) return null;

    final titleA = _cleanShortTitle(a.title, stripEnglishParens: !isEn);
    final titleB = _cleanShortTitle(b.title, stripEnglishParens: !isEn);
    final linesA = a.content.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).take(3).toList();
    final linesB = b.content.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).take(3).toList();

    final sb = StringBuffer();
    sb.writeln(isEn ? '**Comparison: $titleA vs. $titleB**' : '**مقارنة طبية: $titleA مقابل $titleB**');
    sb.writeln();
    sb.writeln('**1. $titleA:**');
    for (final l in linesA) {
      sb.writeln('- ${_humanizeKbLine(l, isFirstLine: false).replaceFirst(RegExp(r'^-\s*'), '')}');
    }
    sb.writeln();
    sb.writeln('**2. $titleB:**');
    for (final l in linesB) {
      sb.writeln('- ${_humanizeKbLine(l, isFirstLine: false).replaceFirst(RegExp(r'^-\s*'), '')}');
    }

    final inters = DrugInteractionService.checkTextForMultipleDrugs('$titleA ${a.englishTerm} $titleB ${b.englishTerm}');
    if (inters.isNotEmpty) {
      sb.writeln();
      sb.writeln(isEn ? '⚠️ **Interaction Note:** ${inters.first.summaryEn}' : '⚠️ **تنبيه تداخل دوائي بينهما:** ${inters.first.summaryAr}');
    }

    return (
      text: sb.toString().trim(),
      topic: '$titleA vs $titleB',
      category: a.category,
      source: a.sourceName == b.sourceName ? a.sourceName : '${a.sourceName} / ${b.sourceName}',
      followUps: isEn
          ? ['Side effects of $titleA', 'Side effects of $titleB', 'When to visit a doctor?']
          : ['معلومات أكثر عن $titleA', 'معلومات أكثر عن $titleB', 'متى أراجع الطبيب؟'],
    );
  }

  /// بناء بطاقة إرشاد طارئ غنية ومفصلة حسب الأعراض المذكورة بدلاً من جملة واحدة مقتضبة
  static String _buildRichEmergencyGuidance({
    required String query,
    required String banner,
    required bool inEnglish,
    required bool isDetailed,
  }) {
    final norm = _normAr(query);
    final hasChest = norm.contains('صدر') || norm.contains('سدر') || norm.contains('سطر') || norm.contains('chest');
    final hasFeverOrCough = norm.contains('حمي') || norm.contains('سخون') || norm.contains('حراره') || norm.contains('سعال') || norm.contains('كحه') || norm.contains('fever') || norm.contains('cough');
    final hasAbdomen = norm.contains('مغص') || norm.contains('بطن') || norm.contains('معده') || norm.contains('abdom');
    final hasBreath = norm.contains('تنفس') || norm.contains('كتمه') || norm.contains('breath');
    final hasNeuro = norm.contains('لسان') || norm.contains('شلل') || norm.contains('وجه') || norm.contains('اغماء') || norm.contains('وعي') || norm.contains('تشنج') || norm.contains('stroke') || norm.contains('seizure');
    final hasBleed = norm.contains('نزيف') || norm.contains('دم') || norm.contains('bleed');

    final sb = StringBuffer();
    sb.writeln(banner);
    sb.writeln();

    if (inEnglish) {
      sb.writeln('**Why These Symptoms Require Urgent Evaluation:**');
      if (hasChest && hasFeverOrCough) {
        sb.writeln('- Chest pain combined with fever and cough can signal acute pneumonia, pleurisy, or a cardiopulmonary emergency that requires physical examination, pulse oximetry, and possibly ECG/chest X-ray.');
      } else if (hasChest && hasAbdomen) {
        sb.writeln('- Combined chest pain and abdominal pain/fever requires urgent evaluation to rule out acute cardiac, pulmonary, or upper-abdominal emergencies.');
      } else if (hasChest) {
        sb.writeln('- New or unexplained chest pain/pressure must be evaluated urgently to rule out acute coronary syndrome, pulmonary embolism, or acute chest infection.');
      } else if (hasNeuro) {
        sb.writeln('- Sudden slurred speech, facial weakness, fainting, or seizures are time-critical neurological red flags.');
      } else if (hasBleed) {
        sb.writeln('- Heavy bleeding or vomiting/coughing blood requires immediate emergency stabilization.');
      } else if (hasBreath) {
        sb.writeln('- Severe shortness of breath or inability to breathe can worsen rapidly and needs immediate oxygen and clinical assessment.');
      } else {
        sb.writeln('- Your symptoms match high-risk clinical red flags that cannot be safely assessed through chat alone.');
      }
      sb.writeln();
      sb.writeln('**Immediate Safety Steps While Seeking Care:**');
      sb.writeln('- Rest in a comfortable upright or semi-sitting position and avoid any physical exertion.');
      sb.writeln('- Do not drive yourself if you feel dizzy, faint, short of breath, or have severe chest pain.');
      sb.writeln('- Bring a list of your current medications and chronic conditions for the emergency physician.');
      if (isDetailed) {
        sb.writeln();
        sb.writeln('**Key Details to Share With the Emergency Doctor:**');
        sb.writeln('- Exact onset time, severity (1–10), and whether the pain spreads to the arm, neck, jaw, or back.');
        sb.writeln('- Measured temperature, oxygen/blood pressure readings if available, and any known heart/lung disease.');
      }
      sb.writeln();
      sb.writeln('🩺 **Recommended Department:** Emergency Department (ER)');
      return sb.toString().trim();
    }

    sb.writeln('**🔍 لماذا تحتاج هذه الأعراض تقييماً طبياً فورياً؟**');
    if (hasChest && hasFeverOrCough) {
      sb.writeln('- اجتماع **ألم الصدر مع الحمى والسعال** قد يشير إلى التهاب رئوي حاد أو التهاب غشاء الجنب، كما يستدعي استبعاد أي طارئ قلبي أو تنفسي عبر الفحص السريري وقياس الأكسجين وتخطيط القلب أو الأشعة.');
    } else if (hasChest && hasAbdomen) {
      sb.writeln('- اجتماع **ألم الصدر مع المغص أو الحمى** يستوجب تقييماً عاجلاً لاستبعاد الطوارئ القلبية أو الصدرية أو التهابات أعلى البطن والمرارة الحادة.');
    } else if (hasChest) {
      sb.writeln('- **ألم أو ضغط الصدر** من أهم علامات الخطر التي تتطلب استبعاد الذبحة الصدرية أو الجلطة القلبية أو الرئوية بسرعة في قسم الطوارئ.');
    } else if (hasNeuro) {
      sb.writeln('- **ثقل اللسان أو ضعف الوجه أو الإغماء أو التشنجات** علامات عصبية حرجة يكون فيها الوقت عاملاً حاسماً في العلاج.');
    } else if (hasBleed) {
      sb.writeln('- **النزيف الشديد أو تقيؤ/سعال الدم** يتطلب تقييماً إسعافياً عاجلاً لتعويض السوائل وتحديد مصدر النزيف.');
    } else if (hasBreath) {
      sb.writeln('- **ضيق التنفس الشديد أو الكتمة** قد يتطور بسرعة ويحتاج إلى قياس تشبع الأكسجين وتقييم تنفسي عاجل.');
    } else {
      sb.writeln('- الأعراض المذكورة تتضمن علامات خطر سريرية لا يمكن الاطمئنان عليها عبر المحادثة وحدها.');
    }
    sb.writeln();
    sb.writeln('**✅ خطوات السلامة الفورية لحين الوصول للطوارئ:**');
    sb.writeln('- اجلس في وضع مريح نصف جالس وتجنب أي مجهود بدني أو مشي لمسافات.');
    sb.writeln('- لا تقد السيارة بنفسك عند وجود ألم صدر أو دوخة أو ضيق تنفس، واطلب مرافقة شخص أو اتصل بالإسعاف.');
    sb.writeln('- لا تتناول مسكنات أو مضادات التهاب عشوائية قبل الفحص (خاصة مع وجود مغص أو نزيف محتمل).');
    if (isDetailed) {
      sb.writeln();
      sb.writeln('**📋 معلومات مهمة أخبر بها طبيب الطوارئ فور وصولك:**');
      sb.writeln('- متى بدأ الألم بالضبط، وهل يزداد مع السعال والتنفس العميق أم مع المجهود، وهل ينتشر للذراع أو الفك أو الظهر؟');
      sb.writeln('- درجة الحرارة المقاسة، وهل لديك أمراض مزمنة (ضغط، سكري، ربو، قلب) وأسماء الأدوية التي تتناولها حالياً.');
    }
    sb.writeln();
    sb.writeln('🩺 **التخصص الأنسب:** قسم الطوارئ / الباطنية العاجلة');
    return sb.toString().trim();
  }

  /// أزرار متابعة ذكية تظهر أسفل بطاقة الطوارئ لمساعدة المستخدم على توضيح شدة الأعراض
  static List<String> _buildEmergencyFollowUps({
    required String query,
    required bool inEnglish,
  }) {
    final norm = _normAr(query);
    if (norm.contains('صدر') || norm.contains('سدر') || norm.contains('سطر') || norm.contains('chest')) {
      return inEnglish
          ? [
              'What causes chest pain with cough?',
              'Mild cough without chest pain or shortness of breath',
              'Warning signs of pneumonia',
            ]
          : [
              'ما أسباب ألم الصدر عند السعال؟',
              'عندي كحة وحمى بدون ألم في الصدر ولا ضيق تنفس',
              'ما هي أعراض الالتهاب الرئوي؟',
            ];
    }
    return inEnglish
        ? [
            'What should I tell the emergency doctor?',
            'First aid steps while waiting for help',
          ]
        : [
            'ماذا أخبر طبيب الطوارئ عند الوصول؟',
            'ما هي الإسعافات الأولية لحين الوصول للمستشفى؟',
          ];
  }
}
