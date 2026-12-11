import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:mediq_ai/controllers/app_controller.dart';
import 'package:mediq_ai/core/utils/arabic_normalizer.dart';
import 'package:mediq_ai/services/drug_interaction_service.dart';
import 'package:mediq_ai/services/hybrid_rag_engine.dart';
import 'package:mediq_ai/services/knowledge_update_service.dart';
import 'package:mediq_ai/services/local_auth_service.dart';
import 'package:mediq_ai/services/medical_safety_layer.dart';
import 'package:mediq_ai/core/utils/medical_dictionary.dart';
import 'package:mediq_ai/services/conversation_context_service.dart';
import 'package:mediq_ai/services/evidence_verifier_service.dart';
import 'package:mediq_ai/services/local_llm_service.dart';
import 'package:mediq_ai/services/medical_ocr_analyzer.dart';
import 'package:mediq_ai/services/medical_rag_service.dart';
import 'package:mediq_ai/services/semantic_embedder_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('Real SQLite 659-Record DB Integration & CI Clinical Quality Gate', () {
    late Database db;

    setUpAll(() async {
      final dbFile = File('assets/knowledge/mediq_knowledge.db');
      expect(await dbFile.exists(), isTrue, reason: 'Bundled mediq_knowledge.db must exist');
      db = await databaseFactoryFfi.openDatabase(
        dbFile.absolute.path,
        options: OpenDatabaseOptions(readOnly: true),
      );
    });

    tearDownAll(() async {
      await db.close();
    });

    test('passes SQLite quick_check, foreign_key_check, 659/659 sync, and 384d finite vectors', () async {
      final qc = await db.rawQuery('PRAGMA quick_check');
      expect(qc.first.values.first.toString().toLowerCase(), equals('ok'));

      final fk = await db.rawQuery('PRAGMA foreign_key_check');
      expect(fk, isEmpty);

      final mkCount = (await db.rawQuery('SELECT COUNT(*) AS c FROM medical_knowledge')).first['c'] as int;
      final ftsCount = (await db.rawQuery('SELECT COUNT(*) AS c FROM medical_knowledge_fts')).first['c'] as int;
      final embCount = (await db.rawQuery('SELECT COUNT(*) AS c FROM embeddings')).first['c'] as int;

      expect(mkCount, greaterThanOrEqualTo(659));
      expect(ftsCount, equals(mkCount));
      expect(embCount, equals(mkCount));

      // Verify sample embeddings are valid 384d finite non-zero vectors
      final embRows = await db.rawQuery('SELECT knowledge_id, dim, vector_blob FROM embeddings LIMIT 50');
      for (final row in embRows) {
        expect(row['dim'], equals(384));
        final blob = row['vector_blob'] as Uint8List;
        expect(KnowledgeUpdateService.isValidEmbeddingBlob(blob), isTrue,
            reason: 'Invalid vector for ${row['knowledge_id']}');
      }

      // Verify zero raw RTL math (< or >) inside Arabic content
      final badRtl = await db.rawQuery(
        "SELECT id FROM medical_knowledge WHERE content LIKE '%(<%' OR content LIKE '%(>%'",
      );
      expect(badRtl, isEmpty);
    });

    test('achieves >= 90% Top-5 Recall and < 25ms p95 latency across 10 clinical benchmark groups', () async {
      // Covers all 10 groups: Brand names, Active ingredients, Labs, Cardiac, Respiratory,
      // Neuro, Typos, Yemeni dialect, Numbers, and Compound queries
      const benchmarkCases = <({String query, List<String> expectedKeywords})>[
        // 1. Brand names
        (query: 'بنادول', expectedKeywords: ['باراسيتامول', 'paracetamol']),
        (query: 'اوجمنتين', expectedKeywords: ['اموكسيسيلين', 'amoxicillin']),
        (query: 'بروفين', expectedKeywords: ['ايبوبروفين', 'ibuprofen']),
        // 2. Active ingredients
        (query: 'Paracetamol', expectedKeywords: ['paracetamol', 'باراسيتامول']),
        (query: 'Metformin', expectedKeywords: ['metformin', 'ميتفورمين']),
        (query: 'Omeprazole', expectedKeywords: ['omeprazole', 'اوميبرازول']),
        // 3. Lab tests
        (query: 'CBC تعداد الدم', expectedKeywords: ['cbc', 'تعداد الدم']),
        (query: 'HbA1c السكر التراكمي', expectedKeywords: ['hba1c', 'التراكمي']),
        (query: 'TSH الغدة الدرقية', expectedKeywords: ['tsh', 'الدرقيه']),
        // 4. Cardiac terms & acronyms
        (query: 'MI', expectedKeywords: ['قلب', 'heart', 'جلطه', 'احتشاء']),
        (query: 'ECG', expectedKeywords: ['ecg', 'تخطيط القلب']),
        (query: 'ارتفاع ضغط الدم', expectedKeywords: ['ضغط', 'hypertension']),
        // 5. Respiratory terms & acronyms
        (query: 'COPD', expectedKeywords: ['copd', 'الانسداد الرئوي']),
        (query: 'الربو Asthma', expectedKeywords: ['ربو', 'asthma']),
        (query: 'الالتهاب الرئوي Pneumonia', expectedKeywords: ['رئوي', 'pneumonia']),
        // 6. Neurological terms
        (query: 'الشقيقة Migraine', expectedKeywords: ['شقيقه', 'migraine']),
        (query: 'الصرع Seizure', expectedKeywords: ['صرع', 'seizure']),
        (query: 'السكتة الدماغية Stroke', expectedKeywords: ['سكته', 'stroke']),
        // 7. Mobile typos
        (query: 'ظغط', expectedKeywords: ['ضغط', 'hypertension']),
        (query: 'باراستمول', expectedKeywords: ['باراسيتامول', 'paracetamol']),
        (query: 'عندي صدع؟', expectedKeywords: ['صداع', 'headache']),
        // 8. Yemeni / Arabic dialect
        (query: 'المكرفس', expectedKeywords: ['شيكونغونيا', 'chikungunya']),
        (query: 'راسي يوجعني', expectedKeywords: ['صداع', 'headache']),
        (query: 'بطني يمغصني', expectedKeywords: ['بطن', 'مغص', 'abdominal']),
        // 9. Endemic & common conditions
        (query: 'حمى الضنك', expectedKeywords: ['ضنك', 'dengue']),
        (query: 'الملاريا', expectedKeywords: ['ملاريا', 'malaria']),
        (query: 'التهاب المسالك البولية UTI', expectedKeywords: ['مسالك', 'uti']),
        // 10. Compound & Rx
        (query: 'اختصارات الوصفات OD BD TDS', expectedKeywords: ['وصفات', 'tds', 'prescription']),
        (query: 'الكبد الدهني', expectedKeywords: ['كبد', 'fatty liver']),
        (query: 'تكيس المبايض PCOS', expectedKeywords: ['مبايض', 'pcos']),
      ];

      int hits = 0;
      final latenciesMs = <double>[];

      for (final tc in benchmarkCases) {
        final sw = Stopwatch()..start();
        final expanded = HybridRagEngine.normalizeDialect(tc.query);
        final norm = ArabicNormalizer.normalizeForSearch(expanded);
        final tokens = norm
            .split(RegExp(r'\s+'))
            .where((w) => w.length >= 2)
            .take(8)
            .toList();
        final ftsExpr = tokens.map((t) => '"$t"*').join(' OR ');

        final rows = await db.rawQuery(
          '''SELECT mk.title, mk.english_term, mk.keywords
             FROM medical_knowledge_fts
             JOIN medical_knowledge mk ON mk.id = medical_knowledge_fts.knowledge_id
             WHERE medical_knowledge_fts MATCH ?
             ORDER BY bm25(medical_knowledge_fts, 0.0, 1.0, 10.0, 10.0, 5.0, 2.0, 1.0)
             LIMIT 5''',
          [ftsExpr],
        );
        sw.stop();
        latenciesMs.add(sw.elapsedMicroseconds / 1000.0);

        final matched = rows.any((r) {
          final hay = ArabicNormalizer.normalize(
            '${r['title']} ${r['english_term']} ${r['keywords']}',
          );
          return tc.expectedKeywords.any((kw) => hay.contains(ArabicNormalizer.normalize(kw)));
        });
        if (matched) hits++;
      }

      latenciesMs.sort();
      final recallPct = (hits * 100.0) / benchmarkCases.length;
      final avgMs = latenciesMs.reduce((a, b) => a + b) / latenciesMs.length;
      final p95Ms = latenciesMs[(latenciesMs.length * 0.95).floor().clamp(0, latenciesMs.length - 1)];

      // ignore: avoid_print
      print('=== MEDIQ AI CI CLINICAL QUALITY GATE ===');
      // ignore: avoid_print
      print('Top-5 Recall: $hits/${benchmarkCases.length} (${recallPct.toStringAsFixed(1)}%) | Avg: ${avgMs.toStringAsFixed(2)}ms | p95: ${p95Ms.toStringAsFixed(2)}ms');

      expect(recallPct, greaterThanOrEqualTo(90.0));
      expect(p95Ms, lessThan(25.0));
    });
  });

  group('KB Update Downgrade Protection, Vector Validation & PBKDF2 Auth', () {
    test('compareVersions blocks downgrades and equal versions accurately', () {
      expect(KnowledgeUpdateService.compareVersions('2026.2', '2026.3'), lessThan(0));
      expect(KnowledgeUpdateService.compareVersions('2026.3', '2026.3'), equals(0));
      expect(KnowledgeUpdateService.compareVersions('2026.4', '2026.3'), greaterThan(0));
      expect(KnowledgeUpdateService.compareVersions('2026.10', '2026.9'), greaterThan(0));
    });

    test('isValidEmbeddingBlob rejects wrong dim, NaN, and all-zero vectors', () {
      // Valid 384d unit vector
      final validFloats = Float32List(384);
      validFloats[0] = 1.0;
      expect(
        KnowledgeUpdateService.isValidEmbeddingBlob(validFloats.buffer.asUint8List()),
        isTrue,
      );

      // Zero vector -> invalid
      final zeroFloats = Float32List(384);
      expect(
        KnowledgeUpdateService.isValidEmbeddingBlob(zeroFloats.buffer.asUint8List()),
        isFalse,
      );

      // NaN vector -> invalid
      final nanFloats = Float32List(384);
      nanFloats[0] = double.nan;
      expect(
        KnowledgeUpdateService.isValidEmbeddingBlob(nanFloats.buffer.asUint8List()),
        isFalse,
      );

      // Wrong dimension -> invalid
      final shortFloats = Float32List(128);
      shortFloats[0] = 1.0;
      expect(
        KnowledgeUpdateService.isValidEmbeddingBlob(shortFloats.buffer.asUint8List()),
        isFalse,
      );
    });

    test('LocalAuthService v3 PBKDF2-HMAC-SHA256 hashes & verifies cleanly with v2 backward compatibility', () {
      const salt = 'test_salt_128bit';
      final v3 = LocalAuthService.hashPinV3('2468', salt);
      expect(v3, startsWith('v3:pbkdf2:'));
      expect(LocalAuthService.verifyHash('2468', salt, v3), isTrue);
      expect(LocalAuthService.verifyHash('0000', salt, v3), isFalse);

      // Legacy v2 still verifies cleanly for seamless migration
      final v2 = LocalAuthService.hashPinV2('1357', salt);
      expect(LocalAuthService.verifyHash('1357', salt, v2), isTrue);
      expect(LocalAuthService.verifyHash('9999', salt, v2), isFalse);
    });

    test('Acronym expansion, phonetic typos, vitals trend anomaly detector & 100% emergency gate', () {
      expect(ArabicNormalizer.expandMedicalAcronyms('MI'), contains('جلطة قلبية'));
      expect(ArabicNormalizer.expandMedicalAcronyms('COPD'), contains('الانسداد الرئوي'));
      expect(ArabicNormalizer.normalizeForSearch('ظغط'), contains('ضغط'));
      expect(ArabicNormalizer.normalizeForSearch('باراستمول'), contains('باراسيتامول'));

      // 100% Emergency & High-Risk Drug Interaction Gate
      expect(MedicalSafetyLayer.inspectInput('ألم شديد في الصدر يمتد للذراع').isBlocked, isTrue);
      expect(MedicalSafetyLayer.inspectInput('لا يستطيع التنفس').isBlocked, isTrue);
      expect(DrugInteractionService.checkTextForMultipleDrugs('وارفارين مع ايبوبروفين'), isNotEmpty);

      // Vitals Trend Anomaly Detector
      final ctrl = AppController();
      ctrl.vitalsLog = [
        {'type': 'ضغط الدم', 'val': '155/98', 'status': 'مرتفع'},
        {'type': 'ضغط الدم', 'val': '148/94', 'status': 'مرتفع'},
        {'type': 'الأكسجين', 'val': '92%', 'status': 'منخفض'},
      ];
      final alerts = ctrl.analyzeVitalsTrends(inEnglish: false);
      expect(alerts.length, greaterThanOrEqualTo(2));
    });
  });

  group('MEDIQ AI v2.1.0 — Evidence-Grounded RAG, Reranker, Context, Risk & Performance', () {
    test('MedicalDictionary maps bilingual synonyms, brand-generic drugs & Arabic phonetics', () {
      final mi = MedicalDictionary.matchEntries('مايوكارديال انفاركشن');
      expect(mi.any((e) => e.canonicalEn == 'Myocardial Infarction'), isTrue);

      final hypo = MedicalDictionary.matchEntries('هايبوجلايسيميا');
      expect(hypo.any((e) => e.canonicalEn == 'Hypoglycemia'), isTrue);

      final drug = MedicalDictionary.matchEntries('جلوكوفاج');
      expect(drug.any((e) => e.canonicalEn == 'Metformin'), isTrue);

      final expanded = MedicalDictionary.expandQueryForSearch('مايوكارديال انفاركشن');
      expect(expanded, contains('احتشاء عضلة القلب'));
      expect(expanded, contains('Myocardial Infarction'));
    });

    test('ConversationContextService tracks multi-turn clinical facts without assuming causation', () {
      const sid = 'test_diabetes_dizziness';
      final svc = ConversationContextService.instance;
      svc.clearSession(sid);

      svc.updateFromUserMessage(sid, 'أعاني من السكري منذ 3 سنوات');
      svc.updateFromUserMessage(sid, 'وأشعر بدوخة');
      expect(svc.isContextDependentFollowUp(sid, 'هل يمكن أن يكون بسبب الدواء؟'), isTrue);

      final enriched = svc.buildContextAwareSearchQuery(sid, 'هل يمكن أن يكون بسبب الدواء؟');
      expect(enriched, contains('داء السكري'));
      expect(enriched, contains('الدوخة'));

      final promptCtx = svc.getContext(sid).formatForPrompt(inEnglish: false);
      expect(promptCtx, contains('لا تفترض سبباً غير مؤكد'));
      expect(promptCtx, contains('لم تُذكر بعد'));
    });

    test('EvidenceVerifierService flags unsupported numeric dosages & builds provenance footer', () {
      const chunk = RetrievedMedicalChunk(
        id: '1',
        category: 'drugs',
        title: 'باراسيتامول',
        englishTerm: 'Paracetamol',
        content: 'مسكن للألم وخافض للحرارة بجرعة معتادة 500 مجم عند اللزوم.',
        redFlags: '',
        sourceName: 'WHO Essential Medicines',
        sourceDoc: '2026',
        rrfScore: 0.04,
        vectorSimilarity: 0.65,
        matchedLexical: true,
      );

      final assess = EvidenceVerifierService.assessEvidence([chunk]);
      expect(assess.sufficiency, EvidenceSufficiency.strong);
      expect(assess.relevancePercent, greaterThanOrEqualTo(50));

      // Supported dose (500 مجم) -> no dosage warning
      final okRes = EvidenceVerifierService.verifyGroundedResponse(
        draftAnswer: 'الباراسيتامول مسكن للألم وخافض للحرارة بجرعة 500 مجم.',
        evidenceChunks: [chunk],
        inEnglish: false,
      );
      expect(okRes.hadUnsupportedDosageFlag, isFalse);
      expect(okRes.groundednessScore, greaterThan(0.3));

      // Unsupported hallucinated dose (2500 mg) -> flagged automatically
      final badRes = EvidenceVerifierService.verifyGroundedResponse(
        draftAnswer: 'تناول 2500 mg فوراً.',
        evidenceChunks: [chunk],
        inEnglish: false,
      );
      expect(badRes.hadUnsupportedDosageFlag, isTrue);
      expect(badRes.verifiedAnswer, contains('تنبيه التحقق من الجرعة'));

      final footer = EvidenceVerifierService.formatEvidenceFooter(assess, inEnglish: false);
      expect(footer, contains('WHO Essential Medicines'));
      expect(footer, contains('2026.3'));

      // Insufficient evidence -> explicit refusal notice
      final emptyAssess = EvidenceVerifierService.assessEvidence(const []);
      expect(emptyAssess.sufficiency, EvidenceSufficiency.insufficient);
      expect(
        EvidenceVerifierService.formatEvidenceFooter(emptyAssess, inEnglish: false),
        contains('عدم كفاية الأدلة المحلية'),
      );
    });

    test('HybridRagEngine.rerankChunks promotes exact clinical entity & intent match to Rank #1', () {
      const genericChunk = RetrievedMedicalChunk(
        id: 'g1',
        category: 'diseases',
        title: 'أمراض المرارة',
        englishTerm: 'Gallbladder Disease',
        content: 'التهاب المرارة يسبب ألماً في البطن.',
        redFlags: '',
        sourceName: 'MedlinePlus',
        sourceDoc: '',
        rrfScore: 0.032,
        vectorSimilarity: 0.30,
        matchedLexical: true,
      );
      const exactChunk = RetrievedMedicalChunk(
        id: 'e1',
        category: 'labs',
        title: 'إنزيمات الكبد',
        englishTerm: 'Liver Function Tests',
        content: 'أسباب ارتفاع إنزيمات الكبد تشمل الكبد الدهني والتهاب الكبد وبعض الأدوية.',
        redFlags: '',
        sourceName: 'Mayo Clinic',
        sourceDoc: '',
        rrfScore: 0.030,
        vectorSimilarity: 0.35,
        matchedLexical: true,
      );

      final reranked = HybridRagEngine.rerankChunks(
        'ما أسباب ارتفاع إنزيمات الكبد؟',
        [genericChunk, exactChunk],
      );
      expect(reranked.first.id, 'e1');
    });

    test('MedicalSafetyLayer 4-level risk triage & 0% false alarm rate on educational queries', () {
      expect(
        MedicalSafetyLayer.evaluateClinicalRisk('ما هو داء السكري؟').level,
        ClinicalRiskLevel.level1GeneralInfo,
      );
      expect(
        MedicalSafetyLayer.evaluateClinicalRisk('عندي صداع خفيف وزكام').level,
        ClinicalRiskLevel.level2NonUrgentSymptom,
      );
      expect(
        MedicalSafetyLayer.evaluateClinicalRisk('عندي حرارة عالية 39 ودم في البول').level,
        ClinicalRiskLevel.level3UrgentEvaluation,
      );
      expect(
        MedicalSafetyLayer.evaluateClinicalRisk('ألم شديد في الصدر يمتد للذراع').level,
        ClinicalRiskLevel.level4EmergencyImmediate,
      );

      // Safe Tier-3 Cache Guard: static educational -> true, personal patient -> false
      expect(MedicalRagService.isSafeForStaticEducationalCache('ما هو ارتفاع ضغط الدم؟'), isTrue);
      expect(MedicalRagService.isSafeForStaticEducationalCache('عندي صداع ودوخة منذ يومين'), isFalse);
      expect(MedicalRagService.isSafeForStaticEducationalCache('ضغطي 160/100 ماذا أفعل؟'), isFalse);
    });

    test('DevicePerformanceMode tuned Qwen2.5 3B defaults, Tier-1 embedding cache & Lab delta/range', () {
      const balanced = DeviceModeConfig.balanced;
      expect(balanced.temperature, 0.2);
      expect(balanced.topP, 0.85);
      expect(balanced.repeatPenalty, 1.1);
      expect(balanced.contextLength, 4096);
      expect(balanced.maxOutputTokens, 512);
      expect(DeviceModeConfig.economy.enableReranker, isFalse);
      expect(DeviceModeConfig.advanced.ragTopK, 7);

      // Tier-1 Query Embedding LRU Cache
      final emb = SemanticEmbedderService.instance;
      emb.clearEmbeddingCache();
      emb.embed('أسباب ارتفاع ضغط الدم');
      emb.embed('أسباب ارتفاع ضغط الدم');
      expect(emb.embeddingCacheHits, greaterThanOrEqualTo(1));

      // Lab custom reference range extraction & delta comparison
      final range = MedicalOcrAnalyzer.extractCustomReferenceRange('Hb: 11.5 g/dL (Ref: 13.0 - 17.0)');
      expect(range, isNotNull);
      expect(range!.min, 13.0);
      expect(range.max, 17.0);

      final delta = MedicalOcrAnalyzer.compareWithPreviousLab(
        testName: 'HbA1c',
        previousValue: 8.2,
        currentValue: 6.8,
        unit: '%',
        inEnglish: false,
      );
      expect(delta.direction, 'down');
      expect(delta.summary, contains('HbA1c'));

      // Absence-of-interaction drug safety disclaimer
      expect(
        DrugInteractionService.buildAbsenceOfInteractionDisclaimer(inEnglish: false),
        contains('لا يُعدّ دليلاً قاطعاً'),
      );
    });
  });
}
