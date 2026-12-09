import 'dart:collection';
import 'dart:io';
import 'package:flutter/material.dart';
import '../core/l10n/app_strings.dart';
import 'drug_interaction_service.dart';
import 'health_profile_service.dart';
import 'hybrid_rag_engine.dart';
import 'local_llm_service.dart';
import 'medical_ocr_analyzer.dart';
import 'medical_safety_layer.dart';

/// منسق الذكاء الطبي (MEDIQ AI Pipeline v1.4 — الحل النهائي للسرعة والدقة)
/// - إجابات فورية (< 50ms) وواضحة ومنطقية بأسلوب Gemini عبر محرك التركيب السريري متعدد الأعراض
/// - ذاكرة تخزين مؤقت LRU لآخر 30 إجابة (< 5ms عند التكرار)
/// - يمنع تعليق "جاري التفكير" نهائياً في وضعي «فوري» و«سريع»، ويشغّل Qwen2.5-3B فقط في وضع «مفصّل» أو للأسئلة خارج قاعدة المعرفة مع فلترة كاملة للحروف الصينية
class MedicalRagService {
  static final LinkedHashMap<String, Map<String, dynamic>> _answerCache =
      LinkedHashMap<String, Map<String, dynamic>>();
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

  static String _normAr(String s) {
    return HybridRagEngine.stripDiacritics(s)
        .trim()
        .toLowerCase()
        .replaceAll('؟', '')
        .replaceAll('?', '')
        .replaceAll(RegExp(r'\s+'), ' ');
  }

  /// تنظيف واختصار عنوان السجل ومنع انقلاب الأقواس الإنجليزية داخل النص العربي (RTL Bidi Fix)
  static String _cleanShortTitle(String title) {
    var t = title.trim();
    t = t.replaceAll(RegExp(r'\s*-\s*(معلومات وتحذيرات السلامة|معلومات دوائية عامة|إرشادات السلامة)'), '');
    // Wrap Latin parentheticals like (Aspirin) or (Eczema / Atopic Dermatitis) in LRE/PDF markers
    t = t.replaceAllMapped(RegExp(r'\(([A-Za-z][^)]*)\)'), (m) => '‎(${m.group(1)})‎');
    return t.trim();
  }

  /// مصنف النوايا المتعددة: يلتقط كل ما سأل عنه المستخدم بالضبط (سؤال واحد أو مركّب)
  static Set<String> _detectAllIntents(String query) {
    final q = _normAr(query);
    final intents = <String>{};
    if (RegExp(r'(تداخل|تفاعل|يتعارض|تعارض|مع ادويه|interact)').hasMatch(q)) {
      intents.add('interactions');
    }
    if (RegExp(r'((?:ال)?اثار\s+(?:ال)?جانبي|(?:ال)?اعراض\s+(?:ال)?جانبي|اضرار|مخاطر الدواء|side effect|adverse)').hasMatch(q)) {
      intents.add('side_effects');
    }
    if (RegExp(r'(حامل|الحمل|رضاع|مرضع|اطفال|طفل|رضيع|pregnant|pregnancy|breastfeed|child|kids)').hasMatch(q)) {
      intents.add('pregnancy_kids');
    }
    if (RegExp(r'(بديل|بدائل|دواء اخر|غيره|alternative|substitute)').hasMatch(q)) {
      intents.add('alternatives');
    }
    if (RegExp(r'(افضل وقت|وقت تناول|وقت لتناول|طريقه استخدام|طريقه استعمال|كيف يستخدم|كيف استعمل|كيف اتناول|قبل الاكل|بعد الاكل|جرعه|جرعته|جرعتها|كيف يوخذ|كم حبه|best time|dosage|dose|how to take|how to use|before food|after food)').hasMatch(q)) {
      intents.add('timing_dosage');
    }
    if (RegExp(r'(فحوصات|فحص|تشخيص|كيف يشخص|تحليل|تحاليل|diagnos|test|lab|workup)').hasMatch(q)) {
      intents.add('diagnosis');
    }
    if (RegExp(r'(الاكل المسموح|الاكل الممنوع|كيف احسن|تحسين هذه النتائج|غذاء|طعام|نظام غذائي|مشروب|رياضه|نمط حياه|diet|food|eat|lifestyle|improve)').hasMatch(q)) {
      intents.add('diet_lifestyle');
    }
    if (RegExp(r'(كم يستمر|كم يدوم|مده الشفاء|متي يشفي|هل يشفي|مزمن|how long|duration|recovery|prognosis)').hasMatch(q)) {
      intents.add('duration_prognosis');
    }
    if (RegExp(r'(متي اراجع|متي ازور|خطير|طوارئ|علامات الخطر|see a doctor|visit a doctor|emergency|red flag)').hasMatch(q)) {
      intents.add('red_flags');
    }
    if (RegExp(r'(علاج|يعالج|اعالج|تخفيف|تخلص|كيف اتعامل|treat|cure|manage|therapy)').hasMatch(q)) {
      intents.add('treatment');
    }
    if (RegExp(r'(وقاي|اقي|تجنب|منع|prevent|avoid|protect)').hasMatch(q)) {
      intents.add('prevention');
    }
    if (RegExp(r'(اعراض|علامات|symptom|sign)').hasMatch(q) && !intents.contains('side_effects')) {
      intents.add('symptoms');
    }
    if (RegExp(r'(اسباب|سبب|لماذا|cause|why)').hasMatch(q)) {
      intents.add('causes');
    }
    if (RegExp(r'(فائده|فوائد|اهميه|استخدام|يستخدم ل|تعريف|وظيفه|ما هو|ما هي|ماهو|ماهي|ما فائده|ما اهميه|what is|definition|benefit|benefits|used for|purpose|role of)').hasMatch(q)) {
      intents.add('definition_benefit');
    }
    return intents;
  }

  /// مصنف النوايا الشامل (15 نية طبية — يتجاهل التشكيل و"ال" التعريف)
  static String _detectIntent(String query) {
    final intents = _detectAllIntents(query);
    const priority = [
      'interactions',
      'side_effects',
      'pregnancy_kids',
      'alternatives',
      'timing_dosage',
      'diagnosis',
      'diet_lifestyle',
      'duration_prognosis',
      'red_flags',
      'treatment',
      'prevention',
      'symptoms',
      'causes',
      'definition_benefit',
    ];
    for (final p in priority) {
      if (intents.contains(p)) return p;
    }
    return 'general';
  }

  /// إظهار تحذير «علامات تستدعي الطبيب فوراً» فقط عند السؤال عن الخطورة أو وجود شكوى شخصية
  static bool _shouldShowRedFlags(
    String query,
    Set<String> intents, {
    bool hasSyndromeIntro = false,
  }) {
    if (hasSyndromeIntro || intents.contains('red_flags')) return true;
    final q = _normAr(query);
    return RegExp(
      r'(عندي|اشعر|اعاني|احس|اصبت|ابني|بنتي|طفلي|امي|ابي|والدي|والدتي|خطير|مقلق|طوارئ|شديد|مستمر|i have|my |feeling|dangerous|urgent|severe)',
    ).hasMatch(q);
  }

  /// تصنيف كل سطر في سجل قاعدة المعرفة حسب عنوان القسم (قبل النقطتين) لمنع التطابقات الخاطئة
  static String _classifyLineSection(String line) {
    final clean = line.trim().replaceFirst(RegExp(r'^[•\-\*]+\s*'), '');
    final colonIdx = clean.indexOf(':');
    if (colonIdx > 0 && colonIdx <= 35) {
      final header = _normAr(clean.substring(0, colonIdx));
      if (RegExp(r'(اعراض|علامات|symptom|sign)').hasMatch(header)) return 'symptoms';
      if (RegExp(r'(اسباب|سبب|عوامل الخطور|cause|risk factor)').hasMatch(header)) return 'causes';
      if (RegExp(r'(علاج|ادار|رعاي|اسعاف|تعامل|treatment|manage|care)').hasMatch(header)) return 'treatment';
      if (RegExp(r'(وقاي|ارشادات وقائي|تثقيف غذائي|نمط|prevent|lifestyle|diet)').hasMatch(header)) return 'prevention';
      if (RegExp(r'(تشخيص|فحوصات|فحص|تحليل|قيم طبيعي|متابع|diagnos|test|lab)').hasMatch(header)) return 'diagnosis';
      if (RegExp(r'(ملاحظه امان|تنويه|تحذير|اثار جانبي|تداخل|موانع|safety|warning|caution|side effect)').hasMatch(header)) return 'safety';
      if (RegExp(r'(تعريف|فائد|اهميه|استخدام|تصنيف|غرض من الفحص|نظره عامه|definition|benefit|use|purpose|overview)').hasMatch(header)) return 'definition_benefit';
    }
    return 'other';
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

  /// تحليل سريري منطقي للأعراض المجتمعة (Syndrome Reasoning) بأسلوب واضح ومباشر مثل Gemini
  static String? _synthesizeSyndromeIntro(String normalizedQuery, bool isEn) {
    final q = normalizedQuery.toLowerCase();
    final hasFever = q.contains('حمى') || q.contains('حرارة') || q.contains('سخون') || q.contains('fever');
    final hasCough = q.contains('سعال') || q.contains('كح') || q.contains('cough');
    final hasChest = q.contains('صدر') || q.contains('سطر') || q.contains('chest');
    final hasAbdomen = q.contains('بطن') || q.contains('معد') || q.contains('مغص') || q.contains('abdom') || q.contains('stomach');
    final hasHeadache = q.contains('صداع') || q.contains('رأس') || q.contains('راس') || q.contains('headache');
    final hasSob = q.contains('ضيق تنفس') || q.contains('ضيق نفس') || q.contains('كتم') || q.contains('shortness of breath');
    final hasVomit = q.contains('قيء') || q.contains('غثيان') || q.contains('استفراغ') || q.contains('vomit');
    final hasDiarrhea = q.contains('إسهال') || q.contains('اسهال') || q.contains('diarrhea');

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

    final hasCold = q.contains('زكام') || q.contains('رشح') || q.contains('برد') || q.contains('إنفلونزا') || q.contains('انفلونزا') || q.contains('cold') || q.contains('flu');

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
    final hasChills = q.contains('قشعريرة') || q.contains('رعشة') || q.contains('تعرق') || q.contains('chills');
    final hasUrinary = q.contains('بول') || q.contains('تبول') || q.contains('حرقة') || q.contains('حرقان بول') || q.contains('urin');
    final hasFlank = q.contains('خاصرة') || q.contains('كلية') || q.contains('كلى') || q.contains('جنب') || q.contains('flank');
    final hasVision = q.contains('زغلل') || q.contains('رؤية') || q.contains('ضباب') || q.contains('vision');
    final hasBp = q.contains('ضغط') || q.contains('hypertension') || q.contains('blood pressure');
    final hasEar = q.contains('أذن') || q.contains('اذن') || q.contains('ear');
    final hasThroat = q.contains('حلق') || q.contains('لوز') || q.contains('بلع') || q.contains('throat');
    final hasNightSweat = q.contains('تعرق ليلي') || q.contains('نقص وزن') || q.contains('دم مع السعال') || q.contains('night sweat');
    final hasThirst = q.contains('عطش') || q.contains('كثرة تبول') || q.contains('thirst');
    final hasDizzy = q.contains('دوار') || q.contains('دوخ') || q.contains('شحوب') || q.contains('إرهاق') || q.contains('dizz');
    final hasBack = q.contains('ظهر') || q.contains('back');
    final hasNumb = q.contains('تنميل') || q.contains('خدر') || q.contains('ساق') || q.contains('numb');
    final hasHeartburn = q.contains('حرقان') || q.contains('حموضة') || q.contains('ارتجاع') || q.contains('heartburn');
    final hasSwelling = q.contains('تورم') || q.contains('انتفاخ الشفاه') || q.contains('حكة') || q.contains('swelling');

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
    void Function(String partialText)? onStreamUpdate,
  }) async {
    final totalSw = Stopwatch()..start();
    final isEn = ocrRawText != null && query.trim().isEmpty
        ? !AppStrings.isAr
        : AppStrings.isEnglishText(query);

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
        'isEmergency': false,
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
        'answerText': labImproveAns,
        'answerIntro': labImproveAns,
        'bullets': <String>[],
        'importantNote': '',
        'footer': '',
        'engineMode': 'clinical_lab_followup',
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

    final intent = _detectIntent(query);
    final isDetailed = responseMode == 'detailed';
    final isInstantOnly = responseMode == 'instant';

    // 0.5 Smart LRU Answer Cache lookup (< 5ms for repeated questions without image)
    final profileFp = HealthProfileService.instance.current.cacheFingerprint;
    final cacheKey = '${responseMode}_${isEn ? "en" : "ar"}_${profileFp}_${conversationTopic ?? ""}_${intent}_${_normAr(query)}';
    if (!bypassCache && ocrRawText == null && _answerCache.containsKey(cacheKey)) {
      final cached = Map<String, dynamic>.from(_answerCache[cacheKey]!);
      cached['id'] = 'chat_${DateTime.now().millisecondsSinceEpoch}';
      cached['time'] = isEn ? 'Now' : 'الآن';
      cached['latencyMs'] = totalSw.elapsedMilliseconds;
      cached['engineMode'] = 'smart_cache_instant';
      return cached;
    }

    // 1. فحص السلامة والطوارئ
    final safety = MedicalSafetyLayer.inspectInput(query);
    if (safety.isBlocked && safety.overrideReply != null) {
      return safety.overrideReply!;
    }

    // 2. تحليل وتفسير صورة فحص مخبري أو دواء (إذا أُرسلت صورة)
    OcrMedicalAnalysis? ocrAnalysis;
    if (ocrRawText != null && ocrRawText.trim().isNotEmpty) {
      ocrAnalysis = MedicalOcrAnalyzer.analyze(ocrRawText);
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

    final searchRes = await HybridRagEngine.instance.searchMultiSymptom(
      searchQuery,
      conversationTopic: conversationTopic,
    );

    final hasGroundedMatch = searchRes.isHighConfidence && searchRes.chunks.isNotEmpty;
    final primary = hasGroundedMatch ? searchRes.chunks.first : null;
    final normalizedQuery = HybridRagEngine.normalizeDialect(query);
    final syndromeIntro = ocrAnalysis == null ? _synthesizeSyndromeIntro(normalizedQuery, isEn) : null;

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

    final isFreeFormFollowUp = conversationTopic != null &&
        conversationTopic.trim().isNotEmpty &&
        HybridRagEngine.isFollowUpQuery(query) &&
        intent == 'general';

    final shouldInvokeLocalLlm = !isInstantOnly &&
        Platform.isAndroid &&
        LocalLlmService.instance.isReady &&
        (isDetailed || !hasInstantVerifiedAnswer || isFreeFormFollowUp || bypassCache);

    final isFollowUpTurn = conversationTopic != null &&
        conversationTopic.trim().isNotEmpty &&
        HybridRagEngine.isFollowUpQuery(query);

    // Pre-build verified KB / OCR / warnings section BEFORE invoking LLM so users see it immediately (<5ms)
    final instantBuf = StringBuffer();
    if (personalWarnings.isNotEmpty) {
      for (final w in personalWarnings) {
        instantBuf.writeln(w);
      }
      instantBuf.writeln();
    }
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

    String verifiedSource = '';
    if (ocrAnalysis != null && ocrAnalysis.hasStructuredFindings) {
      final structured = ocrAnalysis.formatStructuredSummary(inEnglish: isEn);
      if (structured.isNotEmpty) instantBuf.writeln(structured);
      if (primary != null) verifiedSource = primary.sourceName;
    } else if (syndromeIntro != null || hasGroundedMatch) {
      if (syndromeIntro != null) {
        instantBuf.writeln(syndromeIntro);
        if (searchRes.chunks.isNotEmpty) instantBuf.writeln();
      }
      final queryIntents = _detectAllIntents(query);
      final showRedFlags = _shouldShowRedFlags(
        query,
        queryIntents,
        hasSyndromeIntro: syndromeIntro != null,
      );
      if (searchRes.chunks.isNotEmpty) {
        instantBuf.writeln(_formatMultiSymptomKbReply(
          chunks: searchRes.chunks,
          intent: intent,
          intents: queryIntents,
          showRedFlags: showRedFlags,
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
    // Dynamic token budget: fast 2-point note (100 tokens) when KB already answered instantly, 160 for open/OCR
    final targetMaxTokens = instantBaseText.isNotEmpty
        ? 100
        : (isDetailed ? 160 : 130);

    if (shouldInvokeLocalLlm) {
      // Immediately display verified KB answer while local AI streams its concise tailored note underneath
      if (instantBaseText.isNotEmpty && onStreamUpdate != null) {
        onStreamUpdate(
          '$instantBaseText\n\n$aiSectionHeader\n${isEn ? "_Generating tailored insight..._" : "_جاري صياغة التوضيح المخصص..._"}',
        );
      }

      final systemPrompt = ocrAnalysis != null
          ? (isEn
              ? 'MEDIQ AI lab interpreter. Answer in clean English in 3 brief bullets; no raw OCR copy.'
              : 'أنت MEDIQ AI. فسّر النتائج بالعربية الفصحى فقط في 3 نقاط مختصرة دون نسخ النص الخام.')
          : instantBaseText.isNotEmpty
              ? (isEn
                  ? 'MEDIQ AI. Answer ONLY what the user asked in 2 brief English bullets; do not repeat definition, symptoms, or prevention unless asked.'
                  : 'أنت MEDIQ AI. أجب بالعربية الفصحى فقط على قدر السؤال المطلوب في نقطتين مختصرتين دون تكرار التعريف أو الأعراض أو الوقاية إلا إذا طُلبت.')
              : (isEn
                  ? 'MEDIQ AI. Answer ONLY what the user asked in 3 concise English bullets.'
                  : 'أنت MEDIQ AI. أجب بالعربية الفصحى فقط على قدر السؤال المطلوب في 3 نقاط مختصرة ومباشرة.');

      final userBuf = StringBuffer();
      final profileLine = profile.compactPromptNote(inEnglish: isEn);
      if (profileLine.isNotEmpty) {
        userBuf.writeln(profileLine);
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
        if (primary != null) {
          final hintSource = instantBaseText.isNotEmpty
              ? instantBaseText.replaceAll('\n', ' ').trim()
              : primary.content.split('\n').first.trim();
          final hint = hintSource.length > 160 ? '${hintSource.substring(0, 160)}...' : hintSource;
          userBuf.writeln('${isEn ? "Context" : "سياق"} (${primary.title}): $hint');
        }
        if (isFollowUpTurn) {
          userBuf.writeln('${isEn ? "Topic" : "الموضوع"}: $conversationTopic — $query');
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
          // Skip chat history on standalone new-topic queries to cut prefill latency nearly in half
          history: (ocrAnalysis != null || !isFollowUpTurn)
              ? const []
              : (history.length > 4 ? history.sublist(history.length - 4) : history),
          maxTokens: targetMaxTokens,
          temperature: 0.18,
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
            if ((delta >= 120 && isBoundary) || delta >= 260) {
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
        final sanitized = MedicalSafetyLayer.sanitizeGeneratedOutput(sb.toString());
        if (sanitized.length >= 16) {
          llmAnswer = sanitized;
          engineMode = 'qwen2.5_3b_local';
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
      } else if (llmAnswer != null && (isDetailed || isFreeFormFollowUp || bypassCache)) {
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
    } else {
      outBuf.writeln(
        isEn
            ? 'No exact match found in the built-in local KB and the local AI model is not loaded yet.\n- Open **Settings → Local AI Model** and tap **Scan Downloads**.'
            : 'لم يتطابق السؤال مع سجل مدمج، والنموذج الذكي المحلي غير محمّل حالياً.\n- افتح **الإعدادات ← النموذج الذكي المحلي** واضغط **فحص التنزيلات**.',
      );
    }

    final finalAnswerText = outBuf.toString().trim();
    final category = primary?.category ??
        (ocrAnalysis?.type == 'lab_report'
            ? 'الفحوصات'
            : ocrAnalysis?.type == 'medication'
                ? 'الأدوية العامة'
                : (isEn ? 'Medical AI' : 'استشارة طبية'));

    final followUps = _buildSuggestedFollowUps(
      category: category,
      ocrType: ocrAnalysis?.type,
      intent: intent,
      inEnglish: isEn,
      history: history,
      currentQuery: query,
    );

    totalSw.stop();
    final displayTitle = query.length > 32 ? '${query.substring(0, 32)}...' : query;
    final isFollowUpQueryNow = HybridRagEngine.isFollowUpQuery(query);
    // Topic Preservation Guard: never overwrite active conversationTopic with an unmatched follow-up question
    final preservedTopic = primary?.title ??
        (ocrAnalysis != null && ocrAnalysis.labFindings.isNotEmpty
            ? ocrAnalysis.labFindings.first.nameEn
            : (conversationTopic != null && conversationTopic.trim().isNotEmpty
                ? conversationTopic
                : (isFollowUpQueryNow ? '' : query)));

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
      'isEmergency': false,
      'source': verifiedSource,
      'question': query,
      'imagePath': imagePath ?? '',
      'labCards': ocrAnalysis?.labCardMaps ?? const <Map<String, dynamic>>[],
      'suggestedFollowUps': followUps,
      'answerText': finalAnswerText,
      'answerIntro': finalAnswerText,
      'bullets': <String>[],
      'importantNote': '',
      'footer': '',
      'engineMode': engineMode,
      'latencyMs': totalSw.elapsedMilliseconds,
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

  /// تركيب إجابة سريرية متكاملة ومنظمة تغطي جميع النوايا الـ 12 + منع التكرار + قفل الموضوع
  static String _formatMultiSymptomKbReply({
    required List<RetrievedMedicalChunk> chunks,
    required String intent,
    Set<String> intents = const {},
    bool showRedFlags = false,
    required bool isDetailed,
    required bool isEn,
    required bool hasSyndromeIntro,
    bool isFollowUp = false,
    List<Map<String, String>> history = const [],
  }) {
    final primary = chunks.first;
    final shortTitle = _cleanShortTitle(primary.title);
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

    final sb = StringBuffer();

    // 0. Compound Multi-Intent Query (e.g., "ما فائدة فيتامين D وأعراض نقصه؟")
    // Returns ONLY the exact sections the user asked for — never dumps the entire card!
    const sectionIntents = {
      'definition_benefit',
      'symptoms',
      'causes',
      'diagnosis',
      'treatment',
      'prevention',
    };
    final requestedSections = intents.intersection(sectionIntents);
    if (requestedSections.length >= 2) {
      final orderedSections = [
        'definition_benefit',
        'symptoms',
        'causes',
        'diagnosis',
        'treatment',
        'prevention',
      ].where((s) => requestedSections.contains(s)).toList();

      final chosen = <String>[];
      for (final sec in orderedSections) {
        final secMatches = allLines.where((l) => _classifyLineSection(l) == sec).toList();
        if (secMatches.isNotEmpty) {
          for (final m in secMatches) {
            if (!chosen.contains(m)) chosen.add(m);
          }
        } else if (sec == 'definition_benefit' && allLines.isNotEmpty && !chosen.contains(allLines.first)) {
          chosen.add(allLines.first);
        }
      }
      if (chosen.isNotEmpty) {
        sb.writeln('**$shortTitle:**');
        sb.writeln();
        for (final line in chosen) {
          sb.writeln('- $line');
        }
        if (showRedFlags && primary.redFlags.trim().isNotEmpty) {
          sb.writeln();
          sb.writeln(
            isEn
                ? '⚠️ **Warning signs:** ${primary.redFlags.trim()}'
                : '⚠️ **علامات تستدعي الطبيب فوراً:** ${primary.redFlags.trim()}',
          );
        }
        return sb.toString().trim();
      }
    }

    // 0.1 Definition / Benefit / Use only (e.g., "ما هو السكري؟" or "ما فائدة فيتامين د؟")
    if (intent == 'definition_benefit') {
      sb.writeln('**$shortTitle:**');
      sb.writeln();
      final matched = allLines.where((l) => _classifyLineSection(l) == 'definition_benefit').toList();
      final chosen = matched.isNotEmpty ? matched : allLines.take(1).toList();
      for (final line in chosen) {
        sb.writeln('- $line');
      }
      if (showRedFlags && primary.redFlags.trim().isNotEmpty) {
        sb.writeln();
        sb.writeln(
          isEn
              ? '⚠️ **Warning signs:** ${primary.redFlags.trim()}'
              : '⚠️ **علامات تستدعي الطبيب فوراً:** ${primary.redFlags.trim()}',
        );
      }
      return sb.toString().trim();
    }

    // 0A. Pregnancy & Children safety intent
    if (intent == 'pregnancy_kids') {
      sb.writeln(
        isEn
            ? '**Safety in Pregnancy, Breastfeeding & Children for $shortTitle:**'
            : '**أمان $shortTitle للحامل والمرضع والأطفال:**',
      );
      sb.writeln();
      final matched = allLines
          .where((l) => RegExp(r'(حامل|حمل|رضاع|اطفال|طفل|راي|مراهق|pregnan|breast|child|pediatr)')
              .hasMatch(_normAr(l)))
          .toList();
      if (matched.isNotEmpty) {
        for (final line in matched) {
          sb.writeln('- $line');
        }
      } else {
        sb.writeln(
          isEn
              ? '- Always consult an obstetrician or pediatrician before using **$shortTitle** during pregnancy, breastfeeding, or in young children.'
              : '- يجب استشارة الطبيب المختص (النسائية أو الأطفال) قبل استخدام **$shortTitle** أثناء الحمل أو الرضاعة أو للأطفال لتحديد الأمان والجرعة المناسبة للوزن.',
        );
      }
      return sb.toString().trim();
    }

    // 0B. Alternatives intent
    if (intent == 'alternatives') {
      sb.writeln(
        isEn
            ? '**Safe Alternatives to $shortTitle:**'
            : '**البدائل الآمنة لـ $shortTitle:**',
      );
      sb.writeln();
      sb.writeln(
        isEn
            ? '- Selecting an alternative to **$shortTitle** depends on the exact diagnosis, your other medications, and kidney/liver/stomach health.\n- Ask your doctor or pharmacist for an equivalent option within the same therapeutic class (never switch prescription medicines abruptly on your own).'
            : '- اختيار البديل المناسب لـ **$shortTitle** يعتمد على سبب الاستخدام الدقيق وأدويتك الأخرى وحالة المعدة والكلى والكبد.\n- استشر الطبيب أو الصيدلي لاختيار بديل مكافئ وآمن، ولا توقف أو تغيّر الأدوية المزمنة فجأة من تلقاء نفسك.',
      );
      return sb.toString().trim();
    }

    // 1. Drug Interactions (live cross-check with DrugInteractionService!)
    if (intent == 'interactions') {
      sb.writeln(
        isEn
            ? '**Drug Interactions for $shortTitle:**'
            : '**التداخلات الدوائية المحتملة لـ $shortTitle:**',
      );
      sb.writeln();
      final matches = DrugInteractionService.findInteractionsForSingleDrug(
        '$shortTitle ${primary.englishTerm}',
      );
      if (matches.isNotEmpty) {
        for (final m in matches) {
          final sev = m.severity == 'high'
              ? (isEn ? 'High Risk' : 'تداخل عالي الخطورة')
              : (isEn ? 'Moderate' : 'تداخل متوسط');
          sb.writeln(
            isEn
                ? '- **${m.drugA} + ${m.drugB}** (*$sev*): ${m.summaryEn} — *${m.actionEn}*'
                : '- **${m.drugA} + ${m.drugB}** (*$sev*): ${m.summaryAr} — *${m.actionAr}*',
          );
        }
      }
      final kbInterLines = allLines
          .where((l) => RegExp(r'(تداخل|تفاعل|يتعارض|يمنع مع|مع ادويه|مسكنات|مميعات|interact|avoid with)')
              .hasMatch(_normAr(l)))
          .toList();
      for (final line in kbInterLines) {
        sb.writeln('- $line');
      }
      if (matches.isEmpty && kbInterLines.isEmpty) {
        sb.writeln(
          isEn
              ? '- Always inform your doctor or pharmacist about **all prescription drugs, OTC painkillers, and herbal supplements** you take before combining them with **$shortTitle**.\n- You can also test any exact drug pair directly in the **Tools → Drug Interaction Checker** tab.'
              : '- أخبر الطبيب أو الصيدلي بجميع الأدوية والمسكنات والمكملات العشبية التي تتناولها قبل الجمع بينها وبين **$shortTitle**.\n- يمكنك أيضاً فحص أي دواءين معاً بدقة عبر تبويب **الحاسبات ← فاحص التداخلات الدوائية**.',
        );
      }
      return sb.toString().trim();
    }

    // 2. Side Effects
    if (intent == 'side_effects') {
      sb.writeln(
        isEn
            ? '**Side Effects & Safety Precautions for $shortTitle:**'
            : '**الآثار الجانبية وتحذيرات السلامة لـ $shortTitle:**',
      );
      sb.writeln();
      final matched = allLines
          .where((l) => RegExp(r'(جانبي|تحذير|يمنع|خطر|نزيف|حساسيه|مضاعفات|اضطراب|غثيان|دوخه|side effect|warning|caution|risk)')
              .hasMatch(_normAr(l)))
          .toList();
      if (matched.isNotEmpty) {
        for (final line in matched) {
          sb.writeln('- $line');
        }
      } else {
        sb.writeln(
          isEn
              ? '- Mild digestive upset, headache, or dizziness can occur depending on dose and individual sensitivity.\n- Stop use and consult a doctor if you develop rash, swelling, shortness of breath, or persistent symptoms.'
              : '- قد تحدث آثار خفيفة مثل اضطراب المعدة أو الصداع أو الدوار حسب الجرعة وحساسية الجسم.\n- أوقف الاستخدام واستشر الطبيب فوراً عند ظهور طفح جلدي أو تورم أو ضيق تنفس أو أعراض غير معتادة.',
        );
      }
      if (primary.redFlags.trim().isNotEmpty) {
        sb.writeln();
        sb.writeln(
          isEn
              ? '🚨 **Stop and seek urgent care if:** ${primary.redFlags.trim()}'
              : '🚨 **أوقف الدواء وراجع الطبيب فوراً عند:** ${primary.redFlags.trim()}',
        );
      }
      return sb.toString().trim();
    }

    // 3. Timing & Dosage
    if (intent == 'timing_dosage') {
      sb.writeln(
        isEn
            ? '**Best Time & How to Take $shortTitle:**'
            : '**أفضل وقت وطريقة تناول $shortTitle:**',
      );
      sb.writeln();
      final smartTip = _smartDrugTimingTip('$shortTitle ${primary.englishTerm}', isEn);
      if (smartTip != null) {
        sb.writeln(smartTip);
      }
      final matched = allLines
          .where((l) => RegExp(r'(جرعه|وجب|اكل|طعام|صباح|مساء|قبل|بعد|يوميا|ساعات|dose|dosage|meal|food|morning|evening|daily)')
              .hasMatch(_normAr(l)))
          .toList();
      for (final line in matched) {
        sb.writeln('- $line');
      }
      if (smartTip == null && matched.isEmpty) {
        sb.writeln(
          isEn
              ? '- Follow the exact schedule printed on your prescription (take at consistent times daily).\n- Do not double a missed dose; consult your doctor or pharmacist before adjusting timing or dose.'
              : '- التزم بالمواعيد المحددة في وصفتك الطبية واحرص على تناوله في نفس التوقيت يومياً.\n- لا تضاعف الجرعة عند النسيان، واستشر الطبيب أو الصيدلي قبل تعديل الجرعة أو التوقيت.',
        );
      }
      sb.writeln(
        isEn
            ? '\n- *Final dosage must always be confirmed by your physician based on age, weight, and kidney/liver function.*'
            : '\n- *تُحدَّد الجرعة النهائية دائماً من قِبل الطبيب حسب العمر والوزن ووظائف الكلى والكبد.*',
      );
      return sb.toString().trim();
    }

    // 4. Diagnosis & Tests
    if (intent == 'diagnosis') {
      sb.writeln(
        isEn
            ? '**Diagnosis & Recommended Tests for $shortTitle:**'
            : '**التشخيص والفحوصات المطلوبة لـ $shortTitle:**',
      );
      sb.writeln();
      final matched = allLines
          .where((l) => RegExp(r'(تشخيص|فحص|تحليل|اشعه|تخطيط|مخبر|دم|بول|سونار|diagnos|test|lab|x-ray|ecg|cbc)')
              .hasMatch(_normAr(l)))
          .toList();
      if (matched.isNotEmpty) {
        for (int i = 0; i < matched.length; i++) {
          sb.writeln('${i + 1}. ${matched[i]}');
        }
      } else if (_normAr('${primary.title} ${primary.englishTerm}').contains('ضغط') ||
          _normAr('${primary.title} ${primary.englishTerm}').contains('hypertension') ||
          _normAr('${primary.title} ${primary.englishTerm}').contains('blood pressure')) {
        sb.writeln(
          isEn
              ? '1. **Kidney Function & Electrolytes:** Creatinine, Urea, and Potassium/Sodium to check kidney health.\n2. **Metabolic Panel:** Fasting Blood Sugar (FBS/HbA1c) and Lipid Profile (Cholesterol & Triglycerides).\n3. **Urinalysis (Albumin/Protein):** To detect early kidney strain.\n4. **ECG (Electrocardiogram):** To assess heart rhythm and left ventricular strain, plus a 7-day home BP log.'
              : '1. **وظائف الكلى والأملاح:** فحص الكرياتينين (Creatinine) واليوريا والبوتاسيوم للاطمئنان على سلامة الكلى.\n2. **السكر ودهون الدم:** فحص السكر الصائم (أو التراكمي HbA1c) وملف الدهون والكوليسترول.\n3. **فحص البول العام (الزلال):** للكشف المبكر عن أي تأثر في الكلى.\n4. **تخطيط القلب (ECG) وجدول قياس منزلي:** لتقييم عضلة القلب وتسجيل قراءات الضغط صباحاً ومساءً لمدة أسبوع.',
        );
      } else {
        sb.writeln(
          isEn
              ? '1. **Clinical History & Physical Exam:** The doctor evaluates symptom duration, severity, and vital signs.\n2. **Targeted Lab / Imaging Tests:** Chosen based on your presentation (such as CBC, CRP, urinalysis, or imaging if indicated).'
              : '1. **التاريخ المرضي والفحص السريري:** يقيّم الطبيب مدة الأعراض وشدتها والعلامات الحيوية.\n2. **الفحوصات المخبرية أو التصويرية الموجهة:** تُطلب بحسب حالتك (مثل صورة الدم CBC، مؤشر الالتهاب، فحص البول، أو الأشعة عند الحاجة).',
        );
      }
      return sb.toString().trim();
    }

    // 5. Diet & Lifestyle
    if (intent == 'diet_lifestyle') {
      sb.writeln(
        isEn
            ? '**Diet & Lifestyle Guidance for $shortTitle:**'
            : '**التغذية ونمط الحياة المناسب لـ $shortTitle:**',
      );
      sb.writeln();
      final matched = allLines
          .where((l) => RegExp(r'(غذاء|طعام|اكل|سوائل|ماء|ملح|سكر|دهون|رياضه|راحه|نوم|تدخين|diet|food|fluid|water|rest|lifestyle)')
              .hasMatch(_normAr(l)))
          .toList();
      if (matched.isNotEmpty) {
        for (final line in matched) {
          sb.writeln('- $line');
        }
      } else if (_normAr('${primary.title} ${primary.englishTerm}').contains('ضغط') ||
          _normAr('${primary.title} ${primary.englishTerm}').contains('hypertension') ||
          _normAr('${primary.title} ${primary.englishTerm}').contains('blood pressure')) {
        sb.writeln(
          isEn
              ? '- **Reduce Salt (Sodium):** Keep daily salt intake under 5g (about 1 teaspoon) and avoid processed/canned foods.\n- **Regular Activity:** Walk briskly for 30 minutes most days of the week and maintain a healthy weight.\n- **Avoid Triggers:** Cut down smoking, excessive caffeine, and unmanaged stress, and track morning/evening readings.'
              : '- **تقليل الملح والصوديوم:** لا تتجاوز ملعقة شاي صغيرة من الملح يومياً، وتجنب المخللات والمعلبات والوجبات السريعة.\n- **النشاط البدني:** المشي السريع 30 دقيقة يومياً وتقليل الوزن الزائد يساعدان على خفض الضغط بوضوح.\n- **تجنب المحفزات:** الإقلاع عن التدخين وتقليل القات والمنبهات، وقياس الضغط بانتظام في أوقات ثابتة.',
        );
      } else {
        sb.writeln(
          isEn
              ? '- **Hydration & Rest:** Maintain adequate water/warm fluids and proper sleep to support recovery.\n- **Balanced Nutrition:** Focus on whole, light meals and limit excess sugar, salt, fried foods, and smoking/caffeine if they aggravate symptoms.'
              : '- **السوائل والراحة:** احرص على شرب كمية كافية من الماء والسوائل الدافئة وأخذ قسط كافٍ من الراحة.\n- **تغذية متوازنة:** ركّز على الوجبات الخفيفة المتوازنة وقلّل السكريات والملح والأطعمة الدسمة والحارة والتدخين إذا كانت تزيد الأعراض.',
        );
      }
      return sb.toString().trim();
    }

    // 6. Duration & Prognosis
    if (intent == 'duration_prognosis') {
      sb.writeln(
        isEn
            ? '**Expected Duration & Recovery for $shortTitle:**'
            : '**المدة المتوقعة ومسار التعافي لـ $shortTitle:**',
      );
      sb.writeln();
      final matched = allLines
          .where((l) => RegExp(r'(ايام|اسبوع|اسابيع|مده|يستمر|مزمن|يتحسن|شفاء|days|week|duration|chronic|recover)')
              .hasMatch(_normAr(l)))
          .toList();
      if (matched.isNotEmpty) {
        for (final line in matched) {
          sb.writeln('- $line');
        }
      } else {
        sb.writeln(
          isEn
              ? '- Recovery time depends on the underlying cause, overall health, and adherence to medical care.\n- **Rule of thumb:** If symptoms do not start improving within **3–5 days** or worsen at any time, schedule a medical reassessment.'
              : '- تعتمد مدة التحسن على السبب الأساسي والحالة الصحية العامة والالتزام بالخطة العلاجية.\n- **قاعدة عملية:** إذا لم يبدأ التحسن خلال **3 إلى 5 أيام** أو ساءت الأعراض في أي وقت، يُنصح بمراجعة الطبيب لإعادة التقييم.',
        );
      }
      return sb.toString().trim();
    }

    // 7. Causes (section-aware)
    if (intent == 'causes') {
      sb.writeln(
        isEn
            ? '**Main Causes & Risk Factors of $shortTitle:**'
            : '**أبرز أسباب وعوامل خطر $shortTitle:**',
      );
      sb.writeln();
      final bySection = allLines.where((l) => _classifyLineSection(l) == 'causes').toList();
      final matched = bySection.isNotEmpty
          ? bySection
          : allLines
              .where((l) {
                final sec = _classifyLineSection(l);
                if (sec == 'symptoms' || sec == 'prevention' || sec == 'safety') return false;
                return RegExp(r'(الاسباب|سبب|تسببها|ينتج عن|عوامل|عدوي|فيروس|بكتيريا|وراث|cause|factor|trigger|due to)')
                    .hasMatch(_normAr(l));
              })
              .toList();
      final chosen = matched.isNotEmpty ? matched : allLines.take(1).toList();
      for (int i = 0; i < chosen.length; i++) {
        sb.writeln('${i + 1}. ${chosen[i]}');
      }
      return sb.toString().trim();
    }

    // 8. Red Flags
    if (intent == 'red_flags') {
      sb.writeln(
        isEn
            ? '**When to see a doctor for $shortTitle:**'
            : '**متى يجب مراجعة الطبيب بخصوص $shortTitle؟**',
      );
      sb.writeln();
      if (primary.redFlags.trim().isNotEmpty) {
        sb.writeln(
          isEn
              ? '🚨 **Seek urgent medical care if:** ${primary.redFlags.trim()}'
              : '🚨 **راجع الطبيب فوراً عند ظهور:** ${primary.redFlags.trim()}',
        );
      } else {
        sb.writeln(
          isEn
              ? '- If symptoms persist beyond 48–72 hours, worsen, or interfere with daily life.'
              : '- إذا استمرت الأعراض أكثر من 48–72 ساعة أو ازدادت شدتها أو أثّرت على نشاطك اليومي.',
        );
      }
      return sb.toString().trim();
    }

    // 9. Treatment (section-aware)
    if (intent == 'treatment') {
      sb.writeln(
        isEn ? '**Management & Care for $shortTitle:**' : '**العلاج والتعامل الطبي مع $shortTitle:**',
      );
      sb.writeln();
      final bySection = allLines.where((l) => _classifyLineSection(l) == 'treatment').toList();
      final matched = bySection.isNotEmpty
          ? bySection
          : allLines
              .where((l) {
                final sec = _classifyLineSection(l);
                if (sec == 'definition_benefit' || sec == 'symptoms' || sec == 'safety') return false;
                return RegExp(r'(علاج|الاداره|الرعايه|التعامل|الراحه|كمادات|دواء|تخفيف|treatment|manage|care|guidance)')
                    .hasMatch(_normAr(l));
              })
              .toList();
      final nonDefLines = allLines
          .where((l) {
            final sec = _classifyLineSection(l);
            return sec != 'definition_benefit' && sec != 'symptoms';
          })
          .toList();
      final chosen = matched.isNotEmpty
          ? matched
          : (nonDefLines.isNotEmpty ? nonDefLines.take(2).toList() : allLines.reversed.take(1).toList());
      for (int i = 0; i < chosen.length; i++) {
        sb.writeln('${i + 1}. ${chosen[i]}');
      }
      sb.writeln(
        isEn
            ? '\n- Confirm the exact medication and dosage with a physician before starting treatment.'
            : '\n- يُنصح بتأكيد الدواء والجرعة المناسبة مع الطبيب المختص حسب حالتك.',
      );
      if (showRedFlags && primary.redFlags.trim().isNotEmpty) {
        sb.writeln();
        sb.writeln(
          isEn
              ? '⚠️ **Seek care if:** ${primary.redFlags.trim()}'
              : '⚠️ **راجع الطبيب فوراً عند:** ${primary.redFlags.trim()}',
        );
      }
      return sb.toString().trim();
    }

    // 10. Prevention (section-aware)
    if (intent == 'prevention') {
      sb.writeln(
        isEn ? '**How to Prevent $shortTitle:**' : '**طرق الوقاية من $shortTitle:**',
      );
      sb.writeln();
      final bySection = allLines.where((l) => _classifyLineSection(l) == 'prevention').toList();
      final matched = bySection.isNotEmpty
          ? bySection
          : allLines
              .where((l) {
                final sec = _classifyLineSection(l);
                if (sec == 'definition_benefit' || sec == 'symptoms' || sec == 'safety') return false;
                return RegExp(r'(الوقايه|تجنب|المحفزات|الارشادات|نصائح|الغذاء|المصادر|نمط|لقاح|تطعيم|نظافه|prevent|avoid|lifestyle|vaccine)')
                    .hasMatch(_normAr(l));
              })
              .toList();
      final nonDefPrev = allLines.where((l) => _classifyLineSection(l) != 'definition_benefit' && _classifyLineSection(l) != 'symptoms').toList();
      final chosen = matched.isNotEmpty
          ? matched
          : (nonDefPrev.isNotEmpty ? nonDefPrev.take(2).toList() : allLines.reversed.take(1).toList());
      for (int i = 0; i < chosen.length; i++) {
        sb.writeln('${i + 1}. ${chosen[i]}');
      }
      return sb.toString().trim();
    }

    // 11. Symptoms (strictly section-aware — fixes "الم" matching unrelated words & excludes definition/prevention/safety!)
    if (intent == 'symptoms') {
      sb.writeln(
        isEn ? '**Key Symptoms of $shortTitle:**' : '**أبرز أعراض $shortTitle:**',
      );
      sb.writeln();
      final bySection = allLines.where((l) => _classifyLineSection(l) == 'symptoms').toList();
      final matched = bySection.isNotEmpty
          ? bySection
          : allLines
              .where((l) {
                final sec = _classifyLineSection(l);
                if (sec == 'definition_benefit' || sec == 'prevention' || sec == 'safety' || sec == 'treatment') {
                  return false;
                }
                return RegExp(r'(الاعراض|العلامات|يشعر|(?<![\u0621-\u064A])(?:الم|الام)(?![\u0621-\u064A])|حمي|سعال|صداع|غثيان|symptom|sign)')
                    .hasMatch(_normAr(l));
              })
              .toList();
      final chosen = matched.isNotEmpty ? matched : allLines.take(2).toList();
      for (final line in chosen) {
        sb.writeln('- $line');
      }
      if (showRedFlags && primary.redFlags.trim().isNotEmpty) {
        sb.writeln();
        sb.writeln(
          isEn
              ? '⚠️ **Warning signs:** ${primary.redFlags.trim()}'
              : '⚠️ **علامات تستدعي الطبيب فوراً:** ${primary.redFlags.trim()}',
        );
      }
      return sb.toString().trim();
    }

    // 12. General overview: concise 1-2 lines instead of dumping the full 6-line card + red flags
    final maxLinesPerChunk = chunks.length > 1 && !isFollowUp ? 1 : 2;
    final chunksToShow = (hasSyndromeIntro || isFollowUp) ? chunks.take(1).toList() : chunks.take(2).toList();

    for (int idx = 0; idx < chunksToShow.length; idx++) {
      final c = chunksToShow[idx];
      if (idx > 0) sb.writeln();
      sb.writeln('**${_cleanShortTitle(c.title)}**');
      final lines = c.content
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .take(maxLinesPerChunk);
      for (final line in lines) {
        sb.writeln('- $line');
      }
    }

    if (showRedFlags) {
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

  /// أزرار متابعة ذكية وديناميكية: تخفي تلقائياً أي سؤال سبق طرحه في نفس المحادثة وتعرض بدائل جديدة
  static List<String> _buildSuggestedFollowUps({
    required String category,
    String? ocrType,
    required String intent,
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
      pool = inEnglish
          ? [
              'How to prevent it?',
              'What are its main symptoms?',
              'How is it diagnosed?',
              'How long does it last?',
              'When to visit a doctor?',
            ]
          : [
              'كيف أقي نفسي منه؟',
              'ما هي أعراضه؟',
              'كيف يُشخّص؟',
              'كم يستمر عادةً؟',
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

    final filtered = pool.where((chip) {
      final cn = _normAr(chip);
      return !askedNorm.any((a) => a == cn || (a.length >= 6 && (a.contains(cn) || cn.contains(a))));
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
}
