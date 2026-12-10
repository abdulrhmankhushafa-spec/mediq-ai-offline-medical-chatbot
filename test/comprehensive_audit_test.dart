import 'package:flutter_test/flutter_test.dart';
import 'package:mediq_ai/core/l10n/app_strings.dart';
import 'package:mediq_ai/core/utils/arabic_normalizer.dart';
import 'package:mediq_ai/services/drug_interaction_service.dart';
import 'package:mediq_ai/services/hybrid_rag_engine.dart';
import 'package:mediq_ai/services/medical_ocr_analyzer.dart';
import 'package:mediq_ai/services/medical_safety_layer.dart';

void main() {
  group('MedicalSafetyLayer — Word Boundaries, Colloquial & Scope', () {
    test('does NOT false-trigger acute personal emergency on فيتامين or الإنفلونزا', () {
      final vit = MedicalSafetyLayer.inspectInput('ما فائدة فيتامين أ؟');
      expect(vit.decision, SafetyDecision.allow);
      expect(vit.isBlocked, isFalse);

      final flu = MedicalSafetyLayer.inspectInput('ما هي أعراض الإنفلونزا؟');
      expect(flu.decision, SafetyDecision.allow);
      expect(flu.isBlocked, isFalse);
    });

    test('allows educational framing for cardiac/stroke symptoms with banner', () {
      final edu = MedicalSafetyLayer.inspectInput('ما هي أعراض السكتة القلبية؟');
      expect(edu.decision, SafetyDecision.allow);
      expect(edu.isBlocked, isFalse);
      expect(edu.showEducationalEmergencyBanner, isTrue);

      final eduEn = MedicalSafetyLayer.inspectInput('What are the symptoms of heart attack?');
      expect(eduEn.decision, SafetyDecision.allow);
      expect(eduEn.isBlocked, isFalse);
      expect(eduEn.showEducationalEmergencyBanner, isTrue);
    });

    test('blocks colloquial Arabic and explicit emergency phrases', () {
      final col1 = MedicalSafetyLayer.inspectInput('نفسي انقطع فجأة ومو قادر أتنفس');
      expect(col1.decision, SafetyDecision.emergencyRedFlag);
      expect(col1.isBlocked, isTrue);

      final col2 = MedicalSafetyLayer.inspectInput('عندي ألم صدر شديد يمتد للذراع الأيسر');
      expect(col2.decision, SafetyDecision.emergencyRedFlag);
      expect(col2.isBlocked, isTrue);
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
      final qualMap = {for (final q in res.qualitativeFindings) q.nameEn: q.isPositive};

      expect(qualMap['Urine Pus Cells / Nitrite'], isTrue);
    });
  });

  group('HybridRagEngine — Follow-Up Detection & CBC Alias Mapping', () {
    test('recognizes standard follow-up chips including متى أراجع الطبيب؟', () {
      expect(HybridRagEngine.isFollowUpQuery('متى أراجع الطبيب؟'), isTrue);
      expect(HybridRagEngine.isFollowUpQuery('ما هي أسبابه؟'), isTrue);
      expect(HybridRagEngine.isFollowUpQuery('كيف أقي نفسي منه؟'), isTrue);
      expect(HybridRagEngine.isFollowUpQuery('كيف أحسّن هذه النتائج؟'), isTrue);
      expect(HybridRagEngine.isFollowUpQuery('ما الفحوصات المكملة؟'), isTrue);
      expect(HybridRagEngine.isFollowUpQuery('ما هي أعراض فقر الدم؟'), isFalse);
    });

    test('maps CBC sub-markers like Hematocrit (HCT) to CBC', () {
      final norm = HybridRagEngine.normalizeDialect('Hematocrit (HCT)');
      expect(norm.toLowerCase(), contains('cbc'));
    });
  });

  group('DrugInteractionService — Expanded Clinical Rules', () {
    test('detects newly added high-risk drug interactions', () {
      expect(DrugInteractionService.checkPair('Sildenafil', 'Nitroglycerin'), isNotEmpty);
      expect(DrugInteractionService.checkPair('Atorvastatin', 'Clarithromycin'), isNotEmpty);
      expect(DrugInteractionService.checkPair('Metformin', 'Insulin'), isNotEmpty);
      expect(DrugInteractionService.checkPair('Furosemide', 'Ibuprofen'), isNotEmpty);
      expect(DrugInteractionService.checkPair('Ciprofloxacin', 'Warfarin'), isNotEmpty);
      expect(DrugInteractionService.checkPair('Fluoxetine', 'Tramadol'), isNotEmpty);
      expect(DrugInteractionService.checkPair('Azithromycin', 'Amiodarone'), isNotEmpty);
      expect(DrugInteractionService.checkPair('Digoxin', 'Amiodarone'), isNotEmpty);
      expect(DrugInteractionService.checkPair('Amlodipine', 'Simvastatin'), isNotEmpty);
    });
  });
}
