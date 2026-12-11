import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../controllers/app_controller.dart';
import 'health_monitoring_service.dart';
import 'health_profile_service.dart';
import 'lab_trend_service.dart';
import 'local_auth_service.dart';
import 'longitudinal_health_record_service.dart';
import 'medication_management_service.dart';
import 'offline_security_privacy_service.dart';
import 'personal_health_profile_service.dart';

/// خدمة النسخ الاحتياطي المشفر والاستعادة المحلية 100% (بدون إنترنت أو خوادم سحابية — MEDIQ AI v4.0.0)
/// - تحفظ: الملف الصحي الموسع + السجل الصحي الزمني الكامل + القياسات الحيوية + الأدوية والجرعات
///   + الفحوصات المخبرية + صلاحيات الخصوصية وسجل التدقيق + الإعدادات
/// - تشفير AES-256-GCM المعتمد (MEDIQ_ENC_V2_AESGCM) مع ترحيل آمن للنسخ القديمة (MEDIQ_ENC_V1)
/// - كتابة ذرّية عبر ملف مؤقت ثم استبدال لمنع تلف النسخة عند انقطاع الطاقة
class LocalBackupService {
  static Future<Map<String, dynamic>> _buildBackupPayload() async {
    await LabTrendService.instance.load();
    await LongitudinalHealthRecordService.instance.load();
    final profile = await HealthProfileService.instance.load();
    final extProfile = PersonalHealthProfileService.instance.profile;
    final opMode = PersonalHealthProfileService.instance.operatingMode;

    return {
      'app': 'MEDIQ AI',
      'schemaVersion': 4,
      'appVersion': '4.0.0',
      'exportedAt': DateTime.now().toIso8601String(),
      'settings': {
        'app_lang': appController.language,
        'theme_dark': appController.isDarkMode,
        'response_mode': appController.responseMode,
        'font_size': appController.fontSizeLabel,
        'operating_mode': opMode.name,
      },
      'healthProfile': profile.toJson(),
      'extendedHealthProfile': extProfile.toJson(),
      'longitudinalHealthRecord': LongitudinalHealthRecordService.instance.exportJson(),
      'privacyState': OfflineSecurityPrivacyService.instance.exportStateJson(),
      'medicalId': appController.medicalId,
      'vitalsLog': appController.vitalsLog,
      'medsList': appController.medsList,
      'monitoringReadings': HealthMonitoringService.instance.exportToJsonList(),
      'managedMedications': MedicationManagementService.instance.exportMedicationsJson(),
      'medicationDoseLogs': MedicationManagementService.instance.exportDoseLogsJson(),
      'labTrends': LabTrendService.instance.exportList(),
    };
  }

  /// تصدير حمولة السجل الصحي الزمني وصلاحيات الخصوصية كخريطة مستقلة (تُستخدم أيضاً في الاختبارات)
  static Map<String, dynamic> buildPortableV4Snapshot() {
    return {
      'app': 'MEDIQ AI',
      'schemaVersion': 4,
      'appVersion': '4.0.0',
      'exportedAt': DateTime.now().toIso8601String(),
      'longitudinalHealthRecord': LongitudinalHealthRecordService.instance.exportJson(),
      'privacyState': OfflineSecurityPrivacyService.instance.exportStateJson(),
    };
  }

  /// استعادة السجل الصحي الزمني وصلاحيات الخصوصية من حمولة JSON
  static Future<({int timelineRestored, bool privacyRestored})> restorePortableV4Snapshot(
    Map<String, dynamic> decoded,
  ) async {
    int timelineCount = 0;
    if (decoded['longitudinalHealthRecord'] is List) {
      final list = decoded['longitudinalHealthRecord'] as List;
      LongitudinalHealthRecordService.instance.importJson(list);
      await LongitudinalHealthRecordService.instance.persist();
      timelineCount = list.length;
    }

    bool privacyOk = false;
    if (decoded['privacyState'] is Map) {
      OfflineSecurityPrivacyService.instance.importStateJson(
        Map<String, dynamic>.from(decoded['privacyState'] as Map),
      );
      await OfflineSecurityPrivacyService.instance.persistState();
      privacyOk = true;
    }
    return (timelineRestored: timelineCount, privacyRestored: privacyOk);
  }

  /// كتابة ذرّية آمنة ضد انقطاع الطاقة المفاجئ (.tmp -> flush -> rename)
  static Future<String> _atomicWriteFile(String targetPath, String content) async {
    final tmpPath = '$targetPath.tmp';
    final tmpFile = File(tmpPath);
    await tmpFile.writeAsString(content, flush: true);
    await tmpFile.rename(targetPath);
    return targetPath;
  }

  static Future<String> _saveBackupString(String content, String filename) async {
    if (Platform.isAndroid) {
      final dlDir = Directory('/storage/emulated/0/Download');
      if (await dlDir.exists()) {
        try {
          final out = p.join(dlDir.path, filename);
          return await _atomicWriteFile(out, content);
        } catch (_) {}
      }
    }

    final docs = await getApplicationDocumentsDirectory();
    final fallback = p.join(docs.path, filename);
    return _atomicWriteFile(fallback, content);
  }

  /// تصدير نسخة احتياطية مشفرة محلياً (.mediqbak) عبر AES-256-GCM المعتمد
  static Future<String> exportEncryptedBackup(String passphrase) async {
    if (passphrase.trim().length < 4) {
      throw ArgumentError('Passphrase must be at least 4 characters.');
    }
    final payload = await _buildBackupPayload();
    final jsonStr = jsonEncode(payload);
    final encrypted = await LocalAuthService.encryptLocalBackupAesGcm(
      jsonStr,
      passphrase.trim(),
    );
    final filename = 'MEDIQ_Backup_${DateTime.now().millisecondsSinceEpoch}.mediqbak';
    return _saveBackupString(encrypted, filename);
  }

  /// تصدير نسخة احتياطية بصيغة JSON (أو مشفرة تلقائياً عبر AES-256-GCM عند تمرير كلمة مرور)
  static Future<String> exportBackup({String? passphrase}) async {
    if (passphrase != null && passphrase.trim().isNotEmpty) {
      return exportEncryptedBackup(passphrase);
    }
    final payload = await _buildBackupPayload();
    final jsonStr = const JsonEncoder.withIndent('  ').convert(payload);
    final filename = 'MEDIQ_Backup_${DateTime.now().millisecondsSinceEpoch}.json';
    return _saveBackupString(jsonStr, filename);
  }

  static bool isEncryptedBackupContent(String raw) {
    final t = raw.trimLeft();
    return t.startsWith(LocalAuthService.aesGcmBackupPrefix) ||
        t.startsWith(LocalAuthService.legacyXorBackupPrefix);
  }

  static Future<({bool ok, String messageAr, String messageEn})> importBackupFromFile(
    String filePath, {
    String? passphrase,
  }) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) {
        return (
          ok: false,
          messageAr: 'الملف غير موجود.',
          messageEn: 'Backup file not found.',
        );
      }

      var raw = (await file.readAsString()).trim();
      if (isEncryptedBackupContent(raw)) {
        if (passphrase == null || passphrase.trim().isEmpty) {
          return (
            ok: false,
            messageAr: 'هذه النسخة الاحتياطية مشفرة؛ يرجى إدخال كلمة المرور لفك التشفير.',
            messageEn: 'This backup is encrypted; please provide the passphrase to decrypt it.',
          );
        }
        final decrypted = await LocalAuthService.decryptLocalBackupAny(raw, passphrase.trim());
        if (decrypted == null) {
          return (
            ok: false,
            messageAr: 'كلمة المرور غير صحيحة أو تم العبث بملف النسخة الاحتياطية المشفر.',
            messageEn: 'Incorrect passphrase or tampered encrypted backup file.',
          );
        }
        raw = decrypted;
      }

      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic> || decoded['app'] != 'MEDIQ AI') {
        return (
          ok: false,
          messageAr: 'ملف النسخة الاحتياطية غير صالح.',
          messageEn: 'Invalid MEDIQ AI backup file.',
        );
      }

      // Restore Health Profile
      if (decoded['healthProfile'] is Map<String, dynamic>) {
        final profile = SmartHealthProfile.fromJson(
          decoded['healthProfile'] as Map<String, dynamic>,
        );
        await appController.saveHealthProfile(profile);
      }

      // Restore Extended Personal Health Profile (v3+)
      if (decoded['extendedHealthProfile'] is Map<String, dynamic>) {
        final ext = ExtendedPersonalHealthProfile.fromJson(
          decoded['extendedHealthProfile'] as Map<String, dynamic>,
        );
        await appController.saveExtendedHealthProfile(ext);
      }

      // Restore Longitudinal Health Record & Privacy Permissions/Audit Log (v4+)
      final v4Restored = await restorePortableV4Snapshot(decoded);

      // Restore Medical ID, Vitals & Meds (v2+)
      if (decoded['medicalId'] is Map) {
        final medIdMap = (decoded['medicalId'] as Map).map(
          (k, v) => MapEntry(k.toString(), v.toString()),
        );
        await appController.updateMedicalId(medIdMap);
      }
      List<Map<String, dynamic>>? restoredVitals;
      if (decoded['vitalsLog'] is List) {
        restoredVitals = (decoded['vitalsLog'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
      List<Map<String, dynamic>>? restoredMeds;
      if (decoded['medsList'] is List) {
        restoredMeds = (decoded['medsList'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
      if (restoredVitals != null || restoredMeds != null) {
        await appController.restoreVitalsAndMeds(
          vitals: restoredVitals,
          meds: restoredMeds,
        );
      }

      // Restore Monitoring Readings & Managed Medications (v3+)
      if (decoded['monitoringReadings'] is List) {
        HealthMonitoringService.instance.importFromJsonList(
          decoded['monitoringReadings'] as List,
        );
        await appController.persistHealthMonitoring();
      }
      if (decoded['managedMedications'] is List) {
        MedicationManagementService.instance.importFromJson(
          medications: decoded['managedMedications'] as List,
          doseLogs: decoded['medicationDoseLogs'] is List
              ? decoded['medicationDoseLogs'] as List
              : const [],
        );
        await appController.persistManagedMedications();
      }

      // Restore Lab Trends
      int labsRestored = 0;
      if (decoded['labTrends'] is List) {
        final list = decoded['labTrends'] as List;
        await LabTrendService.instance.importList(list);
        labsRestored = list.length;
      }

      // Restore Settings
      if (decoded['settings'] is Map<String, dynamic>) {
        final s = decoded['settings'] as Map<String, dynamic>;
        final lang = s['app_lang']?.toString();
        if (lang == 'العربية' || lang == 'English') {
          appController.setLanguage(lang!);
        }
        final dark = s['theme_dark'];
        if (dark is bool && dark != appController.isDarkMode) {
          appController.toggleTheme();
        }
        final mode = s['response_mode']?.toString();
        if (mode == 'instant' || mode == 'fast' || mode == 'detailed') {
          appController.setResponseMode(mode!);
        }
        final fontSize = s['font_size']?.toString();
        if (fontSize == 'صغير' || fontSize == 'متوسط' || fontSize == 'كبير') {
          appController.setFontSizeLabel(fontSize!);
        }
        final opModeStr = s['operating_mode']?.toString();
        if (opModeStr == MediqOperatingMode.healthProfile.name) {
          await appController.setOperatingMode(MediqOperatingMode.healthProfile);
        } else if (opModeStr == MediqOperatingMode.educational.name) {
          await appController.setOperatingMode(MediqOperatingMode.educational);
        }
      }

      return (
        ok: true,
        messageAr:
            'تمت الاستعادة بنجاح ✓ (الملف الصحي + ${v4Restored.timelineRestored} حدث زمني + $labsRestored فحص)',
        messageEn:
            'Backup restored ✓ (Health profile + ${v4Restored.timelineRestored} timeline events + $labsRestored lab entries)',
      );
    } catch (e) {
      return (
        ok: false,
        messageAr: 'تعذر قراءة النسخة الاحتياطية: $e',
        messageEn: 'Failed to restore backup: $e',
      );
    }
  }
}
