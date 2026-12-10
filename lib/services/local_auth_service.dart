import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import '../data/database/mediq_database.dart';

/// خدمة المصادقة المحلية الاختيارية لحماية سجل المحادثات (الفصل الثالث 3.6.1)
/// تخزن رمز المرور المحلي بصورة مجزأة ومملحة ومتكررة (Iterated Salted SHA-256)
/// مع حماية ضد التخمين (Rate Limiting) وفشل مغلق (Fail-Closed).
String _hashPinV2Compute(List<String> args) =>
    LocalAuthService.hashPinV2(args[0], args[1]);

bool _verifyHashCompute(List<String> args) =>
    LocalAuthService.verifyHash(args[0], args[1], args[2]);

class LocalAuthService {
  LocalAuthService._();
  static final LocalAuthService instance = LocalAuthService._();

  static const int _hashIterations = 10000;
  static const int maxFailedAttempts = 5;
  static const Duration lockoutDuration = Duration(seconds: 30);

  int _failedAttempts = 0;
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
    return _lockedUntil!.difference(DateTime.now()).inSeconds.clamp(1, 30);
  }

  Future<bool> hasPinConfigured() async {
    final hash = await MediqDatabase.instance.getSecurityValue('local_pin_hash');
    return hash != null && hash.isNotEmpty;
  }

  Future<void> setPin(String pin) async {
    final salt = _generateSalt();
    final hash = await compute(_hashPinV2Compute, [pin, salt]);
    await MediqDatabase.instance.setSecurityValue('local_pin_salt', salt);
    await MediqDatabase.instance.setSecurityValue('local_pin_hash', hash);
    await MediqDatabase.instance.setSetting('local_lock_enabled', 'true');
    _failedAttempts = 0;
    _lockedUntil = null;
    await _persistLockoutState();
  }

  Future<void> _loadLockoutState() async {
    try {
      final attemptsRaw = await MediqDatabase.instance.getSecurityValue('pin_failed_attempts');
      final lockedRaw = await MediqDatabase.instance.getSecurityValue('pin_locked_until');
      if (attemptsRaw != null && attemptsRaw.isNotEmpty) {
        _failedAttempts = int.tryParse(attemptsRaw) ?? _failedAttempts;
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
      _lockedUntil = null;
      await _persistLockoutState();
      // Transparently upgrade legacy v1 hash to v2 iterated hash
      if (!storedHash.startsWith('v2:')) {
        final upgraded = await compute(_hashPinV2Compute, [pin, salt]);
        await MediqDatabase.instance.setSecurityValue('local_pin_hash', upgraded);
      }
      return true;
    }
    _failedAttempts++;
    if (_failedAttempts >= maxFailedAttempts) {
      _lockedUntil = DateTime.now().add(lockoutDuration);
    }
    await _persistLockoutState();
    return false;
  }

  Future<void> disablePin() async {
    await MediqDatabase.instance.setSetting('local_lock_enabled', 'false');
    await MediqDatabase.instance.setSecurityValue('local_pin_hash', '');
    await MediqDatabase.instance.setSecurityValue('local_pin_salt', '');
    _failedAttempts = 0;
    _lockedUntil = null;
    await _persistLockoutState();
  }

  String _generateSalt() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64Encode(bytes);
  }

  static String hashPinV2(String pin, String salt) {
    List<int> digest = utf8.encode('$salt::MEDIQ_LOCAL_AUTH_V2::$pin');
    for (int i = 0; i < _hashIterations; i++) {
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
}
