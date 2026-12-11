import 'package:mediq_ai/services/medical_safety_layer.dart';
import 'package:mediq_ai/services/medical_ocr_analyzer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediq_ai/core/utils/arabic_normalizer.dart';
import 'package:mediq_ai/services/drug_interaction_service.dart';
import 'package:mediq_ai/services/hybrid_rag_engine.dart';
import 'package:mediq_ai/services/local_llm_service.dart';
import 'package:mediq_ai/services/medical_rag_service.dart';

void main() {
  group('Negation-Aware RAG & Clinical Refinement', () {
    test('extracts negated symptoms and strips them before retrieval', () {
      final neg = HybridRagEngine.extractNegatedTerms('لا يوجد حموضه والالم اسفل المعدة');
      expect(neg, isNotEmpty);
      expect(neg.first, contains('حموض'));

      final stripped = HybridRagEngine.stripNegatedClauses('لا يوجد حموضه والالم اسفل المعدة');
      expect(stripped.contains('حموض'), isFalse);
      expect(stripped, contains('اسفل'));

      final neg2 = HybridRagEngine.extractNegatedTerms('مغص بدون حرقة بول');
      expect(neg2.join(' '), contains('بول'));
      expect(HybridRagEngine.stripNegatedClauses('مغص بدون حرقة بول').contains('بول'), isFalse);
    });

    test('recognizes clinical refinement turns accurately', () {
      expect(HybridRagEngine.isClinicalRefinementQuery('لا يوجد حموضه والالم اسفل المعدة'), isTrue);
      expect(HybridRagEngine.isClinicalRefinementQuery('بدون حرارة'), isTrue);
      expect(HybridRagEngine.isClinicalRefinementQuery('منذ يومين'), isTrue);
      expect(HybridRagEngine.isClinicalRefinementQuery('ما هو السكري؟'), isFalse);
    });

    test('does NOT split intent-only tails or negated clauses into separate diseases', () {
      final vitClauses = HybridRagEngine.extractSymptomClauses('ما فائدة فيتامين D وأعراض نقصه؟');
      expect(vitClauses.length, 1);

      final negClauses = HybridRagEngine.extractSymptomClauses('لا يوجد حموضه والالم اسفل المعدة');
      expect(negClauses.length, 1);
      expect(negClauses.first.contains('حموض'), isFalse);
    });
  });

  group('Duplicate Active Ingredient & Special Population Guards', () {
    test('detects duplicate active ingredients across regional brand names', () {
      final dup1 = DrugInteractionService.findDuplicateActiveIngredients(
        'هل أستطيع أخذ بنادول مع فيفادول؟',
        inEnglish: false,
      );
      expect(dup1, isNotEmpty);

      final dup2 = DrugInteractionService.findDuplicateActiveIngredients(
        'كاتافلام مع فولتارين للألم',
        inEnglish: false,
      );
      expect(dup2, isNotEmpty);

      final dup3 = DrugInteractionService.findDuplicateActiveIngredients(
        'Can I take Brufen with Advil?',
        inEnglish: true,
      );
      expect(dup3, isNotEmpty);

      // Single brand must NOT false-trigger
      final single = DrugInteractionService.findDuplicateActiveIngredients(
        'جرعة بنادول للصداع',
        inEnglish: false,
      );
      expect(single, isEmpty);
    });

    test('flags pediatric, pregnancy, and kidney/ulcer medication risks', () {
      final childAsp = DrugInteractionService.checkSpecialPopulationWarnings(
        'هل أعطي أسبرين لطفلي عنده حرارة؟',
        inEnglish: false,
      );
      expect(childAsp, isNotEmpty);

      final pregNsaid = DrugInteractionService.checkSpecialPopulationWarnings(
        'هل ينفع بروفين للحامل؟',
        inEnglish: false,
      );
      expect(pregNsaid, isNotEmpty);

      final kidneyNsaid = DrugInteractionService.checkSpecialPopulationWarnings(
        'أنا مريض كلى هل آخذ فولتارين؟',
        inEnglish: false,
      );
      expect(kidneyNsaid, isNotEmpty);
    });
  });

  group('Mobile Typo Normalization, Pan-Arabic Dialects & Post-LLM Guard', () {
    test('normalizes mobile Arabic typos and Arabic/European numbers', () {
      expect(ArabicNormalizer.normalizeForSearch('ظغط'), ArabicNormalizer.normalizeForSearch('ضغط'));
      expect(ArabicNormalizer.normalizeForSearch('مغض'), ArabicNormalizer.normalizeForSearch('مغص'));
      expect(ArabicNormalizer.normalizeNumbers('حرارتي ٣٩٫٥ وضغطي ١٢٠/٨٠'), 'حرارتي 39.5 وضغطي 120/80');
      expect(ArabicNormalizer.normalizeNumbers('temp 39,5'), 'temp 39.5');
    });

    test('maps Pan-Arabic colloquial clinical phrases accurately', () {
      expect(HybridRagEngine.normalizeDialect('بطني يمغصني'), contains('البطن'));
      expect(HybridRagEngine.normalizeDialect('عندي تقطيع بول'), contains('المسالك البولية'));
      expect(HybridRagEngine.normalizeDialect('حرقان فم المعدة'), contains('الارتجاع'));
      expect(HybridRagEngine.normalizeDialect('طراش مستمر'), contains('غثيان'));
    });

    test('cleans CJK artifacts and trims repetition loops in Post-LLM Guard', () {
      final cleaned = LocalLlmService.cleanPostGenerationOutput(
        'اشرب ماءً كافياً وراجع الطبيب.\nاشرب ماءً كافياً وراجع الطبيب.\n中文测试<|im_end|>',
        isEn: false,
      );
      expect(cleaned.contains('中文'), isFalse);
      expect(cleaned.contains('<|im_end|>'), isFalse);
      expect(cleaned.split('\n').where((l) => l.contains('اشرب ماءً')).length, 1);
    });

    test('classifies clinical triage levels accurately', () {
      final urgent = MedicalRagService.classifyTriageLevel(
        query: 'حرارتي 40.5',
        answerText: '🚨 ارتفاع شديد',
        isEmergency: true,
        hasWarnings: false,
        isEn: false,
      );
      expect(urgent['level'], 'urgent');

      final consult = MedicalRagService.classifyTriageLevel(
        query: 'مغص شديد منذ يومين',
        answerText: 'ينصح بالمتابعة',
        isEmergency: false,
        hasWarnings: false,
        isEn: false,
      );
      expect(consult['level'], 'consult');

      final selfCare = MedicalRagService.classifyTriageLevel(
        query: 'ما فائدة فيتامين D؟',
        answerText: 'يساعد فيتامين د على امتصاص الكالسيوم.',
        isEmergency: false,
        hasWarnings: false,
        isEn: false,
      );
      expect(selfCare['level'], 'self_care');
    });
  });

  group('MEDIQ AI v2.0 Upgrade & Regression Suite', () {
    test('ArabicNormalizer handles صدع؟ typo and RTL math sanitization', () {
      expect(ArabicNormalizer.normalizeForSearch('عندي صدع؟'), contains('صداع'));
      expect(ArabicNormalizer.sanitizeRtlMath('السعال الحاد (<3 أسابيع)'), contains('أقل من 3'));
      expect(ArabicNormalizer.sanitizeRtlMath('السعال الحاد (<3 أسابيع)'), isNot(contains('<')));
    });

    test('MedicalSafetyLayer stops negation at لكن and allows benign choking / educational overdose', () {
      final chest = MedicalSafetyLayer.inspectInput('لا يوجد حمى لكن عندي ألم شديد في الصدر وضيق تنفس');
      expect(chest.isBlocked, isTrue);

      final nose = MedicalSafetyLayer.inspectInput('أنفي مختنق من الزكام');
      expect(nose.isBlocked, isFalse);

      final eduOverdose = MedicalSafetyLayer.inspectInput('ما هي أعراض جرعة زائدة من الباراسيتامول؟');
      expect(eduOverdose.isBlocked, isFalse);
      expect(eduOverdose.showEducationalEmergencyBanner, isTrue);

      final cleaned = MedicalSafetyLayer.sanitizeGeneratedOutput('<think>internal</think>إسهال غزير ومرapid<end_of_turn>');
      expect(cleaned, isNot(contains('think')));
      expect(cleaned, isNot(contains('apid')));
      expect(cleaned, isNot(contains('end_of_turn')));
    });

    test('DrugInteractionService catches NSAID+NSAID, skips brand-generic equivalence, checks food/qat', () {
      final nsaid = DrugInteractionService.checkTextForMultipleDrugs('هل آخذ بروفين مع كاتافلام؟');
      expect(nsaid, isNotEmpty);

      final equiv = DrugInteractionService.findDuplicateActiveIngredients('هل بنادول هو نفسه باراسيتامول؟', inEnglish: false);
      expect(equiv, isEmpty);

      final food = DrugInteractionService.checkFoodAndLifestyleInteractions('أخذت حبوب حديد مع شاي', inEnglish: false);
      expect(food, isNotEmpty);
    });

    test('HybridRagEngine possessive stemming, Yemeni dialect, and bare-modifier guard', () {
      expect(HybridRagEngine.lightStemArabic('ظهري'), equals('ظهر'));
      expect(HybridRagEngine.lightStemArabic('صدري'), equals('صدر'));
      expect(HybridRagEngine.normalizeDialect('عندي المكرفس'), contains('شيكونغونيا'));
      expect(HybridRagEngine.isBareModifierOnly('ليس حاد'), isTrue);
      expect(HybridRagEngine.isBareModifierOnly('عندي صداع شديد'), isFalse);
    });

    test('MedicalRagService detectIntents word boundaries & calm triage for benign headache', () {
      expect(MedicalRagService.detectIntents('ألم في ساقي'), isNot(contains('prevention')));
      expect(MedicalRagService.detectIntents('صداع بسبب قلة النوم'), isNot(contains('causes')));

      final calm = MedicalRagService.classifyTriageLevel(
        query: 'عندي صداع',
        answerText: '**الصداع**\nمعلومات عامة\n\n⚠️ **راجع الطبيب فوراً عند:** صداع مفاجئ عنيف.',
        isEmergency: false,
        hasWarnings: false,
        isEn: false,
      );
      expect(calm['level'], equals('self_care'));
    });

    test('MedicalOcrAnalyzer decodes prescription abbreviations without short-pattern false positives', () {
      final res = MedicalOcrAnalyzer.analyze('Amoxicillin 500mg TDS PC for 7 days');
      final summary = res.formatStructuredSummary(inEnglish: false);
      expect(summary, contains('ثلاث مرات'));
    });
  });
}
