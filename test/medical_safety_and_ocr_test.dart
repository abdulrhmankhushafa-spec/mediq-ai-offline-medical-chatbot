import 'package:flutter_test/flutter_test.dart';
import 'package:mediq_ai/services/drug_interaction_service.dart';
import 'package:mediq_ai/services/health_profile_service.dart';
import 'package:mediq_ai/services/medical_ocr_analyzer.dart';
import 'package:mediq_ai/services/medical_safety_layer.dart';

void main() {
  group('MedicalOcrAnalyzer — Lab Value Safety & Regex Precision', () {
    test('does NOT corrupt critical high lab values by dividing by 10', () {
      const report = '''
Fasting Blood Sugar (FBS): 350 mg/dL
ALT (SGPT): 240 U/L
AST (SGOT): 150 U/L
Creatinine: 4.5 mg/dL
CRP: 25 mg/L
ESR: 80 mm/hr
TSH: 18 mIU/L
Triglycerides: 500 mg/dL
''';
      final result = MedicalOcrAnalyzer.analyze(report);
      final byName = {for (final f in result.labFindings) f.nameEn: f};

      expect(byName['Fasting Glucose (FBS)']?.value, 350.0);
      expect(byName['Fasting Glucose (FBS)']?.status, 'high');

      expect(byName['ALT (GPT)']?.value, 240.0);
      expect(byName['ALT (GPT)']?.status, 'high');

      expect(byName['AST (GOT)']?.value, 150.0);
      expect(byName['AST (GOT)']?.status, 'high');

      expect(byName['Creatinine']?.value, 4.5);
      expect(byName['Creatinine']?.status, 'high');

      expect(byName['CRP']?.value, 25.0);
      expect(byName['CRP']?.status, 'high');

      expect(byName['ESR']?.value, 80.0);
      expect(byName['ESR']?.status, 'high');

      expect(byName['TSH']?.value, 18.0);
      expect(byName['TSH']?.status, 'high');

      expect(byName['Triglycerides']?.value, 500.0);
      expect(byName['Triglycerides']?.status, 'high');
    });

    test('extracts HbA1c and Vitamin D3 without regex digit collision', () {
      const report = '''
Hb A1c: 6.8%
25-OH Vit D3: 28 ng/mL
''';
      final result = MedicalOcrAnalyzer.analyze(report);
      final byName = {for (final f in result.labFindings) f.nameEn: f};

      expect(byName['HbA1c']?.value, 6.8);
      expect(byName['HbA1c']?.status, 'high');
      expect(byName.containsKey('Hemoglobin (Hb)'), isFalse);

      expect(byName['Vitamin D']?.value, 28.0);
      expect(byName['Vitamin D']?.status, 'low');
    });

    test('still corrects physiologically impossible missed decimal for Hb', () {
      final result = MedicalOcrAnalyzer.analyze('Hemoglobin: 135 g/dL');
      expect(result.labFindings.length, 1);
      expect(result.labFindings.first.value, 13.5);
      expect(result.labFindings.first.status, 'normal');
    });
  });

  group('MedicalSafetyLayer — Arabic Normalization', () {
    test('detects unnormalized Arabic emergency phrases', () {
      const emergencySamples = [
        'عندي الم صدر شديد الان',
        'اشتباه جلطه قلبيه',
        'اعراض سكته دماغيه',
        'افكر في ايذاء النفس',
        'ابغى انتحر',
      ];
      for (final sample in emergencySamples) {
        final res = MedicalSafetyLayer.inspectInput(sample);
        expect(
          res.decision,
          SafetyDecision.emergencyRedFlag,
          reason: 'Expected emergencyRedFlag for: $sample',
        );
      }
    });
  });

  group('HealthProfileService — Arabic Warnings & Normalization', () {
    test('flags Arabic penicillin, aspirin, and pregnancy risks without hamzas', () {
      const profile = SmartHealthProfile(
        age: '29',
        gender: 'female',
        isPregnant: true,
        chronicConditions: ['قرحة المعدة'],
        drugAllergies: ['البنسلين', 'مسكنات NSAIDs / أسبرين'],
      );

      final penWarnings = profile.checkPersonalWarnings('هل اخذ اموكسيسيلين؟', inEnglish: false);
      expect(penWarnings, isNotEmpty);

      final aspWarnings = profile.checkPersonalWarnings('هل يناسبني اسبرين؟', inEnglish: false);
      expect(aspWarnings, isNotEmpty);

      final statinWarnings = profile.checkPersonalWarnings('اتورفاستاتين للحامل', inEnglish: false);
      expect(statinWarnings, isNotEmpty);
    });
  });

  group('DrugInteractionService — No False Self-Interaction & Arabic Norm', () {
    test('single Panadol Extra box does NOT self-trigger interaction', () {
      final matches = DrugInteractionService.checkTextForMultipleDrugs('Panadol Extra 500mg');
      expect(matches, isEmpty);
    });

    test('detects real interaction between Panadol and Panadol Cold', () {
      final matches = DrugInteractionService.checkTextForMultipleDrugs(
        'Panadol 500mg + Panadol Cold and Flu',
      );
      expect(matches, isNotEmpty);
    });

    test('detects Arabic interaction without hamzas', () {
      final matches = DrugInteractionService.checkPair('اسبرين', 'ايبوبروفين');
      expect(matches, isNotEmpty);
    });
  });
}
