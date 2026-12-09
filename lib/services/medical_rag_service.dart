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

  static String _detectIntent(String query) {
    final q = query.toLowerCase();
    if (RegExp(r'(علاج|يعالج|اعالج|أعالج|دواء|تخفيف|تخلص|treat|cure|manage|therapy|med)').hasMatch(q)) {
      return 'treatment';
    }
    if (RegExp(r'(وقاي|أقي|اقي|تجنب|منع|prevent|avoid|protect)').hasMatch(q)) {
      return 'prevention';
    }
    if (RegExp(r'(أعراض|اعراض|علامات|symptom|sign)').hasMatch(q)) {
      return 'symptoms';
    }
    if (RegExp(r'(أسباب|اسباب|سبب|لماذا|cause|why)').hasMatch(q)) {
      return 'causes';
    }
    if (RegExp(r'(متى أراجع|متى اراجع|متى أزور|خطير|طوارئ|see a doctor|visit a doctor|emergency|red flag)').hasMatch(q)) {
      return 'red_flags';
    }
    return 'general';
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

    // 0.2 Direct Clinical Answers for Lab Report Follow-Up Buttons (always instant & logical!)
    final qClean = query.trim().toLowerCase().replaceAll('؟', '').replaceAll('?', '');
    if (ocrRawText == null &&
        (qClean.contains('كيف أحسن هذه النتائج') ||
            qClean.contains('كيف احسن هذه النتائج') ||
            qClean.contains('improve these levels'))) {
      totalSw.stop();
      final labImproveAns = isEn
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
              '⚠️ **تنبيه:** لا تتناول مكملات الحديد أو أدوية دون تأكيد السبب مع الطبيب المختص.';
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
        'suggestedFollowUps': isEn
            ? ['What follow-up tests are needed?', 'When should I see a doctor?']
            : ['ما الفحوصات المكملة؟', 'متى أراجع الطبيب؟'],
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
        (qClean.contains('ما الفحوصات المكملة') ||
            qClean.contains('الفحوصات المكمله') ||
            qClean.contains('follow-up tests'))) {
      totalSw.stop();
      final labFollowAns = isEn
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
              '- **في حال ارتفاع إنزيمات الكبد (ALT/AST):** فحص **الصفراء (Bilirubin)** وفيروسات الكبد وسونار للبطن.';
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
        'suggestedFollowUps': isEn
            ? ['How can I improve these levels?', 'When should I see a doctor?']
            : ['كيف أحسّن هذه النتائج؟', 'متى أراجع الطبيب؟'],
        'answerText': labFollowAns,
        'answerIntro': labFollowAns,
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
    final cacheKey = '${responseMode}_${isEn ? "en" : "ar"}_${conversationTopic ?? ""}_${query.trim().toLowerCase()}';
    if (ocrRawText == null && _answerCache.containsKey(cacheKey)) {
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

    final shouldInvokeLocalLlm = !isInstantOnly &&
        Platform.isAndroid &&
        LocalLlmService.instance.isReady &&
        (isDetailed || !hasInstantVerifiedAnswer);

    String? llmAnswer;
    String engineMode = hasInstantVerifiedAnswer ? 'clinical_rag_instant' : 'hybrid_rag_grounded';
    final targetMaxTokens = isDetailed ? 280 : 170;

    if (shouldInvokeLocalLlm) {
      final systemPrompt = ocrAnalysis != null
          ? (isEn
              ? 'You are MEDIQ AI, a clinical lab interpreter. Explain what the results mean clearly in short bullet points in English only. Do NOT copy raw OCR text.'
              : 'أنت MEDIQ AI، طبيب مفسّر للفحوصات. اكتب بالعربية الفصحى فقط دون أي حروف أجنبية أو صينية. اشرح معنى النتائج والخطوة التالية في 3-4 نقاط واضحة.')
          : (isEn
              ? 'You are MEDIQ AI, a clear medical assistant. Answer in clean English only using 3-5 concise bullet points with **bold** terms.'
              : 'أنت MEDIQ AI، طبيب مساعد. اكتب بالعربية الفصحى السليمة فقط (يُمنع منعاً باتاً استخدام أي حروف صينية). أجب بوضوح ومنطقية في 3-5 نقاط مرتبة.');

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
          final firstLine = primary.content.split('\n').first.trim();
          final hint = firstLine.length > 150 ? '${firstLine.substring(0, 150)}...' : firstLine;
          userBuf.writeln('${isEn ? "Hint" : "معلومة"} (${primary.title}): $hint');
        }
        if (conversationTopic != null &&
            conversationTopic.trim().isNotEmpty &&
            HybridRagEngine.isFollowUpQuery(query)) {
          userBuf.writeln('${isEn ? "Topic" : "الموضوع"}: $conversationTopic — $query');
        } else {
          userBuf.writeln(normalizedQuery);
        }
      }

      final sb = StringBuffer();
      try {
        await for (final token in LocalLlmService.instance.generateChatStream(
          systemPrompt: systemPrompt,
          userPrompt: userBuf.toString().trim(),
          history: ocrAnalysis != null ? const [] : history,
          maxTokens: targetMaxTokens,
          temperature: 0.2,
        )) {
          sb.write(token);
          if (onStreamUpdate != null) {
            onStreamUpdate(MedicalSafetyLayer.sanitizeGeneratedOutput(sb.toString()));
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

    if (personalWarnings.isNotEmpty) {
      for (final w in personalWarnings) {
        outBuf.writeln(w);
      }
      outBuf.writeln();
    }

    if (interactions.isNotEmpty) {
      outBuf.writeln(isEn ? '⚠️ **Drug Interaction Alert:**' : '⚠️ **تنبيه تداخل دوائي:**');
      for (final inter in interactions) {
        outBuf.writeln(
          isEn
              ? '- **${inter.drugA} + ${inter.drugB}:** ${inter.summaryEn} *(${inter.actionEn})*'
              : '- **${inter.drugA} + ${inter.drugB}:** ${inter.summaryAr} *(${inter.actionAr})*',
        );
      }
      outBuf.writeln();
    }

    String verifiedSource = '';

    if (ocrAnalysis != null && ocrAnalysis.hasStructuredFindings) {
      final structured = ocrAnalysis.formatStructuredSummary(inEnglish: isEn);
      if (structured.isNotEmpty) outBuf.writeln(structured);
      if (llmAnswer != null) {
        outBuf.writeln();
        outBuf.writeln(isEn ? '**Additional AI Clinical Note:**' : '**ملاحظة سريرية إضافية:**');
        outBuf.writeln(llmAnswer);
      } else {
        outBuf.writeln();
        outBuf.writeln(
          isEn
              ? '⚠️ **Medical Advice:** Share this report with your physician to correlate these values with your symptoms.'
              : '⚠️ **نصيحة طبية:** يُنصح بعرض هذا التقرير على الطبيب لربط القيم بأعراضك السريرية وتحديد الخطة المناسبة.',
        );
      }
      if (primary != null) verifiedSource = primary.sourceName;
    } else if (syndromeIntro != null || hasGroundedMatch) {
      if (syndromeIntro != null) {
        outBuf.writeln(syndromeIntro);
        if (searchRes.chunks.isNotEmpty) outBuf.writeln();
      }
      if (searchRes.chunks.isNotEmpty) {
        outBuf.writeln(_formatMultiSymptomKbReply(
          chunks: searchRes.chunks,
          intent: intent,
          isDetailed: isDetailed,
          isEn: isEn,
          hasSyndromeIntro: syndromeIntro != null,
        ));
        verifiedSource = searchRes.chunks.first.sourceName;
      }
      if (llmAnswer != null && isDetailed) {
        outBuf.writeln();
        outBuf.writeln(isEn ? '**Extended Local AI Insight:**' : '**توضيح إضافي من الذكاء المحلي:**');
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
    );

    totalSw.stop();
    final displayTitle = query.length > 32 ? '${query.substring(0, 32)}...' : query;

    final result = {
      'id': 'chat_${DateTime.now().millisecondsSinceEpoch}',
      'category': category,
      'title': displayTitle,
      'subtitle': primary?.title ?? displayTitle,
      'topic': primary?.title ?? (ocrAnalysis != null && ocrAnalysis.labFindings.isNotEmpty ? ocrAnalysis.labFindings.first.nameEn : (conversationTopic ?? query)),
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

  /// تركيب إجابة سريرية متكاملة ومنظمة تغطي جميع الأعراض المسترجعة + علامات الطوارئ المدمجة
  static String _formatMultiSymptomKbReply({
    required List<RetrievedMedicalChunk> chunks,
    required String intent,
    required bool isDetailed,
    required bool isEn,
    required bool hasSyndromeIntro,
  }) {
    final primary = chunks.first;
    final allLines = primary.content
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final sb = StringBuffer();

    if (intent == 'red_flags') {
      sb.writeln(
        isEn
            ? '**When to see a doctor for ${primary.title}:**'
            : '**متى يجب مراجعة الطبيب بخصوص ${primary.title}؟**',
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

    if (intent == 'treatment') {
      sb.writeln(
        isEn ? '**Management & Care for ${primary.title}:**' : '**العلاج والتعامل الطبي مع ${primary.title}:**',
      );
      sb.writeln();
      final matched = allLines.where((l) => RegExp(r'(علاج|الإدارة|الرعاية|التعامل|الوقاية|دواء|تخفيف|تجنب|treatment|manage|care)').hasMatch(l.toLowerCase())).toList();
      final chosen = matched.isNotEmpty ? matched : allLines.take(3).toList();
      for (int i = 0; i < chosen.length; i++) {
        sb.writeln('${i + 1}. ${chosen[i]}');
      }
      sb.writeln(
        isEn
            ? '\n- Confirm the exact medication and dosage with a physician before starting treatment.'
            : '\n- يُنصح بتأكيد الدواء والجرعة المناسبة مع الطبيب المختص حسب حالتك.',
      );
      if (primary.redFlags.trim().isNotEmpty) {
        sb.writeln();
        sb.writeln(
          isEn
              ? '⚠️ **Seek care if:** ${primary.redFlags.trim()}'
              : '⚠️ **راجع الطبيب فوراً عند:** ${primary.redFlags.trim()}',
        );
      }
      return sb.toString().trim();
    }

    if (intent == 'prevention') {
      sb.writeln(
        isEn ? '**How to Prevent ${primary.title}:**' : '**طرق الوقاية من ${primary.title}:**',
      );
      sb.writeln();
      final matched = allLines.where((l) => RegExp(r'(الوقاية|تجنب|نصائح|الغذاء|نمط|prevent|avoid|lifestyle)').hasMatch(l.toLowerCase())).toList();
      final chosen = matched.isNotEmpty ? matched : allLines.reversed.take(2).toList().reversed.toList();
      for (int i = 0; i < chosen.length; i++) {
        sb.writeln('${i + 1}. ${chosen[i]}');
      }
      return sb.toString().trim();
    }

    if (intent == 'symptoms') {
      sb.writeln(
        isEn ? '**Key Symptoms of ${primary.title}:**' : '**أبرز أعراض ${primary.title}:**',
      );
      sb.writeln();
      final matched = allLines.where((l) => RegExp(r'(الأعراض|العلامات|التعريف|symptom|sign)').hasMatch(l.toLowerCase())).toList();
      final chosen = matched.isNotEmpty ? matched : allLines.take(3).toList();
      for (final line in chosen) {
        sb.writeln('- $line');
      }
      if (primary.redFlags.trim().isNotEmpty) {
        sb.writeln();
        sb.writeln(
          isEn
              ? '⚠️ **Warning signs:** ${primary.redFlags.trim()}'
              : '⚠️ **علامات تستدعي الطبيب فوراً:** ${primary.redFlags.trim()}',
        );
      }
      return sb.toString().trim();
    }

    // General or Multi-Symptom synthesis: cover ALL matched chunks cleanly!
    final maxLinesPerChunk = chunks.length > 1 ? 2 : (isDetailed ? 6 : 4);
    final chunksToShow = hasSyndromeIntro ? chunks.take(1).toList() : chunks.take(3).toList();

    for (int idx = 0; idx < chunksToShow.length; idx++) {
      final c = chunksToShow[idx];
      if (idx > 0) sb.writeln();
      sb.writeln('**${c.title}**');
      final lines = c.content
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .take(maxLinesPerChunk);
      for (final line in lines) {
        sb.writeln('- $line');
      }
    }

    // Merge unique red flags from all matched symptoms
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

    return sb.toString().trim();
  }

  static List<String> _buildSuggestedFollowUps({
    required String category,
    String? ocrType,
    required String intent,
    required bool inEnglish,
  }) {
    if (ocrType == 'lab_report' || category == 'الفحوصات') {
      return inEnglish
          ? ['How can I improve these levels?', 'What follow-up tests are needed?', 'When should I see a doctor?']
          : ['كيف أحسّن هذه النتائج؟', 'ما الفحوصات المكملة؟', 'متى أراجع الطبيب؟'];
    }
    if (ocrType == 'medication' || category == 'الأدوية العامة') {
      return inEnglish
          ? ['What are the side effects?', 'Any drug interactions?', 'Best time to take it?']
          : ['ما هي الآثار الجانبية؟', 'هل له تداخلات دوائية؟', 'ما أفضل وقت لتناوله؟'];
    }
    if (intent == 'treatment') {
      return inEnglish
          ? ['How to prevent it?', 'What are its main symptoms?', 'When to visit a doctor?']
          : ['كيف أقي نفسي منه؟', 'ما هي أعراضه؟', 'متى أراجع الطبيب؟'];
    }
    if (intent == 'prevention') {
      return inEnglish
          ? ['What is its treatment?', 'What are its causes?', 'When to visit a doctor?']
          : ['ماهو علاجه؟', 'ما هي أسبابه؟', 'متى أراجع الطبيب؟'];
    }
    return inEnglish
        ? ['What is its treatment?', 'How to prevent it?', 'When to visit a doctor?']
        : ['ماهو علاجه؟', 'كيف أقي نفسي منه؟', 'متى أراجع الطبيب؟'];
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
