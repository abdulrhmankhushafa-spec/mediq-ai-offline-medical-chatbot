import 'package:flutter_test/flutter_test.dart';
import 'package:mediq_ai/services/hybrid_rag_engine.dart';
import 'package:mediq_ai/services/medical_rag_service.dart';
import 'package:mediq_ai/services/semantic_embedder_service.dart';

void main() {
  group('HybridRagEngine — Medical Qualifier Guard', () {
    test('extracts Arabic and English vitamin qualifiers accurately', () {
      expect(HybridRagEngine.extractMedicalQualifier('فيتامين د')?.code, 'd');
      expect(HybridRagEngine.extractMedicalQualifier('ما هو فيتامين د؟')?.code, 'd');
      expect(HybridRagEngine.extractMedicalQualifier('فيتامين أ')?.code, 'a');
      expect(HybridRagEngine.extractMedicalQualifier('فيتامين ج')?.code, 'c');
      expect(HybridRagEngine.extractMedicalQualifier('فيتامين ه')?.code, 'e');
      expect(HybridRagEngine.extractMedicalQualifier('فيتامين ك')?.code, 'k');
      expect(HybridRagEngine.extractMedicalQualifier('Vitamin B12 deficiency')?.code, 'b12');
    });

    test('extracts hepatitis and diabetes type qualifiers accurately', () {
      expect(HybridRagEngine.extractMedicalQualifier('التهاب الكبد ب')?.code, 'b');
      expect(HybridRagEngine.extractMedicalQualifier('التهاب الكبد أ')?.code, 'a');
      expect(HybridRagEngine.extractMedicalQualifier('السكري النوع الأول')?.code, '1');
      expect(HybridRagEngine.extractMedicalQualifier('السكري النوع الثاني')?.code, '2');
    });
  });

  group('HybridRagEngine — Follow-Up Detection (No False Topic Lock)', () {
    test('does NOT treat standalone new-topic questions as follow-ups', () {
      expect(HybridRagEngine.isFollowUpQuery('ما هو السكري؟'), isFalse);
      expect(HybridRagEngine.isFollowUpQuery('ما هي أعراض الربو؟'), isFalse);
      expect(HybridRagEngine.isFollowUpQuery('ما هو فيتامين د؟'), isFalse);
      expect(HybridRagEngine.isFollowUpQuery('What is diabetes?'), isFalse);
    });

    test('still recognizes genuine follow-up questions', () {
      expect(HybridRagEngine.isFollowUpQuery('ما علاجه؟'), isTrue);
      expect(HybridRagEngine.isFollowUpQuery('كيف أقي نفسي منه؟'), isTrue);
      expect(HybridRagEngine.isFollowUpQuery('هل له أعراض جانبية؟'), isTrue);
      expect(HybridRagEngine.isFollowUpQuery('how to prevent it?'), isTrue);
    });
  });

  group('SemanticEmbedderService — Arabic Punctuation Stripping', () {
    test('strips Arabic comma, semicolon, and question mark', () {
      final norm = SemanticEmbedderService.normalizeText('ألم شديد، ليلاً؛ هل هو طارئ؟');
      expect(norm.contains('،'), isFalse);
      expect(norm.contains('؛'), isFalse);
      expect(norm.contains('؟'), isFalse);
      expect(norm, 'الم شديد ليلا هل هو طاري');
    });
  });

  group('HybridRagEngine — Dialect Normalization & Regression Guards', () {
    test('does NOT corrupt الوزن into tonsillitis or حرقان بول into GERD', () {
      expect(HybridRagEngine.normalizeDialect('نقص الوزن'), 'نقص الوزن');
      expect(HybridRagEngine.normalizeDialect('زيادة الوزن'), 'زيادة الوزن');
      expect(HybridRagEngine.normalizeDialect('حرقان بول'), contains('المسالك البولية'));
      expect(HybridRagEngine.normalizeDialect('صفار البيض'), 'صفار البيض');
      expect(HybridRagEngine.normalizeDialect('COVID-19'), contains('influenza'));
    });

    test('does NOT hijack new-topic drug/symptom queries as follow-ups', () {
      expect(HybridRagEngine.isFollowUpQuery('تداخلات الأسبرين مع الإيبوبروفين'), isFalse);
      expect(HybridRagEngine.isFollowUpQuery('الآثار الجانبية للأوميبرازول'), isFalse);
      expect(HybridRagEngine.isFollowUpQuery('طريقة استخدام بخاخ فنتولين'), isFalse);
      expect(HybridRagEngine.isFollowUpQuery('What are the symptoms of asthma?'), isFalse);
      expect(HybridRagEngine.isFollowUpQuery('Diabetes treatment'), isFalse);
      expect(HybridRagEngine.isFollowUpQuery('Metformin side effects'), isFalse);
    });

    test('distinguishes Vitamin B6 qualifier so it never falls back to Vitamin C', () {
      expect(HybridRagEngine.extractMedicalQualifier('فيتامين ب6')?.code, 'b6');
      expect(HybridRagEngine.extractMedicalQualifier('Vitamin B6')?.code, 'b6');
    });
  });

  group('v1.8 Multi-Intent, Arabic Digits & Intra-Sentential Anaphora', () {
    test('detects multi-intent queries completely (e.g., symptoms + treatment)', () {
      expect(
        MedicalRagService.detectIntents('ما هي أعراض فقر الدم وعلاجه؟'),
        ['symptoms', 'treatment'],
      );
      expect(
        MedicalRagService.detectIntents('أسباب الربو وأعراضه والوقاية منه؟'),
        ['causes', 'symptoms', 'prevention'],
      );
      expect(
        MedicalRagService.detectIntents('What is the treatment for diabetes?'),
        ['treatment'],
      );
      expect(
        MedicalRagService.detectIntents('جرعة الباراسيتامول وآثاره الجانبية'),
        ['timing_dosage', 'side_effects'],
      );
    });

    test('does NOT hijack self-contained multi-intent queries as follow-ups', () {
      expect(HybridRagEngine.isFollowUpQuery('ما هي أعراض فقر الدم وعلاجه؟'), isFalse);
      expect(HybridRagEngine.isFollowUpQuery('ما هي أعراض الربو وما علاجه؟'), isFalse);
      expect(HybridRagEngine.isFollowUpQuery('فقر الدم وأسبابه'), isFalse);
    });

    test('handles Arabic-Indic digits and comparison qualifiers cleanly', () {
      expect(HybridRagEngine.extractMedicalQualifier('فيتامين ب١٢')?.code, 'b12');
      expect(HybridRagEngine.extractMedicalQualifier('السكري النوع ٢')?.code, '2');
      expect(HybridRagEngine.extractMedicalQualifier('الفرق بين السكري النوع 1 والنوع 2'), isNull);
    });

    test('duration_prognosis NEVER pulls causes line and gives clinical duration for anemia', () {
      const anemiaChunk = RetrievedMedicalChunk(
        id: 'dis_iron_anemia',
        category: 'الأمراض',
        title: 'فقر الدم بعوز الحديد (Iron Deficiency Anemia)',
        englishTerm: 'Iron Deficiency Anemia',
        content:
            'التعريف: نقص الحديد لإنتاج الهيموغلوبين.\n'
            'الأعراض الشائعة: الإرهاق وشحوب الجلد والدوار.\n'
            'الأسباب الشائعة: نقص الحديد في الغذاء أو فقدان الدم المزمن.\n'
            'التثقيف الغذائي: تناول اللحوم والعدس مع فيتامين C.\n'
            'التشخيص والمتابعة: فحص CBC وFerritin.',
        redFlags: 'ضيق تنفس شديد أو ألم صدري.',
        sourceName: 'وزارة الصحة',
        sourceDoc: '',
        rrfScore: 0.05,
        vectorSimilarity: 0.8,
        matchedLexical: true,
      );

      final durationOut = MedicalRagService.renderSingleIntentSectionForTest(
        intent: 'duration_prognosis',
        primary: anemiaChunk,
        isEn: false,
      );
      expect(durationOut.contains('الأسباب الشائعة'), isFalse);
      expect(durationOut.contains('أسبوعين إلى 4 أسابيع'), isTrue);

      final treatmentOut = MedicalRagService.renderSingleIntentSectionForTest(
        intent: 'treatment',
        primary: anemiaChunk,
        isEn: false,
      );
      expect(treatmentOut.contains('مكملات الحديد'), isTrue);
      expect(treatmentOut.contains('التثقيف الغذائي'), isTrue);
      expect(treatmentOut.contains('الأسباب الشائعة'), isFalse);
    });
  });
}
