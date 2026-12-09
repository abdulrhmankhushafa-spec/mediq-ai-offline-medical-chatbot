/// محلل ذكي محلي لنتائج الفحوصات المخبرية والأدوية المستخلصة عبر OCR
/// يتضمن طبقة تنظيف تلقائية لنص OCR قبل التحليل (تصحيح O/0 و l/1 وكسر الأسطر)
/// ويغطي 28+ فحصاً مخبرياً شائعاً و65+ اسماً تجارياً وعلمياً للأدوية المتداولة.
class OcrMedicalAnalysis {
  final String type; // 'lab_report', 'medication', 'general_medical'
  final List<LabFinding> labFindings;
  final List<MedicationInfo> medications;
  final String rawText;

  const OcrMedicalAnalysis({
    required this.type,
    required this.labFindings,
    required this.medications,
    required this.rawText,
  });

  bool get hasStructuredFindings => labFindings.isNotEmpty || medications.isNotEmpty;

  List<Map<String, dynamic>> get labCardMaps => labFindings.map((f) => f.toMap()).toList();

  String formatStructuredSummary({required bool inEnglish}) {
    final sb = StringBuffer();

    if (medications.isNotEmpty) {
      sb.writeln(inEnglish ? '**Detected Medication(s):**' : '**الدواء المكتشف في الصورة:**');
      for (final m in medications) {
        sb.writeln(
          inEnglish
              ? '- **${m.genericName}** (${m.brands.take(3).join(', ')}) — *${m.categoryEn}*\n'
                  '  - **Uses:** ${m.usesEn}\n'
                  '  - **Precautions:** ${m.precautionsEn}'
              : '- **${m.nameAr} (${m.genericName})** — *${m.categoryAr}*\n'
                  '  - **الاستخدام:** ${m.usesAr}\n'
                  '  - **تنبيهات:** ${m.precautionsAr}',
        );
      }
      sb.writeln();
    }

    if (labFindings.isNotEmpty && medications.isEmpty) {
      final abnormal = labFindings.where((f) => f.status != 'normal').toList();
      if (abnormal.isEmpty) {
        sb.writeln(
          inEnglish
              ? 'All **${labFindings.length}** detected lab markers are within normal reference ranges.'
              : 'جميع القيم المخبرية المكتشفة (**${labFindings.length}**) ضمن النطاق الطبيعي المعتاد.',
        );
      } else {
        sb.writeln(
          inEnglish
              ? 'Detected **${labFindings.length}** lab markers (**${abnormal.length}** outside normal range):'
              : 'تم تحليل **${labFindings.length}** فحوصات مخبرية (**${abnormal.length}** خارج النطاق الطبيعي):',
        );
      }
    }

    return sb.toString().trim();
  }

  String compactContextForLlm() {
    final parts = <String>[];
    if (labFindings.isNotEmpty) {
      parts.add(
        'Lab findings: ${labFindings.map((f) => '${f.nameEn}=${f.value} ${f.unit} (${f.status}, ref ${f.refRange})').join('; ')}',
      );
    }
    if (medications.isNotEmpty) {
      parts.add(
        'Medications: ${medications.map((m) => '${m.genericName} (${m.categoryEn}): ${m.usesEn}').join('; ')}',
      );
    }
    final cleanRaw = rawText.replaceAll(RegExp(r'\s+'), ' ').trim();
    final clipped = cleanRaw.length > 300 ? cleanRaw.substring(0, 300) : cleanRaw;
    parts.add('OCR text: $clipped');
    return parts.join('\n');
  }
}

class LabFinding {
  final String nameEn;
  final String nameAr;
  final double value;
  final double min;
  final double max;
  final String unit;
  final String refRange;
  final String status; // 'low', 'normal', 'high'
  final String lowMeaningAr;
  final String highMeaningAr;
  final String lowMeaningEn;
  final String highMeaningEn;

  const LabFinding({
    required this.nameEn,
    required this.nameAr,
    required this.value,
    required this.min,
    required this.max,
    required this.unit,
    required this.refRange,
    required this.status,
    required this.lowMeaningAr,
    required this.highMeaningAr,
    required this.lowMeaningEn,
    required this.highMeaningEn,
  });

  String meaning(bool inEnglish) {
    if (status == 'low') return inEnglish ? lowMeaningEn : lowMeaningAr;
    if (status == 'high') return inEnglish ? highMeaningEn : highMeaningAr;
    return inEnglish ? 'Within normal reference range.' : 'ضمن النطاق الطبيعي.';
  }

  double get normalizedRatio {
    final span = (max - min).abs();
    if (span <= 0) return 0.5;
    final lowBound = min - span * 0.5;
    final highBound = max + span * 0.5;
    return ((value - lowBound) / (highBound - lowBound)).clamp(0.05, 0.95);
  }

  Map<String, dynamic> toMap() => {
        'nameEn': nameEn,
        'nameAr': nameAr,
        'value': value,
        'min': min,
        'max': max,
        'unit': unit,
        'refRange': refRange,
        'status': status,
        'ratio': normalizedRatio,
        'meaningAr': meaning(false),
        'meaningEn': meaning(true),
      };
}

class MedicationInfo {
  final String genericName;
  final String nameAr;
  final List<String> brands;
  final String categoryAr;
  final String categoryEn;
  final String usesAr;
  final String usesEn;
  final String precautionsAr;
  final String precautionsEn;

  const MedicationInfo({
    required this.genericName,
    required this.nameAr,
    required this.brands,
    required this.categoryAr,
    required this.categoryEn,
    required this.usesAr,
    required this.usesEn,
    required this.precautionsAr,
    required this.precautionsEn,
  });
}

class _LabSpec {
  final String nameEn;
  final String nameAr;
  final List<String> patterns;
  final double min;
  final double max;
  final String unit;
  final String lowAr;
  final String highAr;
  final String lowEn;
  final String highEn;

  const _LabSpec({
    required this.nameEn,
    required this.nameAr,
    required this.patterns,
    required this.min,
    required this.max,
    required this.unit,
    required this.lowAr,
    required this.highAr,
    required this.lowEn,
    required this.highEn,
  });
}

class MedicalOcrAnalyzer {
  static const List<_LabSpec> _labSpecs = [
    _LabSpec(nameEn: 'Hemoglobin (Hb)', nameAr: 'الهيموجلوبين', patterns: ['hemoglobin', 'haemoglobin', 'hgb', 'hb'], min: 12.0, max: 17.5, unit: 'g/dL', lowAr: 'يشير غالباً إلى فقر الدم (الأنيميا) أو نقص الحديد.', highAr: 'قد يرتبط بالجفاف أو التدخين أو زيادة كريات الدم.', lowEn: 'Often indicates anemia or iron deficiency.', highEn: 'May be linked to dehydration or elevated red cell mass.'),
    _LabSpec(nameEn: 'WBC', nameAr: 'كريات الدم البيضاء', patterns: ['wbc', 'white blood cell', 'leukocyte'], min: 4.0, max: 11.0, unit: 'x10³/µL', lowAr: 'قد يرتبط بعدوى فيروسية أو ضعف المناعة.', highAr: 'يشير غالباً إلى التهاب أو عدوى بكتيرية.', lowEn: 'May reflect viral infection or immune suppression.', highEn: 'Often indicates infection or inflammation.'),
    _LabSpec(nameEn: 'RBC', nameAr: 'كريات الدم الحمراء', patterns: ['rbc', 'red blood cell'], min: 4.2, max: 5.9, unit: 'x10⁶/µL', lowAr: 'يرتبط بفقر الدم أو نقص التغذية.', highAr: 'قد يرتبط بالجفاف أو المرتفعات.', lowEn: 'Associated with anemia or blood loss.', highEn: 'May reflect dehydration or polycythemia.'),
    _LabSpec(nameEn: 'Hematocrit (HCT)', nameAr: 'الهيماتوكريت', patterns: ['hematocrit', 'hct', 'pcv'], min: 36, max: 52, unit: '%', lowAr: 'يدل على فقر دم أو نقص كريات الدم الحمراء.', highAr: 'يدل غالباً على الجفاف أو لزوجة الدم.', lowEn: 'Suggests anemia.', highEn: 'Often indicates dehydration.'),
    _LabSpec(nameEn: 'MCV', nameAr: 'متوسط حجم الكرية', patterns: ['mcv'], min: 80, max: 100, unit: 'fL', lowAr: 'فقر دم صغير الكريات (غالباً نقص حديد أو ثلاسيميا).', highAr: 'فقر دم كبير الكريات (غالباً نقص فيتامين B12 أو الفوليك).', lowEn: 'Microcytic (iron deficiency or thalassemia).', highEn: 'Macrocytic (B12 or folate deficiency).'),
    _LabSpec(nameEn: 'Platelets (PLT)', nameAr: 'الصفائح الدموية', patterns: ['platelets', 'platelet', 'plt'], min: 150, max: 450, unit: 'x10³/µL', lowAr: 'يزيد خطر النزف (شائع في حمى الضنك وبعض العدوى).', highAr: 'قد يرتفع مع الالتهابات أو نقص الحديد.', lowEn: 'Low platelets increase bleeding risk (e.g. dengue).', highEn: 'May rise reactively with inflammation or iron deficiency.'),
    _LabSpec(nameEn: 'Fasting Glucose (FBS)', nameAr: 'سكر الدم الصائم', patterns: ['fasting glucose', 'fbs', 'blood glucose', 'glucose'], min: 70, max: 99, unit: 'mg/dL', lowAr: 'هبوط سكر الدم يستدعي تقييماً فورياً عند ظهور أعراض.', highAr: '100–125 مقدمات سكري، و≥126 يشير للسكري بعد التأكيد.', lowEn: 'Hypoglycemia requires prompt care if symptomatic.', highEn: '100–125 prediabetes; ≥126 suggests diabetes.'),
    _LabSpec(nameEn: 'HbA1c', nameAr: 'السكر التراكمي', patterns: ['hba1c', 'a1c', 'glycated'], min: 4.0, max: 5.6, unit: '%', lowAr: 'غالباً طبيعي ما لم يكن هناك هبوط سكر متكرر.', highAr: '5.7–6.4% مقدمات سكري، و≥6.5% يشير لمرض السكري.', lowEn: 'Usually benign.', highEn: '5.7–6.4% prediabetes; ≥6.5% diabetes.'),
    _LabSpec(nameEn: 'Total Cholesterol', nameAr: 'الكوليسترول الكلي', patterns: ['total cholesterol', 'cholesterol'], min: 120, max: 200, unit: 'mg/dL', lowAr: 'ضمن النطاق الآمن.', highAr: 'يزيد خطر أمراض القلب والشرايين؛ يُنصح بتعديل الغذاء.', lowEn: 'Safe range.', highEn: 'Raises cardiovascular risk; diet & lifestyle advised.'),
    _LabSpec(nameEn: 'LDL Cholesterol', nameAr: 'الكوليسترول الضار LDL', patterns: ['ldl', 'ldl-c'], min: 40, max: 100, unit: 'mg/dL', lowAr: 'ممتاز ومطمئن.', highAr: 'ارتفاع الكوليسترول الضار يرفع خطر تصلب الشرايين.', lowEn: 'Optimal.', highEn: 'Elevated LDL raises arterial plaque risk.'),
    _LabSpec(nameEn: 'HDL Cholesterol', nameAr: 'الكوليسترول النافع HDL', patterns: ['hdl', 'hdl-c'], min: 40, max: 90, unit: 'mg/dL', lowAr: 'انخفاض الكوليسترول النافع؛ الرياضة ترفعه.', highAr: 'ممتاز ويحمي القلب.', lowEn: 'Low protective HDL; exercise helps raise it.', highEn: 'Cardioprotective.'),
    _LabSpec(nameEn: 'Triglycerides', nameAr: 'الدهون الثلاثية', patterns: ['triglycerides', 'triglyceride', 'tg'], min: 40, max: 150, unit: 'mg/dL', lowAr: 'طبيعي.', highAr: 'يرتبط بالسكريات والدهون ومقاومة الإنسولين.', lowEn: 'Normal.', highEn: 'Linked to high sugar intake and insulin resistance.'),
    _LabSpec(nameEn: 'Creatinine', nameAr: 'الكرياتينين', patterns: ['creatinine', 'creat', 's.cr'], min: 0.6, max: 1.3, unit: 'mg/dL', lowAr: 'غالباً طبيعي.', highAr: 'قد يشير لإجهاد أو ضعف في وظائف الكلى أو جفاف.', lowEn: 'Usually normal.', highEn: 'May indicate reduced kidney function or dehydration.'),
    _LabSpec(nameEn: 'Urea / BUN', nameAr: 'اليوريا', patterns: ['blood urea', 'urea', 'bun'], min: 7, max: 40, unit: 'mg/dL', lowAr: 'غالباً غير مقلق.', highAr: 'يرتفع مع الجفاف أو ضعف وظائف الكلى.', lowEn: 'Usually benign.', highEn: 'May rise with dehydration or kidney strain.'),
    _LabSpec(nameEn: 'Uric Acid', nameAr: 'حمض اليوريك', patterns: ['uric acid', 'serum uric'], min: 3.4, max: 7.0, unit: 'mg/dL', lowAr: 'غير مقلق عادة.', highAr: 'يرتبط بالنقرس وحصوات الكلى؛ أكثر من شرب الماء.', lowEn: 'Rarely concerning.', highEn: 'Linked to gout and kidney stones.'),
    _LabSpec(nameEn: 'ALT (GPT)', nameAr: 'إنزيم الكبد ALT', patterns: ['alt', 'sgpt', 'gpt'], min: 7, max: 56, unit: 'U/L', lowAr: 'طبيعي.', highAr: 'قد يشير لالتهاب كبدي أو دهون الكبد أو تأثير أدوية.', lowEn: 'Normal.', highEn: 'May indicate liver inflammation or fatty liver.'),
    _LabSpec(nameEn: 'AST (GOT)', nameAr: 'إنزيم الكبد AST', patterns: ['ast', 'sgot', 'got'], min: 10, max: 40, unit: 'U/L', lowAr: 'طبيعي.', highAr: 'يرتفع مع التهاب الكبد أو إجهاد العضلات.', lowEn: 'Normal.', highEn: 'Rises with liver or muscle inflammation.'),
    _LabSpec(nameEn: 'Total Bilirubin', nameAr: 'البيليروبين الكلي', patterns: ['total bilirubin', 'bilirubin', 't.bil'], min: 0.1, max: 1.2, unit: 'mg/dL', lowAr: 'طبيعي.', highAr: 'يسبب اليرقان (الصفار)؛ يحتاج تقييم الكبد والمرارة.', lowEn: 'Normal.', highEn: 'Causes jaundice; evaluate liver/biliary tract.'),
    _LabSpec(nameEn: 'TSH', nameAr: 'هرمون الغدة الدرقية TSH', patterns: ['tsh', 'thyroid stimulating'], min: 0.4, max: 4.5, unit: 'mIU/L', lowAr: 'قد يشير لفرط نشاط الغدة الدرقية.', highAr: 'قد يشير لخمول (قصور) الغدة الدرقية.', lowEn: 'May indicate hyperthyroidism.', highEn: 'May indicate hypothyroidism.'),
    _LabSpec(nameEn: 'Vitamin D', nameAr: 'فيتامين د', patterns: ['vitamin d', 'vit d', '25-oh', '25(oh)'], min: 30, max: 100, unit: 'ng/mL', lowAr: 'نقص فيتامين د يسبب تعباً وآلام عظام.', highAr: 'زيادة مفرطة من المكملات.', lowEn: 'Deficiency causes fatigue and bone aches.', highEn: 'Excess supplementation.'),
    _LabSpec(nameEn: 'Vitamin B12', nameAr: 'فيتامين B12', patterns: ['vitamin b12', 'vit b12', 'b12', 'cobalamin'], min: 200, max: 900, unit: 'pg/mL', lowAr: 'نقصه يسبب تنميلاً بالأطراف وإرهاقاً وفقر دم.', highAr: 'غالباً بسبب المكملات.', lowEn: 'Deficiency causes tingling, fatigue, and anemia.', highEn: 'Usually from supplements.'),
    _LabSpec(nameEn: 'Ferritin', nameAr: 'مخزون الحديد', patterns: ['ferritin'], min: 15, max: 300, unit: 'ng/mL', lowAr: 'نقص مخزون الحديد (السبب الأشيع لفقر الدم).', highAr: 'يرتفع مع الالتهابات أو زيادة الحديد.', lowEn: 'Depleted iron stores.', highEn: 'May rise with inflammation or iron overload.'),
    _LabSpec(nameEn: 'Sodium (Na)', nameAr: 'الصوديوم', patterns: ['sodium', 'na+'], min: 135, max: 145, unit: 'mmol/L', lowAr: 'نقص الصوديوم قد يسبب دواراً وإعياءً.', highAr: 'غالباً يرتبط بالجفاف.', lowEn: 'Hyponatremia may cause dizziness/fatigue.', highEn: 'Often linked to dehydration.'),
    _LabSpec(nameEn: 'Potassium (K)', nameAr: 'البوتاسيوم', patterns: ['potassium', 'k+'], min: 3.5, max: 5.1, unit: 'mmol/L', lowAr: 'نقصه يسبب ضعفاً عضلياً وتقلصات.', highAr: 'ارتفاعه يتطلب تقييماً طبياً سريعاً للقلب والكلى.', lowEn: 'Hypokalemia causes muscle weakness/cramps.', highEn: 'Hyperkalemia needs prompt medical review.'),
    _LabSpec(nameEn: 'Calcium (Ca)', nameAr: 'الكالسيوم', patterns: ['calcium'], min: 8.5, max: 10.5, unit: 'mg/dL', lowAr: 'قد يرتبط بنقص فيتامين د أو الغدد جارات الدرقية.', highAr: 'يحتاج تقييم الطبيب لمعرفة السبب.', lowEn: 'May relate to Vit D deficiency.', highEn: 'Needs medical evaluation.'),
    _LabSpec(nameEn: 'CRP', nameAr: 'بروتين سي التفاعلي', patterns: ['crp', 'c-reactive protein'], min: 0, max: 5.0, unit: 'mg/L', lowAr: 'طبيعي.', highAr: 'يدل على التهاب أو عدوى نشطة في الجسم.', lowEn: 'Normal.', highEn: 'Indicates active inflammation or infection.'),
    _LabSpec(nameEn: 'ESR', nameAr: 'سرعة الترسيب ESR', patterns: ['esr', 'sed rate'], min: 0, max: 20, unit: 'mm/hr', lowAr: 'طبيعي.', highAr: 'مؤشر عام على وجود التهاب في الجسم.', lowEn: 'Normal.', highEn: 'Non-specific marker of inflammation.'),
    _LabSpec(nameEn: 'INR', nameAr: 'سيولة الدم INR', patterns: ['inr'], min: 0.8, max: 1.2, unit: '', lowAr: 'طبيعي.', highAr: 'زيادة سيولة الدم (يُقيّم حسب استخدام مميعات الدم).', lowEn: 'Normal.', highEn: 'Increased anticoagulation; review with doctor.'),
  ];

  static const List<MedicationInfo> _medCatalog = [
    MedicationInfo(genericName: 'Paracetamol', nameAr: 'باراسيتامول', brands: ['panadol', 'paracetamol', 'acetaminophen', 'adol', 'fevadol', 'tylenol', 'paramol', 'calpol', 'abimol'], categoryAr: 'مسكن وخافض حرارة', categoryEn: 'Analgesic & Antipyretic', usesAr: 'تخفيف الصداع، الحمى، وآلام الجسم.', usesEn: 'Relieves fever, headache, and mild pain.', precautionsAr: 'لا تتجاوز الجرعة القصوى اليومية لحماية الكبد.', precautionsEn: 'Do not exceed max daily dose to protect the liver.'),
    MedicationInfo(genericName: 'Amoxicillin + Clavulanate', nameAr: 'أموكسيسيلين + كلافولانيك', brands: ['augmentin', 'amoclan', 'klavox', 'curam', 'hibiotic', 'amoxicillin', 'amoxil', 'megamox'], categoryAr: 'مضاد حيوي (بنسلين)', categoryEn: 'Penicillin Antibiotic', usesAr: 'الالتهابات البكتيرية (الحلق، الجيوب، الصدر، الأسنان).', usesEn: 'Bacterial respiratory, sinus, and dental infections.', precautionsAr: 'ممنوع لحساسية البنسلين؛ أكمل الكورس حسب وصف الطبيب.', precautionsEn: 'Avoid in penicillin allergy; finish full prescribed course.'),
    MedicationInfo(genericName: 'Ibuprofen', nameAr: 'إيبوبروفين', brands: ['ibuprofen', 'brufen', 'advil', 'nurofen', 'prof', 'sapofen'], categoryAr: 'مضاد التهاب (NSAID)', categoryEn: 'NSAID Anti-inflammatory', usesAr: 'تسكين الألم، الالتهابات، وآلام المفاصل والأسنان.', usesEn: 'Pain, inflammation, joint/dental pain, fever.', precautionsAr: 'بعد الأكل؛ يُحذر منه في قرحة المعدة وأمراض الكلى والضغط.', precautionsEn: 'Take after food; caution in ulcers, kidney, or hypertension.'),
    MedicationInfo(genericName: 'Diclofenac', nameAr: 'ديكلوفيناك', brands: ['diclofenac', 'voltaren', 'cataflam', 'olven', 'diclogesic', 'rapidus', 'declophen'], categoryAr: 'مسكن ومضاد التهاب قوي', categoryEn: 'NSAID Pain Reliever', usesAr: 'آلام المفاصل والظهر والعضلات.', usesEn: 'Joint, back, and muscle pain.', precautionsAr: 'قد يهيّج المعدة أو يرفع الضغط؛ يُؤخذ بعد الطعام.', precautionsEn: 'May irritate stomach or raise BP; take with food.'),
    MedicationInfo(genericName: 'Omeprazole / Esomeprazole / Pantoprazole', nameAr: 'مثبطات الحموضة (PPI)', brands: ['omeprazole', 'esomeprazole', 'nexium', 'losec', 'gasec', 'omez', 'pantoprazole', 'controloc', 'lansoprazole'], categoryAr: 'مضاد حموضة وارتجاع', categoryEn: 'Proton Pump Inhibitor', usesAr: 'ارتجاع المريء، حموضة المعدة، وقرحة المعدة.', usesEn: 'GERD, heartburn, and stomach ulcers.', precautionsAr: 'يُؤخذ قبل الإفطار بـ 30 دقيقة.', precautionsEn: 'Best taken 30 minutes before breakfast.'),
    MedicationInfo(genericName: 'Metformin', nameAr: 'ميتفورمين', brands: ['metformin', 'glucophage', 'cidophage', 'formit', 'diamet'], categoryAr: 'منظم سكر الدم', categoryEn: 'Oral Antidiabetic', usesAr: 'السكري النوع الثاني ومقاومة الإنسولين.', usesEn: 'Type 2 diabetes and insulin resistance.', precautionsAr: 'يُؤخذ مع الطعام؛ راقب الكلى وفيتامين B12.', precautionsEn: 'Take with meals; monitor kidney and B12.'),
    MedicationInfo(genericName: 'Azithromycin', nameAr: 'أزيثرومايسين', brands: ['azithromycin', 'zithromax', 'zomax', 'azimax', 'xithrone', 'zocin'], categoryAr: 'مضاد حيوي (ماكروليد)', categoryEn: 'Macrolide Antibiotic', usesAr: 'التهابات الجهاز التنفسي والأذن البكتيرية.', usesEn: 'Bacterial respiratory and ear infections.', precautionsAr: 'بوصفة طبية فقط؛ يُنبه لمرضى اضطراب نظم القلب.', precautionsEn: 'Prescription only; caution in QT rhythm disorders.'),
    MedicationInfo(genericName: 'Ciprofloxacin / Levofloxacin', nameAr: 'سيبروفلوكساسين / ليفوفلوكساسين', brands: ['ciprofloxacin', 'ciprobay', 'cipro', 'ciprodar', 'levofloxacin', 'tavanic', 'tavacin'], categoryAr: 'مضاد حيوي (فلوروكينولون)', categoryEn: 'Fluoroquinolone Antibiotic', usesAr: 'التهابات المسالك البولية والالتهابات البكتيرية.', usesEn: 'Urinary and bacterial GI/respiratory infections.', precautionsAr: 'يُمنع للحوامل والأطفال؛ افصله عن الحديد والكالسيوم.', precautionsEn: 'Avoid in pregnancy/children; separate from iron/calcium.'),
    MedicationInfo(genericName: 'Cefixime / Ceftriaxone', nameAr: 'سيفيكسيم / سيفترياكسون', brands: ['cefixime', 'suprax', 'ceftriaxone', 'rocephin', 'cefadroxil', 'cefuroxime', 'zinnat'], categoryAr: 'مضاد حيوي (سيفالوسبورين)', categoryEn: 'Cephalosporin Antibiotic', usesAr: 'التهابات بكتيرية متعددة بوصفة الطبيب.', usesEn: 'Broad bacterial infections under medical advice.', precautionsAr: 'أبلغ الطبيب بأي حساسية سابقة للمضادات الحيوية.', precautionsEn: 'Inform doctor of prior antibiotic allergies.'),
    MedicationInfo(genericName: 'Metronidazole', nameAr: 'ميترونيدازول (فلاجيل)', brands: ['metronidazole', 'flagyl', 'amrizole', 'rozex', 'negazole'], categoryAr: 'مضاد طفيليات وبكتيريا', categoryEn: 'Antiprotozoal & Antibiotic', usesAr: 'الأميبا، الجيارديا، والتهابات اللثة والأمعاء.', usesEn: 'Amoebiasis, giardiasis, dental/GI infections.', precautionsAr: 'بعد الأكل؛ قد يسبب طعماً معدنياً مؤقتاً.', precautionsEn: 'Take after food; may cause metallic taste.'),
    MedicationInfo(genericName: 'Cetirizine / Loratadine / Fexofenadine', nameAr: 'مضاد هيستامين للحساسية', brands: ['cetirizine', 'zyrtec', 'loratadine', 'claritine', 'claritin', 'aerius', 'desloratadine', 'telfast', 'fexofenadine'], categoryAr: 'مضاد حساسية', categoryEn: 'Antihistamine', usesAr: 'حساسية الأنف، العطاس، الحكة، والشرى.', usesEn: 'Allergic rhinitis, sneezing, itching, hives.', precautionsAr: 'سيتيريزين قد يسبب نعاساً خفيفاً.', precautionsEn: 'Cetirizine may cause mild drowsiness.'),
    MedicationInfo(genericName: 'Amlodipine / Bisoprolol / Losartan', nameAr: 'خافضات ضغط الدم', brands: ['amlodipine', 'norvasc', 'concor', 'bisoprolol', 'losartan', 'cozaar', 'valsartan', 'exforge', 'captopril', 'enalapril'], categoryAr: 'أدوية ضغط الدم', categoryEn: 'Antihypertensive', usesAr: 'تنظيم ضغط الدم وحماية القلب.', usesEn: 'Blood pressure control and heart protection.', precautionsAr: 'لا توقف الدواء فجأة دون استشارة الطبيب.', precautionsEn: 'Never stop abruptly without medical advice.'),
    MedicationInfo(genericName: 'Atorvastatin / Rosuvastatin', nameAr: 'أدوية الكوليسترول (ستاتين)', brands: ['atorvastatin', 'lipitor', 'rosuvastatin', 'crestor', 'lipomax', 'atorva'], categoryAr: 'خافض كوليسترول', categoryEn: 'Statin', usesAr: 'خفض الكوليسترول الضار والوقاية من الجلطات.', usesEn: 'Lowers LDL cholesterol and cardiovascular risk.', precautionsAr: 'ممنوع أثناء الحمل؛ أبلغ الطبيب عن أي آلام عضلية.', precautionsEn: 'Avoid in pregnancy; report unusual muscle pain.'),
    MedicationInfo(genericName: 'Salbutamol (Ventolin)', nameAr: 'سالبوتامول (فنتولين)', brands: ['salbutamol', 'ventolin', 'albuterol', 'butalin'], categoryAr: 'موسع شعب هوائية', categoryEn: 'Bronchodilator', usesAr: 'تخفيف سريع لضيق التنفس والصفير في الربو.', usesEn: 'Quick relief for asthma wheezing/shortness of breath.', precautionsAr: 'الحاجة المتكررة تستدعي مراجعة خطة الربو مع الطبيب.', precautionsEn: 'Frequent use means asthma needs better control.'),
    MedicationInfo(genericName: 'Levothyroxine', nameAr: 'ليفوثيروكسين (يوثيروكس)', brands: ['levothyroxine', 'euthyrox', 'eltroxin', 'synthroid'], categoryAr: 'هرمون الغدة الدرقية', categoryEn: 'Thyroid Hormone', usesAr: 'علاج خمول الغدة الدرقية.', usesEn: 'Treats hypothyroidism.', precautionsAr: 'صباحاً على معدة فارغة ويفصل عن الحديد والكالسيوم 4 ساعات.', precautionsEn: 'Morning empty stomach; separate from iron/calcium by 4h.'),
    MedicationInfo(genericName: 'Aspirin', nameAr: 'أسبرين', brands: ['aspirin', 'aspocid', 'jusprin', 'cardiprin', 'ecosprin'], categoryAr: 'مضاد صفيحات / مسكن', categoryEn: 'Antiplatelet / Analgesic', usesAr: 'الوقاية من الجلطات بإشراف طبي.', usesEn: 'Cardiovascular clot prevention under doctor care.', precautionsAr: 'يُمنع للأطفال أثناء الحمى الفيروسية، ويُحذر منه في القرحة.', precautionsEn: 'Avoid in children with viral fever and in stomach ulcers.'),
    MedicationInfo(genericName: 'Clopidogrel (Plavix)', nameAr: 'كلوبيدوجريل (بلافيكس)', brands: ['clopidogrel', 'plavix', 'plavigrel', 'myogrel'], categoryAr: 'مميع للصفائح الدموية', categoryEn: 'Antiplatelet', usesAr: 'الوقاية من الجلطات القلبية والدماغية.', usesEn: 'Prevents heart attack and stroke clots.', precautionsAr: 'تجنب أوميبرازول معه؛ أبلغ طبيب الأسنان قبل أي إجراء.', precautionsEn: 'Avoid omeprazole; inform dentist before procedures.'),
    MedicationInfo(genericName: 'Iron / Folic Acid / Vitamin D3 / B12', nameAr: 'فيتامينات ومكملات', brands: ['feroglobin', 'ferrous', 'folic acid', 'vitamin d3', 'cholecalciferol', 'neurobion', 'vitamin b12', 'osteocare'], categoryAr: 'مكملات وفيتامينات', categoryEn: 'Vitamins & Supplements', usesAr: 'تعويض نقص الحديد والفيتامينات.', usesEn: 'Corrects iron and vitamin deficiencies.', precautionsAr: 'افصل الحديد عن الشاي والقهوة والحليب.', precautionsEn: 'Separate iron from tea, coffee, and milk.'),
  ];

  /// تنظيف النص المستخلص من OCR قبل استخراج القيم المخبرية
  /// يعالج أخطاء القراءة الشائعة مثل (O → 0)، (l/I → 1 داخل الأرقام)، والفواصل العشرية المكسورة
  static String cleanOcrText(String raw) {
    var text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    // Replace comma decimal separators between digits (e.g. "12,4" -> "12.4")
    text = text.replaceAllMapped(RegExp(r'(\d),(\d)'), (m) => '${m.group(1)}.${m.group(2)}');
    // Fix O/o misread inside numeric tokens (e.g. "1O.5" -> "10.5", "O.8" -> "0.8")
    text = text.replaceAllMapped(RegExp(r'(\d)[Oo](\d|\.)'), (m) => '${m.group(1)}0${m.group(2)}');
    text = text.replaceAllMapped(RegExp(r'(\d|\.)[Oo](\d)'), (m) => '${m.group(1)}0${m.group(2)}');
    text = text.replaceAllMapped(RegExp(r'\b[Oo]\.(\d)'), (m) => '0.${m.group(1)}');
    // Fix l/I misread inside numeric tokens (e.g. "1l.2" -> "11.2")
    text = text.replaceAllMapped(RegExp(r'(\d)[lI](\d|\.)'), (m) => '${m.group(1)}1${m.group(2)}');
    text = text.replaceAllMapped(RegExp(r'(\d|\.)[lI](\d)'), (m) => '${m.group(1)}1${m.group(2)}');
    // Collapse broken line-wraps between a lab name and its numeric value
    text = text.replaceAll(RegExp(r'\n+'), '  ');
    text = text.replaceAll(RegExp(r'[ \t]{3,}'), '  ');
    return text.trim();
  }

  static OcrMedicalAnalysis analyze(String extractedText) {
    final cleaned = cleanOcrText(extractedText);
    final lower = cleaned.toLowerCase();
    final foundLabs = <LabFinding>[];
    final seenLabs = <String>{};

    for (final spec in _labSpecs) {
      for (final pat in spec.patterns) {
        final rx = RegExp(
          '(?:^|[^a-z0-9])${RegExp.escape(pat)}(?:[^a-z0-9]{1,22})(\\d+(?:\\.\\d+)?)',
          caseSensitive: false,
        );
        final match = rx.firstMatch(lower);
        if (match != null && !seenLabs.contains(spec.nameEn)) {
          final val = double.tryParse(match.group(1) ?? '');
          if (val != null && val > 0 && val < 10000) {
            final status = val < spec.min
                ? 'low'
                : val > spec.max
                    ? 'high'
                    : 'normal';
            foundLabs.add(
              LabFinding(
                nameEn: spec.nameEn,
                nameAr: spec.nameAr,
                value: val,
                min: spec.min,
                max: spec.max,
                unit: spec.unit,
                refRange: '${spec.min}–${spec.max} ${spec.unit}',
                status: status,
                lowMeaningAr: spec.lowAr,
                highMeaningAr: spec.highAr,
                lowMeaningEn: spec.lowEn,
                highMeaningEn: spec.highEn,
              ),
            );
            seenLabs.add(spec.nameEn);
            break;
          }
        }
      }
    }

    final foundMeds = <MedicationInfo>[];
    final seenMeds = <String>{};
    for (final med in _medCatalog) {
      for (final brand in med.brands) {
        final rx = RegExp('(?:^|[^a-z])${RegExp.escape(brand)}(?:[^a-z]|\$)', caseSensitive: false);
        if (rx.hasMatch(lower) && !seenMeds.contains(med.genericName)) {
          foundMeds.add(med);
          seenMeds.add(med.genericName);
          break;
        }
      }
    }

    final type = foundLabs.isNotEmpty
        ? 'lab_report'
        : foundMeds.isNotEmpty
            ? 'medication'
            : 'general_medical';

    return OcrMedicalAnalysis(
      type: type,
      labFindings: foundLabs,
      medications: foundMeds,
      rawText: cleaned,
    );
  }
}
