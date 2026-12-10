import 'package:flutter_test/flutter_test.dart';
import 'package:mediq_ai/core/l10n/app_strings.dart';
import 'package:mediq_ai/core/utils/arabic_normalizer.dart';
import 'package:mediq_ai/services/drug_interaction_service.dart';
import 'package:mediq_ai/services/medical_ocr_analyzer.dart';
import 'package:mediq_ai/services/medical_safety_layer.dart';

void main() {
  group('MedicalSafetyLayer — Word Boundaries, Colloquial & Scope', () {
    test('does NOT false-trigger acute personal emergency on فيتامين or الإنفلونزا', () {
      final vit = MedicalSafetyLayer.inspectInput('ما فائدة فيتامين أ؟');
      expect(vit.isEmergency, isFalse);
      expect(vit.shouldBlock, isFalse);

      final flu = MedicalSafetyLayer.inspectInput('ما هي أعراض الإنفلونزا؟');
      expect(flu.isEmergency, isFalse);
      expect(flu.shouldBlock, isFalse);
    });

    test('allows educational framing for cardiac/stroke symptoms', () {
      final edu = MedicalSafetyLayer.inspectInput('ما هي أعراض السكتة القلبية؟');
      expect(edu.isEmergency, isFalse);
      expect(edu.shouldBlock, isFalse);

      final eduEn = MedicalSafetyLayer.inspectInput('What are the symptoms of chest pain?');
      expect(eduEn.isEmergency, isFalse);
      expect(eduEn.shouldBlock, isFalse);
    });

    test('blocks colloquial Arabic and explicit emergency phrases', () {
      final col1 = MedicalSafetyLayer.inspectInput('نفسي انقطع فجأة ومو قادر أتنفس');
      expect(col1.isEmergency, isTrue);
      expect(col1.shouldBlock, isTrue);

      final col2 = MedicalSafetyLayer.inspectInput('عندي ألم صدر شديد يمتد للذراع الأيسر');
      expect(col2.isEmergency, isTrue);
      expect(col2.shouldBlock, isTrue);
    });

    test('hasMedicalContext distinguishes medical vs non-medical queries', () {
      expect(MedicalSafetyLayer.hasMedicalContext('ما هو علاج السكري؟'), isTrue);
      expect(MedicalSafetyLayer.hasMedicalContext('تحليل CBC و WBC'), isTrue);
      expect(MedicalSafetyLayer.hasMedicalContext('من هو هداف كأس العالم 2022؟'), isFalse);
      expect(MedicalSafetyLayer.hasMedicalContext('اكتب لي قصيدة عن البحر'), isFalse);
    });
  });

  group('AppStrings.isEnglishText & ArabicNormalizer', () {
    test('treats mixed Arabic + English drug/disease queries as Arabic', () {
      expect(AppStrings.isEnglishText('ما هو Paracetamol؟'), isFalse);
      expect(AppStrings.isEnglishText('علاج Hypertension'), isFalse);
      expect(AppStrings.isEnglishText('تحليل CBC'), isFalse);
      expect(AppStrings.isEnglishText('What is Paracetamol dosage?'), isTrue);
    });

    test('unifies Arabic medical transliteration variants', () {
      expect(
        ArabicNormalizer.normalizeForSearch('هيموجلوبين'),
        ArabicNormalizer.normalizeForSearch('هيموغلوبين'),
      );
      expect(
        ArabicNormalizer.normalizeForSearch('غلوكوز'),
        ArabicNormalizer.normalizeForSearch('جلوكوز'),
      );
      expect(
        ArabicNormalizer.normalizeForSearch('كولسترول'),
        ArabicNormalizer.normalizeForSearch('كوليسترول'),
      );
      expect(
        ArabicNormalizer.normalizeForSearch('فايروس'),
        ArabicNormalizer.normalizeForSearch('فيروس'),
      );
      expect(
        ArabicNormalizer.normalizeForSearch('براسيتامول'),
        ArabicNormalizer.normalizeForSearch('باراسيتامول'),
      );
      expect(
        ArabicNormalizer.normalizeForSearch('متفورمين'),
        ArabicNormalizer.normalizeForSearch('ميتفورمين'),
      );
    });
  });

  group('MedicalOcrAnalyzer — Electrolytes, Critical Alerts & Pus Cells', () {
    test('extracts short electrolyte codes Na, K, Ca and flags critical values', () {
      const report = '''
Serum Electrolytes:
Na: 138 mmol/L
K: 6.5 mEq/L
Ca: 9.2 mg/dL
''';
      final res = MedicalOcrAnalyzer.analyze(report);
      final byName = {for (final f in res.labFindings) f.nameEn: f};

      expect(byName['Sodium (Na)']?.value, 138.0);
      expect(byName['Sodium (Na)']?.status, 'normal');

      expect(byName['Potassium (K)']?.value, 6.5);
      expect(byName['Potassium (K)']?.status, 'high');
      expect(byName['Potassium (K)']?.isCritical, isTrue);

      expect(byName['Calcium (Ca)']?.value, 9.2);
      expect(byName['Calcium (Ca)']?.status, 'normal');
    });

    test('detects elevated numeric Pus Cells in urinalysis', () {
      const report = 'Urine Routine:\nPus Cells: 15 /HPF\n';
      final res = MedicalOcrAnalyzer.analyze(report);
      final byName = {for (final f in res.labFindings) f.nameEn: f};

      expect(byName['Urine Pus Cells']?.value, 15.0);
      expect(byName['Urine Pus Cells']?.status, 'high');
    });
  });

  group('DrugInteractionService — Expanded Clinical Rules', () {
    test('detects newly added high-risk drug interactions', () {
      expect(DrugInteractionService.checkPair('Sildenafil', 'Nitroglycerin'), isNotEmpty);
      expect(DrugInteractionService.checkPair('Methotrexate', 'Ibuprofen'), isNotEmpty);
      expect(DrugInteractionService.checkPair('Lithium', 'Ibuprofen'), isNotEmpty);
      expect(DrugInteractionService.checkPair('Atorvastatin', 'Clarithromycin'), isNotEmpty);
      expect(DrugInteractionService.checkPair('Digoxin', 'Amiodarone'), isNotEmpty);
      expect(DrugInteractionService.checkPair('Fluoxetine', 'Tramadol'), isNotEmpty);
      expect(DrugInteractionService.checkPair('Spironolactone', 'Lisinopril'), isNotEmpty);
      expect(DrugInteractionService.checkPair('Allopurinol', 'Azathioprine'), isNotEmpty);
    });
  });
}
