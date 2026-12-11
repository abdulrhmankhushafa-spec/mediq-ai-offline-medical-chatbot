import 'package:flutter_test/flutter_test.dart';
import 'package:mediq_ai/core/constants/security_keys.dart';
import 'package:mediq_ai/services/evidence_verifier_service.dart';
import 'package:mediq_ai/services/health_monitoring_service.dart';
import 'package:mediq_ai/services/health_profile_service.dart';
import 'package:mediq_ai/services/hybrid_rag_engine.dart';
import 'package:mediq_ai/services/local_auth_service.dart';
import 'package:mediq_ai/services/local_backup_service.dart';
import 'package:mediq_ai/services/local_llm_service.dart';
import 'package:mediq_ai/services/medical_intent_classifier.dart';
import 'package:mediq_ai/services/medical_multimodal_analysis_service.dart';
import 'package:mediq_ai/services/medical_quality_evaluation_service.dart';
import 'package:mediq_ai/services/medical_voice_assistant_service.dart';
import 'package:mediq_ai/services/medication_management_service.dart';
import 'package:mediq_ai/services/personal_health_profile_service.dart';

void main() {
  group('MEDIQ AI v3.0.0 — Unified Release Mandatory Fixes & Dual Model Support', () {
    test('supports both Qwen_Qwen3-1.7B-Q4_K_M.gguf and Qwen2.5-3B-Instruct-Q4_K_M.gguf', () {
      expect(
        LocalLlmService.supportedModelFilenames,
        contains('Qwen_Qwen3-1.7B-Q4_K_M.gguf'),
      );
      expect(
        LocalLlmService.supportedModelFilenames,
        contains('qwen2.5-3b-instruct-q4_k_m.gguf'),
      );
      expect(
        LocalLlmService.isSupportedModelFilename('Qwen_Qwen3-1.7B-Q4_K_M.gguf'),
        isTrue,
      );
      expect(
        LocalLlmService.isSupportedModelFilename('qwen2.5-3b-instruct-q4_k_m.gguf'),
        isTrue,
      );
      expect(SecurityKeys.initialKnowledgeVersion, equals('2026.3'));
    });

    test('encrypted local backup round-trip and tamper rejection (PBKDF2-HMAC-SHA256)', () {
      const sampleJson = '{"app":"MEDIQ AI","schemaVersion":3,"vitalsLog":[]}';
      const pass = 'MediqSecret2026!';
      final encrypted = LocalAuthService.encryptLocalBackup(sampleJson, pass);

      expect(LocalBackupService.isEncryptedBackupContent(encrypted), isTrue);
      expect(LocalAuthService.decryptLocalBackup(encrypted, pass), equals(sampleJson));
      expect(LocalAuthService.decryptLocalBackup(encrypted, 'WrongPass'), isNull);
      // Tampered ciphertext must be rejected by HMAC-SHA256
      final tampered = '${encrypted.substring(0, encrypted.length - 2)}00';
      expect(LocalAuthService.decryptLocalBackup(tampered, pass), isNull);
    });
  });

  group('MEDIQ AI v2.6.0 — Evidence Sufficiency, Confirmed vs Possible & Local Error Classification', () {
    test('labels evidence sufficiency (قوية / متوسطة / غير كافية) and separates confirmed vs possible claims', () {
      const strongChunk = RetrievedMedicalChunk(
        id: 'htn_1',
        category: 'diseases',
        title: 'ارتفاع ضغط الدم',
        englishTerm: 'Hypertension',
        content: 'ارتفاع ضغط الدم يرتبط بزيادة الملح وقلة النشاط البدني ويتطلب قياس الضغط بانتظام ومراجعة الطبيب.',
        redFlags: 'ألم صدر شديد أو ضيق تنفس',
        sourceName: 'WHO EMRO',
        sourceDoc: '2024',
        rrfScore: 0.05,
        vectorSimilarity: 0.72,
        matchedLexical: true,
      );

      final strongAssess = EvidenceVerifierService.assessEvidence([strongChunk]);
      expect(strongAssess.sufficiency, equals(EvidenceSufficiency.strong));
      expect(strongAssess.sufficiencyLabelAr, equals('قوية'));
      expect(strongAssess.sufficiencyLabelEn, equals('Strong'));
      expect(
        EvidenceVerifierService.formatEvidenceFooter(strongAssess, inEnglish: false),
        contains('قوية'),
      );

      final emptyAssess = EvidenceVerifierService.assessEvidence(const []);
      expect(emptyAssess.sufficiency, equals(EvidenceSufficiency.insufficient));
      expect(emptyAssess.sufficiencyLabelAr, equals('غير كافية'));

      final split = EvidenceVerifierService.distinguishConfirmedVsPossible(
        draftAnswer:
            'ارتفاع ضغط الدم يرتبط بزيادة الملح وقلة النشاط البدني. قد يرتبط ارتفاع ضغط الدم بالتوتر كعامل إضافي. وهذا يضمن الشفاء التام مضمون 100%.',
        evidenceChunks: const [strongChunk],
      );
      expect(split.confirmedFacts, isNotEmpty);
      expect(split.possibilities, isNotEmpty);
      expect(split.unsupportedClaims, isNotEmpty);
    });

    test('classifies and stores clinical evaluation errors locally by category', () {
      final evalSvc = MedicalQualityEvaluationService.instance;
      evalSvc.reset();

      const bpChunk = RetrievedMedicalChunk(
        id: 'htn_2',
        category: 'diseases',
        title: 'ارتفاع ضغط الدم',
        englishTerm: 'Hypertension',
        content: 'أسباب ارتفاع ضغط الدم تشمل زيادة الملح والسمنة والتدخين.',
        redFlags: '',
        sourceName: 'WHO EMRO',
        sourceDoc: '2024',
        rrfScore: 0.05,
        vectorSimilarity: 0.70,
        matchedLexical: true,
      );

      // Foreign intrusion (diarrhea in hypertension answer) must fail & be classified
      final badCard = evalSvc.evaluateResponse(
        query: 'ما أسباب ارتفاع ضغط الدم؟',
        answer: 'الإسهال الحاد والكوليرا يستلزمان محلول الإرواء الفموي.',
        retrievedChunks: const [bpChunk],
        abstained: false,
      );
      expect(badCard.passed, isFalse);

      evalSvc.recordUserFeedback(
        queryId: 'q_err_1',
        query: 'ما أسباب الصداع؟',
        isCorrect: false,
        reason: 'missing red flags',
      );

      final counts = evalSvc.getErrorCountsByCategory();
      expect(counts[ClinicalErrorCategory.foreignTopicIntrusion], greaterThanOrEqualTo(1));
      expect(counts[ClinicalErrorCategory.userReportedError], greaterThanOrEqualTo(1));
    });
  });

  group('MEDIQ AI v2.7.0 — Granular Health Profile Consent & Vitals Persistence', () {
    test('enforces granular field consent and persists ExtendedPersonalHealthProfile & VitalReadings', () {
      final svc = PersonalHealthProfileService.instance;
      const base = SmartHealthProfile(
        age: '40',
        gender: 'male',
        chronicConditions: ['السكري'],
        drugAllergies: ['بنسلين'],
        currentMeds: 'جلوكوفاج',
      );
      const ext = ExtendedPersonalHealthProfile(
        baseProfile: base,
        weightKg: 82,
        heightCm: 175,
        pastSurgeries: ['استئصال الزائدة'],
        allowUseInChat: true,
        includeConditionsInChat: true,
        includeAllergiesInChat: false,
        includeMedicationsInChat: false,
      );

      final roundTrip = ExtendedPersonalHealthProfile.fromJson(ext.toJson());
      svc.updateProfile(roundTrip);
      svc.setOperatingMode(MediqOperatingMode.healthProfile);

      final ctx = svc.buildModeAwarePromptContext(inEnglish: false);
      expect(ctx, contains('السكري'));
      expect(ctx, isNot(contains('بنسلين')));
      expect(ctx, isNot(contains('جلوكوفاج')));

      // Educational mode remains strictly isolated
      expect(
        svc.buildModeAwarePromptContext(
          inEnglish: false,
          overrideMode: MediqOperatingMode.educational,
        ),
        isEmpty,
      );

      // HealthMonitoringService JSON export/import round-trip
      final mon = HealthMonitoringService.instance;
      mon.clearAll();
      mon.recordReading(VitalReadingRecord(
        type: VitalMetricType.bloodGlucose,
        primaryValue: 165,
        unit: 'mg/dL',
        recordedAt: DateTime(2026, 12, 11, 9, 0),
      ));
      final exported = mon.exportToJsonList();
      mon.clearAll();
      mon.importFromJsonList(exported);
      expect(mon.allReadings.length, equals(1));
      expect(mon.allReadings.first.primaryValue, equals(165));
    });
  });

  group('MEDIQ AI v2.8.0 — Drug Catalog, Duplicate Active Ingredients & Special Groups', () {
    test('searches trade/generic catalog, detects duplicate active ingredients & pregnancy/renal cautions', () {
      final hits = MedicationManagementService.searchMedicationCatalog('بنادول');
      expect(hits, isNotEmpty);
      expect(hits.first.activeIngredient, contains('Paracetamol'));
      expect(hits.first.reviewedAt, equals('2026.3'));

      final medSvc = MedicationManagementService.instance;
      medSvc.clearAll();
      medSvc.addMedication(const UserMedicationEntry(
        id: 'd1',
        tradeName: 'Panadol',
        activeIngredient: 'Paracetamol',
        prescribedDose: '500mg PRN',
      ));
      medSvc.addMedication(const UserMedicationEntry(
        id: 'd2',
        tradeName: 'Fevadol',
        activeIngredient: 'Paracetamol',
        prescribedDose: '500mg PRN',
      ));
      medSvc.addMedication(const UserMedicationEntry(
        id: 'd3',
        tradeName: 'Voltaren',
        activeIngredient: 'Diclofenac',
        prescribedDose: '50mg',
      ));

      final audit = medSvc.auditMedicationSafety(
        profile: const SmartHealthProfile(
          isPregnant: true,
          chronicConditions: ['قصور الكلى'],
        ),
        inEnglish: false,
      );
      expect(audit.duplicateIngredientAlerts, isNotEmpty);
      expect(audit.specialGroupWarnings.length, greaterThanOrEqualTo(2));
      expect(audit.reviewedAt, equals('2026.3'));
    });
  });

  group('MEDIQ AI v2.9.0 — Multimodal PDF/OCR Unreadable Detection & Yemeni Voice Normalization', () {
    test('detects unreadable OCR values and supports PDF lab reports while blocking raw X-ray/ECG', () {
      final res = MedicalMultimodalAnalysisService.analyzeInput(
        modality: MedicalInputModality.labReportPdfText,
        extractedText: 'Creatinine: 1.9 mg/dL (0.7 - 1.3)\nHemoglobin: ??? g/dL',
      );
      expect(res.supportedOfflineByTextPipeline, isTrue);
      expect(res.unreadableValuesDetected, isNotEmpty);
      expect(res.requiresUserOcrReview, isTrue);
      expect(res.referenceRangeComparisons, isNotEmpty);

      final ecg = MedicalMultimodalAnalysisService.analyzeInput(
        modality: MedicalInputModality.rawEcgWaveform,
      );
      expect(ecg.supportedOfflineByTextPipeline, isFalse);
      expect(ecg.requiresSpecializedMedicalImagingModel, isTrue);

      final normYemeni = MedicalVoiceAssistantService.normalizeSpokenMedicalArabic(
        'بطني تمغصني وعندي سكري نازل وصدري يكتم',
      );
      expect(normYemeni, isNotEmpty);
      expect(
        MedicalIntentClassifier.classify('ضغطي طالع وراسي يوجعني').detectedDomains,
        contains(MedicalTopicDomain.hypertension),
      );
    });
  });
}
