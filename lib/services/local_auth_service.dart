import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import '../data/database/mediq_database.dart';

/// خدمة المصادقة المحلية الاختيارية لحماية سجل المحادثات (v3 — PBKDF2-HMAC-SHA256)
/// تخزن رمز المرور المحلي باستخدام PBKDF2-HMAC-SHA256 (10,000 تكرار مع ملح عشوائي 128-بت)
/// مع توافق عكسي وترحيل تلقائي للرموز القديمة، وتأخير تصاعدي ضد التخمين (Exponential Backoff) وفشل مغلق.
String _hashPinV3Compute(List<String> args) =>
    LocalAuthService.hashPinV3(args[0], args[1]);

bool _verifyHashCompute(List<String> args) =>
    LocalAuthService.verifyHash(args[0], args[1], args[2]);

class LocalAuthService {
  LocalAuthService._();
  static final LocalAuthService instance = LocalAuthService._();

  static const int _pbkdf2Iterations = 10000;
  static const int _v2HashIterations = 10000;
  static const int maxFailedAttempts = 5;
  static const Duration lockoutDuration = Duration(seconds: 30);

  int _failedAttempts = 0;
  int _lockoutCount = 0;
  DateTime? _lockedUntil;

  bool get isLockedOut {
    final until = _lockedUntil;
    if (until == null) return false;
    if (DateTime.now().isAfter(until)) {
      _lockedUntil = null;
      _failedAttempts = 0;
      return false;
    }
    return true;
  }

  int get remainingLockoutSeconds {
    if (!isLockedOut || _lockedUntil == null) return 0;
    return _lockedUntil!.difference(DateTime.now()).inSeconds.clamp(1, 300);
  }

  Future<bool> hasPinConfigured() async {
    final hash = await MediqDatabase.instance.getSecurityValue('local_pin_hash');
    return hash != null && hash.isNotEmpty;
  }

  Future<void> setPin(String pin) async {
    final salt = _generateRandomSalt();
    final hash = await compute(_hashPinV3Compute, [pin, salt]);
    await MediqDatabase.instance.setSecurityValue('local_pin_salt', salt);
    await MediqDatabase.instance.setSecurityValue('local_pin_hash', hash);
    await MediqDatabase.instance.setSetting('local_lock_enabled', 'true');
    _failedAttempts = 0;
    _lockoutCount = 0;
    _lockedUntil = null;
    await _persistLockoutState();
  }

  Future<void> _loadLockoutState() async {
    try {
      final attemptsRaw = await MediqDatabase.instance.getSecurityValue('pin_failed_attempts');
      final lockedRaw = await MediqDatabase.instance.getSecurityValue('pin_locked_until');
      final countRaw = await MediqDatabase.instance.getSecurityValue('pin_lockout_count');
      if (attemptsRaw != null && attemptsRaw.isNotEmpty) {
        _failedAttempts = int.tryParse(attemptsRaw) ?? _failedAttempts;
      }
      if (countRaw != null && countRaw.isNotEmpty) {
        _lockoutCount = int.tryParse(countRaw) ?? _lockoutCount;
      }
      if (lockedRaw != null && lockedRaw.isNotEmpty) {
        final ms = int.tryParse(lockedRaw);
        if (ms != null) {
          final dt = DateTime.fromMillisecondsSinceEpoch(ms);
          if (DateTime.now().isBefore(dt)) {
            _lockedUntil = dt;
          } else {
            _lockedUntil = null;
            _failedAttempts = 0;
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _persistLockoutState() async {
    try {
      await MediqDatabase.instance.setSecurityValue('pin_failed_attempts', _failedAttempts.toString());
      await MediqDatabase.instance.setSecurityValue('pin_lockout_count', _lockoutCount.toString());
      await MediqDatabase.instance.setSecurityValue(
        'pin_locked_until',
        _lockedUntil != null ? _lockedUntil!.millisecondsSinceEpoch.toString() : '',
      );
    } catch (_) {}
  }

  Future<bool> verifyPin(String pin) async {
    await _loadLockoutState();
    if (isLockedOut) return false;
    final salt = await MediqDatabase.instance.getSecurityValue('local_pin_salt');
    final storedHash = await MediqDatabase.instance.getSecurityValue('local_pin_hash');
    // Fail-closed: never unlock if salt or hash is missing/empty
    if (salt == null || salt.isEmpty || storedHash == null || storedHash.isEmpty) {
      return false;
    }
    final ok = await compute(_verifyHashCompute, [pin, salt, storedHash]);
    if (ok) {
      _failedAttempts = 0;
      _lockoutCount = 0;
      _lockedUntil = null;
      await _persistLockoutState();
      // Transparently upgrade legacy v1/v2 hash to v3 PBKDF2-HMAC-SHA256
      if (!storedHash.startsWith('v3:pbkdf2:')) {
        final upgraded = await compute(_hashPinV3Compute, [pin, salt]);
        await MediqDatabase.instance.setSecurityValue('local_pin_hash', upgraded);
      }
      return true;
    }
    _failedAttempts++;
    if (_failedAttempts >= maxFailedAttempts) {
      _lockoutCount++;
      // Exponential backoff: 30s -> 60s -> 120s -> 240s (capped at 300s)
      final backoffSeconds = (30 * (1 << (_lockoutCount - 1).clamp(0, 3))).clamp(30, 300);
      _lockedUntil = DateTime.now().add(Duration(seconds: backoffSeconds));
    }
    await _persistLockoutState();
    return false;
  }

  Future<void> disablePin() async {
    await MediqDatabase.instance.setSetting('local_lock_enabled', 'false');
    await MediqDatabase.instance.setSecurityValue('local_pin_hash', '');
    await MediqDatabase.instance.setSecurityValue('local_pin_salt', '');
    _failedAttempts = 0;
    _lockoutCount = 0;
    _lockedUntil = null;
    await _persistLockoutState();
  }

  static String generateRandomSalt() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes);
  }

  String _generateRandomSalt() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64Encode(bytes);
  }

  /// PBKDF2-HMAC-SHA256 (RFC 2898) — 32-byte derived key
  static String hashPinV3(String pin, String salt, {int iterations = _pbkdf2Iterations}) {
    final passwordBytes = utf8.encode(pin);
    final saltBytes = utf8.encode('$salt::MEDIQ_PBKDF2_V3');
    final hmac = Hmac(sha256, passwordBytes);

    // Block 1 (big-endian int 1) -> 32 bytes (SHA-256 block size)
    final block1Input = Uint8List(saltBytes.length + 4)
      ..setAll(0, saltBytes)
      ..[saltBytes.length] = 0
      ..[saltBytes.length + 1] = 0
      ..[saltBytes.length + 2] = 0
      ..[saltBytes.length + 3] = 1;

    var u = Uint8List.fromList(hmac.convert(block1Input).bytes);
    final result = Uint8List.fromList(u);
    for (int i = 1; i < iterations; i++) {
      u = Uint8List.fromList(hmac.convert(u).bytes);
      for (int j = 0; j < result.length; j++) {
        result[j] ^= u[j];
      }
    }
    return 'v3:pbkdf2:$iterations:${base64Encode(result)}';
  }

  /// Legacy v2 iterated SHA-256 (retained for backward compatibility & existing tests)
  static String hashPinV2(String pin, String salt) {
    List<int> digest = utf8.encode('$salt::MEDIQ_LOCAL_AUTH_V2::$pin');
    for (int i = 0; i < _v2HashIterations; i++) {
      digest = sha256.convert(digest).bytes;
    }
    return 'v2:${base64Encode(digest)}';
  }

  static String _hashPinLegacy(String pin, String salt) {
    final bytes = utf8.encode('$salt::MEDIQ_LOCAL_AUTH::$pin');
    return sha256.convert(bytes).toString();
  }

  static bool verifyHash(String pin, String salt, String storedHash) {
    if (salt.isEmpty || storedHash.isEmpty) return false;
    if (storedHash.startsWith('v3:pbkdf2:')) {
      final parts = storedHash.split(':');
      final iters = parts.length >= 4 ? (int.tryParse(parts[2]) ?? _pbkdf2Iterations) : _pbkdf2Iterations;
      final computed = hashPinV3(pin, salt, iterations: iters);
      return _constantTimeEquals(computed, storedHash);
    }
    final computed = storedHash.startsWith('v2:')
        ? hashPinV2(pin, salt)
        : _hashPinLegacy(pin, salt);
    return _constantTimeEquals(computed, storedHash);
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  static DateTime _lastActivityAt = DateTime.now();

  /// تسجيل نشاط المستخدم لتحديث مؤقت القفل التلقائي عند الخمول
  static void recordUserActivity({DateTime? at}) {
    _lastActivityAt = at ?? DateTime.now();
  }

  /// التحقق مما إذا كان يجب قفل التطبيق تلقائياً بعد فترة خمول محددة
  static bool shouldAutoLock({
    Duration timeout = const Duration(minutes: 5),
    DateTime? now,
  }) {
    final ref = now ?? DateTime.now();
    return ref.difference(_lastActivityAt) >= timeout;
  }

  /// تنقية سجلات الأخطاء من أي محتوى محادثة طبية أو أرقام تحاليل لمنع تسرب الخصوصية
  static String redactMedicalContentForLogs(String rawLog) {
    var out = rawLog;
    out = out.replaceAll(RegExp(r'(?:query|message|prompt|lab|report)\s*[:=]\s*[^\n]+', caseSensitive: false), '[REDACTED_MEDICAL_CONTENT]');
    out = out.replaceAll(RegExp(r'\b\d{2,3}\s*/\s*\d{2,3}\b'), '[REDACTED_BP]');
    return out;
  }

  static Uint8List _deriveKeystream(Uint8List key, Uint8List nonce, int length) {
    final out = Uint8List(length);
    int offset = 0;
    int counter = 0;
    while (offset < length) {
      final hmac = Hmac(sha256, key);
      final ctrBytes = Uint8List(4)
        ..[0] = (counter >> 24) & 0xFF
        ..[1] = (counter >> 16) & 0xFF
        ..[2] = (counter >> 8) & 0xFF
        ..[3] = counter & 0xFF;
      final block = hmac.convert(<int>[...nonce, ...ctrBytes]).bytes;
      final take = (length - offset) < block.length ? (length - offset) : block.length;
      for (int i = 0; i < take; i++) {
        out[offset + i] = block[i];
      }
      offset += take;
      counter++;
    }
    return out;
  }

  /// تشفير نسخة احتياطية محلية بمفتاح مشتق عبر PBKDF2-HMAC-SHA256 مع توقيع سلامة HMAC-SHA256
  static String encryptLocalBackup(String plaintext, String passphrase) {
    final salt = generateRandomSalt();
    final nonce = generateRandomSalt();
    final keyStr = hashPinV3(passphrase, salt);
    final keyBytes = Uint8List.fromList(utf8.encode(keyStr));
    final nonceBytes = Uint8List.fromList(utf8.encode(nonce));
    final plainBytes = Uint8List.fromList(utf8.encode(plaintext));
    final ks = _deriveKeystream(keyBytes, nonceBytes, plainBytes.length);
    final cipher = Uint8List(plainBytes.length);
    for (int i = 0; i < plainBytes.length; i++) {
      cipher[i] = plainBytes[i] ^ ks[i];
    }
    final cipherB64 = base64Encode(cipher);
    final mac = Hmac(sha256, keyBytes).convert(utf8.encode('$salt:$nonce:$cipherB64')).toString();
    return 'MEDIQ_ENC_V1:$salt:$nonce:$cipherB64:$mac';
  }

  /// فك تشفير واستعادة النسخة الاحتياطية مع رفض أي ملف معدّل أو كلمة مرور خاطئة
  static String? decryptLocalBackup(String encryptedBlob, String passphrase) {
    final parts = encryptedBlob.split(':');
    if (parts.length != 5 || parts[0] != 'MEDIQ_ENC_V1') return null;
    final salt = parts[1];
    final nonce = parts[2];
    final cipherB64 = parts[3];
    final expectedMac = parts[4];

    final keyStr = hashPinV3(passphrase, salt);
    final keyBytes = Uint8List.fromList(utf8.encode(keyStr));
    final actualMac = Hmac(sha256, keyBytes).convert(utf8.encode('$salt:$nonce:$cipherB64')).toString();
    if (!_constantTimeEquals(actualMac, expectedMac)) return null;

    try {
      final cipher = base64Decode(cipherB64);
      final nonceBytes = Uint8List.fromList(utf8.encode(nonce));
      final ks = _deriveKeystream(keyBytes, nonceBytes, cipher.length);
      final plain = Uint8List(cipher.length);
      for (int i = 0; i < cipher.length; i++) {
        plain[i] = cipher[i] ^ ks[i];
      }
      return utf8.decode(plain);
    } catch (_) {
      return null;
    }
  }

}
