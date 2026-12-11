import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:mediq_ai/services/health_monitoring_service.dart';
import 'package:mediq_ai/services/health_profile_service.dart';
import 'package:mediq_ai/services/hybrid_rag_engine.dart';
import 'package:mediq_ai/services/medical_intent_classifier.dart';
import 'package:mediq_ai/services/medical_knowledge_governance_service.dart';
import 'package:mediq_ai/services/medical_multimodal_analysis_service.dart';
import 'package:mediq_ai/services/medical_quality_evaluation_service.dart';
import 'package:mediq_ai/services/medical_voice_assistant_service.dart';
import 'package:mediq_ai/services/medication_management_service.dart';
import 'package:mediq_ai/services/personal_health_profile_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('MEDIQ AI v2.5.0 — Continuous Quality Evaluation & User Feedback', () {
    test('evaluates answers across 7 dimensions, summarizes by specialty, and logs user feedback', () {
      final svc = MedicalQualityEvaluationService.instance;
      svc.reset();

      const bpChunk = RetrievedMedicalChunk(
        id: 'dis_hypertension',
        category: 'الأمراض',
        title: 'ارتفاع ضغط الدم (Hypertension)',
        englishTerm: 'Hypertension',
        content: 'ارتفاع ضغط الدم يحتاج متابعة منتظمة وتقليل الملح ومراجعة الطبيب.',
        redFlags: '',
        sourceName: 'World Health Organization (WHO)',
        sourceDoc: 'WHO Guidelines',
        rrfScore: 0.035,
        vectorSimilarity: 0.80,
        matchedLexical: true,
      );

      final goodCard = svc.evaluateResponse(
        query: 'كيف أتعامل مع ارتفاع ضغط الدم؟',
        answer: 'ارتفاع ضغط الدم يحتاج إلى متابعة منتظمة، وتقليل الملح، ومراجعة الطبيب لتقييم خطة العلاج.',
        retrievedChunks: const [bpChunk],
        abstained: false,
      );
      expect(goodCard.passed, isTrue);
      expect(goodCard.noContradiction, isTrue);
      expect(goodCard.retrievalRelevant, isTrue);

      // Appropriate abstention when no relevant chunk exists
      final abstainCard = svc.evaluateResponse(
        query: 'ما هو علاج متلازمة زيلويغر النادرة؟',
        answer: '',
        retrievedChunks: const [],
        abstained: true,
      );
      expect(abstainCard.appropriateAbstention, isTrue);

      final summary = svc.summarizeBySpecialty();
      expect(summary[MedicalTopicDomain.hypertension]?.passRatePercent, equals(100.0));

      svc.recordUserFeedback(
        queryId: 'q_101',
        query: 'كيف أتعامل مع ارتفاع ضغط الدم؟',
        isCorrect: false,
        reason: 'إجابة غير دقيقة في اختبار تجريبي',
      );
      expect(svc.getIncorrectFeedbackForReview().length, equals(1));
    });
  });

  group('MEDIQ AI v2.5.0 — PersonalHealthProfileService & Dual Operating Modes', () {
    test('isolates Educational Mode from Health Profile Mode cleanly', () {
      final svc = PersonalHealthProfileService.instance;
      svc.clearProfile();
      svc.updateProfile(
        const ExtendedPersonalHealthProfile(
          baseProfile: SmartHealthProfile(
            age: '45',
            chronicConditions: ['ارتفاع ضغط الدم'],
            drugAllergies: ['بنسلين'],
            currentMeds: 'أملوديبين 5 ملغ',
          ),
          weightKg: 80,
          heightCm: 175,
          pastSurgeries: ['استئصال الزائدة'],
          latestLabSummaries: {'HbA1c': '6.1%'},
          allowUseInChat: true,
        ),
      );

      expect(svc.profile.bmi, closeTo(26.1, 0.2));

      // Educational Mode: must NOT leak personal data into general queries
      svc.setOperatingMode(MediqOperatingMode.educational);
      expect(svc.buildModeAwarePromptContext(inEnglish: false), isEmpty);

      // Health Profile Mode: includes approved personal context
      svc.setOperatingMode(MediqOperatingMode.healthProfile);
      final ctx = svc.buildModeAwarePromptContext(inEnglish: false);
      expect(ctx, contains('ارتفاع ضغط الدم'));
      expect(ctx, contains('بنسلين'));
      expect(ctx, contains('HbA1c'));
    });
  });

  group('MEDIQ AI v2.5.0 — HealthMonitoringService & MedicationManagementService', () {
    test('tracks longitudinal vitals, flags urgent BP, and creates doctor visit summary without diagnosing', () {
      final mon = HealthMonitoringService.instance;
      mon.clearAll();

      mon.recordReading(VitalReadingRecord(
        type: VitalMetricType.bloodPressure,
        primaryValue: 135,
        secondaryValue: 85,
        unit: 'mmHg',
        recordedAt: DateTime(2026, 12, 1),
      ));
      mon.recordReading(VitalReadingRecord(
        type: VitalMetricType.bloodPressure,
        primaryValue: 185,
        secondaryValue: 122,
        unit: 'mmHg',
        recordedAt: DateTime(2026, 12, 11),
      ));

      final report = mon.analyzeTrend(VitalMetricType.bloodPressure);
      expect(report.trend, equals(VitalTrendDirection.rising));
      expect(report.alertLevel, equals(VitalAlertLevel.urgentEmergency));
      expect(report.deltaPrimary, equals(50));

      final visitSummary = mon.generateDoctorVisitSummary(inEnglish: false);
      expect(visitSummary, contains('185/122 mmHg'));
      expect(visitSummary, contains('وليس تشخيصاً طبياً'));
    });

    test('tracks medication adherence, flags allergy/interactions, and blocks LLM dose changes', () {
      final medSvc = MedicationManagementService.instance;
      medSvc.clearAll();

      medSvc.addMedication(const UserMedicationEntry(
        id: 'm1',
        tradeName: 'Augmentin',
        activeIngredient: 'Amoxicillin',
        prescribedDose: '1g twice daily (per physician)',
        scheduleTimes: ['08:00', '20:00'],
      ));
      medSvc.logDose(medicationId: 'm1', scheduledTime: DateTime(2026, 12, 11, 8), taken: true);
      medSvc.logDose(medicationId: 'm1', scheduledTime: DateTime(2026, 12, 11, 20), taken: false);

      expect(medSvc.calculateAdherencePercent(medicationId: 'm1'), equals(50.0));

      final audit = medSvc.auditMedicationSafety(
        profile: const SmartHealthProfile(drugAllergies: ['بنسلين']),
        inEnglish: false,
      );
      expect(audit.allergyWarnings, isNotEmpty);

      final doseGuard = MedicationManagementService.forbidLlmDoseModification(
        draftLlmText: 'يمكنك مضاعفة الجرعة: ضاعف الجرعة إلى 20 ملغ يومياً.',
        inEnglish: false,
      );
      expect(doseGuard.violated, isTrue);
      expect(doseGuard.safeText, contains('تنبيه سلامة الجرعات'));
    });
  });

  group('MEDIQ AI v2.5.0 — Multimodal Safety Boundary, Offline Voice & KB Governance', () {
    test('separates written report OCR from raw X-ray/ECG image diagnosis', () {
      final xray = MedicalMultimodalAnalysisService.analyzeInput(
        modality: MedicalInputModality.rawXrayImage,
      );
      expect(xray.supportedOfflineByTextPipeline, isFalse);
      expect(xray.requiresSpecializedMedicalImagingModel, isTrue);
      expect(xray.guidanceAr, contains('Qwen 2.5 3B'));

      final lab = MedicalMultimodalAnalysisService.analyzeInput(
        modality: MedicalInputModality.labReportText,
        extractedText: 'Lab: Al-Amal Lab\nDate: 2026-12-10\nCreatinine: 1.8 mg/dL (0.7 - 1.3)',
      );
      expect(lab.supportedOfflineByTextPipeline, isTrue);
      expect(lab.structuredReport?.entries, isNotEmpty);
    });

    test('normalizes Yemeni spoken medical Arabic and manages pause/resume playback state', () {
      final norm = MedicalVoiceAssistantService.normalizeSpokenMedicalArabic('ضغطي طالع وراسي يوجعني');
      expect(norm, contains('ارتفاع ضغط الدم'));
      expect(norm, contains('صداع'));

      final voice = MedicalVoiceAssistantService.instance;
      voice.startReading('**ارتفاع ضغط الدم** يتطلب قياس mmHg بانتظام.');
      expect(voice.state, equals(VoicePlaybackState.speaking));
      expect(voice.currentUtterance, contains('ملليمتر زئبق'));

      voice.pauseReading(atCharOffset: 10);
      expect(voice.state, equals(VoicePlaybackState.paused));
      expect(voice.resumeCharOffset, equals(10));

      voice.resumeReading();
      expect(voice.state, equals(VoicePlaybackState.speaking));

      voice.stopReading();
      expect(voice.state, equals(VoicePlaybackState.stopped));
    });

    test('generates real Source Coverage Report from bundled 659-record SQLite KB', () async {
      final dbFile = File('assets/knowledge/mediq_knowledge.db');
      expect(await dbFile.exists(), isTrue);
      final db = await databaseFactoryFfi.openDatabase(
        dbFile.absolute.path,
        options: OpenDatabaseOptions(readOnly: true),
      );
      try {
        final rows = await db.rawQuery('SELECT title, english_term, content FROM medical_knowledge');
        final records = rows
            .map((r) => (
                  title: (r['title'] ?? '').toString(),
                  englishTerm: (r['english_term'] ?? '').toString(),
                  content: (r['content'] ?? '').toString(),
                ))
            .toList();

        final report = MedicalKnowledgeGovernanceService.generateSourceCoverageReport(
          kbRecords: records,
        );
        expect(report.totalRecordsAudited, greaterThanOrEqualTo(659));
        expect(report.activeVerifiedSourcesCount, greaterThanOrEqualTo(5));

        final bpCoverage = report.topicBreakdown
            .firstWhere((t) => t.domain == MedicalTopicDomain.hypertension);
        expect(bpCoverage.recordCount, greaterThanOrEqualTo(3));
      } finally {
        await db.close();
      }
    });
  });
}
