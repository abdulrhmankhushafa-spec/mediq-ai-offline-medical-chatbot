import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// خزينة مفاتيح التشفير المحلية المعزولة عن قاعدة البيانات (LocalKeyVaultService — MEDIQ AI v4.0.0)
/// - لا تخزّن مفتاح التشفير أبداً بجانب ملف mediq_knowledge.db
/// - على Android: تطلب التغليف عبر Android Keystore (MethodChannel) مع مسار معزول عن قاعدة البيانات
/// - على Windows: تحمي المفتاح عبر Windows DPAPI (CurrentUser) في %LOCALAPPDATA%\MEDIQ_AI\vault\
class LocalKeyVaultService {
  LocalKeyVaultService._();
  static final LocalKeyVaultService instance = LocalKeyVaultService._();

  static const MethodChannel _androidKeystoreChannel =
      MethodChannel('com.alsaeeda.mediq/keystore');

  List<int>? _cachedMasterKey;
  bool _testingMode = false;

  /// حقن مفتاح مخصص في اختبارات الوحدة (للتحقق من فقدان المفتاح أو تلفه)
  void configureForTesting({List<int>? masterKey}) {
    _testingMode = true;
    _cachedMasterKey = masterKey != null ? List<int>.from(masterKey) : null;
  }

  void clearCachedKey() {
    _cachedMasterKey = null;
  }

  static List<int> generateRandom32ByteKey() {
    final rng = Random.secure();
    return List<int>.generate(32, (_) => rng.nextInt(256));
  }

  /// استرجاع مفتاح التشفير الرئيسي 256-bit من خزينة النظام المعزولة (أو إنشاؤه عند أول تشغيل)
  Future<List<int>?> getOrCreateMasterKey({bool createIfMissing = true}) async {
    if (_cachedMasterKey != null && _cachedMasterKey!.length == 32) {
      return _cachedMasterKey;
    }
    if (_testingMode) {
      if (!createIfMissing) return null;
      _cachedMasterKey = generateRandom32ByteKey();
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
            return _cachedMasterKey;
          }
        }
      } catch (_) {
        // Fallback to isolated app-private vault directory separate from Documents DB path
      }
    }

    // 2. Windows DPAPI-protected vault under %LOCALAPPDATA%\MEDIQ_AI\vault (separate from Documents DB)
    if (Platform.isWindows) {
      final key = await _loadOrCreateWindowsDpapiKey(createIfMissing: createIfMissing);
      if (key != null) {
        _cachedMasterKey = key;
        return _cachedMasterKey;
      }
    }

    // 3. Isolated vault file in a separate directory (never alongside mediq_knowledge.db)
    final vaultFile = await _isolatedVaultFile();
    if (vaultFile != null) {
      if (await vaultFile.exists()) {
        try {
          final decoded = base64Decode((await vaultFile.readAsString()).trim());
          if (decoded.length == 32) {
            _cachedMasterKey = decoded;
            return _cachedMasterKey;
          }
        } catch (_) {
          return null;
        }
      }
      if (!createIfMissing) return null;
      final fresh = generateRandom32ByteKey();
      await vaultFile.parent.create(recursive: true);
      final tmp = File('${vaultFile.path}.tmp');
      await tmp.writeAsString(base64Encode(fresh), flush: true);
      await tmp.rename(vaultFile.path);
      _cachedMasterKey = fresh;
      return _cachedMasterKey;
    }

    return null;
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

  Future<File?> _isolatedVaultFile() async {
    try {
      final base = Platform.environment['LOCALAPPDATA'] ??
          Platform.environment['XDG_STATE_HOME'] ??
          Platform.environment['HOME'];
      if (base != null && base.isNotEmpty) {
        return File(p.join(base, '.mediq_ai_keyvault', 'master_v4.key'));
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
