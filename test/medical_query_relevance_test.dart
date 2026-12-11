import 'package:flutter_test/flutter_test.dart';
import 'package:mediq_ai/services/conversation_context_service.dart';
import 'package:mediq_ai/services/hybrid_rag_engine.dart';
import 'package:mediq_ai/services/medical_answer_validator.dart';
import 'package:mediq_ai/services/medical_clarification_service.dart';
import 'package:mediq_ai/services/medical_intent_classifier.dart';
import 'package:mediq_ai/services/medical_query_relevance_guard.dart';
import 'package:mediq_ai/services/medical_safety_layer.dart';

RetrievedMedicalChunk _chunk({
  required String id,
  required String title,
  required String englishTerm,
  required String content,
  double vectorSim = 0.72,
  bool matchedLexical = true,
}) {
  return RetrievedMedicalChunk(
    id: id,
    category: 'الأمراض',
    title: title,
    englishTerm: englishTerm,
    content: content,
    redFlags: '',
    sourceName: 'World Health Organization (WHO)',
    sourceDoc: 'Clinical Guidelines',
    rrfScore: 0.032,
    vectorSimilarity: vectorSim,
    matchedLexical: matchedLexical,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MEDIQ AI v2.4.0 — MedicalIntentClassifier & Multilingual/Dialect/Typo Benchmark', () {
    test('classifies the 10 core clinical benchmark topics & intents accurately', () {
      final cases = <({
        String query,
        MedicalTopicDomain expectedDomain,
        MedicalQueryIntent expectedIntent,
      })>[
        (
          query: 'كيف أتعامل مع ارتفاع ضغط الدم؟',
          expectedDomain: MedicalTopicDomain.hypertension,
          expectedIntent: MedicalQueryIntent.management,
        ),
        (
          query: 'ما أسباب الإسهال؟',
          expectedDomain: MedicalTopicDomain.diarrhea,
          expectedIntent: MedicalQueryIntent.causes,
        ),
        (
          query: 'كيف أعالج الصداع؟',
          expectedDomain: MedicalTopicDomain.headache,
          expectedIntent: MedicalQueryIntent.generalTreatment,
        ),
        (
          query: 'ما أعراض فقر الدم؟',
          expectedDomain: MedicalTopicDomain.anemia,
          expectedIntent: MedicalQueryIntent.symptoms,
        ),
        (
          query: 'كيف أتعامل مع انخفاض السكر؟',
          expectedDomain: MedicalTopicDomain.hypoglycemia,
          expectedIntent: MedicalQueryIntent.management,
        ),
        (
          query: 'ما أسباب ألم الكلى؟',
          expectedDomain: MedicalTopicDomain.kidney,
          expectedIntent: MedicalQueryIntent.causes,
        ),
        (
          query: 'كيف أتعامل مع ارتفاع الحرارة؟',
          expectedDomain: MedicalTopicDomain.fever,
          expectedIntent: MedicalQueryIntent.management,
        ),
        (
          query: 'ما أسباب تساقط الشعر؟',
          expectedDomain: MedicalTopicDomain.hairLoss,
          expectedIntent: MedicalQueryIntent.causes,
        ),
        (
          query: 'ما أعراض التهاب المعدة؟',
          expectedDomain: MedicalTopicDomain.gastritis,
          expectedIntent: MedicalQueryIntent.symptoms,
        ),
        (
          query: 'ما الفرق بين الحساسية والربو؟',
          expectedDomain: MedicalTopicDomain.allergyAsthma,
          expectedIntent: MedicalQueryIntent.comparison,
        ),
        (
          query: 'ماذا يعني ارتفاع الكرياتينين؟',
          expectedDomain: MedicalTopicDomain.kidney,
          expectedIntent: MedicalQueryIntent.labInterpretation,
        ),
        (
          query: 'ما الفرق بين السكر النوع الأول والثاني؟',
          expectedDomain: MedicalTopicDomain.diabetes,
          expectedIntent: MedicalQueryIntent.comparison,
        ),
      ];

      for (final c in cases) {
        final res = MedicalIntentClassifier.classify(c.query);
        expect(res.topicDomain, equals(c.expectedDomain), reason: 'Failed domain for: ${c.query}');
        expect(res.primaryIntent, equals(c.expectedIntent), reason: 'Failed intent for: ${c.query}');
      }
    });

    test('handles Yemeni dialect, typos, and multi-disease queries cleanly', () {
      final yemeniBp = MedicalIntentClassifier.classify('ضغطي طالع اليوم ايش اسوي؟');
      expect(yemeniBp.topicDomain, equals(MedicalTopicDomain.hypertension));

      final yemeniDiarrhea = MedicalIntentClassifier.classify('بطني يمشيني من امس');
      expect(yemeniDiarrhea.topicDomain, equals(MedicalTopicDomain.diarrhea));

      final typoBp = MedicalIntentClassifier.classify('كيف اتعامل مع ارتفاع ظغط الدم؟');
      expect(typoBp.topicDomain, equals(MedicalTopicDomain.hypertension));

      final typoAnemia = MedicalIntentClassifier.classify('ما اعراض فقر الظم؟');
      expect(typoAnemia.topicDomain, equals(MedicalTopicDomain.anemia));

      final multi = MedicalIntentClassifier.classify('عندي ارتفاع ضغط الدم والسكري معاً');
      expect(multi.isMultiDisease, isTrue);
      expect(multi.detectedDomains, containsAll([MedicalTopicDomain.hypertension, MedicalTopicDomain.diabetes]));
    });
  });

  group('MEDIQ AI v2.4.0 — MedicalQueryRelevanceGuard (Hypertension vs Diarrhea Regression)', () {
    final bpChunk = _chunk(
      id: 'dis_hypertension',
      title: 'ارتفاع ضغط الدم (Hypertension)',
      englishTerm: 'Hypertension / High Blood Pressure',
      content: 'ارتفاع ضغط الدم يحتاج إلى قياس منتظم وتقليل الملح واتباع نظام غذائي متوازن ومراجعة الطبيب.',
    );
    final diarrheaChunk = _chunk(
      id: 'dis_cholera_diarrhea',
      title: 'الإسهال المائي الحاد والكوليرا والجفاف',
      englishTerm: 'Cholera and Acute Watery Diarrhea',
      content: 'الإسهال المائي الحاد يسبب الجفاف ويتطلب محلول الإرواء الفموي ORS لتعويض السوائل.',
    );

    test('BLOCKS diarrhea chunks from passing for a hypertension query', () {
      final assessment = MedicalQueryRelevanceGuard.evaluate(
        query: 'كيف أتعامل مع ارتفاع ضغط الدم؟',
        candidateChunks: [diarrheaChunk, bpChunk],
      );

      expect(assessment.status, equals(RelevanceStatus.sufficient));
      expect(assessment.approvedChunks.length, equals(1));
      expect(assessment.approvedChunks.first.id, equals('dis_hypertension'));
      expect(assessment.rejectedChunks.map((c) => c.id), contains('dis_cholera_diarrhea'));
    });

    test('REVERSE REGRESSION: BLOCKS hypertension chunks from passing for a diarrhea query', () {
      final assessment = MedicalQueryRelevanceGuard.evaluate(
        query: 'ما أسباب الإسهال؟',
        candidateChunks: [bpChunk, diarrheaChunk],
      );

      expect(assessment.status, equals(RelevanceStatus.sufficient));
      expect(assessment.approvedChunks.length, equals(1));
      expect(assessment.approvedChunks.first.id, equals('dis_cholera_diarrhea'));
      expect(assessment.rejectedChunks.map((c) => c.id), contains('dis_hypertension'));
    });

    test('returns InsufficientRelevantEvidence when ONLY off-topic chunks exist', () {
      final assessment = MedicalQueryRelevanceGuard.evaluate(
        query: 'كيف أتعامل مع ارتفاع ضغط الدم؟',
        candidateChunks: [diarrheaChunk],
      );

      expect(assessment.status, equals(RelevanceStatus.insufficientRelevantEvidence));
      expect(assessment.approvedChunks, isEmpty);
      expect(assessment.shouldAbstain, isTrue);
      expect(assessment.abstentionMessageAr, isNotEmpty);
    });

    test('returns InsufficientRelevantEvidence for rare uncatalogued topic with low similarity', () {
      final weakChunk = _chunk(
        id: 'weak_1',
        title: 'نزلة البرد الشائعة',
        englishTerm: 'Common Cold',
        content: 'أعراض الزكام تشمل سيلان الأنف والعطاس.',
        vectorSim: 0.21,
        matchedLexical: false,
      );
      final assessment = MedicalQueryRelevanceGuard.evaluate(
        query: 'ما هو علاج متلازمة زيلويغر الوراثية النادرة؟',
        candidateChunks: [weakChunk],
      );
      expect(assessment.status, equals(RelevanceStatus.insufficientRelevantEvidence));
      expect(assessment.approvedChunks, isEmpty);
    });
  });

  group('MEDIQ AI v2.4.0 — Context Isolation, Clarification & Emergency Non-Delay', () {
    test('isolates new hypertension query after a prior diarrhea turn (no topic contamination)', () {
      const sid = 'iso_test_session';
      ConversationContextService.instance.clearSession(sid);

      ConversationContextService.instance.updateFromUserMessage(
        sid,
        'عندي إسهال شديد منذ يومين',
        resolvedTopic: 'الإسهال',
      );

      // Independent new topic: hypertension
      final isolatedBp = ConversationContextService.instance.resolveContextForQuery(
        sid,
        'كيف أتعامل مع ارتفاع ضغط الدم؟',
      );
      expect(isolatedBp.isFollowUp, isFalse);
      expect(isolatedBp.effectiveDomain, equals(MedicalTopicDomain.hypertension));
      expect(isolatedBp.effectiveTopic, isNot(contains('الإسهال')));

      // Explicit anaphoric follow-up SHOULD resolve back to active topic
      ConversationContextService.instance.updateFromUserMessage(
        sid,
        'كيف أتعامل مع ارتفاع ضغط الدم؟',
      );
      final followUp = ConversationContextService.instance.resolveContextForQuery(
        sid,
        'وماذا عن أسبابه؟',
      );
      expect(followUp.isFollowUp, isTrue);
      expect(followUp.effectiveDomain, equals(MedicalTopicDomain.hypertension));
    });

    test('asks clarification for genuinely ambiguous query but NEVER delays emergency', () {
      const sid = 'clarify_v24';
      MedicalClarificationService.instance.clearSession(sid);

      final ambiguous = MedicalClarificationService.instance.selectClarification(
        query: 'عندي ألم',
        sessionId: sid,
      );
      expect(ambiguous.shouldAsk, isTrue);

      final emergency = MedicalClarificationService.instance.selectClarification(
        query: 'ألم شديد في الصدر وضيق تنفس والضغط 200/130 الآن',
        sessionId: sid,
      );
      expect(emergency.shouldAsk, isFalse);
      expect(emergency.reason, equals('urgent_or_emergency_no_delay'));

      final risk = MedicalSafetyLayer.evaluateClinicalRisk(
        'ألم شديد في الصدر وضيق تنفس والضغط 200/130 الآن',
      );
      expect(risk.level, equals(ClinicalRiskLevel.level4EmergencyImmediate));
    });
  });

  group('MEDIQ AI v2.4.0 — MedicalAnswerValidator (Post-Generation Guard)', () {
    final bpChunk = _chunk(
      id: 'dis_hypertension',
      title: 'ارتفاع ضغط الدم (Hypertension)',
      englishTerm: 'Hypertension',
      content: 'ارتفاع ضغط الدم يحتاج إلى متابعة منتظمة وتقليل الملح في الطعام ومراجعة الطبيب وعدم إيقاف الأدوية.',
    );

    test('REJECTS a hypertension draft answer that drifted into diarrhea', () {
      final result = MedicalAnswerValidator.validate(
        query: 'كيف أتعامل مع ارتفاع ضغط الدم؟',
        draftAnswer: 'لعلاج الإسهال المائي الحاد يجب شرب محلول الإرواء الفموي ORS وتجنب الجفاف.',
        approvedChunks: [bpChunk],
      );

      expect(result.isValid, isFalse);
      expect(result.matchesQueryTopic, isFalse);
      expect(result.hasForeignTopicIntrusion, isTrue);
      expect(result.foreignTopicsDetected, contains('diarrhea'));
    });

    test('APPROVES a grounded, topic-aligned hypertension management answer', () {
      final result = MedicalAnswerValidator.validate(
        query: 'كيف أتعامل مع ارتفاع ضغط الدم؟',
        draftAnswer:
            'ارتفاع ضغط الدم يحتاج إلى متابعة منتظمة، وقياس ضغط الدم بطريقة صحيحة، وتقليل الملح في الطعام، ومراجعة الطبيب وعدم إيقاف أدوية الضغط دون توجيه طبي.',
        approvedChunks: [bpChunk],
      );

      expect(result.isValid, isTrue);
      expect(result.matchesQueryTopic, isTrue);
      expect(result.hasForeignTopicIntrusion, isFalse);
      expect(result.matchesIntent, isTrue);
    });
  });
}
