import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import '../data/database/mediq_database.dart';

/// خدمة المصادقة المحلية الاختيارية لحماية سجل المحادثات (الفصل الثالث 3.6.1)
/// تخزن رمز المرور المحلي بصورة مجزأة ومملحة (Salted SHA-256) دون حفظه كنص صريح.
class LocalAuthService {
  LocalAuthService._();
  static final LocalAuthService instance = LocalAuthService._();

  Future<bool> hasPinConfigured() async {
    final hash = await MediqDatabase.instance.getSecurityValue('local_pin_hash');
    return hash != null && hash.isNotEmpty;
  }

  Future<void> setPin(String pin) async {
    final salt = _generateSalt();
    final hash = _hashPin(pin, salt);
    await MediqDatabase.instance.setSecurityValue('local_pin_salt', salt);
    await MediqDatabase.instance.setSecurityValue('local_pin_hash', hash);
    await MediqDatabase.instance.setSetting('local_lock_enabled', 'true');
  }

  Future<bool> verifyPin(String pin) async {
    final salt = await MediqDatabase.instance.getSecurityValue('local_pin_salt');
    final storedHash = await MediqDatabase.instance.getSecurityValue('local_pin_hash');
    if (salt == null || storedHash == null) return true;
    return _hashPin(pin, salt) == storedHash;
  }

  Future<void> disablePin() async {
    await MediqDatabase.instance.setSetting('local_lock_enabled', 'false');
  }

  String _generateSalt() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64Encode(bytes);
  }

  String _hashPin(String pin, String salt) {
    final bytes = utf8.encode('$salt::MEDIQ_LOCAL_AUTH::$pin');
    return sha256.convert(bytes).toString();
  }
}
