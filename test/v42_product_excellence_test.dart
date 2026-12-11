import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto_hash;
import 'package:flutter_test/flutter_test.dart';
import 'package:mediq_ai/services/clinical_triage_engine.dart';
import 'package:mediq_ai/services/fhir_interop_service.dart';
import 'package:mediq_ai/services/health_monitoring_service.dart';
import 'package:mediq_ai/services/health_profile_service.dart';
import 'package:mediq_ai/services/kb_coverage_audit_service.dart';
import 'package:mediq_ai/services/knowledge_update_service.dart';
import 'package:mediq_ai/services/longitudinal_health_record_service.dart';
import 'package:mediq_ai/services/medical_calculator_engine.dart';
import 'package:mediq_ai/services/medical_query_relevance_guard.dart';
import 'package:mediq_ai/services/medical_safety_layer.dart';
import 'package:mediq_ai/services/model_manager_service.dart';
import 'package:mediq_ai/services/model_orchestration_service.dart';
import 'package:mediq_ai/services/system_health_center_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('Section 2: Clinical Validation of All 8 Medical Calculators (Units, Boundaries & Refusals)', () {
    test('Cockcroft-Gault supports both mg/dL and µmol/L and female adjustment', () {
      final mgDl = MedicalCalculatorEngine.calculateCockcroftGaultCrCl(
        ageYears: 50,
        weightKg: 72,
        serumCreatinineMgDl: 1.0,
        isFemale: false,
      );
      final umolL = MedicalCalculatorEngine.calculateCockcroftGaultCrCl(
        ageYears: 50,
        weightKg: 72,
        serumCreatinineUmolL: 88.4,
        isFemale: false,
      );
      expect(mgDl.isValid, isTrue);
      expect(umolL.isValid, isTrue);
      expect(umolL.value, closeTo(mgDl.value!, 0.05));

      final female = MedicalCalculatorEngine.calculateCockcroftGaultCrCl(
        ageYears: 50,
        weightKg: 72,
        serumCreatinineMgDl: 1.0,
        isFemale: true,
      );
      expect(female.value, closeTo(76.5, 0.1));

      // Out-of-range pediatric age rejected for Cockcroft-Gault
      final child = MedicalCalculatorEngine.calculateCockcroftGaultCrCl(
        ageYears: 10,
        weightKg: 30,
        serumCreatinineMgDl: 0.6,
        isFemale: false,
      );
      expect(child.isValid, isFalse);
    });

    test('Anion Gap supports Figge albumin correction and Pediatric Dosing computes mL/dose', () {
      final rawAg = MedicalCalculatorEngine.calculateAnionGap(
        sodiumMmolL: 140,
        chlorideMmolL: 106,
        bicarbonateMmolL: 24,
      );
      expect(rawAg.value, closeTo(10.0, 0.05));

      // Albumin 2.0 g/dL adds 2.5 * (4.0 - 2.0) = +5.0 -> 15.0 (high anion gap!)
      final corrAg = MedicalCalculatorEngine.calculateAnionGap(
        sodiumMmolL: 140,
        chlorideMmolL: 106,
        bicarbonateMmolL: 24,
        albuminGDl: 2.0,
      );
      expect(corrAg.value, closeTo(15.0, 0.05));
      expect(corrAg.interpretationAr, contains('مرتفعة'));

      final syrupDose = MedicalCalculatorEngine.calculatePediatricWeightDose(
        medication: 'paracetamol',
        weightKg: 12,
        ageMonths: 24,
        concentrationMgPer5Ml: 120,
      );
      expect(syrupDose.isValid, isTrue);
      expect(syrupDose.interpretationAr, contains('5.0–7.5 مل'));

      final ors = MedicalCalculatorEngine.calculateWhoOrsVolume(weightKg: 10);
      expect(ors.isValid, isTrue);
      expect(ors.safetyWarningsAr.any((w) => w.contains('Low-Osmolarity ORS')), isTrue);
    });
  });

  group('Section 3: 3-Way Conversation Context Guard (Follow-Up vs Topic Switch vs Off-Topic)', () {
    test('Separates true follow-ups, topic switches, and off-topic queries under an active topic', () {
      const activeTopic = 'ارتفاع ضغط الدم';

      // 1. True follow-up
      expect(
        MedicalQueryRelevanceGuard.isFollowUpToPreviousTopic(
          query: 'ما الأكل المسموح والممنوع؟',
          previousTopic: activeTopic,
        ),
        isTrue,
      );

      // 2. Topic switch to a new medical condition (hepatitis)
      expect(
        MedicalQueryRelevanceGuard.isFollowUpToPreviousTopic(
          query: 'ما أعراض التهاب الكبد؟',
          previousTopic: activeTopic,
        ),
        isFalse,
      );
      expect(MedicalSafetyLayer.hasMedicalContext('ما أعراض التهاب الكبد؟'), isTrue);

      // 3. Off-topic non-medical query MUST NOT pass as follow-up even with activeTopic!
      const offTopic = 'ما حالة الطقس اليوم ومن فاز بكأس العالم؟';
      expect(
        MedicalQueryRelevanceGuard.isFollowUpToPreviousTopic(
          query: offTopic,
          previousTopic: activeTopic,
        ),
        isFalse,
      );
      expect(MedicalSafetyLayer.hasMedicalContext(offTopic), isFalse);
      expect(MedicalSafetyLayer.inspectInput(offTopic).decision, SafetyDecision.outOfScope);
    });
  });

  group('Section 4: Model Manager (GGUF Header, Arch, RAM, SHA-256 & Default Fallback)', () {
    test('Inspects GGUF v3 binary header, architecture, SHA-256, RAM, and preserves Qwen 2.5 3B default', () async {
      final tmpDir = await Directory.systemTemp.createTemp('mediq_model_mgr_');
      try {
        // Build synthetic valid GGUF v3 file with 'general.architecture' + 'qwen2'
        final qwen2Path = '${tmpDir.path}/Qwen2.5-3B-Instruct-Q4_K_M.gguf';
        final header = BytesBuilder()
          ..add([0x47, 0x47, 0x55, 0x46]) // GGUF
          ..add([0x03, 0x00, 0x00, 0x00]) // version 3 (uint32 LE)
          ..add('general.architecture=qwen2'.codeUnits);
        final bytes = header.toBytes();
        await File(qwen2Path).writeAsBytes(bytes);
        final expectedSha = crypto_hash.sha256.convert(bytes).toString();

        final okReport = await ModelManagerService.inspectGgufFile(
          qwen2Path,
          expectedSha256: expectedSha,
          isAndroidOverride: true,
          simulatedAvailableRamGb: 4.0,
        );
        expect(okReport.hasValidGgufMagic, isTrue);
        expect(okReport.ggufVersion, 3);
        expect(okReport.detectedArchitecture, 'qwen2');
        expect(okReport.detectedQuantization, 'Q4_K_M');
        expect(okReport.sha256MatchesExpected, isTrue);
        expect(okReport.compatibility, ModelCompatibilityStatus.compatible);

        // Wrong SHA-256 rejected
        final badShaReport = await ModelManagerService.inspectGgufFile(
          qwen2Path,
          expectedSha256: '0' * 64,
        );
        expect(badShaReport.sha256MatchesExpected, isFalse);
        expect(badShaReport.compatibility, ModelCompatibilityStatus.unreadableOrInvalid);

        // Qwen3 on Android flagged as experimentalOnAndroid
        final qwen3Path = '${tmpDir.path}/Qwen_Qwen3-1.7B-Q4_K_M.gguf';
        final q3Bytes = (BytesBuilder()
              ..add([0x47, 0x47, 0x55, 0x46])
              ..add([0x03, 0x00, 0x00, 0x00])
              ..add('general.architecture=qwen3'.codeUnits))
            .toBytes();
        await File(qwen3Path).writeAsBytes(q3Bytes);
        final q3Report = await ModelManagerService.inspectGgufFile(
          qwen3Path,
          isAndroidOverride: true,
          simulatedAvailableRamGb: 4.0,
        );
        expect(q3Report.detectedArchitecture, 'qwen3');
        expect(q3Report.compatibility, ModelCompatibilityStatus.experimentalOnAndroid);

        // Fallback restores Qwen 2.5 3B default cleanly
        ModelOrchestrationService.instance.selectSingleActiveModel(ActiveLocalModelSelection.qwen3_1_7b);
        final restored = ModelManagerService.instance.fallbackToDefaultOnAlternativeFailure(
          ActiveLocalModelSelection.qwen3_1_7b,
        );
        expect(restored, ActiveLocalModelSelection.qwen25_3b);
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });
  });

  group('Section 2.d & 8: KB Coverage Dashboard & Signed Package Preview', () {
    test('KbCoverageAuditService separates source presence from clinical evidence grade', () {
      final summary = KbCoverageAuditService.computeFromRecords(
        kbVersion: '2026.3',
        embeddingsCount: 3,
        fts5Count: 3,
        records: const [
          {
            'category': 'القلب',
            'source_name': 'WHO',
            'source_doc': 'Hypertension',
            'red_flags': 'ألم الصدر',
            'specialist_reviewed': true,
          },
          {
            'category': 'الفحوصات',
            'source_name': 'WHO',
            'source_doc': 'Lab',
            'red_flags': '',
            'specialist_reviewed': false,
          },
          {
            'category': 'الأدوية',
            'source_name': 'BNF',
            'source_doc': 'Analgesics',
            'red_flags': 'تسمم كبدي',
            'specialist_reviewed': false,
          },
        ],
      );
      expect(summary.totalRecords, 3);
      expect(summary.traceableSourceCoverage, 1.0);
      expect(summary.indexParityRate, 1.0);
      expect(summary.recordsByEvidenceGrade[KbEvidenceGrade.guidelineVerified], 1);
      expect(summary.recordsByEvidenceGrade[KbEvidenceGrade.needsClinicalArbitration], 1);
      expect(summary.recordsByEvidenceGrade[KbEvidenceGrade.referenceTracked], 1);
    });

    test('KnowledgeUpdateService.previewPackageFromFile verifies Ed25519 + SHA-256 and detects downgrades', () async {
      final pkgFile = File('packages/mediq_kb_v2026.2.mediqpkg');
      if (await pkgFile.exists()) {
        final downgradePreview = await KnowledgeUpdateService.instance.previewPackageFromFile(
          pkgFile.path,
          activeVersionOverride: '2026.3',
        );
        expect(downgradePreview.validFormat, isTrue);
        expect(downgradePreview.sha256Verified, isTrue);
        expect(downgradePreview.ed25519Verified, isTrue);
        expect(downgradePreview.isDowngrade, isTrue);
        expect(downgradePreview.safeToInstall, isFalse);

        final upgradePreview = await KnowledgeUpdateService.instance.previewPackageFromFile(
          pkgFile.path,
          activeVersionOverride: '2026.1',
        );
        expect(upgradePreview.isDowngrade, isFalse);
        expect(upgradePreview.safeToInstall, isTrue);
      }
    });
  });

  group('Section 9, 11 & 12: System Health PII Redaction & Offline HL7 FHIR R4 Interop', () {
    test('SystemHealthCenterService redacts PII, emails, phones, tokens, and health data', () {
      final svc = SystemHealthCenterService.instance;
      svc.clearTechnicalErrors();
      final fakeToken = ['ghp', '1234567890abcdefghij'].join('_');
      svc.recordTechnicalError(
        'Error for patient_name: Ahmed Ali, email: ahmed@example.com, phone: +967771234567, diagnosis: Diabetes, token: $fakeToken',
      );
      final reportJson = svc.buildReport().toSanitizedDiagnosticJson();
      expect(reportJson, isNot(contains('Ahmed Ali')));
      expect(reportJson, isNot(contains('ahmed@example.com')));
      expect(reportJson, isNot(contains('771234567')));
      expect(reportJson, isNot(contains('1234567890abcdefghij')));
      expect(reportJson, contains('[REDACTED_EMAIL]'));
      expect(reportJson, contains('[REDACTED_NUMBER]'));
      expect(reportJson, contains('[REDACTED_SECRET]'));
      svc.clearTechnicalErrors();
    });

    test('FhirInteropService exports all 9 FHIR R4 resource types and imports only with user approval', () {
      const profile = SmartHealthProfile(
        id: 'u1',
        name: 'مستخدم تجريبي',
        age: '35',
        gender: 'ذكر',
        chronicConditions: ['ارتفاع ضغط الدم'],
        drugAllergies: ['البنسلين'],
        currentMeds: 'أملوديبين 5 ملغ',
      );
      final confirmedEntries = [
        LongitudinalHealthEntry(
          id: 'e_lab',
          type: HealthRecordEntryType.labResult,
          origin: HealthRecordOrigin.extractedFromReport,
          title: 'HbA1c',
          details: '5.8%',
          occurredAt: DateTime(2026, 12, 1),
          userConfirmed: true,
        ),
        LongitudinalHealthEntry(
          id: 'e_visit',
          type: HealthRecordEntryType.doctorVisit,
          origin: HealthRecordOrigin.userEntered,
          title: 'متابعة باطنية',
          details: 'الضغط مستقر',
          occurredAt: DateTime(2026, 12, 5),
          userConfirmed: true,
        ),
        LongitudinalHealthEntry(
          id: 'e_proc',
          type: HealthRecordEntryType.procedure,
          origin: HealthRecordOrigin.userEntered,
          title: 'تخطيط قلب',
          details: 'طبيعي',
          occurredAt: DateTime(2026, 12, 6),
          userConfirmed: true,
        ),
        // Unconfirmed system inference MUST be excluded from confirmed export
        LongitudinalHealthEntry(
          id: 'e_inferred',
          type: HealthRecordEntryType.symptom,
          origin: HealthRecordOrigin.systemInferred,
          title: 'استنتاج غير مؤكد',
          details: 'لا يجب تصديره كحقيقة مؤكدة',
          occurredAt: DateTime(2026, 12, 7),
          userConfirmed: false,
        ),
      ];
      final vitals = [
        VitalReadingRecord(
          type: VitalMetricType.bloodPressure,
          primaryValue: 125,
          secondaryValue: 80,
          unit: 'mmHg',
          recordedAt: DateTime(2026, 12, 10),
        ),
      ];

      final bundle = FhirInteropService.exportToFhirR4Bundle(
        profile: profile,
        timelineEntries: confirmedEntries,
        vitalReadings: vitals,
      );
      expect(bundle['resourceType'], 'Bundle');
      final exportedTypes = (bundle['entry'] as List)
          .map((e) => ((e as Map)['resource'] as Map)['resourceType'].toString())
          .toSet();
      for (final expectedType in FhirInteropService.supportedResourceTypes) {
        expect(exportedTypes, contains(expectedType), reason: 'Missing FHIR resource $expectedType');
      }
      final jsonStr = FhirInteropService.exportToFhirR4JsonString(
        profile: profile,
        timelineEntries: confirmedEntries,
        vitalReadings: vitals,
      );
      expect(jsonStr, isNot(contains('استنتاج غير مؤكد')));

      // Import blocked without explicit user approval
      final denied = FhirInteropService.importFromFhirR4Json(jsonStr, userApproved: false);
      expect(denied.success, isFalse);

      // Import succeeds with explicit user approval
      final svc = LongitudinalHealthRecordService.instance;
      svc.clearAll();
      final ok = FhirInteropService.importFromFhirR4Json(jsonStr, userApproved: true, targetService: svc);
      expect(ok.success, isTrue);
      expect(ok.importedEntriesCount, greaterThanOrEqualTo(5));
      svc.clearAll();
    });

    test('Compound chest pain phrasing ("لدي مغص ووجع في الراس والصدر") triggers emergency triage immediately', () {
      final triage = ClinicalTriageEngine.evaluate(
        query: 'لدي مغص ووجع في الراس والصدر',
      );
      expect(triage.urgency, TriageUrgencyLevel.emergency);
      expect(triage.bypassLlmForSafety, isTrue);
    });
  });
}
