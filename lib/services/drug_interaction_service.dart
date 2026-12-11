/// فاحص التداخلات الدوائية المحلي (Offline Drug-Drug Interaction Checker)
/// يغطي أهم التداخلات السريرية الشائعة والخطيرة محلياً دون إنترنت باللغتين العربية والإنجليزية.
class DrugInteractionMatch {
  final String drugA;
  final String drugB;
  final String severity; // 'high', 'moderate'
  final String summaryAr;
  final String summaryEn;
  final String actionAr;
  final String actionEn;

  const DrugInteractionMatch({
    required this.drugA,
    required this.drugB,
    required this.severity,
    required this.summaryAr,
    required this.summaryEn,
    required this.actionAr,
    required this.actionEn,
  });
}

class _InteractionRule {
  final List<String> groupA;
  final List<String> groupB;
  final String labelA;
  final String labelB;
  final String severity;
  final String summaryAr;
  final String summaryEn;
  final String actionAr;
  final String actionEn;

  const _InteractionRule({
    required this.groupA,
    required this.groupB,
    required this.labelA,
    required this.labelB,
    required this.severity,
    required this.summaryAr,
    required this.summaryEn,
    required this.actionAr,
    required this.actionEn,
  });
}

class DrugInteractionService {
  static const List<_InteractionRule> _rules = [
    _InteractionRule(
      groupA: ['aspirin', 'أسبرين', 'اسبرين', 'aspocid', 'jusprin'],
      groupB: ['ibuprofen', 'brufen', 'diclofenac', 'voltaren', 'cataflam', 'naproxen', 'إيبوبروفين', 'بروفين', 'ديكلوفيناك', 'فولتارين', 'كتافلام', 'نابروكسين'],
      labelA: 'Aspirin / أسبرين',
      labelB: 'NSAIDs (Ibuprofen / Diclofenac)',
      severity: 'high',
      summaryAr: 'يزيد الجمع بينهما بشكل كبير من خطر نزيف وقرحة المعدة، وقد يُضعف الإيبوبروفين مفعول الأسبرين الواقي للقلب.',
      summaryEn: 'Combining them significantly raises GI bleeding/ulcer risk, and ibuprofen can blunt low-dose aspirin heart protection.',
      actionAr: 'تجنب الجمع بينهما دون إشراف طبي؛ يُفضل الباراسيتامول كبديل مسكن آمن غالباً.',
      actionEn: 'Avoid combining without medical supervision; Paracetamol is generally a safer pain-relief alternative.',
    ),
    _InteractionRule(
      groupA: ['warfarin', 'وارفارين', 'ماريفان', 'marevan', 'coumadin'],
      groupB: ['aspirin', 'ibuprofen', 'diclofenac', 'voltaren', 'cataflam', 'metronidazole', 'flagyl', 'ciprofloxacin', 'azithromycin', 'أسبرين', 'إيبوبروفين', 'بروفين', 'ديكلوفيناك', 'فولتارين', 'كتافلام', 'ميترونيدازول', 'فلاجيل', 'سيبروفلوكساسين', 'أزيثرومايسين'],
      labelA: 'Warfarin / وارفارين',
      labelB: 'NSAIDs / Antibiotics',
      severity: 'high',
      summaryAr: 'يرفع هذا التداخل سيولة الدم (INR) بشكل خطير مما قد يؤدي إلى نزيف داخلي أو خارجي.',
      summaryEn: 'Markedly increases bleeding risk and elevates INR levels dangerously.',
      actionAr: 'ممنوع الجمع إلا بتوجيه مباشر من الطبيب مع مراقبة فحص INR.',
      actionEn: 'Do not combine without direct physician approval and close INR monitoring.',
    ),
    _InteractionRule(
      groupA: ['clopidogrel', 'plavix', 'بلافيكس', 'كلوبيدوجريل'],
      groupB: ['omeprazole', 'esomeprazole', 'nexium', 'losec', 'أوميبرازول', 'نيكسيوم'],
      labelA: 'Clopidogrel (Plavix)',
      labelB: 'Omeprazole / Esomeprazole',
      severity: 'high',
      summaryAr: 'يقلل أوميبرازول من تنشيط دواء بلافيكس داخل الكبد، مما يُضعف الحماية ضد الجلطات.',
      summaryEn: 'Omeprazole inhibits CYP2C19 activation of clopidogrel, reducing antiplatelet protection.',
      actionAr: 'استشر طبيبك لاستبداله بمضاد حموضة آمن مثل بانتوبرازول (Pantoprazole).',
      actionEn: 'Ask your doctor about switching to Pantoprazole instead.',
    ),
    _InteractionRule(
      groupA: ['sildenafil', 'viagra', 'tadalafil', 'cialis', 'فياجرا', 'سيلدينافيل'],
      groupB: ['nitroglycerin', 'isosorbide', 'nitrate', 'نيتروجلسرين', 'أيزوسوربيد', 'نترات'],
      labelA: 'Sildenafil / Tadalafil',
      labelB: 'Nitrates (Heart Medications)',
      severity: 'high',
      summaryAr: 'تداخل خطير جداً يسبب هبوطاً حاداً ومميتاً في ضغط الدم.',
      summaryEn: 'Life-threatening interaction causing severe sudden drop in blood pressure.',
      actionAr: 'ممنوع منعاً باتاً الجمع بينهما.',
      actionEn: 'Strictly contraindicated — never take together.',
    ),
    _InteractionRule(
      groupA: ['ciprofloxacin', 'levofloxacin', 'doxycycline', 'tetracycline', 'سيبروفلوكساسين', 'دوكسيسيكلين', 'ليفوفلوكساسين'],
      groupB: ['calcium', 'iron', 'ferrous', 'magnesium', 'antacid', 'milk', 'كالسيوم', 'حديد', 'مغنيسيوم', 'مضاد حموضة', 'فيروجلوبين', 'حليب', 'لبن'],
      labelA: 'Fluoroquinolones / Doxycycline',
      labelB: 'Iron / Calcium / Antacids',
      severity: 'moderate',
      summaryAr: 'ترتبط المعادن (الحديد والكالسيوم) بالمضاد الحيوي في المعدة وتمنع امتصاصه، مما يُفشل العلاج.',
      summaryEn: 'Minerals bind the antibiotic in the gut and block absorption, reducing effectiveness.',
      actionAr: 'افصل بين المضاد الحيوي ومكملات الحديد أو الكالسيوم بـ 2 إلى 4 ساعات على الأقل.',
      actionEn: 'Separate doses by at least 2 to 4 hours.',
    ),
    _InteractionRule(
      groupA: ['levothyroxine', 'euthyrox', 'eltroxin', 'ليفوثيروكسين', 'يوثيروكس'],
      groupB: ['iron', 'calcium', 'omeprazole', 'pantoprazole', 'antacid', 'coffee', 'حديد', 'كالسيوم', 'أوميبرازول', 'بانتوبرازول', 'مضاد حموضة', 'قهوة'],
      labelA: 'Levothyroxine (Euthyrox)',
      labelB: 'Iron / Calcium / PPIs',
      severity: 'moderate',
      summaryAr: 'يقلل الحديد والكالسيوم وأدوية الحموضة من امتصاص هرمون الغدة الدرقية.',
      summaryEn: 'Iron, calcium, and acid reducers decrease thyroid hormone absorption.',
      actionAr: 'تناول دواء الغدة صباحاً على معدة فارغة وافصل عنه الحديد والكالسيوم بـ 4 ساعات.',
      actionEn: 'Take levothyroxine on an empty stomach and separate iron/calcium by 4 hours.',
    ),
    _InteractionRule(
      groupA: ['losartan', 'valsartan', 'captopril', 'enalapril', 'lisinopril', 'لوسارتان', 'كابتوبريل', 'فالسارتان'],
      groupB: ['ibuprofen', 'diclofenac', 'voltaren', 'brufen', 'potassium', 'spironolactone', 'إيبوبروفين', 'ديكلوفيناك', 'بوتاسيوم'],
      labelA: 'Blood Pressure (ACEi / ARBs)',
      labelB: 'NSAIDs / Potassium',
      severity: 'moderate',
      summaryAr: 'قد ترفع المسكنات ضغط الدم وتُجهد الكلى عند دمجها مع أدوية الضغط، بينما يرفع البوتاسيوم خطورة فرط البوتاسيوم.',
      summaryEn: 'NSAIDs can blunt blood pressure control and stress kidneys; potassium supplements risk hyperkalemia.',
      actionAr: 'استخدم المسكنات بحذر شديد وبأقصر مدة ممكنة، وراقب الضغط ووظائف الكلى.',
      actionEn: 'Avoid frequent NSAIDs and monitor blood pressure, kidney function, and potassium.',
    ),
    _InteractionRule(
      groupA: ['metformin', 'glucophage', 'ميتفورمين', 'جلوكوفاج'],
      groupB: ['alcohol', 'iv contrast', 'contrast dye', 'radiocontrast', 'كحول', 'صبغة أشعة', 'صبغة الاشعة'],
      labelA: 'Metformin / ميتفورمين',
      labelB: 'IV Contrast / Alcohol',
      severity: 'high',
      summaryAr: 'يرفع خطر حدوث الحماض اللاكتيكي (Lactic Acidosis) خاصة مع ضعف الكلى.',
      summaryEn: 'Increases the risk of lactic acidosis, especially if kidney function is impaired.',
      actionAr: 'أبلغ طبيب الأشعة قبل أي فحص بالصبغة لإيقاف الميتفورمين مؤقتاً عند الحاجة.',
      actionEn: 'Inform your radiologist before contrast imaging to temporarily hold metformin if advised.',
    ),
    _InteractionRule(
      groupA: ['paracetamol', 'panadol', 'باراسيتامول', 'بنادول', 'فيفادول', 'ادول'],
      groupB: ['panadol extra', 'panadol cold', 'flutab', 'comtrex', 'بنادول إكسترا', 'بنادول كولد', 'فلوتاب', 'كومتركس'],
      labelA: 'Paracetamol / باراسيتامول',
      labelB: 'Combination Cold/Flu Meds',
      severity: 'moderate',
      summaryAr: 'كلاهما يحتوي على مادة الباراسيتامول، مما قد يؤدي لجرعة زائدة تضر الكبد دون انتباه.',
      summaryEn: 'Both contain paracetamol, risking accidental overdose and liver toxicity.',
      actionAr: 'تأكد من عدم تجاوز إجمالي 4 غرامات يومياً من جميع المصادر (أو أقل لمرضى الكبد).',
      actionEn: 'Do not exceed 4g total daily from all products combined.',
    ),
    _InteractionRule(
      groupA: ['bisoprolol', 'concor', 'atenolol', 'propranolol', 'كونكور', 'بيسوبرولول', 'إنديرال'],
      groupB: ['salbutamol', 'ventolin', 'فنتولين', 'سالبوتامول'],
      labelA: 'Beta-Blockers (Concor / Inderal)',
      labelB: 'Salbutamol (Ventolin)',
      severity: 'moderate',
      summaryAr: 'قد تعاكس بعض حاصرات بيتا مفعول بخاخ الربو أو تزيد ضيق الشعب الهوائية.',
      summaryEn: 'Beta-blockers can oppose bronchodilators and trigger bronchospasm in asthma.',
      actionAr: 'أخبر طبيب القلب إذا كنت مصاباً بالربو لاختيار بديل قلبي انتقائي آمن.',
      actionEn: 'Inform your doctor if you have asthma to ensure a safe cardio-selective alternative.',
    ),
    _InteractionRule(
      groupA: ['atorvastatin', 'simvastatin', 'rosuvastatin', 'lipitor', 'crestor', 'أتورفاستاتين', 'سيمفاستاتين', 'ليبيتور', 'كريستور'],
      groupB: ['clarithromycin', 'erythromycin', 'itraconazole', 'ketoconazole', 'grapefruit', 'كلاريثروميسين', 'إريثروميسين', 'كلاسيد', 'جريب فروت'],
      labelA: 'Statins (Lipitor / Simvastatin)',
      labelB: 'Clarithromycin / Grapefruit',
      severity: 'high',
      summaryAr: 'ترفع هذه المضادات وجريب فروت تركيز دواء الكوليسترول في الدم، مما يزيد خطر آلام وتلف العضلات.',
      summaryEn: 'Inhibits statin metabolism, raising blood levels and risking severe myopathy/rhabdomyolysis.',
      actionAr: 'استشر الطبيب لإيقاف الستاتين مؤقتاً أو استبدال المضاد الحيوي ببديل آمن.',
      actionEn: 'Ask your doctor about temporarily pausing the statin or choosing a safer antibiotic.',
    ),
    _InteractionRule(
      groupA: ['metformin', 'glucophage', 'ميتفورمين', 'جلوكوفاج'],
      groupB: ['glimepiride', 'gliclazide', 'glibenclamide', 'amaryl', 'diamicron', 'insulin', 'أماريل', 'جليميبيريد', 'دياميكرون', 'إنسولين', 'انسولين'],
      labelA: 'Metformin / ميتفورمين',
      labelB: 'Sulfonylureas / Insulin',
      severity: 'moderate',
      summaryAr: 'الجمع بينهما يضاعف تأثير خفض السكر وقد يسبّب نوبات هبوط حاد في سكر الدم إذا تأخرت الوجبات.',
      summaryEn: 'Additive glucose-lowering effect increases risk of hypoglycemia, especially with skipped meals.',
      actionAr: 'راقب سكر الدم بانتظام واحتفظ بمصدر سكر سريع في حال ظهور أعراض الهبوط.',
      actionEn: 'Monitor blood glucose regularly and keep fast-acting carbs handy for low sugar.',
    ),
    _InteractionRule(
      groupA: ['furosemide', 'lasix', 'hydrochlorothiazide', 'لازيكس', 'فيوروسيميد', 'مدر بول'],
      groupB: ['ibuprofen', 'diclofenac', 'voltaren', 'cataflam', 'naproxen', 'إيبوبروفين', 'ديكلوفيناك', 'فولتارين', 'كتافلام'],
      labelA: 'Diuretics (Lasix / HCTZ)',
      labelB: 'NSAIDs (Ibuprofen / Diclofenac)',
      severity: 'high',
      summaryAr: 'يقلل المسكن مفعول مدر البول ويزيد خطر الجفاف والقصور الحاد في الكلى (خصوصاً مع أدوية الضغط).',
      summaryEn: 'NSAIDs blunt diuretic efficacy and increase risk of acute kidney injury (especially with ACEi/ARBs).',
      actionAr: 'تجنّب المسكنات من نوع NSAIDs وراقب وظائف الكلى وضغط الدم.',
      actionEn: 'Avoid NSAIDs when possible and monitor kidney function and blood pressure.',
    ),
    _InteractionRule(
      groupA: ['ciprofloxacin', 'levofloxacin', 'سيبروفلوكساسين', 'ليفوفلوكساسين'],
      groupB: ['theophylline', 'tizanidine', 'sirdalud', 'warfarin', 'ثيوفييلين', 'تيزانيدين', 'سيردالود', 'وارفارين'],
      labelA: 'Fluoroquinolones (Cipro / Levo)',
      labelB: 'Theophylline / Tizanidine / Warfarin',
      severity: 'high',
      summaryAr: 'يرفع سيبروفلوكساسين مستويات هذه الأدوية في الدم إلى حدود سامة قد تسبب هبوط ضغط شديداً أو تشنجات أو نزيفاً.',
      summaryEn: 'Markedly increases plasma concentrations, risking severe hypotension, toxicity, or bleeding.',
      actionAr: 'تجنب الجمع نهائياً في حالة تيزانيدين، وراجع الطبيب لتعديل الجرعة أو تغيير المضاد.',
      actionEn: 'Contraindicated with tizanidine; consult doctor for safer antibiotic alternatives.',
    ),
    _InteractionRule(
      groupA: ['fluoxetine', 'sertraline', 'escitalopram', 'paroxetine', 'فلوكستين', 'سيرترالين', 'سيبرالكس', 'بروزاك'],
      groupB: ['tramadol', 'aspirin', 'ibuprofen', 'diclofenac', 'ترامادول', 'أسبرين', 'إيبوبروفين', 'ديكلوفيناك'],
      labelA: 'SSRIs (Antidepressants)',
      labelB: 'Tramadol / NSAIDs',
      severity: 'high',
      summaryAr: 'مع الترامادول قد يسبب متلازمة السيروتونين الخطيرة، ومع المسكنات والأسبرين يرفع خطر نزيف المعدة.',
      summaryEn: 'With tramadol risks serotonin syndrome; with NSAIDs/aspirin increases GI bleeding risk.',
      actionAr: 'لا تستخدم الترامادول مع مضادات الاكتئاب، واستخدم الباراسيتامول للألم بعد استشارة الطبيب.',
      actionEn: 'Avoid tramadol completely; prefer paracetamol for pain after consulting your doctor.',
    ),
    _InteractionRule(
      groupA: ['azithromycin', 'ciprofloxacin', 'levofloxacin', 'أزيثرومايسين', 'سيبروفلوكساسين'],
      groupB: ['amiodarone', 'domperidone', 'motilium', 'ondansetron', 'أميودارون', 'موتيليوم', 'دومبيريدون', 'زوفران'],
      labelA: 'Azithromycin / Fluoroquinolones',
      labelB: 'QT-Prolonging Meds (Motilium / Amiodarone)',
      severity: 'moderate',
      summaryAr: 'الجمع بينهما قد يطيل فترة QT في تخطيط القلب ويزيد خطر اضطراب نظم القلب.',
      summaryEn: 'Combined use may prolong QT interval and increase arrhythmia risk.',
      actionAr: 'استشر الطبيب قبل الجمع خاصة لمرضى القلب أو نقص البوتاسيوم.',
      actionEn: 'Consult a doctor before combining, especially with cardiac history or low potassium.',
    ),
    _InteractionRule(
      groupA: ['digoxin', 'lanoxin', 'ديجوكسين', 'لانوكسين'],
      groupB: ['amiodarone', 'furosemide', 'lasix', 'clarithromycin', 'أميودارون', 'لازيكس', 'فيوروسيميد', 'كلاريثروميسين'],
      labelA: 'Digoxin / ديجوكسين',
      labelB: 'Amiodarone / Lasix / Macrolides',
      severity: 'high',
      summaryAr: 'يرفع هذا التداخل سمية الديجوكسين أو يخفض البوتاسيوم مما يسبب غثياناً واضطراباً خطيراً بنبض القلب.',
      summaryEn: 'Increases digoxin toxicity or causes hypokalemia-induced arrhythmias.',
      actionAr: 'يتطلب مراقبة مستوى الديجوكسين والبوتاسيوم في الدم تحت إشراف طبيب القلب.',
      actionEn: 'Requires close serum digoxin and potassium monitoring by a cardiologist.',
    ),
    _InteractionRule(
      groupA: ['amlodipine', 'norvasc', 'أملوديبين', 'نورفاسك'],
      groupB: ['simvastatin', 'clarithromycin', 'grapefruit', 'سيمفاستاتين', 'كلاريثروميسين', 'جريب فروت'],
      labelA: 'Amlodipine / أملوديبين',
      labelB: 'Simvastatin (>20mg) / Clarithromycin',
      severity: 'moderate',
      summaryAr: 'يرفع أملوديبين تركيز سيمفاستاتين في الدم، بينما قد يسبب كلاريثروميسين هبوطاً إضافياً في الضغط.',
      summaryEn: 'Increases simvastatin exposure (muscle risk) and may enhance blood pressure lowering.',
      actionAr: 'لا تتجاوز 20 ملغ من سيمفاستاتين مع أملوديبين، أو استخدم أتورفاستاتين/روسوفاستاتين.',
      actionEn: 'Cap simvastatin at 20mg daily with amlodipine, or switch statin with doctor advice.',
    ),
    // NSAID + NSAID (ازدواجية مضادات الالتهاب غير الستيرويدية مثل بروفين + فولتارين/كاتافلام)
    _InteractionRule(
      groupA: ['ibuprofen', 'ايبوبروفين', 'بروفين', 'سابوفين', 'ادفيل', 'brufen', 'advil'],
      groupB: ['diclofenac', 'ديكلوفيناك', 'فولتارين', 'فولترين', 'كاتافلام', 'كتافلام', 'اولفين', 'naproxen', 'نابروكسين', 'meloxicam', 'ميلوكسيكام', 'موبيك', 'celecoxib', 'سيليكوكسيب', 'voltaren', 'cataflam'],
      labelA: 'Ibuprofen (إيبوبروفين/بروفين)',
      labelB: 'Another NSAID (ديكلوفيناك/نابروكسين/فولتارين)',
      severity: 'high',
      summaryAr: 'الجمع بين مسكنين من عائلة NSAIDs لا يزيد التسكين بل يضاعف خطر قرحة ونزيف المعدة والفشل الكلوي الحاد.',
      summaryEn: 'Combining two NSAIDs does not add analgesia and sharply increases GI bleeding and acute kidney injury risk.',
      actionAr: 'اختر مسكناً واحداً فقط من عائلة NSAIDs، أو استبدل الثاني بالباراسيتامول عند اللزوم بعد استشارة الطبيب.',
      actionEn: 'Use only one NSAID at a time, or pair with Paracetamol instead if appropriate.',
    ),
  ];

  static String _norm(String s) {
    return s
        .toLowerCase()
        .replaceAll(RegExp(r'[\u064B-\u065F\u0670\u0640]'), '')
        .replaceAll('أ', 'ا')
        .replaceAll('إ', 'ا')
        .replaceAll('آ', 'ا')
        .replaceAll('ة', 'ه')
        .replaceAll('ى', 'ي')
        .replaceAll('ؤ', 'و')
        .replaceAll('ئ', 'ي')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// مطابقة مصطلح كامل بحدود الكلمات (تمنع التطابق الكاذب مثل "حديد" داخل "تحديد" أو "ادول" داخل "ترامادول")
  /// وتسمح ببادئات التعريف والجر العربية الشائعة (ال، وال، بال، لل، كال، و، ب، ل) قبل الكلمة.
  static RegExp _termRegex(String normalizedTerm) {
    final escaped = RegExp.escape(normalizedTerm);
    final isArabic = RegExp(r'[\u0621-\u064A]').hasMatch(normalizedTerm);
    if (isArabic) {
      return RegExp(
        '(?<![\u0621-\u064A\u0660-\u0669a-zA-Z0-9])(?:وال|بال|كال|فال|لل|ال|و|ب|ل)?$escaped(?![\u0621-\u064A\u0660-\u0669a-zA-Z0-9])',
      );
    }
    return RegExp(
      '(?<![a-zA-Z0-9])$escaped(?![a-zA-Z0-9])',
    );
  }

  static bool _containsWholeTerm(String normalizedText, String term) {
    final nt = _norm(term);
    if (nt.isEmpty || normalizedText.isEmpty) return false;
    return _termRegex(nt).hasMatch(normalizedText);
  }

  /// فحص قائمة أسماء أدوية (أو دواءين مدخلين يدوياً)
  static List<DrugInteractionMatch> checkPair(String drug1, String drug2) {
    final a = _norm(drug1);
    final b = _norm(drug2);
    if (a.isEmpty || b.isEmpty) return const [];

    final matches = <DrugInteractionMatch>[];
    for (final rule in _rules) {
      final aInA = rule.groupA.any((k) => _containsWholeTerm(a, k));
      final bInB = rule.groupB.any((k) => _containsWholeTerm(b, k));
      final aInB = rule.groupB.any((k) => _containsWholeTerm(a, k));
      final bInA = rule.groupA.any((k) => _containsWholeTerm(b, k));

      if ((aInA && bInB) || (aInB && bInA)) {
        matches.add(
          DrugInteractionMatch(
            drugA: rule.labelA,
            drugB: rule.labelB,
            severity: rule.severity,
            summaryAr: rule.summaryAr,
            summaryEn: rule.summaryEn,
            actionAr: rule.actionAr,
            actionEn: rule.actionEn,
          ),
        );
      }
    }
    return matches;
  }

  /// فحص نص حر (مثلاً صورة روشتة فيها أكثر من دواء)
  /// يمنع التطابق الذاتي الكاذب مثل تطابق "Panadol Extra" مع "Panadol" في نفس العلبة.
  static List<DrugInteractionMatch> checkTextForMultipleDrugs(String text) {
    final normText = _norm(text);
    final matches = <DrugInteractionMatch>[];
    for (final rule in _rules) {
      final normB = rule.groupB.map(_norm).toList()
        ..sort((x, y) => y.length.compareTo(x.length));
      final normA = rule.groupA.map(_norm).toList()
        ..sort((x, y) => y.length.compareTo(x.length));

      String remaining = normText;
      bool hasB = false;
      for (final kb in normB) {
        if (kb.isEmpty) continue;
        final rx = _termRegex(kb);
        if (rx.hasMatch(remaining)) {
          hasB = true;
          remaining = remaining.replaceAll(rx, ' ');
        }
      }
      if (!hasB) continue;

      final hasA = normA.any((ka) => ka.isNotEmpty && _termRegex(ka).hasMatch(remaining));
      if (hasA) {
        matches.add(
          DrugInteractionMatch(
            drugA: rule.labelA,
            drugB: rule.labelB,
            severity: rule.severity,
            summaryAr: rule.summaryAr,
            summaryEn: rule.summaryEn,
            actionAr: rule.actionAr,
            actionEn: rule.actionEn,
          ),
        );
      }
    }
    return matches;
  }

  /// فحص التداخلات الدوائية لدواء واحد (مثلاً عند سؤال: هل له تداخلات دوائية؟)
  static List<DrugInteractionMatch> findInteractionsForSingleDrug(String text) {
    final lower = _norm(text);
    final matches = <DrugInteractionMatch>[];
    final seen = <String>{};
    for (final rule in _rules) {
      final hasA = rule.groupA.any((k) => _containsWholeTerm(lower, k));
      final hasB = rule.groupB.any((k) => _containsWholeTerm(lower, k));
      if (hasA || hasB) {
        final key = '${rule.labelA}|${rule.labelB}';
        if (seen.add(key)) {
          matches.add(
            DrugInteractionMatch(
              drugA: rule.labelA,
              drugB: rule.labelB,
              severity: rule.severity,
              summaryAr: rule.summaryAr,
              summaryEn: rule.summaryEn,
              actionAr: rule.actionAr,
              actionEn: rule.actionEn,
            ),
          );
        }
      }
    }
    return matches;
  }

  /// كاشف ازدواجية المادة الفعالة عبر الأسماء التجارية المختلفة (مثل بنادول + فيفادول + أدول)
  /// يتجاهل أسئلة المقارنة والتعريف البحتة مثل "هل بنادول هو نفسه باراسيتامول؟" أو "ما الفرق بين أوجمنتين وكلافوكس؟"
  static List<String> findDuplicateActiveIngredients(String text, {required bool inEnglish}) {
    final lower = _norm(text);
    final isEquivalenceQuestion = RegExp(
      r'(?:هو\s*نفسه|نفس\s*(?:الدواء|الماده|التركيب|العلاج)|ما\s*الفرق\s*بين|الفرق\s*بين|بديل\s+|is\s+.*same\s+as|difference\s+between)',
      caseSensitive: false,
    ).hasMatch(lower);
    final asksToCombine = RegExp(
      r'(?:مع\s+بعض|معا|تناول.*مع|اخذ.*مع|اخلط|اجمع|تداخل|تعارض|together|combine|with)',
      caseSensitive: false,
    ).hasMatch(lower);
    if (isEquivalenceQuestion && !asksToCombine) return const [];
    const ingredientFamilies = <String, Map<String, dynamic>>{
      'Paracetamol / باراسيتامول': {
        'brands': ['بنادول', 'بانادول', 'فيفادول', 'ادول', 'باراسيتامول', 'براسيتامول', 'سيتامول', 'سيتال', 'panadol', 'fevadol', 'adol', 'paracetamol', 'acetaminophen', 'tylenol'],
        'riskAr': 'يحتويان على نفس المادة الفعالة (**باراسيتامول**)؛ الجمع بينهما يرفع خطر تسمم الكبد بالجرعة المزدوجة (الحد الأقصى للبالغ 4 غرام/يوم).',
        'riskEn': 'Both contain the same active ingredient (**Paracetamol/Acetaminophen**); combining them risks liver toxicity (max 4g/day for healthy adults).',
      },
      'Diclofenac / ديكلوفيناك': {
        'brands': ['كاتافلام', 'كتافلام', 'فولتارين', 'فولترين', 'اولفين', 'ديكلوفيناك', 'دكلوفيناك', 'روفيناك', 'cataflam', 'voltaren', 'olfen', 'diclofenac', 'rofenac'],
        'riskAr': 'يحتويان على نفس المادة الفعالة (**ديكلوفيناك - NSAID**)؛ تناولهما معاً يضاعف خطر قرحة ونزيف المعدة وإجهاد الكلى.',
        'riskEn': 'Both contain **Diclofenac (NSAID)**; taking them together sharply increases GI bleeding and kidney injury risk.',
      },
      'Ibuprofen / إيبوبروفين': {
        'brands': ['بروفين', 'ايبوبروفين', 'سابوفين', 'ادفيل', 'ماركوفين', 'brufen', 'ibuprofen', 'sapofen', 'advil', 'nurofen'],
        'riskAr': 'يحتويان على نفس المادة الفعالة (**إيبوبروفين**)؛ لا يُجمع بينهما لتجنب تهيج المعدة وإجهاد الكلى.',
        'riskEn': 'Both contain **Ibuprofen**; do not combine to avoid stomach bleeding and kidney strain.',
      },
      'Omeprazole / أوميبرازول': {
        'brands': ['اوميبرازول', 'اميبرازول', 'رايسك', 'جاسيك', 'لوسيك', 'omeprazole', 'risek', 'gasec', 'losec'],
        'riskAr': 'يحتويان على نفس مثبط الحموضة (**أوميبرازول**)؛ يكفي صنف واحد فقط حسب وصفة الطبيب.',
        'riskEn': 'Both contain the same PPI (**Omeprazole**); only one product should be used as prescribed.',
      },
      'Amoxicillin / أموكسيسيلين': {
        'brands': ['اوجمنتين', 'كلافوكس', 'اموكلان', 'اموكسيسيلين', 'موكسيل', 'augmentin', 'clavox', 'amoclan', 'amoxicillin'],
        'riskAr': 'يحتويان على نفس المضاد الحيوي (**أموكسيسيلين**)؛ يُمنع الجمع بينهما لتجنب الجرعة الزائدة.',
        'riskEn': 'Both contain the same antibiotic (**Amoxicillin**); do not combine.',
      },
    };

    final warnings = <String>[];
    for (final entry in ingredientFamilies.entries) {
      final brands = (entry.value['brands'] as List).cast<String>();
      final matched = <String>{};
      for (final b in brands) {
        if (_containsWholeTerm(lower, b)) {
          // Collapse Arabic spelling variants of the same brand
          final canonical = b
              .replaceAll('بانادول', 'بنادول')
              .replaceAll('كتافلام', 'كاتافلام')
              .replaceAll('فولترين', 'فولتارين')
              .replaceAll('براسيتامول', 'باراسيتامول')
              .replaceAll('دكلوفيناك', 'ديكلوفيناك')
              .replaceAll('اميبرازول', 'اوميبرازول');
          matched.add(canonical);
        }
      }
      if (matched.length >= 2) {
        final pairLabel = matched.take(3).join(' + ');
        warnings.add(
          inEnglish
              ? '⚠️ **Duplicate Active Ingredient ($pairLabel):** ${entry.value['riskEn']}'
              : '⚠️ **تنبيه ازدواجية المادة الفعالة ($pairLabel):** ${entry.value['riskAr']}',
        );
      }
    }
    return warnings;
  }

  /// حارس أمان الأدوية للفئات الحساسة (الحمل، الأطفال، أمراض الكلى/القرحة) بحدود كلمات دقيقة
  /// يمنع التطابق الخاطئ مثل: "ادول" داخل "ترامادول"، "حمل" داخل "تحمل"، "الكلي" داخل "الكوليسترول الكلي".
  static List<String> checkSpecialPopulationWarnings(String text, {required bool inEnglish}) {
    final q = _norm(text);
    final warnings = <String>[];

    final isChild = ['طفل', 'طفلي', 'اطفال', 'رضيع', 'ولدي', 'ابني', 'بنتي', 'child', 'infant', 'baby', 'pediatric', 'toddler']
            .any((t) => _containsWholeTerm(q, t)) ||
        RegExp(r'عمره\s*\d').hasMatch(q);
    final isPregnant = ['حامل', 'حمل', 'مرضع', 'رضاعه', 'pregnant', 'pregnancy']
        .any((t) => _containsWholeTerm(q, t));
    final isTotalCholesterolContext = q.contains('كوليسترول الكلي') || q.contains('الكولسترول الكلي');
    final isKidneyOrUlcer = !isTotalCholesterolContext &&
        (RegExp(r'(?:مريض\s*كلي|فشل\s*كلوي|قصور\s*كلوي|امراض\s*الكلي|كليت|قرحه|kidney\s*disease|renal|stomach\s*ulcer)')
                .hasMatch(q) ||
            _containsWholeTerm(q, 'كلى'));

    final hasAspirin = ['اسبرين', 'aspirin', 'جوسبرين'].any((t) => _containsWholeTerm(q, t));
    final hasNsaid = [
      'بروفين', 'ايبوبروفين', 'كاتافلام', 'كتافلام', 'فولتارين', 'فولترين',
      'ديكلوفيناك', 'نابروكسين', 'مسكنات', 'ibuprofen', 'diclofenac', 'naproxen', 'nsaid', 'voltaren', 'cataflam'
    ].any((t) => _containsWholeTerm(q, t));
    final hasParacetamol = [
      'بنادول', 'بانادول', 'باراسيتامول', 'براسيتامول', 'فيفادول', 'ادول',
      'paracetamol', 'panadol', 'acetaminophen'
    ].any((t) => _containsWholeTerm(q, t));

    if (isChild && hasAspirin) {
      warnings.add(
        inEnglish
            ? '🚨 **Pediatric Safety Alert:** **Aspirin is strictly avoided in children/teenagers** with viral fevers due to the risk of **Reye syndrome**.'
            : '🚨 **تنبيه أمان للأطفال:** يُمنع إعطاء **الأسبرين للأطفال والمراهقين** تماماً لتجنب خطر **متلازمة راي (Reye Syndrome)** الخطيرة.',
      );
    } else if (isChild && hasParacetamol) {
      warnings.add(
        inEnglish
            ? '👶 **Pediatric Dosing Note:** Paracetamol dose for children is calculated strictly by **body weight (10–15 mg/kg per dose every 4–6 hours)** — never adult tablets.'
            : '👶 **تنبيه جرعة الأطفال:** تُحسب جرعة الباراسيتامول للأطفال حسب **الوزن بدقة (10–15 ملغ لكل كغ كل 4–6 ساعات)** وليس بالعمر وحده.',
      );
    }

    if (isPregnant && hasNsaid) {
      warnings.add(
        inEnglish
            ? '🤰 **Pregnancy Safety Alert:** NSAIDs (Ibuprofen, Diclofenac, Aspirin) should be **avoided during pregnancy**, especially after week 20; consult your OB/GYN (Paracetamol is typically preferred if needed).'
            : '🤰 **تنبيه أمان للحامل:** يُنصح بتجنب مسكنات **NSAIDs** (مثل الإيبوبروفين والديكلوفيناك والكتافلام) أثناء الحمل خصوصاً بعد الأسبوع الـ20، واستشارة الطبيب (الباراسيتامول غالباً الخيار الأكثر أماناً عند اللزوم).',
      );
    }

    if (isKidneyOrUlcer && hasNsaid) {
      warnings.add(
        inEnglish
            ? '⚠️ **Organ Safety Alert:** NSAIDs can worsen **kidney function or stomach ulcers/bleeding** — avoid unless specifically cleared by your doctor.'
            : '⚠️ **تنبيه طبي مهم:** مسكنات **NSAIDs** (كالبروفين والكتافلام والفولتارين) قد تضر **الكلى أو تُفاقم قرحة ونزيف المعدة**؛ تجنبها دون موافقة الطبيب.',
      );
    }

    return warnings;
  }

  /// فاحص تداخل الأدوية مع الأطعمة والمشروبات والقات الشائعة محلياً
  static List<String> checkFoodAndLifestyleInteractions(String text, {required bool inEnglish}) {
    final q = _norm(text);
    final notes = <String>[];

    final hasIron = ['حديد', 'فيروز', 'فيروجلوبين', 'iron', 'ferrous'].any((t) => _containsWholeTerm(q, t));
    final hasTeaCoffeeMilk = ['شاي', 'قهوه', 'حليب', 'لبن', 'كالسيوم', 'tea', 'coffee', 'milk', 'dairy'].any((t) => _containsWholeTerm(q, t));
    if (hasIron && hasTeaCoffeeMilk) {
      notes.add(
        inEnglish
            ? '☕ **Drug–Food Interaction (Iron + Tea/Coffee/Milk):** Tea, coffee, and dairy block iron absorption by up to 60%. Separate them by **at least 2 hours** and take iron with vitamin C (lemon/orange).'
            : '☕ **تداخل غذائي (الحديد مع الشاي/القهوة/الحليب):** الشاي والقهوة والحليب تقلل امتصاص الحديد بشكل كبير؛ افصل بينها **بساعتين على الأقل** وتناول الحديد مع فيتامين C (عصير ليمون أو برتقال).',
      );
    }

    final hasQuinoloneOrTetra = ['سيبروفلوكساسين', 'ليفوفلوكساسين', 'دوكسيسيكلين', 'تتراسيكلين', 'ciprofloxacin', 'levofloxacin', 'doxycycline'].any((t) => _containsWholeTerm(q, t));
    if (hasQuinoloneOrTetra && hasTeaCoffeeMilk) {
      notes.add(
        inEnglish
            ? '🥛 **Drug–Food Interaction (Antibiotic + Dairy/Calcium):** Milk and calcium bind to this antibiotic and weaken its effect — separate by **2 hours**.'
            : '🥛 **تداخل غذائي (المضاد الحيوي مع الحليب/الكالسيوم):** الحليب ومنتجات الألبان والكالسيوم تضعف امتصاص هذا المضاد؛ افصل بينها **بساعتين على الأقل**.',
      );
    }

    final hasQat = ['قات', 'تخزينه', 'مقيل', 'qat', 'khat'].any((t) => _containsWholeTerm(q, t));
    final hasCardioOrNeuro = [
      'ضغط', 'املوديبين', 'لوسارتان', 'كونكور', 'بيسوبرولول', 'قلب', 'معده', 'اوميبرازول',
      'سيبرالكس', 'سيرترالين', 'اموكسيسيلين', 'مضاد', 'blood pressure', 'heart', 'amlodipine'
    ].any((t) => _containsWholeTerm(q, t));
    if (hasQat && hasCardioOrNeuro) {
      notes.add(
        inEnglish
            ? '🌿 **Qat–Medication Alert:** Qat raises blood pressure and heart rate, opposes antihypertensives, irritates the stomach, and reduces absorption of several antibiotics.'
            : '🌿 **تنبيه تداخل القات مع الأدوية:** القات يرفع ضغط الدم والنبض ويعاكس فعالية أدوية الضغط والقلب ويهيج المعدة ويُضعف امتصاص عدة مضادات حيوية — يُنصح بتجنبه أو المباعدة الشديدة مع استشارة الطبيب.',
      );
    }

    final hasGrapefruit = ['جريب فروت', 'قريب فروت', 'grapefruit'].any((t) => _containsWholeTerm(q, t));
    final hasStatinOrCcb = ['اتورفاستاتين', 'ليبيتور', 'سيمفاستاتين', 'املوديبين', 'نيفيديبين', 'atorvastatin', 'simvastatin', 'amlodipine', 'statin'].any((t) => _containsWholeTerm(q, t));
    if (hasGrapefruit && hasStatinOrCcb) {
      notes.add(
        inEnglish
            ? '🍊 **Grapefruit Interaction:** Grapefruit juice raises blood levels of this medication, increasing side-effect risk — avoid it.'
            : '🍊 **تداخل الجريب فروت:** عصير الجريب فروت يرفع تركيز هذا الدواء في الدم ويزيد خطر آثاره الجانبية — تجنبه أثناء العلاج.',
      );
    }

    return notes;
  }

  /// تنبيه سلامة دوائية: عدم وجود تداخل مسجل محلياً لا يعني انعدامه تماماً، مع منع تخمين الجرعات
  static String buildAbsenceOfInteractionDisclaimer({required bool inEnglish}) {
    return inEnglish
        ? 'ℹ️ **Drug Safety Note:** The absence of a recorded interaction in the local database does not guarantee absolute safety. Always confirm exact dosages, kidney/liver adjustments, and pregnancy/allergy compatibility with a pharmacist or physician.'
        : 'ℹ️ **تنبيه السلامة الدوائية:** عدم ظهور تداخل في قاعدة البيانات المحلية لا يُعدّ دليلاً قاطعاً على انعدامه؛ تأكد دائماً من الجرعة وملاءمتها لوظائف الكلى والكبد والحمل والحساسية مع الطبيب أو الصيدلي.';
  }

}
