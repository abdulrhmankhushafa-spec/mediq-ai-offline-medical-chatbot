import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// مستوى حماية مفتاح التشفير الرئيسي في خزينة النظام
enum KeyProtectionMode {
  /// محمي عبر Android Keystore المدعوم بالعتاد/النظام
  androidKeystore,

  /// محمي عبر Windows DPAPI (CurrentUser)
  windowsDpapi,

  /// مفتاح مؤقت في الذاكرة العشوائية (RAM) فقط للجلسة الحالية — لا يُكتب أبداً كنص صريح على القرص
  ephemeralSessionOnly,

  /// وضع الاختبار الآلي فقط
  testing,

  /// تعذر الوصول إلى حماية نظام التشغيل ولم يُنشأ مفتاح
  unavailable,
}

/// خزينة مفاتيح التشفير المحلية المعزولة عن قاعدة البيانات (LocalKeyVaultService — MEDIQ AI v4.2)
/// - لا تخزّن مفتاح التشفير أبداً بجانب ملف mediq_knowledge.db ولا تكتب أي مفتاح خام (Plaintext/Base64) على القرص
/// - على Android: تطلب التغليف عبر Android Keystore (MethodChannel)
/// - على Windows: تحمي المفتاح عبر Windows DPAPI (CurrentUser) في %LOCALAPPDATA%\MEDIQ_AI\vault\
/// - عند تعذر حماية النظام: تستخدم مفتاحاً مؤقتاً في الذاكرة فقط وتُظهر تحذيراً أمنياً صريحاً دون حفظه على القرص
class LocalKeyVaultService {
  LocalKeyVaultService._();
  static final LocalKeyVaultService instance = LocalKeyVaultService._();

  static const MethodChannel _androidKeystoreChannel =
      MethodChannel('com.alsaeeda.mediq/keystore');

  List<int>? _cachedMasterKey;
  bool _testingMode = false;
  KeyProtectionMode _protectionMode = KeyProtectionMode.unavailable;

  /// مستوى الحماية الفعلي المستخدم حالياً للمفتاح الرئيسي
  KeyProtectionMode get protectionMode => _protectionMode;

  /// هل المفتاح محمي فعلياً بخزينة نظام التشغيل (Android Keystore أو Windows DPAPI)؟
  bool get isHardwareOrOsProtected =>
      _protectionMode == KeyProtectionMode.androidKeystore ||
      _protectionMode == KeyProtectionMode.windowsDpapi;

  /// تحذير أمني صريح بالعربية عند تعذر استخدام خزينة النظام المحمية
  String? get securityWarningAr {
    switch (_protectionMode) {
      case KeyProtectionMode.androidKeystore:
      case KeyProtectionMode.windowsDpapi:
      case KeyProtectionMode.testing:
        return null;
      case KeyProtectionMode.ephemeralSessionOnly:
        return 'تنبيه أمني: تعذر الوصول إلى خزينة مفاتيح نظام التشغيل (Keystore/DPAPI). '
            'يتم استخدام مفتاح تشفير مؤقت في الذاكرة فقط دون كتابة أي مفتاح صريح على القرص؛ '
            'لن تكون البيانات المشفرة بهذا المفتاح قابلة للاسترجاع بعد إعادة التشغيل حتى تتوفر حماية النظام.';
      case KeyProtectionMode.unavailable:
        return 'تنبيه أمني: خزينة مفاتيح التشفير المحمية بنظام التشغيل غير متاحة حالياً.';
    }
  }

  /// حقن مفتاح مخصص في اختبارات الوحدة (للتحقق من فقدان المفتاح أو تلفه)
  void configureForTesting({List<int>? masterKey}) {
    _testingMode = true;
    _protectionMode = KeyProtectionMode.testing;
    _cachedMasterKey = masterKey != null ? List<int>.from(masterKey) : null;
  }

  /// إعادة ضبط الخزينة للوضع الحقيقي (للاختبارات التي تتحقق من سلوك التعذر دون حفظ ملف صريح)
  void resetForTesting() {
    _testingMode = false;
    _cachedMasterKey = null;
    _protectionMode = KeyProtectionMode.unavailable;
  }

  void clearCachedKey() {
    _cachedMasterKey = null;
  }

  static List<int> generateRandom32ByteKey() {
    final rng = Random.secure();
    return List<int>.generate(32, (_) => rng.nextInt(256));
  }

  /// استرجاع مفتاح التشفير الرئيسي 256-bit من خزينة النظام المعزولة (أو إنشاؤه عند أول تشغيل)
  ///
  /// سياسة الأمان الصارمة (v4.2):
  /// - يُمنع تماماً حفظ أي مفتاح خام (Base64/Plaintext) في ملف عادي على القرص.
  /// - عند تعذر Android Keystore أو Windows DPAPI يُنشأ مفتاح مؤقت في الذاكرة فقط (ephemeralSessionOnly)
  ///   عند createIfMissing == true، أو يُعاد null عند createIfMissing == false.
  Future<List<int>?> getOrCreateMasterKey({bool createIfMissing = true}) async {
    if (_cachedMasterKey != null && _cachedMasterKey!.length == 32) {
      return _cachedMasterKey;
    }
    if (_testingMode) {
      if (!createIfMissing) return null;
      _cachedMasterKey = generateRandom32ByteKey();
      _protectionMode = KeyProtectionMode.testing;
      return _cachedMasterKey;
    }

    // 1. Android Keystore hardware-backed channel (if registered in native MainActivity)
    if (Platform.isAndroid) {
      try {
        final b64 = await _androidKeystoreChannel.invokeMethod<String>(
          'getOrCreateMasterKey',
          {'alias': 'mediq_ai_v4_aes256_master_key', 'createIfMissing': createIfMissing},
        );
        if (b64 != null && b64.isNotEmpty) {
          final decoded = base64Decode(b64);
          if (decoded.length == 32) {
            _cachedMasterKey = decoded;
            _protectionMode = KeyProtectionMode.androidKeystore;
            return _cachedMasterKey;
          }
        }
      } catch (_) {
        // Do NOT fall back to writing a plaintext key file on disk.
      }
    }

    // 2. Windows DPAPI-protected vault under %LOCALAPPDATA%\MEDIQ_AI\vault (separate from Documents DB)
    if (Platform.isWindows) {
      final key = await _loadOrCreateWindowsDpapiKey(createIfMissing: createIfMissing);
      if (key != null) {
        _cachedMasterKey = key;
        _protectionMode = KeyProtectionMode.windowsDpapi;
        return _cachedMasterKey;
      }
    }

    // 3. Fail-safe: NEVER write plaintext/Base64 keys to disk when OS protection is unavailable.
    if (!createIfMissing) {
      _protectionMode = KeyProtectionMode.unavailable;
      return null;
    }
    _cachedMasterKey = generateRandom32ByteKey();
    _protectionMode = KeyProtectionMode.ephemeralSessionOnly;
    return _cachedMasterKey;
  }

  Future<List<int>?> _loadOrCreateWindowsDpapiKey({required bool createIfMissing}) async {
    try {
      final localAppData = Platform.environment['LOCALAPPDATA'];
      if (localAppData == null || localAppData.isEmpty) return null;
      final vaultDir = Directory(p.join(localAppData, 'MEDIQ_AI', 'vault'));
      final keyFile = File(p.join(vaultDir.path, 'master_v4.dpapi'));

      if (await keyFile.exists()) {
        final protectedB64 = (await keyFile.readAsString()).trim();
        final res = await Process.run('powershell', [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          'Add-Type -AssemblyName System.Security; '
              '\$b = [Convert]::FromBase64String("$protectedB64"); '
              '\$p = [System.Security.Cryptography.ProtectedData]::Unprotect(\$b, \$null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser); '
              '[Convert]::ToBase64String(\$p)',
        ]);
        if (res.exitCode == 0) {
          final decoded = base64Decode(res.stdout.toString().trim());
          if (decoded.length == 32) return decoded;
        }
        return null;
      }

      if (!createIfMissing) return null;
      final fresh = generateRandom32ByteKey();
      final rawB64 = base64Encode(fresh);
      final res = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        'Add-Type -AssemblyName System.Security; '
            '\$b = [Convert]::FromBase64String("$rawB64"); '
            '\$e = [System.Security.Cryptography.ProtectedData]::Protect(\$b, \$null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser); '
            '[Convert]::ToBase64String(\$e)',
      ]);
      if (res.exitCode == 0) {
        final protectedB64 = res.stdout.toString().trim();
        if (protectedB64.isNotEmpty) {
          await vaultDir.create(recursive: true);
          final tmp = File('${keyFile.path}.tmp');
          await tmp.writeAsString(protectedB64, flush: true);
          await tmp.rename(keyFile.path);
          return fresh;
        }
      }
    } catch (_) {}
    return null;
  }

  /// التحقق من أن مسار خزينة المفتاح معزول تماماً عن مسار قاعدة البيانات
  static bool isVaultPathIsolatedFromDatabase(String vaultPath, String databasePath) {
    final vaultDir = p.normalize(p.dirname(vaultPath)).toLowerCase();
    final dbDir = p.normalize(p.dirname(databasePath)).toLowerCase();
    return vaultDir != dbDir;
  }
}
