import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../controllers/app_controller.dart';
import 'health_monitoring_service.dart';
import 'health_profile_service.dart';
import 'lab_trend_service.dart';
import 'local_auth_service.dart';
import 'medication_management_service.dart';
import 'personal_health_profile_service.dart';

/// خدمة النسخ الاحتياطي المشفر والاستعادة المحلية 100% (بدون إنترنت أو خوادم سحابية — MEDIQ AI v3.0.0)
/// تحفظ الملف الصحي الموسع + القياسات الحيوية + الأدوية وسجل الجرعات + سجل الفحوصات المخبرية + الإعدادات
/// مع دعم التشفير المحلي الموثق (PBKDF2-HMAC-SHA256 + HMAC-SHA256) بصيغة .mediqbak والتوافق العكسي مع .json.
class LocalBackupService {
  static Future<Map<String, dynamic>> _buildBackupPayload() async {
    await LabTrendService.instance.load();
    final profile = await HealthProfileService.instance.load();
    final extProfile = PersonalHealthProfileService.instance.profile;
    final opMode = PersonalHealthProfileService.instance.operatingMode;

    return {
      'app': 'MEDIQ AI',
      'schemaVersion': 3,
      'appVersion': '3.0.0',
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
      'medicalId': appController.medicalId,
      'vitalsLog': appController.vitalsLog,
      'medsList': appController.medsList,
      'monitoringReadings': HealthMonitoringService.instance.exportToJsonList(),
      'managedMedications': MedicationManagementService.instance.exportMedicationsJson(),
      'medicationDoseLogs': MedicationManagementService.instance.exportDoseLogsJson(),
      'labTrends': LabTrendService.instance.exportList(),
    };
  }

  static Future<String> _saveBackupString(String content, String filename) async {
    if (Platform.isAndroid) {
      final dlDir = Directory('/storage/emulated/0/Download');
      if (await dlDir.exists()) {
        try {
          final out = p.join(dlDir.path, filename);
          await File(out).writeAsString(content, flush: true);
          return out;
        } catch (_) {}
      }
    }

    final docs = await getApplicationDocumentsDirectory();
    final fallback = p.join(docs.path, filename);
    await File(fallback).writeAsString(content, flush: true);
    return fallback;
  }

  /// تصدير نسخة احتياطية مشفرة محلياً (.mediqbak) بكلمة مرور عبر PBKDF2-HMAC-SHA256 + HMAC-SHA256
  static Future<String> exportEncryptedBackup(String passphrase) async {
    if (passphrase.trim().length < 4) {
      throw ArgumentError('Passphrase must be at least 4 characters.');
    }
    final payload = await _buildBackupPayload();
    final jsonStr = jsonEncode(payload);
    final encrypted = LocalAuthService.encryptLocalBackup(jsonStr, passphrase.trim());
    final filename = 'MEDIQ_Backup_${DateTime.now().millisecondsSinceEpoch}.mediqbak';
    return _saveBackupString(encrypted, filename);
  }

  /// تصدير نسخة احتياطية بصيغة JSON (أو مشفرة تلقائياً عند تمرير كلمة مرور)
  static Future<String> exportBackup({String? passphrase}) async {
    if (passphrase != null && passphrase.trim().isNotEmpty) {
      return exportEncryptedBackup(passphrase);
    }
    final payload = await _buildBackupPayload();
    final jsonStr = const JsonEncoder.withIndent('  ').convert(payload);
    final filename = 'MEDIQ_Backup_${DateTime.now().millisecondsSinceEpoch}.json';
    return _saveBackupString(jsonStr, filename);
  }

  static bool isEncryptedBackupContent(String raw) =>
      raw.trimLeft().startsWith('MEDIQ_ENC_V1:');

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
        final decrypted = LocalAuthService.decryptLocalBackup(raw, passphrase.trim());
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
        messageAr: 'تمت الاستعادة بنجاح ✓ (الملف الصحي + $labsRestored قراءة فحص)',
        messageEn: 'Backup restored ✓ (Health profile + $labsRestored lab entries)',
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
