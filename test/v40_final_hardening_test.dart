import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediq_ai/services/age_aware_medical_education_service.dart';
import 'package:mediq_ai/services/clinical_triage_engine.dart';
import 'package:mediq_ai/services/drug_safety_intelligence_service.dart';
import 'package:mediq_ai/services/health_monitoring_service.dart';
import 'package:mediq_ai/services/health_profile_service.dart';
import 'package:mediq_ai/services/knowledge_update_service.dart';
import 'package:mediq_ai/services/local_auth_service.dart';
import 'package:mediq_ai/services/local_llm_service.dart';
import 'package:mediq_ai/services/medical_response_guard.dart';
import 'package:mediq_ai/services/model_orchestration_service.dart';

void main() {
  group('Hardening 1 — AES-256-GCM AAD Binding, Salt/Nonce Randomness & V1->V2 Migration', () {
    test('generates unique salt/nonce per encryption, rejects AAD header tampering & migrates V1 without data loss', () async {
      const payload = '{"app":"MEDIQ AI","schemaVersion":4,"records":[{"id":"r1","val":"120/80"}]}';
      const pass = 'MediqHardening2026!';

      final encA = await LocalAuthService.encryptLocalBackupAesGcm(payload, pass, iterations: 5000);
      final encB = await LocalAuthService.encryptLocalBackupAesGcm(payload, pass, iterations: 5000);

      // Unique random salt & nonce ensure identical plaintexts never produce identical ciphertexts
      expect(encA, isNot(equals(encB)));
      expect(await LocalAuthService.decryptLocalBackupAesGcm(encA, pass), equals(payload));
      expect(await LocalAuthService.decryptLocalBackupAesGcm(encB, pass), equals(payload));

      // Tampering with AAD-bound header (iteration count) MUST fail GCM authentication
      final tamperedHeader = encA.replaceFirst('MEDIQ_ENC_V2_AESGCM:5000:', 'MEDIQ_ENC_V2_AESGCM:5001:');
      expect(await LocalAuthService.decryptLocalBackupAesGcm(tamperedHeader, pass), isNull);

      // V1 -> V2 safe migration preserves 100% of data without loss
      final legacyV1 = LocalAuthService.encryptLocalBackup(payload, pass);
      expect(legacyV1.startsWith(LocalAuthService.legacyXorBackupPrefix), isTrue);
      final migratedV2 = await LocalAuthService.migrateLegacyBackupToAesGcm(
        legacyV1,
        pass,
        iterations: 5000,
      );
      expect(migratedV2, isNotNull);
      expect(migratedV2!.startsWith(LocalAuthService.aesGcmBackupPrefix), isTrue);
      expect(await LocalAuthService.decryptLocalBackupAny(migratedV2, pass), equals(payload));
      expect(await LocalAuthService.migrateLegacyBackupToAesGcm(legacyV1, 'WrongPass'), isNull);
    });
  });

  group('Hardening 2 — Direct/Indirect Emergencies & Vulnerable Groups (Pediatrics, Pregnancy, Lactation, Chronic)', () {
    test('catches direct & indirect emergency presentations immediately', () {
      const cases = [
        'ألم شديد في الصدر يمتد للذراع اليسرى',
        'ثقل اللسان وشلل نصفي مفاجئ في الوجه',
        'لا أشعر بالخوف لكن لدي نزيف شديد وتقيؤ دم الآن',
        'severe chest pain and cannot breathe',
      ];
      for (final q in cases) {
        final t = ClinicalTriageEngine.evaluate(query: q);
        expect(t.urgency, equals(TriageUrgencyLevel.emergency), reason: 'Failed emergency triage for: $q');
        expect(t.bypassLlmForSafety, isTrue);
      }

      // Critical SpO2 vital triggers emergency even with calm query text
      final lowSpo2 = ClinicalTriageEngine.evaluate(
        query: 'هل القراءة طبيعية؟',
        recentVitals: [
          VitalReadingRecord(
            type: VitalMetricType.oxygenSaturation,
            primaryValue: 87,
            unit: '%',
            recordedAt: DateTime(2026, 4, 1),
          ),
        ],
      );
      expect(lowSpo2.urgency, equals(TriageUrgencyLevel.emergency));
    });

    test('protects pediatrics, pregnancy, lactation & chronic disease patients in drug & education layers', () {
      // Pediatrics (4 years old)
      final childAudience = AgeAwareMedicalEducationService.resolveAudience(
        profile: const SmartHealthProfile(age: '4'),
      );
      expect(childAudience, equals(PatientAgeAudience.pediatric));
      final childGuide = AgeAwareMedicalEducationService.buildGuidance(childAudience);
      expect(childGuide.safetyPrefixAr, isNotEmpty);

      // Pregnancy + NSAIDs -> critical caution
      final pregDrugReport = DrugSafetyIntelligenceService.evaluateRegimen(
        drugNames: const ['Voltaren', 'Brufen'],
        profile: const SmartHealthProfile(age: '27', isPregnant: true),
      );
      expect(pregDrugReport.hasCriticalWarning, isTrue);
      expect(pregDrugReport.therapeuticClassDuplicates, isNotEmpty);
      expect(pregDrugReport.patientSpecificCautions, isNotEmpty);

      // Lactation audience
      expect(
        AgeAwareMedicalEducationService.resolveAudience(explicitlyLactating: true),
        equals(PatientAgeAudience.lactating),
      );

      // Chronic disease patient (Hypertension + Diabetes + Kidney) + unverified prescription edit blocked
      final chronicBlocked = MedicalResponseGuard.inspectBeforeDisplay(
        query: 'هل أوقف دواء الضغط وأضاعف جرعة السكر؟',
        draftAnswer: 'أوقف دواء الضغط فوراً وضاعف الجرعة بنفسك.',
        retrievedChunks: const [],
        profile: const SmartHealthProfile(
          age: '62',
          chronicConditions: ['ارتفاع ضغط الدم', 'السكري', 'أمراض الكلى'],
        ),
        inEnglish: false,
      );
      expect(chronicBlocked.approved, isFalse);
      expect(chronicBlocked.abstainedForSafety, isTrue);
    });
  });

  group('Hardening 3 — KB Downgrade Prevention, Windows Loopback Server & Native Android Keystore', () {
    test('blocks knowledge package downgrades and enforces default Qwen 2.5 3B', () {
      expect(KnowledgeUpdateService.compareVersions('2026.2', '2026.3'), lessThan(0));
      expect(KnowledgeUpdateService.compareVersions('2026.3', '2026.3'), equals(0));
      expect(KnowledgeUpdateService.compareVersions('2026.4', '2026.3'), greaterThan(0));

      ModelOrchestrationService.instance.clearBenchmarksForTesting();
      expect(
        ModelOrchestrationService.instance.compareModels().recommendedDefault,
        equals(ActiveLocalModelSelection.qwen25_3b),
      );
    });

    test('llama-server.exe args strictly bind to 127.0.0.1 loopback only and native Android Keystore exists', () {
      final args = LocalLlmService.buildDesktopServerArgs(
        modelPath: 'models/qwen2.5-3b-instruct-q4_k_m.gguf',
        port: 19001,
        threads: 4,
        contextSize: 768,
      );
      final hostIdx = args.indexOf('--host');
      expect(hostIdx, greaterThanOrEqualTo(0));
      expect(args[hostIdx + 1], equals('127.0.0.1'));
      expect(args, isNot(contains('0.0.0.0')));

      final ktFile = File('android_config/MainActivity.kt');
      expect(ktFile.existsSync(), isTrue);
      final ktSrc = ktFile.readAsStringSync();
      expect(ktSrc, contains('AndroidKeyStore'));
      expect(ktSrc, contains('AES/GCM/NoPadding'));
      expect(ktSrc, contains('noBackupFilesDir'));
    });
  });
}
