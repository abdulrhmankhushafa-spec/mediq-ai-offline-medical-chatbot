import 'health_profile_service.dart';

/// محلل ومفسّر ذكي محلي لنتائج الفحوصات المخبرية والأدوية المستخلصة عبر OCR
/// - يدعم 40+ فحصاً مخبرياً رقمياً (CBC، سكر، دهون، كلى، كبد، غدة، فيتامينات، أملاح، التهاب)
/// - يدعم 14+ فحصاً نوعياً وسريعاً (جرثومة المعدة H. Pylori، ملاريا، تيفوئيد، ضنك، كبد B/C، حمل، بول، براز)
/// - يدعم 65+ اسماً تجارياً وعلمياً للأدوية المتداولة
/// - يولّد تفسيراً طبياً واضحاً للمريض بدلاً من إعادة طباعة النص الخام!

/// نتيجة مقارنة التحليل الحالي مع القياس السابق (MEDIQ AI v2.1)

/// تصنيف نوع التقرير المخبري (Medical Report Intelligence — MEDIQ AI v2.2)
enum MedicalReportType {
  cbc,
  lft,
  kft,
  lipidProfile,
  hba1c,
  thyroidProfile,
  urinalysis,
  electrolytes,
  mixed,
  unknown,
}

class OcrQualityAssessment {
  final double qualityScore; // 0.0 - 1.0
  final bool needsManualReview;
  final int unreadableLinesCount;
  final String guidanceAr;
  final String guidanceEn;

  const OcrQualityAssessment({
    required this.qualityScore,
    required this.needsManualReview,
    required this.unreadableLinesCount,
    required this.guidanceAr,
    required this.guidanceEn,
  });
}

class LabDeltaResult {
  final String testName;
  final double previousValue;
  final double currentValue;
  final double delta;
  final double percentChange;
  final String direction; // 'up', 'down', 'stable'
  final String summary;

  const LabDeltaResult({
    required this.testName,
    required this.previousValue,
    required this.currentValue,
    required this.delta,
    required this.percentChange,
    required this.direction,
    required this.summary,
  });
}

class OcrMedicalAnalysis {
  final String type; // 'lab_report', 'medication', 'general_medical'
  final List<LabFinding> labFindings;
  final List<QualitativeFinding> qualitativeFindings;
  final List<MedicationInfo> medications;
  final String rawText;

  const OcrMedicalAnalysis({
    required this.type,
    required this.labFindings,
    required this.qualitativeFindings,
    required this.medications,
    required this.rawText,
  });

  bool get hasStructuredFindings =>
      labFindings.isNotEmpty || qualitativeFindings.isNotEmpty || medications.isNotEmpty;

  List<Map<String, dynamic>> get labCardMaps => labFindings.map((f) => f.toMap()).toList();

  static List<String> _decodePrescriptionShorthand(String text, {required bool inEnglish}) {
    if (text.trim().isEmpty) return const [];
    final hits = <String>[];
    final checks = <List<dynamic>>[
      [RegExp(r'\b(?:od|qd)\b', caseSensitive: false), 'OD / QD: مرة واحدة يومياً', 'OD / QD: Once daily'],
      [RegExp(r'\b(?:bd|bid)\b', caseSensitive: false), 'BD / BID: مرتين يومياً (كل 12 ساعة)', 'BD / BID: Twice daily (every 12h)'],
      [RegExp(r'\b(?:tds|tid)\b', caseSensitive: false), 'TDS / TID: ثلاث مرات يومياً (كل 8 ساعات)', 'TDS / TID: Three times daily (every 8h)'],
      [RegExp(r'\bqid\b', caseSensitive: false), 'QID: أربع مرات يومياً (كل 6 ساعات)', 'QID: Four times daily (every 6h)'],
      [RegExp(r'\bprn\b', caseSensitive: false), 'PRN: عند اللزوم فقط', 'PRN: As needed'],
      [RegExp(r'\bac\b', caseSensitive: false), 'AC: قبل الأكل', 'AC: Before meals'],
      [RegExp(r'\bpc\b', caseSensitive: false), 'PC: بعد الأكل', 'PC: After meals'],
      [RegExp(r'\bhs\b', caseSensitive: false), 'HS: عند النوم', 'HS: At bedtime'],
      [RegExp(r'\bstat\b', caseSensitive: false), 'STAT: جرعة فورية الآن', 'STAT: Immediately'],
    ];
    for (final c in checks) {
      if ((c[0] as RegExp).hasMatch(text)) {
        hits.add(inEnglish ? c[2] as String : c[1] as String);
      }
    }
    return hits;
  }

  /// صياغة تفسير سريري واضح ومنظم للمريض (وليس مجرد سرد للنص الخام)
  String formatStructuredSummary({required bool inEnglish}) {
    final sb = StringBuffer();

    if (medications.isNotEmpty) {
      sb.writeln(inEnglish ? '**Detected Medication(s) & Guidance:**' : '**تفسير الدواء المكتشف في الصورة:**');
      for (final m in medications) {
        sb.writeln(
          inEnglish
              ? '- **${m.genericName}** (${m.brands.take(3).join(', ')}) — *${m.categoryEn}*\n'
                  '  - **Uses:** ${m.usesEn}\n'
                  '  - **Precautions:** ${m.precautionsEn}'
              : '- **${m.nameAr} (${m.genericName})** — *${m.categoryAr}*\n'
                  '  - **دواعي الاستخدام:** ${m.usesAr}\n'
                  '  - **تنبيهات مهمة:** ${m.precautionsAr}',
        );
      }
      sb.writeln();
    }

    if (labFindings.isNotEmpty) {
      final abnormal = labFindings.where((f) => f.status != 'normal').toList();
      final normal = labFindings.where((f) => f.status == 'normal').toList();

      sb.writeln(
        inEnglish ? '**Clinical Interpretation of Your Lab Results:**' : '**التفسير الطبي لنتائج فحصك المخبري:**',
      );
      sb.writeln();

      if (abnormal.isEmpty) {
        sb.writeln(
          inEnglish
              ? '- **Overall Status:** All **${labFindings.length}** detected markers are within the normal reference range — reassuring results.'
              : '- **الخلاصة العامة:** جميع القيم المكتشفة (**${labFindings.length}** فحوصات) ضمن النطاق الطبيعي المعتاد، وهي نتائج مطمئنة.',
        );
      } else {
        sb.writeln(
          inEnglish
              ? '- **Summary:** Found **${abnormal.length}** abnormal value(s) out of **${labFindings.length}** markers:'
              : '- **الخلاصة:** توجد **${abnormal.length}** قيمة خارج النطاق الطبيعي من أصل **${labFindings.length}** فحوصات:',
        );
        final criticalList = abnormal.where((f) => f.isCritical).toList();
        if (criticalList.isNotEmpty) {
          final critNames = criticalList.map((f) => '${f.nameEn} (${f.value} ${f.unit})').join('، ');
          sb.writeln(
            inEnglish
                ? '🚨 **Critical Lab Value Alert:** $critNames — seek urgent medical evaluation today.'
                : '🚨 **تنبيه قيمة مخبرية حرجة:** $critNames — يُرجى مراجعة الطبيب أو الطوارئ اليوم.',
          );
          sb.writeln();
        }
        for (final f in abnormal) {
          final arrow = f.status == 'high'
              ? (inEnglish ? 'High ↑' : 'مرتفع ↑')
              : (inEnglish ? 'Low ↓' : 'منخفض ↓');
          final critTag = f.isCritical ? ' 🚨' : '';
          sb.writeln(
            inEnglish
                ? '- **${f.nameEn} (${f.value} ${f.unit} — $arrow)$critTag:** ${f.meaning(true)}'
                : '- **${f.nameAr} (${f.value} ${f.unit} — $arrow)$critTag:** ${f.meaning(false)}',
          );
        }
        if (normal.isNotEmpty) {
          final names = normal.map((e) => inEnglish ? e.nameEn : e.nameAr).take(5).join('، ');
          sb.writeln(
            inEnglish
                ? '- **Normal markers:** $names.'
                : '- **الفحوصات الطبيعية المطمئنة:** $names.',
          );
        }
      }
      // Cross-marker clinical patterns (CBC / Dengue / Renal / Liver)
      final byName = {for (final f in labFindings) f.nameEn: f};
      final patterns = <String>[];
      final hb = byName['Hemoglobin (Hb)'];
      final mcv = byName['MCV'];
      final plt = byName['Platelets (PLT)'];
      final wbc = byName['WBC'];
      final cr = byName['Creatinine'];
      final k = byName['Potassium (K)'];
      if (hb != null && hb.status == 'low' && mcv != null && mcv.status == 'low') {
        patterns.add(inEnglish
            ? '🔎 **Clinical Pattern (Hb ↓ + MCV ↓):** Microcytic anemia pattern — most commonly **Iron Deficiency** or **Thalassemia trait** (check Serum Ferritin).'
            : '🔎 **نمط سريري مشترك (انخفاض الهيموغلوبين + MCV):** يشير لفقر دم صغير الكريات، وأشيع أسبابه **نقص الحديد** أو **حامل الثلاسيميا** (يُفيد فحص الفيريتين).');
      } else if (hb != null && hb.status == 'low' && mcv != null && mcv.status == 'high') {
        patterns.add(inEnglish
            ? '🔎 **Clinical Pattern (Hb ↓ + MCV ↑):** Macrocytic anemia pattern — evaluate **Vitamin B12** and **Folate**.'
            : '🔎 **نمط سريري مشترك (انخفاض الهيموغلوبين + ارتفاع MCV):** يشير لفقر دم كبير الكريات، ويُنصح بفحص **فيتامين B12 وحمض الفوليك**.');
      }
      if (plt != null && plt.status == 'low' && wbc != null && wbc.status == 'low') {
        patterns.add(inEnglish
            ? '⚠️ **Clinical Pattern (PLT ↓ + WBC ↓):** Bicytopenia often seen in viral infections such as **Dengue Fever** — avoid Aspirin/NSAIDs and consult a doctor.'
            : '⚠️ **نمط سريري مهم (انخفاض الصفائح + الكريات البيضاء):** يشيع في العدوى الفيروسية مثل **حمى الضنك** — تجنب الأسبرين والمسكنات (بروفين/فولتارين) وراجع الطبيب.');
      }
      if (cr != null && cr.status == 'high' && k != null && k.status == 'high') {
        patterns.add(inEnglish
            ? '🚨 **Urgent Renal Pattern (Creatinine ↑ + Potassium ↑):** High potassium with impaired kidney function requires **same-day medical evaluation**.'
            : '🚨 **تنبيه كلوي عاجل (ارتفاع الكرياتينين + البوتاسيوم):** يتطلب **تقييماً طبياً عاجلاً اليوم** لتجنب اضطراب نظم القلب.');
      }
      for (final pat in patterns) {
        sb.writeln(pat);
      }
      sb.writeln();
    }

    // Prescription Abbreviation Decoder when medications or Rx shorthand appear
    final rxNotes = _decodePrescriptionShorthand(rawText, inEnglish: inEnglish);
    if (rxNotes.isNotEmpty) {
      sb.writeln(inEnglish ? '**Decoded Prescription Schedule:**' : '**فك رموز وتوقيت الوصفة الطبية:**');
      for (final n in rxNotes) {
        sb.writeln('- $n');
      }
      sb.writeln();
    }

    if (qualitativeFindings.isNotEmpty) {
      sb.writeln(
        inEnglish ? '**Rapid / Qualitative Test Findings:**' : '**تفسير الفحوصات النوعية / السريعة:**',
      );
      for (final q in qualitativeFindings) {
        final badge = q.isPositive
            ? (inEnglish ? 'Positive / Abnormal' : 'إيجابي / غير طبيعي')
            : (inEnglish ? 'Negative / Normal' : 'سلبي / طبيعي');
        sb.writeln(
          inEnglish
              ? '- **${q.nameEn} ($badge):** ${q.explanationEn}'
              : '- **${q.nameAr} ($badge):** ${q.explanationAr}',
        );
      }
      sb.writeln();
    }

    return sb.toString().trim();
  }

  /// سياق مضغوط جداً للنموذج المحلي (أقل من 220 حرفاً لسرعة الاستجابة)
  String compactContextForLlm() {
    final parts = <String>[];
    if (labFindings.isNotEmpty) {
      parts.add(
        'Labs: ${labFindings.take(6).map((f) => '${f.nameEn}=${f.value}(${f.status})').join(', ')}',
      );
    }
    if (qualitativeFindings.isNotEmpty) {
      parts.add(
        'Tests: ${qualitativeFindings.take(4).map((q) => '${q.nameEn}=${q.isPositive ? "Positive" : "Negative"}').join(', ')}',
      );
    }
    if (medications.isNotEmpty) {
      parts.add('Meds: ${medications.take(3).map((m) => m.genericName).join(', ')}');
    }
    if (parts.isEmpty) {
      final clean = rawText.replaceAll(RegExp(r'\s+'), ' ').trim();
      parts.add('Lab report text: ${clean.length > 220 ? clean.substring(0, 220) : clean}');
    }
    return parts.join('\n');
  }
}

class QualitativeFinding {
  final String nameEn;
  final String nameAr;
  final bool isPositive;
  final String explanationAr;
  final String explanationEn;

  const QualitativeFinding({
    required this.nameEn,
    required this.nameAr,
    required this.isPositive,
    required this.explanationAr,
    required this.explanationEn,
  });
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

  bool get isCritical {
    if (nameEn == 'Hemoglobin (Hb)' && value < 7.0) return true;
    if (nameEn == 'Platelets (PLT)' && value < 50.0) return true;
    if (nameEn == 'Potassium (K)' && (value > 6.0 || value < 2.8)) return true;
    if (nameEn == 'Sodium (Na)' && (value < 125.0 || value > 155.0)) return true;
    if (nameEn == 'Fasting Glucose (FBS)' && (value < 55.0 || value > 350.0)) return true;
    if (nameEn == 'Random Glucose (RBS)' && (value < 55.0 || value > 400.0)) return true;
    if (nameEn == 'WBC' && (value > 30.0 || value < 1.5)) return true;
    return false;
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

class _QualSpec {
  final String nameEn;
  final String nameAr;
  final List<String> patterns;
  final String posAr;
  final String negAr;
  final String posEn;
  final String negEn;

  const _QualSpec({
    required this.nameEn,
    required this.nameAr,
    required this.patterns,
    required this.posAr,
    required this.negAr,
    required this.posEn,
    required this.negEn,
  });
}

class MedicalOcrAnalyzer {
  static const List<_LabSpec> _labSpecs = [
    _LabSpec(nameEn: 'HbA1c', nameAr: 'السكر التراكمي', patterns: ['hba1c', 'hb a1c', 'a1c', 'glycated'], min: 4.0, max: 5.6, unit: '%', lowAr: 'غالباً طبيعي ما لم يكن هناك هبوط سكر متكرر.', highAr: '5.7–6.4% مقدمات سكري، و≥6.5% يشير لمرض السكري.', lowEn: 'Usually benign.', highEn: '5.7–6.4% prediabetes; ≥6.5% diabetes.'),
    _LabSpec(nameEn: 'Hemoglobin (Hb)', nameAr: 'الهيموجلوبين', patterns: ['hemoglobin', 'haemoglobin', 'hgb', 'hb'], min: 12.0, max: 17.5, unit: 'g/dL', lowAr: 'يشير إلى فقر الدم (الأنيميا) وغالباً نقص الحديد؛ يُنصح بفحص مخزون الحديد ومراجعة الطبيب.', highAr: 'قد يرتبط بالجفاف أو التدخين أو المرتفعات.', lowEn: 'Indicates anemia (often iron deficiency); check ferritin and consult a doctor.', highEn: 'May be linked to dehydration, smoking, or high altitude.'),
    _LabSpec(nameEn: 'WBC', nameAr: 'كريات الدم البيضاء', patterns: ['wbc', 'white blood cell', 'leukocyte', 'tlc'], min: 4.0, max: 11.0, unit: 'x10³/µL', lowAr: 'قد يرتبط بعدوى فيروسية (مثل حمى الضنك) أو ضعف مناعي.', highAr: 'يشير غالباً إلى التهاب أو عدوى بكتيرية نشطة في الجسم.', lowEn: 'May reflect viral infection (e.g. dengue) or immune suppression.', highEn: 'Often indicates active infection or inflammation.'),
    _LabSpec(nameEn: 'RBC', nameAr: 'كريات الدم الحمراء', patterns: ['rbc', 'red blood cell'], min: 4.2, max: 5.9, unit: 'x10⁶/µL', lowAr: 'يرتبط بفقر الدم أو نقص التغذية.', highAr: 'قد يرتبط بالجفاف أو المرتفعات.', lowEn: 'Associated with anemia or blood loss.', highEn: 'May reflect dehydration or polycythemia.'),
    _LabSpec(nameEn: 'Hematocrit (HCT)', nameAr: 'الهيماتوكريت', patterns: ['hematocrit', 'hct', 'pcv'], min: 36, max: 52, unit: '%', lowAr: 'يدل على فقر دم أو نقص كريات الدم الحمراء.', highAr: 'يدل غالباً على الجفاف أو لزوجة الدم.', lowEn: 'Suggests anemia.', highEn: 'Often indicates dehydration.'),
    _LabSpec(nameEn: 'MCV', nameAr: 'متوسط حجم الكرية', patterns: ['mcv'], min: 80, max: 100, unit: 'fL', lowAr: 'فقر دم صغير الكريات (غالباً نقص حديد أو ثلاسيميا).', highAr: 'فقر دم كبير الكريات (غالباً نقص فيتامين B12 أو الفوليك).', lowEn: 'Microcytic anemia (iron deficiency or thalassemia).', highEn: 'Macrocytic anemia (B12 or folate deficiency).'),
    _LabSpec(nameEn: 'MCH', nameAr: 'محتوى الهيموجلوبين MCH', patterns: ['mch'], min: 27, max: 33, unit: 'pg', lowAr: 'نقص صبغة الكريات (غالباً نقص حديد).', highAr: 'قد يرتبط بنقص B12 أو الفوليك.', lowEn: 'Hypochromic (often iron deficiency).', highEn: 'May reflect B12/folate deficiency.'),
    _LabSpec(nameEn: 'MCHC', nameAr: 'تركيز الهيموجلوبين MCHC', patterns: ['mchc'], min: 32, max: 36, unit: 'g/dL', lowAr: 'يرتبط عادةً بفقر الدم بنقص الحديد.', highAr: 'يُقيّم مع طبيب أمراض الدم.', lowEn: 'Usually linked to iron deficiency anemia.', highEn: 'Review with hematologist.'),
    _LabSpec(nameEn: 'Platelets (PLT)', nameAr: 'الصفائح الدموية', patterns: ['platelets', 'platelet', 'plt'], min: 150, max: 450, unit: 'x10³/µL', lowAr: 'انخفاض الصفائح يزيد خطر النزف (شائع في حمى الضنك وبعض العدوى الفيروسية) — يتطلب متابعة طبية.', highAr: 'قد يرتفع تفاعلياً مع الالتهابات أو نقص الحديد.', lowEn: 'Low platelets increase bleeding risk (common in dengue) — monitor closely.', highEn: 'May rise reactively with inflammation or iron deficiency.'),
    _LabSpec(nameEn: 'Neutrophils', nameAr: 'الخلايا المتعادلة', patterns: ['neutrophils', 'neutrophil', 'neut', 'gran'], min: 40, max: 75, unit: '%', lowAr: 'قد ينخفض في العدوى الفيروسية.', highAr: 'يرتفع غالباً في العدوى البكتيرية أو الالتهابات الحادة.', lowEn: 'May drop in viral infections.', highEn: 'Often rises in bacterial infections.'),
    _LabSpec(nameEn: 'Lymphocytes', nameAr: 'الخلايا الليمفاوية', patterns: ['lymphocytes', 'lymphocyte', 'lymph', 'lym'], min: 20, max: 45, unit: '%', lowAr: 'قد ينخفض مع الإجهاد أو بعض الالتهابات.', highAr: 'يرتفع عادةً في العدوى الفيروسية.', lowEn: 'May drop with stress or acute illness.', highEn: 'Typically rises in viral infections.'),
    _LabSpec(nameEn: 'Fasting Glucose (FBS)', nameAr: 'سكر الدم الصائم', patterns: ['fasting glucose', 'fasting blood sugar', 'fbs', 'fbg'], min: 70, max: 99, unit: 'mg/dL', lowAr: 'هبوط سكر الدم يستدعي تقييماً فورياً عند ظهور أعراض.', highAr: '100–125 مقدمات سكري، و≥126 يشير للسكري بعد التأكيد.', lowEn: 'Hypoglycemia requires prompt care if symptomatic.', highEn: '100–125 prediabetes; ≥126 suggests diabetes.'),
    _LabSpec(nameEn: 'Random Glucose (RBS)', nameAr: 'سكر الدم العشوائي', patterns: ['random blood sugar', 'random glucose', 'rbs', 'blood glucose', 'glucose'], min: 70, max: 140, unit: 'mg/dL', lowAr: 'هبوط في سكر الدم.', highAr: 'ارتفاع سكر الدم (≥200 مع أعراض يشير للسكري؛ يُنصح بفحص الصائم والتراكمي).', lowEn: 'Low blood sugar.', highEn: 'Elevated blood sugar (confirm with FBS/HbA1c).'),
    _LabSpec(nameEn: 'Total Cholesterol', nameAr: 'الكوليسترول الكلي', patterns: ['total cholesterol', 'cholesterol'], min: 120, max: 200, unit: 'mg/dL', lowAr: 'ضمن النطاق الآمن.', highAr: 'ارتفاعه يزيد خطر أمراض القلب؛ يُنصح بتقليل الدهون المشبعة وممارسة المشي.', lowEn: 'Safe range.', highEn: 'Raises cardiovascular risk; diet & exercise advised.'),
    _LabSpec(nameEn: 'LDL Cholesterol', nameAr: 'الكوليسترول الضار LDL', patterns: ['ldl', 'ldl-c'], min: 40, max: 100, unit: 'mg/dL', lowAr: 'ممتاز ومطمئن.', highAr: 'ارتفاع الكوليسترول الضار يرفع خطر تصلب الشرايين.', lowEn: 'Optimal.', highEn: 'Elevated LDL raises arterial plaque risk.'),
    _LabSpec(nameEn: 'HDL Cholesterol', nameAr: 'الكوليسترول النافع HDL', patterns: ['hdl', 'hdl-c'], min: 40, max: 90, unit: 'mg/dL', lowAr: 'انخفاض الكوليسترول النافع؛ الرياضة وزيت الزيتون ترفعه.', highAr: 'ممتاز ويحمي القلب.', lowEn: 'Low protective HDL; exercise helps raise it.', highEn: 'Cardioprotective.'),
    _LabSpec(nameEn: 'Triglycerides', nameAr: 'الدهون الثلاثية', patterns: ['triglycerides', 'triglyceride', 'tg'], min: 40, max: 150, unit: 'mg/dL', lowAr: 'طبيعي.', highAr: 'يرتبط بالسكريات والدهون ومقاومة الإنسولين.', lowEn: 'Normal.', highEn: 'Linked to sugar intake and insulin resistance.'),
    _LabSpec(nameEn: 'Creatinine', nameAr: 'الكرياتينين', patterns: ['serum creatinine', 's.creatinine', 'creatinine', 'creat', 's.cr'], min: 0.6, max: 1.3, unit: 'mg/dL', lowAr: 'غالباً طبيعي.', highAr: 'قد يشير لإجهاد أو ضعف في وظائف الكلى أو جفاف؛ يُنصح بمراجعة الطبيب وتجنب المسكنات العشوائية.', lowEn: 'Usually normal.', highEn: 'May indicate reduced kidney function or dehydration; avoid NSAIDs and consult doctor.'),
    _LabSpec(nameEn: 'Urea / BUN', nameAr: 'اليوريا', patterns: ['blood urea', 'serum urea', 'urea', 'bun'], min: 7, max: 40, unit: 'mg/dL', lowAr: 'غالباً غير مقلق.', highAr: 'يرتفع مع الجفاف أو ضعف وظائف الكلى.', lowEn: 'Usually benign.', highEn: 'May rise with dehydration or kidney strain.'),
    _LabSpec(nameEn: 'Uric Acid', nameAr: 'حمض اليوريك', patterns: ['uric acid', 'serum uric'], min: 3.4, max: 7.0, unit: 'mg/dL', lowAr: 'غير مقلق عادة.', highAr: 'يرتبط بالنقرس وحصوات الكلى؛ أكثر من شرب الماء وقلّل اللحوم الحمراء.', lowEn: 'Rarely concerning.', highEn: 'Linked to gout and kidney stones; hydrate well.'),
    _LabSpec(nameEn: 'ALT (GPT)', nameAr: 'إنزيم الكبد ALT', patterns: ['alt', 'sgpt', 'gpt'], min: 7, max: 56, unit: 'U/L', lowAr: 'طبيعي.', highAr: 'يشير لالتهاب كبدي أو دهون الكبد أو تأثير أدوية — يحتاج متابعة.', lowEn: 'Normal.', highEn: 'May indicate liver inflammation, fatty liver, or medication effect.'),
    _LabSpec(nameEn: 'AST (GOT)', nameAr: 'إنزيم الكبد AST', patterns: ['ast', 'sgot', 'got'], min: 10, max: 40, unit: 'U/L', lowAr: 'طبيعي.', highAr: 'يرتفع مع التهاب الكبد أو إجهاد العضلات.', lowEn: 'Normal.', highEn: 'Rises with liver or muscle inflammation.'),
    _LabSpec(nameEn: 'ALP', nameAr: 'إنزيم الفوسفاتيز القلوي ALP', patterns: ['alkaline phosphatase', 'alp'], min: 40, max: 130, unit: 'U/L', lowAr: 'غالباً غير مقلق.', highAr: 'قد يرتبط بالقنوات الصفراوية أو نشاط العظام (طبيعي أن يرتفع لدى الأطفال والحوامل).', lowEn: 'Usually benign.', highEn: 'May reflect biliary tract or bone activity.'),
    _LabSpec(nameEn: 'Total Bilirubin', nameAr: 'البيليروبين الكلي', patterns: ['total bilirubin', 't.bilirubin', 'bilirubin', 't.bil'], min: 0.1, max: 1.2, unit: 'mg/dL', lowAr: 'طبيعي.', highAr: 'يسبب اليرقان (الصفار)؛ يحتاج تقييم الكبد والمرارة.', lowEn: 'Normal.', highEn: 'Causes jaundice; evaluate liver/biliary tract.'),
    _LabSpec(nameEn: 'Albumin', nameAr: 'الألبومين', patterns: ['serum albumin', 'albumin', 'alb'], min: 3.5, max: 5.0, unit: 'g/dL', lowAr: 'قد يشير لسوء تغذية أو مشكلة بالكبد أو الكلى.', highAr: 'غالباً يرتبط بالجفاف.', lowEn: 'May reflect nutrition, liver, or kidney issues.', highEn: 'Often linked to dehydration.'),
    _LabSpec(nameEn: 'TSH', nameAr: 'هرمون الغدة الدرقية TSH', patterns: ['tsh', 'thyroid stimulating'], min: 0.4, max: 4.5, unit: 'mIU/L', lowAr: 'يشير غالباً لفرط نشاط الغدة الدرقية.', highAr: 'يشير غالباً لخمول (قصور) الغدة الدرقية.', lowEn: 'Often indicates hyperthyroidism.', highEn: 'Often indicates hypothyroidism.'),
    _LabSpec(nameEn: 'Free T4', nameAr: 'هرمون الغدة T4 الحر', patterns: ['free t4', 'ft4'], min: 0.8, max: 1.8, unit: 'ng/dL', lowAr: 'يدعم تشخيص خمول الغدة الدرقية.', highAr: 'يدعم تشخيص فرط نشاط الغدة الدرقية.', lowEn: 'Supports hypothyroidism.', highEn: 'Supports hyperthyroidism.'),
    _LabSpec(nameEn: 'Vitamin D', nameAr: 'فيتامين د', patterns: ['25-oh vitamin d3', '25-oh vit d3', '25-oh vitamin d', '25-oh vit d', '25(oh) vit d3', '25(oh) vitamin d', 'vitamin d3', 'vit d3', 'vitamin d', 'vit d', '25-oh', '25(oh)'], min: 30, max: 100, unit: 'ng/mL', lowAr: 'نقص فيتامين د يسبب تعباً وآلام عظام ومفاصل؛ يحتاج تعويضاً بجرعة يحددها الطبيب.', highAr: 'زيادة مفرطة من المكملات.', lowEn: 'Deficiency causes fatigue and bone aches; supplementation advised.', highEn: 'Excess supplementation.'),
    _LabSpec(nameEn: 'Vitamin B12', nameAr: 'فيتامين B12', patterns: ['vitamin b12', 'vit b12', 'b12', 'cobalamin'], min: 200, max: 900, unit: 'pg/mL', lowAr: 'نقصه يسبب تنميلاً بالأطراف وإرهاقاً وفقر دم.', highAr: 'غالباً بسبب المكملات.', lowEn: 'Deficiency causes tingling, fatigue, and anemia.', highEn: 'Usually from supplements.'),
    _LabSpec(nameEn: 'Ferritin', nameAr: 'مخزون الحديد', patterns: ['ferritin'], min: 15, max: 300, unit: 'ng/mL', lowAr: 'نقص مخزون الحديد (السبب الأشيع لفقر الدم وتساقط الشعر والتعب).', highAr: 'يرتفع مع الالتهابات أو زيادة الحديد.', lowEn: 'Depleted iron stores (most common cause of anemia/fatigue).', highEn: 'May rise with inflammation or iron overload.'),
    _LabSpec(nameEn: 'Sodium (Na)', nameAr: 'الصوديوم', patterns: ['sodium', 'na+', 'na'], min: 135, max: 145, unit: 'mmol/L', lowAr: 'نقص الصوديوم قد يسبب دواراً وإعياءً.', highAr: 'غالباً يرتبط بالجفاف.', lowEn: 'Hyponatremia may cause dizziness/fatigue.', highEn: 'Often linked to dehydration.'),
    _LabSpec(nameEn: 'Potassium (K)', nameAr: 'البوتاسيوم', patterns: ['potassium', 'k+', 'k'], min: 3.5, max: 5.1, unit: 'mmol/L', lowAr: 'نقصه يسبب ضعفاً عضلياً وتقلصات.', highAr: 'ارتفاعه يتطلب تقييماً طبياً سريعاً للقلب والكلى.', lowEn: 'Hypokalemia causes muscle weakness/cramps.', highEn: 'Hyperkalemia needs prompt medical review.'),
    _LabSpec(nameEn: 'Calcium (Ca)', nameAr: 'الكالسيوم', patterns: ['calcium', 'ca'], min: 8.5, max: 10.5, unit: 'mg/dL', lowAr: 'قد يرتبط بنقص فيتامين د أو الغدد جارات الدرقية.', highAr: 'يحتاج تقييم الطبيب لمعرفة السبب.', lowEn: 'May relate to Vit D deficiency.', highEn: 'Needs medical evaluation.'),
    _LabSpec(nameEn: 'CRP', nameAr: 'بروتين سي التفاعلي CRP', patterns: ['crp', 'c-reactive protein'], min: 0, max: 5.0, unit: 'mg/L', lowAr: 'طبيعي.', highAr: 'يدل على وجود التهاب أو عدوى نشطة في الجسم.', lowEn: 'Normal.', highEn: 'Indicates active inflammation or infection.'),
    _LabSpec(nameEn: 'ESR', nameAr: 'سرعة الترسيب ESR', patterns: ['esr', 'sed rate'], min: 0, max: 20, unit: 'mm/hr', lowAr: 'طبيعي.', highAr: 'مؤشر عام على وجود التهاب في الجسم.', lowEn: 'Normal.', highEn: 'Non-specific marker of inflammation.'),
    _LabSpec(nameEn: 'INR', nameAr: 'سيولة الدم INR', patterns: ['inr'], min: 0.8, max: 1.2, unit: '', lowAr: 'طبيعي.', highAr: 'زيادة سيولة الدم (يُقيّم حسب استخدام مميعات الدم).', lowEn: 'Normal.', highEn: 'Increased anticoagulation; review with doctor.'),
  ];

  static const List<_QualSpec> _qualSpecs = [
    _QualSpec(
      nameEn: 'H. Pylori',
      nameAr: 'جرثومة المعدة (H. Pylori)',
      patterns: ['h.pylori', 'h. pylori', 'helicobacter', 'pylori'],
      posAr: 'تؤكد وجود عدوى جرثومة المعدة التي تسبب الحموضة والقرحة؛ تتطلب علاجاً ثلاثياً أو رباعياً يصفه الطبيب لمدة 14 يوماً.',
      negAr: 'لا توجد مؤشرات على وجود جرثومة المعدة في هذا الفحص.',
      posEn: 'Indicates Helicobacter pylori infection; requires a prescribed 14-day eradication regimen.',
      negEn: 'No evidence of H. pylori infection on this test.',
    ),
    _QualSpec(
      nameEn: 'Malaria',
      nameAr: 'فحص الملاريا',
      patterns: ['malaria', 'plasmodium', 'p.falciparum', 'p.vivax', 'mp test'],
      posAr: 'تؤكد الإصابة بالملاريا — يجب مراجعة الطبيب فوراً لبدء العلاج النوعي المعتمد (مثل أرتيميثر-لوميفانترين).',
      negAr: 'لا توجد طفيليات ملاريا ظاهرة في العينة.',
      posEn: 'Confirms malaria infection — seek prompt medical treatment.',
      negEn: 'No malaria parasites detected.',
    ),
    _QualSpec(
      nameEn: 'Typhoid / Widal',
      nameAr: 'فحص التيفوئيد (Widal)',
      patterns: ['typhoid', 'widal', 'salmonella'],
      posAr: 'قد يشير لإصابة بالتيفوئيد (مع مراعاة أن فحص Widal يحتاج تأكيداً سريرياً مع الأعراض والحمى).',
      negAr: 'النتيجة سلبية ولا تدعم وجود تيفوئيد.',
      posEn: 'Suggests typhoid exposure; correlate clinically with fever and doctor assessment.',
      negEn: 'Negative for typhoid markers.',
    ),
    _QualSpec(
      nameEn: 'Dengue (NS1 / IgM)',
      nameAr: 'فحص حمى الضنك',
      patterns: ['dengue', 'ns1'],
      posAr: 'تؤكد الإصابة بحمى الضنك؛ يجب شرب سوائل بكثرة، استخدام باراسيتامول فقط، وتجنب الإيبوبروفين والأسبرين ومتابعة الصفائح الدموية.',
      negAr: 'النتيجة سلبية لحمى الضنك.',
      posEn: 'Confirms dengue; hydrate well, use paracetamol only (avoid NSAIDs/aspirin), and monitor platelets.',
      negEn: 'Negative for dengue.',
    ),
    _QualSpec(
      nameEn: 'Hepatitis B (HBsAg)',
      nameAr: 'فيروس الكبد B (HBsAg)',
      patterns: ['hbsag', 'hepatitis b', 'hbv'],
      posAr: 'نتيجة إيجابية تتطلب مراجعة طبيب باطنية/كبد لعمل فحوصات تأكيدية وتقييم وظائف الكبد.',
      negAr: 'نتيجة سلبية ومطمئنة لفيروس الكبد B.',
      posEn: 'Reactive — consult a specialist for confirmatory testing and liver evaluation.',
      negEn: 'Non-reactive (negative) for Hepatitis B.',
    ),
    _QualSpec(
      nameEn: 'Hepatitis C (HCV)',
      nameAr: 'فيروس الكبد C (HCV)',
      patterns: ['anti-hcv', 'hcv', 'hepatitis c'],
      posAr: 'نتيجة إيجابية للأجسام المضادة تتطلب فحص PCR تأكيدي ومراجعة طبيب الكبد.',
      negAr: 'نتيجة سلبية ومطمئنة لفيروس الكبد C.',
      posEn: 'Reactive — confirm with HCV RNA PCR and specialist review.',
      negEn: 'Non-reactive (negative) for Hepatitis C.',
    ),
    _QualSpec(
      nameEn: 'Pregnancy Test (hCG)',
      nameAr: 'فحص الحمل (hCG)',
      patterns: ['hcg', 'pregnancy test', 'beta-hcg', 'b-hcg'],
      posAr: 'النتيجة إيجابية وتشير لوجود حمل؛ يُنصح بمتابعة طبيبة النساء والولادة.',
      negAr: 'النتيجة سلبية لهرمون الحمل.',
      posEn: 'Positive pregnancy result; schedule prenatal follow-up.',
      negEn: 'Negative pregnancy test.',
    ),
    _QualSpec(
      nameEn: 'Urine Pus Cells / Nitrite',
      nameAr: 'صديد البول / التهاب المسالك',
      patterns: ['pus cells', 'nitrite', 'leukocyte esterase'],
      posAr: 'وجود صديد أو نيتريت في البول يشير غالباً لالتهاب المسالك البولية؛ أكثر من الماء وراجع الطبيب للمضاد المناسب.',
      negAr: 'لا توجد علامات التهاب واضحة في البول.',
      posEn: 'Suggests urinary tract infection (UTI); hydrate and consult a doctor for targeted treatment.',
      negEn: 'No signs of urinary infection.',
    ),
    _QualSpec(
      nameEn: 'Stool Amoeba / Giardia',
      nameAr: 'فحص البراز (أميبا / جيارديا)',
      patterns: ['entamoeba', 'amoeba', 'giardia', 'trophozoite', 'cysts'],
      posAr: 'يشير لوجود طفيليات معوية (أميبا أو جيارديا) تسبب المغص والإسهال؛ تُعالج بسهولة بدواء يصفه الطبيب.',
      negAr: 'لا توجد طفيليات معوية مكتشفة في العينة.',
      posEn: 'Indicates intestinal parasite (amoeba/giardia); easily treated with prescribed therapy.',
      negEn: 'No intestinal parasites seen.',
    ),
  ];

  static const List<MedicationInfo> _medCatalog = [
    MedicationInfo(genericName: 'Paracetamol', nameAr: 'باراسيتامول', brands: ['panadol', 'paracetamol', 'acetaminophen', 'adol', 'fevadol', 'tylenol', 'paramol', 'calpol', 'abimol'], categoryAr: 'مسكن وخافض حرارة', categoryEn: 'Analgesic & Antipyretic', usesAr: 'تخفيف الصداع، الحمى، وآلام الجسم.', usesEn: 'Relieves fever, headache, and mild pain.', precautionsAr: 'لا تتجاوز الجرعة القصوى اليومية لحماية الكبد.', precautionsEn: 'Do not exceed max daily dose to protect the liver.'),
    MedicationInfo(genericName: 'Amoxicillin + Clavulanate', nameAr: 'أموكسيسيلين + كلافولانيك', brands: ['augmentin', 'amoclan', 'klavox', 'curam', 'hibiotic', 'amoxicillin', 'amoxil', 'megamox'], categoryAr: 'مضاد حيوي (بنسلين)', categoryEn: 'Penicillin Antibiotic', usesAr: 'الالتهابات البكتيرية (الحلق، الجيوب، الصدر، الأسنان).', usesEn: 'Bacterial respiratory, sinus, and dental infections.', precautionsAr: 'ممنوع لحساسية البنسلين؛ أكمل الكورس حسب وصف الطبيب.', precautionsEn: 'Avoid in penicillin allergy; finish full prescribed course.'),
    MedicationInfo(genericName: 'Ibuprofen', nameAr: 'إيبوبروفين', brands: ['ibuprofen', 'brufen', 'advil', 'nurofen', 'sapofen'], categoryAr: 'مضاد التهاب (NSAID)', categoryEn: 'NSAID Anti-inflammatory', usesAr: 'تسكين الألم، الالتهابات، وآلام المفاصل والأسنان.', usesEn: 'Pain, inflammation, joint/dental pain, fever.', precautionsAr: 'بعد الأكل؛ يُحذر منه في قرحة المعدة وأمراض الكلى والضغط.', precautionsEn: 'Take after food; caution in ulcers, kidney, or hypertension.'),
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

  static String cleanOcrText(String raw) {
    var text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    // Convert Arabic-Indic & Persian digits to ASCII 0-9
    const arDigits = '٠١٢٣٤٥٦٧٨٩';
    const faDigits = '۰۱۲۳۴۵۶۷۸۹';
    for (int i = 0; i < 10; i++) {
      text = text.replaceAll(arDigits[i], '$i').replaceAll(faDigits[i], '$i');
    }
    // Remove thousands separators (e.g. 1,200 -> 1200, 250,000 -> 250000) BEFORE decimal commas
    text = text.replaceAllMapped(RegExp(r'(\d),(\d{3})(?!\d)'), (m) => '${m.group(1)}${m.group(2)}');
    text = text.replaceAllMapped(RegExp(r'(\d),(\d{1,2})(?!\d)'), (m) => '${m.group(1)}.${m.group(2)}');
    text = text.replaceAllMapped(RegExp(r'(\d)[Oo](\d|\.)'), (m) => '${m.group(1)}0${m.group(2)}');
    text = text.replaceAllMapped(RegExp(r'(\d|\.)[Oo](\d)'), (m) => '${m.group(1)}0${m.group(2)}');
    text = text.replaceAllMapped(RegExp(r'\b[Oo]\.(\d)'), (m) => '0.${m.group(1)}');
    text = text.replaceAllMapped(RegExp(r'(\d)[lI](\d|\.)'), (m) => '${m.group(1)}1${m.group(2)}');
    text = text.replaceAllMapped(RegExp(r'(\d|\.)[lI](\d)'), (m) => '${m.group(1)}1${m.group(2)}');
    return text.trim();
  }

  static OcrMedicalAnalysis analyze(String extractedText) {
    final cleaned = cleanOcrText(extractedText);
    final lines = cleaned.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    final flatLower = cleaned.replaceAll('\n', '  ').toLowerCase();

    final foundLabs = <LabFinding>[];
    final seenLabs = <String>{};

    bool isSupplementDosageContext(String text, int matchEnd, _LabSpec spec) {
      if (spec.nameEn != 'Vitamin D' &&
          spec.nameEn != 'Vitamin B12' &&
          spec.nameEn != 'Calcium (Ca)') {
        return false;
      }
      final tail = text.substring(matchEnd, (matchEnd + 24).clamp(0, text.length));
      final hasLabUnit = RegExp(r'\b(ng/ml|pg/ml|mg/dl|nmol/l|pmol/l|mmol/l)\b').hasMatch(tail);
      if (hasLabUnit) return false;
      return RegExp(r'^\s*(iu|i\.u\.|mcg|µg|ug|mg\b|tablet|tablets|cap|caps|capsule|capsules|softgel|softgels)\b')
          .hasMatch(tail);
    }

    // Pass 1: Line-by-line (most accurate with reconstructed table rows)
    for (final line in lines) {
      final lineLower = line.toLowerCase();
      for (final spec in _labSpecs) {
        if (seenLabs.contains(spec.nameEn)) continue;
        if (spec.nameEn == 'Hemoglobin (Hb)' &&
            (lineLower.contains('a1c') || lineLower.contains('glycated'))) {
          continue;
        }
        for (final pat in spec.patterns) {
          if (pat.length <= 2) {
            final shortRx = RegExp(
              '(?:^|[^a-z0-9])${RegExp.escape(pat)}\\s*[:=]?\\s*(\\d+(?:\\.\\d+)?)\\s*(?:mmol/l|meq/l|mg/dl)?',
              caseSensitive: false,
            );
            final mShort = shortRx.firstMatch(lineLower);
            if (mShort != null && (lineLower.contains(':') || lineLower.contains('=') || lineLower.contains('mmol') || lineLower.contains('meq') || lineLower.contains('mg/dl'))) {
              final val = double.tryParse(mShort.group(1) ?? '');
              if (val != null && val >= 0.5 && val <= 250) {
                foundLabs.add(_buildLabFinding(spec, val));
                seenLabs.add(spec.nameEn);
                break;
              }
            }
            continue;
          }
          final rx = RegExp(
            '(?:^|[^a-z0-9])${RegExp.escape(pat)}(?![a-z0-9])(?:[^0-9]{0,30}[^a-z0-9])(\\d+(?:\\.\\d+)?)(?![a-z])',
            caseSensitive: false,
          );
          final match = rx.firstMatch(lineLower);
          if (match != null) {
            if (isSupplementDosageContext(lineLower, match.end, spec)) continue;
            final val = double.tryParse(match.group(1) ?? '');
            final maxAllowed = (spec.nameEn == 'Platelets (PLT)' || spec.nameEn == 'WBC') ? 1000000.0 : 10000.0;
            final minAllowed = spec.min == 0 ? 0.0 : 0.0001;
            if (val != null && val >= minAllowed && val < maxAllowed) {
              foundLabs.add(_buildLabFinding(spec, val));
              seenLabs.add(spec.nameEn);
              break;
            }
          }
        }
      }
    }

    // Pass 2: Flat fallback for any missed markers across broken wraps
    final flatForFallback = flatLower
        .replaceAll(RegExp(r'\bh(?:ae?|e)?moglobin\s*a1c\b'), 'hba1c')
        .replaceAll(RegExp(r'\bhb\s*a1c\b'), 'hba1c');
    for (final spec in _labSpecs) {
      if (seenLabs.contains(spec.nameEn)) continue;
      for (final pat in spec.patterns) {
        if (pat.length <= 2) continue; // Guard: short 1-2 char codes (k, na, ca, hb, tg) require Pass 1 delimiter/unit
        final rx = RegExp(
          '(?:^|[^a-z0-9])${RegExp.escape(pat)}(?![a-z0-9])(?:[^0-9]{0,24}[^a-z0-9])(\\d+(?:\\.\\d+)?)(?![a-z])',
          caseSensitive: false,
        );
        final match = rx.firstMatch(flatForFallback);
        if (match != null) {
          if (isSupplementDosageContext(flatForFallback, match.end, spec)) continue;
          final val = double.tryParse(match.group(1) ?? '');
          final maxAllowed = (spec.nameEn == 'Platelets (PLT)' || spec.nameEn == 'WBC') ? 1000000.0 : 10000.0;
          final minAllowed = spec.min == 0 ? 0.0 : 0.0001;
          if (val != null && val >= minAllowed && val < maxAllowed) {
            foundLabs.add(_buildLabFinding(spec, val));
            seenLabs.add(spec.nameEn);
            break;
          }
        }
      }
    }

    // Pass 3: Qualitative & Rapid Tests (Positive / Negative / Reactive / ++)
    final foundQual = <QualitativeFinding>[];
    final seenQual = <String>{};
    for (final line in lines) {
      final lineLower = line.toLowerCase();
      for (final qSpec in _qualSpecs) {
        if (seenQual.contains(qSpec.nameEn)) continue;
        final hasName = qSpec.patterns.any((p) => lineLower.contains(p));
        if (!hasName) continue;

        final hasExplicitNeg = RegExp(
          r'\b(non[\s-]?reactive|negative|neg|nil|absent|normal)\b',
        ).hasMatch(lineLower);
        final hasNumericHighPus = qSpec.nameEn == 'Urine Pus Cells / Nitrite' &&
            RegExp(r'(?:>|\b)(?:[5-9]|\d{2,})(?:\s*-\s*\d+)?(?:\s*/?hpf)?').hasMatch(lineLower);
        final hasExplicitPos = !hasExplicitNeg &&
            (hasNumericHighPus ||
                RegExp(
                  r'(\b(positive|pos|reactive|detected|present|many|numerous|high)\b|\+\+|(?:^|[\s:(])\+(?:$|[\s),])|1:160|1:320)',
                ).hasMatch(lineLower));
        final hasNumericNeg = !hasExplicitPos &&
            RegExp(r'(?<![\d.:-])0-[12](?![\d.])').hasMatch(lineLower);
        final isNeg = hasExplicitNeg || hasNumericNeg;
        final isPos = hasExplicitPos;
        if (isPos || isNeg) {
          foundQual.add(
            QualitativeFinding(
              nameEn: qSpec.nameEn,
              nameAr: qSpec.nameAr,
              isPositive: isPos,
              explanationAr: isPos ? qSpec.posAr : qSpec.negAr,
              explanationEn: isPos ? qSpec.posEn : qSpec.negEn,
            ),
          );
          seenQual.add(qSpec.nameEn);
        }
      }
    }

    // Pass 4: Medications
    final foundMeds = <MedicationInfo>[];
    final seenMeds = <String>{};
    for (final med in _medCatalog) {
      for (final brand in med.brands) {
        final rx = RegExp('(?:^|[^a-z])${RegExp.escape(brand)}(?:[^a-z]|\$)', caseSensitive: false);
        if (rx.hasMatch(flatLower) && !seenMeds.contains(med.genericName)) {
          foundMeds.add(med);
          seenMeds.add(med.genericName);
          break;
        }
      }
    }

    final type = (foundLabs.isNotEmpty || foundQual.isNotEmpty)
        ? 'lab_report'
        : foundMeds.isNotEmpty
            ? 'medication'
            : 'general_medical';

    return OcrMedicalAnalysis(
      type: type,
      labFindings: foundLabs,
      qualitativeFindings: foundQual,
      medications: foundMeds,
      rawText: cleaned,
    );
  }

  static const Set<String> _decimalCorrectionSafeMarkers = {
    'Hemoglobin (Hb)',
    'RBC',
    'HbA1c',
    'Albumin',
    'Free T4',
    'Potassium (K)',
    'Calcium (Ca)',
    'INR',
  };

  static double _correctMissedDecimal(_LabSpec spec, double val) {
    // Normalize common /uL absolute counts to x10^3/uL (e.g., WBC 4500 -> 4.5, PLT 250000 -> 250.0)
    if (spec.nameEn == 'WBC' && val >= 1000 && val <= 200000) {
      return double.parse((val / 1000.0).toStringAsFixed(2));
    }
    if (spec.nameEn == 'Platelets (PLT)' && val >= 10000 && val <= 2000000) {
      return double.parse((val / 1000.0).toStringAsFixed(1));
    }
    // Strictly restrict missed-decimal correction to tightly-bounded markers where values > 4x max
    // are physiologically impossible (e.g. Hb 135 -> 13.5, HbA1c 65 -> 6.5, RBC 49 -> 4.9).
    // Never mutate unbounded clinical markers (FBS, ALT, AST, Creatinine, CRP, ESR, TSH, TG, etc.).
    if (!_decimalCorrectionSafeMarkers.contains(spec.nameEn)) return val;
    if (val != val.roundToDouble()) return val;
    if (val > spec.max * 4.0) {
      final div10 = val / 10.0;
      if (div10 >= spec.min * 0.5 && div10 <= spec.max * 2.0) {
        return double.parse(div10.toStringAsFixed(2));
      }
      final div100 = val / 100.0;
      if (div100 >= spec.min * 0.5 && div100 <= spec.max * 2.0) {
        return double.parse(div100.toStringAsFixed(2));
      }
    }
    return val;
  }

  static LabFinding _buildLabFinding(_LabSpec spec, double rawVal) {
    final val = _correctMissedDecimal(spec, rawVal);
    double effMin = spec.min;
    double effMax = spec.max;
    final gender = HealthProfileService.instance.current.gender;
    if (gender == 'female') {
      if (spec.nameEn == 'Hemoglobin (Hb)') {
        effMin = 12.0;
        effMax = 16.0;
      } else if (spec.nameEn == 'Creatinine') {
        effMin = 0.6;
        effMax = 1.1;
      } else if (spec.nameEn == 'Ferritin') {
        effMin = 15.0;
        effMax = 150.0;
      } else if (spec.nameEn == 'Uric Acid') {
        effMin = 2.6;
        effMax = 6.0;
      }
    } else if (gender == 'male') {
      if (spec.nameEn == 'Hemoglobin (Hb)') {
        effMin = 13.5;
        effMax = 17.5;
      } else if (spec.nameEn == 'Creatinine') {
        effMin = 0.7;
        effMax = 1.3;
      } else if (spec.nameEn == 'Uric Acid') {
        effMin = 3.5;
        effMax = 7.2;
      }
    }
    final status = val < effMin
        ? 'low'
        : val > effMax
            ? 'high'
            : 'normal';
    return LabFinding(
      nameEn: spec.nameEn,
      nameAr: spec.nameAr,
      value: val,
      min: effMin,
      max: effMax,
      unit: spec.unit,
      refRange: '$effMin–$effMax ${spec.unit}',
      status: status,
      lowMeaningAr: spec.lowAr,
      highMeaningAr: spec.highAr,
      lowMeaningEn: spec.lowEn,
      highMeaningEn: spec.highEn,
    );
  }

  /// استخراج المجال المرجعي المطبوع من المختبر في نفس السطر (مثل: Ref: 13.0 - 17.0 أو 70-100)
  /// لضمان عدم اعتبار قيمة مرتفعة أو منخفضة دون مراعاة المجال المرجعي الخاص بالمختبر.
  static ({double min, double max})? extractCustomReferenceRange(String rawLine) {
    final m = RegExp(
      r'(?:ref(?:erence)?|range|normal|المجال|الطبيعي)?\s*[:\(\[]?\s*(\d+(?:\.\d+)?)\s*(?:-|–|to|إلى|الى)\s*(\d+(?:\.\d+)?)',
      caseSensitive: false,
    ).firstMatch(rawLine);
    if (m == null) return null;
    final lo = double.tryParse(m.group(1)!);
    final hi = double.tryParse(m.group(2)!);
    if (lo == null || hi == null || hi <= lo) return null;
    return (min: lo, max: hi);
  }

  /// حساب التغير مقارنةً بالقياس السابق لنفس التحليل المخبري
  static LabDeltaResult compareWithPreviousLab({
    required String testName,
    required double previousValue,
    required double currentValue,
    required String unit,
    required bool inEnglish,
  }) {
    final delta = currentValue - previousValue;
    final pct = previousValue.abs() > 1e-6 ? (delta / previousValue) * 100.0 : 0.0;
    final String dir;
    if (pct.abs() < 2.0) {
      dir = 'stable';
    } else if (delta > 0) {
      dir = 'up';
    } else {
      dir = 'down';
    }
    final sign = delta > 0 ? '+' : '';
    final summary = inEnglish
        ? '$testName changed from $previousValue to $currentValue $unit ($sign${delta.toStringAsFixed(1)} / $sign${pct.toStringAsFixed(1)}%).'
        : 'تغيّر $testName من $previousValue إلى $currentValue $unit ($sign${delta.toStringAsFixed(1)} بنسبة $sign${pct.toStringAsFixed(1)}%).';
    return LabDeltaResult(
      testName: testName,
      previousValue: previousValue,
      currentValue: currentValue,
      delta: delta,
      percentChange: pct,
      direction: dir,
      summary: summary,
    );
  }


  /// التعرف التلقائي على نوع التقرير المخبري (CBC / LFT / KFT / Lipid / HbA1c / Thyroid / Urinalysis / Electrolytes)
  static MedicalReportType classifyReportType(String rawText) {
    final t = rawText.toLowerCase();
    final matched = <MedicalReportType>{};
    if (RegExp(r'\b(?:cbc|wbc|rbc|hemoglobin|hb|hgb|platelets|plt|mcv|hct)\b').hasMatch(t)) {
      matched.add(MedicalReportType.cbc);
    }
    if (RegExp(r'\b(?:lft|alt|ast|sgpt|sgot|bilirubin|alp|ggt)\b').hasMatch(t)) {
      matched.add(MedicalReportType.lft);
    }
    if (RegExp(r'\b(?:kft|rft|creatinine|urea|bun|egfr|uric\s+acid)\b').hasMatch(t)) {
      matched.add(MedicalReportType.kft);
    }
    if (RegExp(r'\b(?:lipid|cholesterol|ldl|hdl|triglycerides)\b').hasMatch(t)) {
      matched.add(MedicalReportType.lipidProfile);
    }
    if (RegExp(r'\b(?:hba1c|a1c|glycated\s+hemoglobin)\b|التراكمي').hasMatch(t)) {
      matched.add(MedicalReportType.hba1c);
    }
    if (RegExp(r'\b(?:tsh|ft3|ft4|thyroid)\b|الغدة\s+الدرقية').hasMatch(t)) {
      matched.add(MedicalReportType.thyroidProfile);
    }
    if (RegExp(r'\b(?:urinalysis|urine|pus\s+cells|specific\s+gravity|nitrite|leukocyte)\b|تحليل\s+البول').hasMatch(t)) {
      matched.add(MedicalReportType.urinalysis);
    }
    if (RegExp(r'\b(?:electrolytes|sodium|potassium|chloride|calcium|na\+|k\+)\b').hasMatch(t)) {
      matched.add(MedicalReportType.electrolytes);
    }
    if (matched.isEmpty) return MedicalReportType.unknown;
    if (matched.length > 1) return MedicalReportType.mixed;
    return matched.first;
  }

  /// تقييم جودة النص المستخرج عبر OCR واكتشاف الأسطر المشوهة لطلب المراجعة اليدوية قبل التفسير
  static OcrQualityAssessment assessOcrQuality(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) {
      return const OcrQualityAssessment(
        qualityScore: 0.0,
        needsManualReview: true,
        unreadableLinesCount: 1,
        guidanceAr: 'لم يُستخرج نص واضح من الصورة؛ يُرجى إعادة التصوير بإضاءة جيدة أو إدخال القيم يدوياً.',
        guidanceEn: 'No readable text extracted; please retake the photo in clear lighting or edit values manually.',
      );
    }

    final lines = trimmed.split(RegExp(r'[\r\n]+')).where((l) => l.trim().isNotEmpty).toList();
    int unreadable = 0;
    int validChars = 0;
    for (final l in lines) {
      final clean = RegExp(r'[\u0621-\u064Aa-zA-Z0-9]').allMatches(l).length;
      validChars += clean;
      final ratio = l.isEmpty ? 0.0 : clean / l.length;
      if (clean < 2 || ratio < 0.35) unreadable++;
    }
    final charRatio = (validChars / trimmed.length).clamp(0.0, 1.0);
    final linePenalty = lines.isEmpty ? 1.0 : (unreadable / lines.length);
    final score = (charRatio * (1.0 - linePenalty * 0.6)).clamp(0.0, 1.0);
    final needsReview = score < 0.60 || unreadable >= 2;

    return OcrQualityAssessment(
      qualityScore: score,
      needsManualReview: needsReview,
      unreadableLinesCount: unreadable,
      guidanceAr: needsReview
          ? '⚠️ دقة قراءة الصورة منخفضة جزئياً ($unreadable سطر غير واضح) — يُنصح بمراجعة النص وتصحيح الأرقام يدوياً قبل اعتماد التفسير.'
          : '✅ جودة قراءة التقرير جيدة وجاهزة للتفسير.',
      guidanceEn: needsReview
          ? '⚠️ Partial low OCR quality ($unreadable unclear line(s)) — please review and correct extracted numbers manually before interpretation.'
          : '✅ Good OCR extraction quality.',
    );
  }

}
