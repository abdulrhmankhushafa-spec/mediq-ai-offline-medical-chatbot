import 'package:flutter_test/flutter_test.dart';
import 'package:mediq_ai/services/local_auth_service.dart';

void main() {
  group('LocalAuthService — Cryptographic PIN Verification', () {
    test('hashes PIN with v2 iterated SHA-256 and verifies correctly', () {
      const salt = 'dGVzdF9zYWx0XzEyMzQ1Ng==';
      final hash = LocalAuthService.hashPinV2('1234', salt);

      expect(hash.startsWith('v2:'), isTrue);
      expect(LocalAuthService.verifyHash('1234', salt, hash), isTrue);
      expect(LocalAuthService.verifyHash('9999', salt, hash), isFalse);
    });

    test('fails closed when salt or stored hash is empty', () {
      expect(LocalAuthService.verifyHash('1234', '', 'v2:abc'), isFalse);
      expect(LocalAuthService.verifyHash('1234', 'salt', ''), isFalse);
      expect(LocalAuthService.verifyHash('', '', ''), isFalse);
    });
  });
}
