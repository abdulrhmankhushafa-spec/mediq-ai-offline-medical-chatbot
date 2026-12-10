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

  group('Regression Guards — OCR Qualitative, Drug Interactions & Safety', () {
    test('positive qualitative tests are NOT flipped to negative by dates or ranges', () {
      final res = MedicalOcrAnalyzer.analyze(
        'Prof. Dr. Ahmed Ali\n'
        'H. Pylori Ag: Positive   Date: 20-10-2026\n'
        'Urine Pus Cells: 10-12 /HPF (High)\n'
        'Malaria RDT: +\n'
        'HBsAg: Reactive (0-1.0 COI)\n'
        'WBC: 4500 /uL\n'
        'Platelets: 250000 /uL',
      );
      expect(res.medications, isEmpty); // Prof. Dr. must NOT match Ibuprofen
      final qualMap = {for (final q in res.qualitativeFindings) q.nameEn: q.isPositive};
      expect(qualMap['H. Pylori'], isTrue);
      expect(qualMap['Urine Pus Cells / Nitrite'], isTrue);
      expect(qualMap['Malaria'], isTrue);
      expect(qualMap['Hepatitis B (HBsAg)'], isTrue);

      final labMap = {for (final l in res.labFindings) l.nameEn: l};
      expect(labMap['WBC']?.value, 4.5);
      expect(labMap['WBC']?.status, 'normal');
      expect(labMap['Platelets (PLT)']?.value, 250.0);
      expect(labMap['Platelets (PLT)']?.status, 'normal');
    });

    test('drug interaction checker avoids substring false positives and catches Arabic Warfarin + Ibuprofen', () {
      expect(DrugInteractionService.checkTextForMultipleDrugs('أريد تحديد جرعة ليفوثيروكسين'), isEmpty);
      expect(DrugInteractionService.checkTextForMultipleDrugs('ترامادول مع فلوتاب'), isEmpty);
      expect(DrugInteractionService.checkTextForMultipleDrugs('I take paracetamol for nasal congestion'), isEmpty);
      expect(DrugInteractionService.checkPair('وارفارين', 'إيبوبروفين'), isNotEmpty);
      expect(DrugInteractionService.checkPair('سيبروفلوكساسين', 'حليب'), isNotEmpty);
      expect(DrugInteractionService.checkPair('ليفوثيروكسين', 'قهوة'), isNotEmpty);
    });

    test('safety layer catches word-order emergencies and allows medical context with sports/diet words', () {
      expect(MedicalSafetyLayer.inspectInput('عندي ألم شديد في الصدر').decision, SafetyDecision.emergencyRedFlag);
      expect(MedicalSafetyLayer.inspectInput('سكتة قلبية').decision, SafetyDecision.emergencyRedFlag);
      expect(MedicalSafetyLayer.inspectInput('أصبت في ركبتي أثناء لعب كرة قدم').decision, SafetyDecision.allow);
      expect(MedicalSafetyLayer.inspectInput('وصفة طبخ صحية لمرضى السكري').decision, SafetyDecision.allow);
    });
  });

  group('v1.8 OCR Supplement Guard, Thousands Commas, Zero-Min & Profile Meds', () {
    test('handles Hemoglobin A1c, thousands commas, zero CRP, and ignores supplement IU boxes', () {
      final res = MedicalOcrAnalyzer.analyze(
        'Hemoglobin A1c: 6.8%\n'
        'Ferritin: 1,200 ng/mL\n'
        'CRP: 0.0 mg/L\n'
        'Vitamin D3 1000 IU tablets\n',
      );
      final byName = {for (final f in res.labFindings) f.nameEn: f};
      expect(byName['HbA1c']?.value, 6.8);
      expect(byName.containsKey('Hemoglobin (Hb)'), isFalse);
      expect(byName['Ferritin']?.value, 1200.0);
      expect(byName['CRP']?.value, 0.0);
      expect(byName['CRP']?.status, 'normal');
      expect(byName.containsKey('Vitamin D'), isFalse);
    });

    test('checks personal currentMeds for drug interactions automatically', () {
      const profile = SmartHealthProfile(currentMeds: 'Warfarin 5mg');
      final warnings = profile.checkPersonalWarnings('هل أستطيع أخذ إيبوبروفين؟', inEnglish: false);
      expect(warnings, isNotEmpty);
    });

    test('allows educational emergency framing with banner flag while blocking active emergencies', () {
      final edu = MedicalSafetyLayer.inspectInput('كيف أقي نفسي من الجلطة القلبية؟');
      expect(edu.decision, SafetyDecision.allow);
      expect(edu.showEducationalEmergencyBanner, isTrue);
    });
  });
}
