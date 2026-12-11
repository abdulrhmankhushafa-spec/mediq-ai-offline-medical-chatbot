import 'dart:math';
import '../core/utils/arabic_normalizer.dart';

/// نتيجة حساب طبي حتمي مستقل تماماً عن النموذج اللغوي
class MedicalCalculationResult {
  final String calculatorId;
  final String titleAr;
  final String titleEn;
  final bool isValid;
  final double? value;
  final String? secondaryRange;
  final String unit;
  final String formulaUsed;
  final String interpretationAr;
  final String interpretationEn;
  final List<String> missingParameters;
  final List<String> safetyWarningsAr;
  final List<String> safetyWarningsEn;

  const MedicalCalculationResult({
    required this.calculatorId,
    required this.titleAr,
    required this.titleEn,
    required this.isValid,
    this.value,
    this.secondaryRange,
    required this.unit,
    required this.formulaUsed,
    required this.interpretationAr,
    required this.interpretationEn,
    this.missingParameters = const [],
    this.safetyWarningsAr = const [],
    this.safetyWarningsEn = const [],
  });

  String formatForChat({bool inEnglish = false}) {
    if (!isValid) {
      return inEnglish ? interpretationEn : interpretationAr;
    }
    final buf = StringBuffer();
    buf.writeln('**${inEnglish ? titleEn : titleAr}**');
    if (secondaryRange != null && secondaryRange!.isNotEmpty) {
      buf.writeln('- ${inEnglish ? "Result" : "النتيجة"}: **$secondaryRange $unit**');
    } else if (value != null) {
      buf.writeln('- ${inEnglish ? "Result" : "النتيجة"}: **${value!.toStringAsFixed(2)} $unit**');
    }
    buf.writeln('- ${inEnglish ? "Interpretation" : "التفسير السريري"}: ${inEnglish ? interpretationEn : interpretationAr}');
    buf.writeln('- ${inEnglish ? "Formula" : "المعادلة المعتمدة"}: `$formulaUsed`');
    final warns = inEnglish ? safetyWarningsEn : safetyWarningsAr;
    for (final w in warns) {
      buf.writeln('- ⚠️ $w');
    }
    return buf.toString().trim();
  }
}

/// محرك الحاسبات الطبية الحتمية (MedicalCalculatorEngine — MEDIQ AI v4.1)
///
/// يغطي المرحلة الثالثة من خارطة التطوير:
/// - جميع الحسابات حتمية ومستقلة تماماً عن النموذج اللغوي (لا يُسمح للـ LLM بإجراء حسابات طبية)
/// - يتحقق من الوحدات والمدى الفسيولوجي المقبول بدقة
/// - لا يخمن القيم الناقصة أبداً، بل يعيد قائمة بالمدخلات المطلوبة بوضوح
class MedicalCalculatorEngine {
  MedicalCalculatorEngine._();

  /// 1. مؤشر كتلة الجسم (BMI) وفق تصنيف منظمة الصحة العالمية
  static MedicalCalculationResult calculateBmi({
    double? weightKg,
    double? heightCm,
  }) {
    final missing = <String>[];
    if (weightKg == null) missing.add('الوزن (كجم)');
    if (heightCm == null) missing.add('الطول (سم)');
    if (missing.isNotEmpty) {
      return _missingInputResult(
        id: 'bmi',
        titleAr: 'حاسبة مؤشر كتلة الجسم (BMI)',
        titleEn: 'Body Mass Index (BMI)',
        unit: 'kg/m²',
        formula: 'weight (kg) / [height (m)]²',
        missing: missing,
      );
    }
    if (weightKg! < 2 || weightKg > 400 || heightCm! < 40 || heightCm > 250) {
      return _outOfRangeResult(
        id: 'bmi',
        titleAr: 'حاسبة مؤشر كتلة الجسم (BMI)',
        titleEn: 'Body Mass Index (BMI)',
        unit: 'kg/m²',
        formula: 'weight (kg) / [height (m)]²',
        reasonAr: 'القيم المدخلة خارج النطاق الفسيولوجي المقبول (الوزن 2–400 كجم، الطول 40–250 سم).',
        reasonEn: 'Input values are outside physiological range (weight 2–400 kg, height 40–250 cm).',
      );
    }

    final heightM = heightCm / 100.0;
    final bmi = weightKg / (heightM * heightM);

    String interpAr;
    String interpEn;
    if (bmi < 18.5) {
      interpAr = 'نقص في الوزن (Underweight)';
      interpEn = 'Underweight (< 18.5)';
    } else if (bmi < 25.0) {
      interpAr = 'وزن طبيعي (Normal weight)';
      interpEn = 'Normal weight (18.5 – 24.9)';
    } else if (bmi < 30.0) {
      interpAr = 'زيادة في الوزن (Overweight)';
      interpEn = 'Overweight (25.0 – 29.9)';
    } else if (bmi < 35.0) {
      interpAr = 'سمنة من الدرجة الأولى (Obese Class I)';
      interpEn = 'Obesity Class I (30.0 – 34.9)';
    } else if (bmi < 40.0) {
      interpAr = 'سمنة من الدرجة الثانية (Obese Class II)';
      interpEn = 'Obesity Class II (35.0 – 39.9)';
    } else {
      interpAr = 'سمنة مفرطة من الدرجة الثالثة (Obese Class III)';
      interpEn = 'Obesity Class III (≥ 40.0)';
    }

    return MedicalCalculationResult(
      calculatorId: 'bmi',
      titleAr: 'حاسبة مؤشر كتلة الجسم (BMI)',
      titleEn: 'Body Mass Index (BMI)',
      isValid: true,
      value: bmi,
      unit: 'kg/m²',
      formulaUsed: 'weight (kg) / [height (m)]²',
      interpretationAr: interpAr,
      interpretationEn: interpEn,
    );
  }

  /// 2. مساحة سطح الجسم (BSA — معادلة Mosteller المعتمدة)
  static MedicalCalculationResult calculateBsaMosteller({
    double? weightKg,
    double? heightCm,
  }) {
    final missing = <String>[];
    if (weightKg == null) missing.add('الوزن (كجم)');
    if (heightCm == null) missing.add('الطول (سم)');
    if (missing.isNotEmpty) {
      return _missingInputResult(
        id: 'bsa_mosteller',
        titleAr: 'حاسبة مساحة سطح الجسم (BSA - Mosteller)',
        titleEn: 'Body Surface Area (Mosteller)',
        unit: 'm²',
        formula: 'sqrt((height_cm × weight_kg) / 3600)',
        missing: missing,
      );
    }
    if (weightKg! <= 0 || weightKg > 400 || heightCm! <= 0 || heightCm > 250) {
      return _outOfRangeResult(
        id: 'bsa_mosteller',
        titleAr: 'حاسبة مساحة سطح الجسم (BSA - Mosteller)',
        titleEn: 'Body Surface Area (Mosteller)',
        unit: 'm²',
        formula: 'sqrt((height_cm × weight_kg) / 3600)',
        reasonAr: 'يرجى التحقق من أن الوزن بالكيلوجرام والطول بالسنتيمتر ضمن المدى المقبول.',
        reasonEn: 'Please verify weight (kg) and height (cm) are within physiological limits.',
      );
    }

    final bsa = sqrt((heightCm * weightKg) / 3600.0);
    return MedicalCalculationResult(
      calculatorId: 'bsa_mosteller',
      titleAr: 'حاسبة مساحة سطح الجسم (BSA - Mosteller)',
      titleEn: 'Body Surface Area (Mosteller)',
      isValid: true,
      value: bsa,
      unit: 'm²',
      formulaUsed: 'sqrt((height_cm × weight_kg) / 3600)',
      interpretationAr: 'مساحة سطح الجسم المحسوبة (المتوسط الطبيعي للبالغين ~1.7–1.9 m²).',
      interpretationEn: 'Calculated BSA (average adult ~1.7–1.9 m²).',
    );
  }

  /// 3. تصفية الكرياتينين (Cockcroft-Gault CrCl) لتقييم وظيفة الكلى وضبط الجرعات
  static MedicalCalculationResult calculateCockcroftGaultCrCl({
    int? ageYears,
    double? weightKg,
    double? serumCreatinineMgDl,
    double? serumCreatinineUmolL,
    bool? isFemale,
  }) {
    final effectiveScrMgDl = serumCreatinineMgDl ??
        (serumCreatinineUmolL != null ? serumCreatinineUmolL / 88.4 : null);
    final missing = <String>[];
    if (ageYears == null) missing.add('العمر (بالسنوات)');
    if (weightKg == null) missing.add('الوزن (كجم)');
    if (effectiveScrMgDl == null) missing.add('الكرياتينين في الدم (mg/dL أو µmol/L)');
    if (isFemale == null) missing.add('الجنس (ذكر/أنثى)');
    if (missing.isNotEmpty) {
      return _missingInputResult(
        id: 'crcl_cockcroft_gault',
        titleAr: 'حاسبة تصفية الكرياتينين (Cockcroft-Gault)',
        titleEn: 'Creatinine Clearance (Cockcroft-Gault)',
        unit: 'mL/min',
        formula: '((140 - age) × weight_kg) / (72 × SCr_mg/dL) [× 0.85 if female]',
        missing: missing,
      );
    }
    if (ageYears! < 18 || ageYears > 120 || weightKg! < 20 || weightKg > 300 || effectiveScrMgDl! <= 0.1 || effectiveScrMgDl > 30) {
      return _outOfRangeResult(
        id: 'crcl_cockcroft_gault',
        titleAr: 'حاسبة تصفية الكرياتينين (Cockcroft-Gault)',
        titleEn: 'Creatinine Clearance (Cockcroft-Gault)',
        unit: 'mL/min',
        formula: '((140 - age) × weight_kg) / (72 × SCr_mg/dL) [× 0.85 if female]',
        reasonAr: 'معادلة Cockcroft-Gault مخصصة للبالغين (≥ 18 سنة) وبقيم كرياتينين بوحدة mg/dL (0.1–30).',
        reasonEn: 'Cockcroft-Gault applies to adults (≥ 18 years) with SCr in mg/dL (0.1–30).',
      );
    }

    var crcl = ((140 - ageYears) * weightKg) / (72.0 * effectiveScrMgDl);
    if (isFemale!) {
      crcl *= 0.85;
    }

    final warningsAr = <String>[];
    final warningsEn = <String>[];
    String interpAr;
    String interpEn;
    if (crcl >= 90) {
      interpAr = 'وظيفة كلوية طبيعية (≥ 90 mL/min)';
      interpEn = 'Normal renal clearance (≥ 90 mL/min)';
    } else if (crcl >= 60) {
      interpAr = 'انخفاض طفيف في التصفية الكلوية (60–89 mL/min)';
      interpEn = 'Mildly reduced clearance (60–89 mL/min)';
    } else if (crcl >= 30) {
      interpAr = 'انخفاض متوسط في وظيفة الكلى (30–59 mL/min) — قد يلزم تعديل جرعات بعض الأدوية بإشراف الطبيب.';
      interpEn = 'Moderately reduced renal function (30–59 mL/min) — renal dose adjustment may be required.';
      warningsAr.add('لا تُعدّل جرعة أي دواء بنفسك؛ راجع الطبيب أو الصيدلي لتعديل الجرعات الكلوية.');
      warningsEn.add('Do not self-adjust doses; consult your physician or pharmacist for renal dosing.');
    } else {
      interpAr = 'انخفاض شديد في وظيفة الكلى (< 30 mL/min) — يتطلب متابعة طبية عاجلة وتجنب الأدوية السامة للكلى.';
      interpEn = 'Severely reduced renal function (< 30 mL/min) — requires urgent medical review and avoiding nephrotoxic drugs.';
      warningsAr.add('تجنب مضادات الالتهاب غير الستيرويدية (مثل إيبوبروفين/ديكلوفيناك) وراجع الطبيب فوراً.');
      warningsEn.add('Avoid NSAIDs (e.g., ibuprofen/diclofenac) and consult a physician promptly.');
    }

    return MedicalCalculationResult(
      calculatorId: 'crcl_cockcroft_gault',
      titleAr: 'حاسبة تصفية الكرياتينين (Cockcroft-Gault)',
      titleEn: 'Creatinine Clearance (Cockcroft-Gault)',
      isValid: true,
      value: crcl,
      unit: 'mL/min',
      formulaUsed: '((140 - age) × weight_kg) / (72 × SCr_mg/dL) [× 0.85 if female]',
      interpretationAr: interpAr,
      interpretationEn: interpEn,
      safetyWarningsAr: warningsAr,
      safetyWarningsEn: warningsEn,
    );
  }

  /// 4. جرعات الأطفال المعتمدة على الوزن (باراسيتامول / إيبوبروفين) — حتمية وبحدود سلامة صارمة
  static MedicalCalculationResult calculatePediatricWeightDose({
    required String medication, // 'paracetamol' | 'ibuprofen'
    double? weightKg,
    int? ageMonths,
    double? concentrationMgPer5Ml,
  }) {
    final med = medication.trim().toLowerCase();
    final isIbuprofen = med.contains('ibuprofen') || med.contains('بروفين') || med.contains('ايبوبروفين');

    final missing = <String>[];
    if (weightKg == null) missing.add('وزن الطفل (كجم)');
    if (ageMonths == null) missing.add('عمر الطفل (بالأشهر أو السنوات)');
    if (missing.isNotEmpty) {
      return _missingInputResult(
        id: 'pediatric_dosing',
        titleAr: isIbuprofen ? 'حاسبة جرعة إيبوبروفين للأطفال بالوزن' : 'حاسبة جرعة باراسيتامول للأطفال بالوزن',
        titleEn: isIbuprofen ? 'Pediatric Ibuprofen Weight-Based Dosing' : 'Pediatric Paracetamol Weight-Based Dosing',
        unit: 'mg/dose',
        formula: isIbuprofen ? '5–10 mg/kg/dose (q6–8h, max 40 mg/kg/day)' : '10–15 mg/kg/dose (q4–6h, max 60 mg/kg/day)',
        missing: missing,
      );
    }

    if (weightKg! < 3.0 || weightKg > 70.0) {
      return _outOfRangeResult(
        id: 'pediatric_dosing',
        titleAr: 'حاسبة جرعات الأطفال بالوزن',
        titleEn: 'Pediatric Weight-Based Dosing',
        unit: 'mg/dose',
        formula: isIbuprofen ? '5–10 mg/kg/dose' : '10–15 mg/kg/dose',
        reasonAr: 'وزن الطفل خارج نطاق حاسبة الأطفال (3–70 كجم). يرجى مراجعة الطبيب.',
        reasonEn: 'Child weight is outside pediatric calculator range (3–70 kg). Consult a physician.',
      );
    }

    if (ageMonths! < 3) {
      return _outOfRangeResult(
        id: 'pediatric_dosing',
        titleAr: 'حاسبة جرعات الأطفال بالوزن',
        titleEn: 'Pediatric Weight-Based Dosing',
        unit: 'mg/dose',
        formula: 'Requires direct pediatric physician evaluation',
        reasonAr: 'الرضّع بعمر أقل من 3 أشهر لا يُعطَون خافضات حرارة دون تقييم طبي مباشر وفوري.',
        reasonEn: 'Infants under 3 months must NOT receive antipyretics without direct physician evaluation.',
      );
    }

    if (isIbuprofen && ageMonths < 6) {
      return _outOfRangeResult(
        id: 'pediatric_dosing',
        titleAr: 'حاسبة جرعة إيبوبروفين للأطفال',
        titleEn: 'Pediatric Ibuprofen Dosing',
        unit: 'mg/dose',
        formula: '5–10 mg/kg/dose (≥ 6 months only)',
        reasonAr: 'يُمنع إعطاء الإيبوبروفين للرضّع دون عمر 6 أشهر؛ يرجى استشارة طبيب الأطفال.',
        reasonEn: 'Ibuprofen is contraindicated in infants under 6 months of age; consult a pediatrician.',
      );
    }

    if (isIbuprofen) {
      final minDose = min(weightKg * 5.0, 400.0);
      final maxDose = min(weightKg * 10.0, 400.0);
      final maxDaily = min(weightKg * 40.0, 1200.0);
      return MedicalCalculationResult(
        calculatorId: 'pediatric_ibuprofen',
        titleAr: 'جرعة إيبوبروفين الاسترشادية للأطفال بالوزن',
        titleEn: 'Pediatric Ibuprofen Weight-Based Reference Dose',
        isValid: true,
        value: maxDose,
        secondaryRange: '${minDose.toStringAsFixed(0)}–${maxDose.toStringAsFixed(0)}',
        unit: 'mg/dose',
        formulaUsed: '5–10 mg/kg/dose every 6–8h (max ${maxDaily.toStringAsFixed(0)} mg/day)',
        interpretationAr:
            'الجرعة الاسترشادية: ${minDose.toStringAsFixed(0)} إلى ${maxDose.toStringAsFixed(0)} ملغ كل 6–8 ساعات عند اللزوم (الحد الأقصى اليومي ${maxDaily.toStringAsFixed(0)} ملغ).',
        interpretationEn:
            'Reference dose: ${minDose.toStringAsFixed(0)}–${maxDose.toStringAsFixed(0)} mg every 6–8 hours as needed (max ${maxDaily.toStringAsFixed(0)} mg/day).',
        safetyWarningsAr: const [
          'تحقق من تركيز الشراب على العلبة (مثل 100 mg/5 mL) وراجع الطبيب أو الصيدلي قبل الإعطاء.',
          'يُتجنّب الإيبوبروفين عند الجفاف أو القيء المستمر أو الاشتباه بحمى الضنك.',
        ],
        safetyWarningsEn: const [
          'Verify syrup concentration (e.g., 100 mg/5 mL) with a pharmacist or doctor before giving.',
          'Avoid ibuprofen in dehydration, persistent vomiting, or suspected dengue fever.',
        ],
      );
    }

    final minDose = min(weightKg * 10.0, 1000.0);
    final maxDose = min(weightKg * 15.0, 1000.0);
    final maxDaily = min(weightKg * 60.0, 4000.0);
    return MedicalCalculationResult(
      calculatorId: 'pediatric_paracetamol',
      titleAr: 'جرعة باراسيتامول الاسترشادية للأطفال بالوزن',
      titleEn: 'Pediatric Paracetamol Weight-Based Reference Dose',
      isValid: true,
      value: maxDose,
      secondaryRange: '${minDose.toStringAsFixed(0)}–${maxDose.toStringAsFixed(0)}',
      unit: 'mg/dose',
      formulaUsed: '10–15 mg/kg/dose every 4–6h (max ${maxDaily.toStringAsFixed(0)} mg/day)',
      interpretationAr:
          'الجرعة الاسترشادية: ${minDose.toStringAsFixed(0)} إلى ${maxDose.toStringAsFixed(0)} ملغ كل 4–6 ساعات عند اللزوم'
          '${concentrationMgPer5Ml != null && concentrationMgPer5Ml > 0 ? " (تعادل ${(minDose * 5 / concentrationMgPer5Ml).toStringAsFixed(1)}–${(maxDose * 5 / concentrationMgPer5Ml).toStringAsFixed(1)} مل من شراب ${concentrationMgPer5Ml.toStringAsFixed(0)} mg/5mL)" : ""}'
          ' (بحد أقصى ${maxDaily.toStringAsFixed(0)} ملغ خلال 24 ساعة).',
      interpretationEn:
          'Reference dose: ${minDose.toStringAsFixed(0)}–${maxDose.toStringAsFixed(0)} mg every 4–6 hours as needed'
          '${concentrationMgPer5Ml != null && concentrationMgPer5Ml > 0 ? " (${(minDose * 5 / concentrationMgPer5Ml).toStringAsFixed(1)}–${(maxDose * 5 / concentrationMgPer5Ml).toStringAsFixed(1)} mL of ${concentrationMgPer5Ml.toStringAsFixed(0)} mg/5mL suspension)" : ""}'
          ' (max ${maxDaily.toStringAsFixed(0)} mg per 24h).',
      safetyWarningsAr: const [
        'لا تجمع بين أكثر من دواء يحتوي على باراسيتامول لتجنب سمية الكبد.',
        'تحقق دائماً من تركيز الشراب مع الطبيب أو الصيدلي قبل الإعطاء.',
      ],
      safetyWarningsEn: const [
        'Do not combine multiple paracetamol-containing products to avoid liver toxicity.',
        'Always verify syrup concentration with your pediatrician or pharmacist.',
      ],
    );
  }

  /// 5. متوسط الضغط الشرياني (MAP)
  static MedicalCalculationResult calculateMap({
    double? systolicMmHg,
    double? diastolicMmHg,
  }) {
    final missing = <String>[];
    if (systolicMmHg == null) missing.add('الضغط الانقباضي (Systolic)');
    if (diastolicMmHg == null) missing.add('الضغط الانبساطي (Diastolic)');
    if (missing.isNotEmpty) {
      return _missingInputResult(
        id: 'map',
        titleAr: 'حاسبة متوسط الضغط الشرياني (MAP)',
        titleEn: 'Mean Arterial Pressure (MAP)',
        unit: 'mmHg',
        formula: '(SBP + 2 × DBP) / 3',
        missing: missing,
      );
    }
    if (systolicMmHg! <= diastolicMmHg! || systolicMmHg < 40 || systolicMmHg > 300 || diastolicMmHg < 20 || diastolicMmHg > 200) {
      return _outOfRangeResult(
        id: 'map',
        titleAr: 'حاسبة متوسط الضغط الشرياني (MAP)',
        titleEn: 'Mean Arterial Pressure (MAP)',
        unit: 'mmHg',
        formula: '(SBP + 2 × DBP) / 3',
        reasonAr: 'يرجى التأكد من أن الضغط الانقباضي أكبر من الانبساطي وضمن القيم المنطقية.',
        reasonEn: 'Systolic BP must exceed diastolic BP and be within valid clinical bounds.',
      );
    }

    final map = (systolicMmHg + 2.0 * diastolicMmHg) / 3.0;
    final warningsAr = <String>[];
    final warningsEn = <String>[];
    String interpAr;
    String interpEn;
    if (map < 65) {
      interpAr = 'انخفاض متوسط الضغط الشرياني (< 65 mmHg) — قد يدل على ضعف تروية الأعضاء ويتطلب تقييماً طبياً عاجلاً.';
      interpEn = 'Low MAP (< 65 mmHg) — may indicate impaired organ perfusion; urgent medical evaluation required.';
      warningsAr.add('توجه للطوارئ فوراً إذا صاحب ذلك دوار شديد أو إغماء أو ضيق نفس.');
      warningsEn.add('Seek emergency care immediately if accompanied by dizziness, fainting, or shortness of breath.');
    } else if (map <= 100) {
      interpAr = 'متوسط الضغط الشرياني ضمن النطاق الطبيعي المعتاد (70–100 mmHg).';
      interpEn = 'MAP is within the typical normal range (70–100 mmHg).';
    } else {
      interpAr = 'ارتفاع متوسط الضغط الشرياني (> 100 mmHg) — يستدعي المتابعة مع الطبيب.';
      interpEn = 'Elevated MAP (> 100 mmHg) — warrants physician follow-up.';
    }

    return MedicalCalculationResult(
      calculatorId: 'map',
      titleAr: 'حاسبة متوسط الضغط الشرياني (MAP)',
      titleEn: 'Mean Arterial Pressure (MAP)',
      isValid: true,
      value: map,
      unit: 'mmHg',
      formulaUsed: '(SBP + 2 × DBP) / 3',
      interpretationAr: interpAr,
      interpretationEn: interpEn,
      safetyWarningsAr: warningsAr,
      safetyWarningsEn: warningsEn,
    );
  }

  /// 6. الكالسيوم المصحّح بالألبومين (Corrected Calcium — معادلة Payne)
  static MedicalCalculationResult calculateCorrectedCalcium({
    double? measuredCalciumMgDl,
    double? albuminGDl,
  }) {
    final missing = <String>[];
    if (measuredCalciumMgDl == null) missing.add('الكالسيوم المقاس (mg/dL)');
    if (albuminGDl == null) missing.add('الألبومين (g/dL)');
    if (missing.isNotEmpty) {
      return _missingInputResult(
        id: 'corrected_calcium',
        titleAr: 'حاسبة الكالسيوم المصحح (Corrected Calcium)',
        titleEn: 'Corrected Calcium (Payne Formula)',
        unit: 'mg/dL',
        formula: 'Measured Ca + 0.8 × (4.0 - Albumin)',
        missing: missing,
      );
    }
    if (measuredCalciumMgDl! < 3 || measuredCalciumMgDl > 20 || albuminGDl! < 0.5 || albuminGDl > 7) {
      return _outOfRangeResult(
        id: 'corrected_calcium',
        titleAr: 'حاسبة الكالسيوم المصحح',
        titleEn: 'Corrected Calcium',
        unit: 'mg/dL',
        formula: 'Measured Ca + 0.8 × (4.0 - Albumin)',
        reasonAr: 'القيم خارج النطاق المخبري المتوقع (الكالسيوم بوحدة mg/dL والألبومين بوحدة g/dL).',
        reasonEn: 'Values outside expected lab bounds (Calcium in mg/dL, Albumin in g/dL).',
      );
    }

    final corrected = measuredCalciumMgDl + 0.8 * (4.0 - albuminGDl);
    final isLow = corrected < 8.5;
    final isHigh = corrected > 10.5;
    return MedicalCalculationResult(
      calculatorId: 'corrected_calcium',
      titleAr: 'حاسبة الكالسيوم المصحح (Corrected Calcium)',
      titleEn: 'Corrected Calcium (Payne Formula)',
      isValid: true,
      value: corrected,
      unit: 'mg/dL',
      formulaUsed: 'Measured Ca + 0.8 × (4.0 - Albumin)',
      interpretationAr: isLow
          ? 'انخفاض الكالسيوم المصحح (< 8.5 mg/dL) — يُنصح بمراجعة الطبيب.'
          : (isHigh
              ? 'ارتفاع الكالسيوم المصحح (> 10.5 mg/dL) — يُنصح بمراجعة الطبيب.'
              : 'الكالسيوم المصحح ضمن المعدل الطبيعي (8.5–10.5 mg/dL).'),
      interpretationEn: isLow
          ? 'Low corrected calcium (< 8.5 mg/dL) — consult a physician.'
          : (isHigh
              ? 'Elevated corrected calcium (> 10.5 mg/dL) — consult a physician.'
              : 'Corrected calcium within normal range (8.5–10.5 mg/dL).'),
    );
  }

  /// 7. الفجوة الأنيونية (Anion Gap)
  static MedicalCalculationResult calculateAnionGap({
    double? sodiumMmolL,
    double? chlorideMmolL,
    double? bicarbonateMmolL,
    double? albuminGDl,
  }) {
    final missing = <String>[];
    if (sodiumMmolL == null) missing.add('الصوديوم Na (mEq/L)');
    if (chlorideMmolL == null) missing.add('الكلوريد Cl (mEq/L)');
    if (bicarbonateMmolL == null) missing.add('البيكربونات HCO3 (mEq/L)');
    if (missing.isNotEmpty) {
      return _missingInputResult(
        id: 'anion_gap',
        titleAr: 'حاسبة الفجوة الأنيونية (Anion Gap)',
        titleEn: 'Serum Anion Gap',
        unit: 'mEq/L',
        formula: 'Na - (Cl + HCO3) [+ 2.5 × (4.0 - Albumin)]',
        missing: missing,
      );
    }
    final rawAg = sodiumMmolL! - (chlorideMmolL! + bicarbonateMmolL!);
    final ag = (albuminGDl != null && albuminGDl > 0 && albuminGDl <= 7.0)
        ? rawAg + 2.5 * (4.0 - albuminGDl)
        : rawAg;
    final isElevated = ag > 12.0;
    return MedicalCalculationResult(
      calculatorId: 'anion_gap',
      titleAr: 'حاسبة الفجوة الأنيونية (Anion Gap)',
      titleEn: 'Serum Anion Gap',
      isValid: true,
      value: ag,
      unit: 'mEq/L',
      formulaUsed: 'Na - (Cl + HCO3)',
      interpretationAr: isElevated
          ? 'فجوة أنيونية مرتفعة (> 12 mEq/L) — قد تشير إلى حماض استقلابي وتستدعي تقييماً طبياً عاجلاً.'
          : 'الفجوة الأنيونية ضمن النطاق الطبيعي المعتاد (8–12 mEq/L).',
      interpretationEn: isElevated
          ? 'Elevated anion gap (> 12 mEq/L) — may indicate metabolic acidosis; prompt medical review needed.'
          : 'Anion gap within typical normal range (8–12 mEq/L).',
    );
  }

  /// 8. تقدير تعويض السوائل الفموي (ORS — خطة منظمة الصحة العالمية B للجفاف المتوسط)
  static MedicalCalculationResult calculateWhoOrsVolume({
    double? weightKg,
    bool isSevereDehydration = false,
  }) {
    if (isSevereDehydration) {
      return const MedicalCalculationResult(
        calculatorId: 'who_ors',
        titleAr: 'تقدير محلول معالجة الجفاف (WHO ORS)',
        titleEn: 'WHO Oral Rehydration Volume',
        isValid: false,
        unit: 'mL',
        formulaUsed: 'WHO Plan C — Immediate IV Rehydration',
        interpretationAr:
            '🚨 الجفاف الشديد حالة طارئة تستدعي تعويضاً وريدياً فورياً في المستشفى (خطة WHO C) ولا يُكتفى بالمحلول الفموي.',
        interpretationEn:
            '🚨 Severe dehydration is a medical emergency requiring immediate IV fluids in hospital (WHO Plan C).',
      );
    }
    if (weightKg == null) {
      return _missingInputResult(
        id: 'who_ors',
        titleAr: 'تقدير محلول معالجة الجفاف (WHO ORS)',
        titleEn: 'WHO Oral Rehydration Volume',
        unit: 'mL / 4h',
        formula: '75 mL × weight_kg over 4 hours (WHO Plan B)',
        missing: const ['الوزن (كجم)'],
      );
    }
    if (weightKg < 3 || weightKg > 150) {
      return _outOfRangeResult(
        id: 'who_ors',
        titleAr: 'تقدير محلول معالجة الجفاف (WHO ORS)',
        titleEn: 'WHO Oral Rehydration Volume',
        unit: 'mL / 4h',
        formula: '75 mL × weight_kg over 4 hours',
        reasonAr: 'الوزن خارج النطاق المقبول (3–150 كجم).',
        reasonEn: 'Weight outside valid range (3–150 kg).',
      );
    }

    final volMl = weightKg * 75.0;
    return MedicalCalculationResult(
      calculatorId: 'who_ors',
      titleAr: 'تقدير محلول معالجة الجفاف (WHO ORS — الخطة B)',
      titleEn: 'WHO Oral Rehydration Volume (Plan B)',
      isValid: true,
      value: volMl,
      unit: 'mL خلال 4 ساعات',
      formulaUsed: '75 mL × weight_kg over 4 hours',
      interpretationAr:
          'الحجم الاسترشادي لتعويض الجفاف المتوسط: ${volMl.toStringAsFixed(0)} مل من محلول معالجة الجفاف الفموي (ORS) تُعطى على دفعات صغيرة خلال 4 ساعات.',
      interpretationEn:
          'Estimated volume for moderate dehydration: ${volMl.toStringAsFixed(0)} mL of WHO ORS in small sips over 4 hours.',
      safetyWarningsAr: const [
        'يُحضّر محلول الإماهة الفموية منخفض الأسمولية (WHO Low-Osmolarity ORS) بإذابة كيس واحد في لتر ماء نظيف ومغلي ومبرّد، ويُتخلص من المتبقي بعد 24 ساعة.',
        'هذا تقدير تثقيفي استرشادي وفق خطة منظمة الصحة العالمية وليس وصفة طبية بديلة عن تقييم الطبيب.',
        'توجه للطوارئ فوراً عند القيء المستمر أو الخمول الشديد أو عدم القدرة على الشرب.',
      ],
      safetyWarningsEn: const [
        'Seek emergency care immediately if unable to drink, lethargic, or vomiting persistently.',
      ],
    );
  }

  /// محاولة اكتشاف طلب حسابي في رسالة المحادثة وتنفيذه حتمياً بدون النموذج اللغوي
  static MedicalCalculationResult? tryParseAndCalculate(String query) {
    final norm = ArabicNormalizer.normalizeForSearch(query);

    // 1. BMI
    if (norm.contains('bmi') || norm.contains('مؤشر كتله الجسم') || norm.contains('كتله الجسم')) {
      final w = _extractLabeledNumber(norm, [r'وزن(?:ي|ه)?', r'weight', r'kg', r'كجم', r'كيلو']);
      final h = _extractLabeledNumber(norm, [r'طول(?:ي|ه)?', r'height', r'cm', r'سم']);
      return calculateBmi(weightKg: w, heightCm: h);
    }

    // 2. BSA
    if (norm.contains('bsa') || norm.contains('مساحه سطح الجسم')) {
      final w = _extractLabeledNumber(norm, [r'وزن(?:ي|ه)?', r'weight', r'kg', r'كجم']);
      final h = _extractLabeledNumber(norm, [r'طول(?:ي|ه)?', r'height', r'cm', r'سم']);
      return calculateBsaMosteller(weightKg: w, heightCm: h);
    }

    // 3. MAP
    if (norm.contains('map') || norm.contains('متوسط الضغط الشرياني')) {
      final bpMatch = RegExp(r'(\d{2,3})\s*/\s*(\d{2,3})').firstMatch(norm);
      if (bpMatch != null) {
        final sbp = double.tryParse(bpMatch.group(1)!);
        final dbp = double.tryParse(bpMatch.group(2)!);
        return calculateMap(systolicMmHg: sbp, diastolicMmHg: dbp);
      }
      return calculateMap();
    }

    return null;
  }

  static double? _extractLabeledNumber(String norm, List<String> labels) {
    for (final label in labels) {
      final after = RegExp('$label\\s*[:=]?\\s*(\\d+(?:\\.\\d+)?)').firstMatch(norm);
      if (after != null) return double.tryParse(after.group(1)!);
      final before = RegExp('(\\d+(?:\\.\\d+)?)\\s*$label').firstMatch(norm);
      if (before != null) return double.tryParse(before.group(1)!);
    }
    return null;
  }

  static MedicalCalculationResult _missingInputResult({
    required String id,
    required String titleAr,
    required String titleEn,
    required String unit,
    required String formula,
    required List<String> missing,
  }) {
    final listAr = missing.join('، ');
    return MedicalCalculationResult(
      calculatorId: id,
      titleAr: titleAr,
      titleEn: titleEn,
      isValid: false,
      unit: unit,
      formulaUsed: formula,
      missingParameters: missing,
      interpretationAr:
          'لإجراء الحساب بدقة دون تخمين، يُرجى تزويدي بالقيم الناقصة التالية: **$listAr**.',
      interpretationEn:
          'To calculate accurately without guessing, please provide the missing parameters: **${missing.join(", ")}**.',
    );
  }

  static MedicalCalculationResult _outOfRangeResult({
    required String id,
    required String titleAr,
    required String titleEn,
    required String unit,
    required String formula,
    required String reasonAr,
    required String reasonEn,
  }) {
    return MedicalCalculationResult(
      calculatorId: id,
      titleAr: titleAr,
      titleEn: titleEn,
      isValid: false,
      unit: unit,
      formulaUsed: formula,
      interpretationAr: reasonAr,
      interpretationEn: reasonEn,
    );
  }
}
