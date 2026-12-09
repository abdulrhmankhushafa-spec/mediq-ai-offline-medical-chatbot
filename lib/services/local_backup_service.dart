import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../controllers/app_controller.dart';
import 'health_profile_service.dart';
import 'lab_trend_service.dart';

/// خدمة النسخ الاحتياطي والاستعادة المحلية 100% (بدون إنترنت أو خوادم سحابية)
/// تحفظ الملف الصحي + سجل الفحوصات المخبرية + الإعدادات في ملف JSON محلي
class LocalBackupService {
  static Future<String> exportBackup() async {
    await LabTrendService.instance.load();
    final profile = await HealthProfileService.instance.load();

    final payload = {
      'app': 'MEDIQ AI',
      'schemaVersion': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'settings': {
        'app_lang': appController.language,
        'theme_dark': appController.isDarkMode,
        'response_mode': appController.responseMode,
        'font_size': appController.fontSizeLabel,
      },
      'healthProfile': profile.toJson(),
      'labTrends': LabTrendService.instance.exportList(),
    };

    final jsonStr = const JsonEncoder.withIndent('  ').convert(payload);
    final filename = 'MEDIQ_Backup_${DateTime.now().millisecondsSinceEpoch}.json';

    if (Platform.isAndroid) {
      final dlDir = Directory('/storage/emulated/0/Download');
      if (await dlDir.exists()) {
        try {
          final out = p.join(dlDir.path, filename);
          await File(out).writeAsString(jsonStr, flush: true);
          return out;
        } catch (_) {}
      }
    }

    final docs = await getApplicationDocumentsDirectory();
    final fallback = p.join(docs.path, filename);
    await File(fallback).writeAsString(jsonStr, flush: true);
    return fallback;
  }

  static Future<({bool ok, String messageAr, String messageEn})> importBackupFromFile(
    String filePath,
  ) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) {
        return (
          ok: false,
          messageAr: 'الملف غير موجود.',
          messageEn: 'Backup file not found.',
        );
      }

      final raw = await file.readAsString();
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
