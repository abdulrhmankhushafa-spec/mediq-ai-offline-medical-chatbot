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
}
