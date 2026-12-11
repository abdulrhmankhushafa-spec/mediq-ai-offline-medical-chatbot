import 'local_auth_service.dart';
import 'local_backup_service.dart';

enum DataPermissionScope {
  personalHealthProfile,
  longitudinalTimeline,
  medicationSchedule,
  chatHistory,
  ocrDocuments,
}

class PrivacyAuditEvent {
  final String eventCode;
  final String module;
  final bool allowed;
  final DateTime timestamp;

  const PrivacyAuditEvent({
    required this.eventCode,
    required this.module,
    required this.allowed,
    required this.timestamp,
  });

  Map<String, dynamic> toJson() => {
        'eventCode': eventCode,
        'module': module,
        'allowed': allowed,
        'timestamp': timestamp.toIso8601String(),
      };
}

/// منظومة الأمن والخصوصية المحلية (OfflineSecurityPrivacyService — MEDIQ AI v4.0.0)
/// - تشفير الحمولة الحساسة قبل الحفظ (PBKDF2-HMAC-SHA256)
/// - صلاحيات وصول الخدمات للبيانات الصحية (Data Permissions)
/// - تسجيل تدقيقي آمن للعمليات دون تسريب أي بيانات صحية (PHI-Free Audit Log)
/// - التحقق من استعادة النسخ الاحتياطية المشفرة وحماية الجلسات المؤقتة
class OfflineSecurityPrivacyService {
  OfflineSecurityPrivacyService._();
  static final OfflineSecurityPrivacyService instance =
      OfflineSecurityPrivacyService._();

  final Map<DataPermissionScope, bool> _permissions = {
    DataPermissionScope.personalHealthProfile: false,
    DataPermissionScope.longitudinalTimeline: false,
    DataPermissionScope.medicationSchedule: true,
    DataPermissionScope.chatHistory: true,
    DataPermissionScope.ocrDocuments: true,
  };

  final List<PrivacyAuditEvent> _auditLog = [];
  final Map<String, String> _ephemeralSessionBuffer = {};

  List<PrivacyAuditEvent> get auditLog => List.unmodifiable(_auditLog);

  bool hasPermission(DataPermissionScope scope) => _permissions[scope] ?? false;

  void setPermission(DataPermissionScope scope, bool allowed) {
    _permissions[scope] = allowed;
    recordAuditEvent(
      eventCode: 'permission_${scope.name}_${allowed ? "granted" : "revoked"}',
      module: 'privacy_permissions',
      allowed: allowed,
    );
  }

  /// تسجيل عملية نظامية فقط (رموز قياسية بدون أي نص صحي أو اسم مريض)
  void recordAuditEvent({
    required String eventCode,
    required String module,
    required bool allowed,
  }) {
    final safeCode = eventCode.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    final safeModule = module.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');
    _auditLog.add(PrivacyAuditEvent(
      eventCode: safeCode.length > 64 ? safeCode.substring(0, 64) : safeCode,
      module: safeModule.length > 48 ? safeModule.substring(0, 48) : safeModule,
      allowed: allowed,
      timestamp: DateTime.now(),
    ));
    if (_auditLog.length > 200) {
      _auditLog.removeAt(0);
    }
  }

  void clearAuditLog() => _auditLog.clear();

  /// تشفير سجل حساس محلياً قبل حفظه في SQLite أو النسخ الاحتياطي
  String encryptSensitiveRecord(String plainJson, String secretKey) {
    recordAuditEvent(
      eventCode: 'encrypt_sensitive_payload',
      module: 'local_storage',
      allowed: true,
    );
    return LocalAuthService.encryptLocalBackup(plainJson, secretKey);
  }

  String? decryptSensitiveRecord(String cipherText, String secretKey) {
    final decrypted = LocalAuthService.decryptLocalBackup(cipherText, secretKey);
    recordAuditEvent(
      eventCode: decrypted != null ? 'decrypt_ok' : 'decrypt_rejected',
      module: 'local_storage',
      allowed: decrypted != null,
    );
    return decrypted;
  }

  /// اختبار سلامة استعادة النسخ الاحتياطي المشفر قبل الاعتماد
  bool verifyBackupRecoveryRoundTrip({
    required String samplePayloadJson,
    required String passphrase,
  }) {
    final encrypted = LocalAuthService.encryptLocalBackup(samplePayloadJson, passphrase);
    if (!LocalBackupService.isEncryptedBackupContent(encrypted)) return false;
    final restored = LocalAuthService.decryptLocalBackup(encrypted, passphrase);
    final ok = restored == samplePayloadJson;
    recordAuditEvent(
      eventCode: ok ? 'backup_recovery_verified' : 'backup_recovery_failed',
      module: 'backup_recovery',
      allowed: ok,
    );
    return ok;
  }

  /// حماية الجلسة ومسح أي بيانات مؤقتة حساسة عند القفل أو الإغلاق
  void putEphemeralSessionValue(String key, String value) {
    _ephemeralSessionBuffer[key] = value;
  }

  String? getEphemeralSessionValue(String key) => _ephemeralSessionBuffer[key];

  void wipeSensitiveSessionTempData() {
    _ephemeralSessionBuffer.clear();
    recordAuditEvent(
      eventCode: 'session_temp_wiped',
      module: 'session_protection',
      allowed: true,
    );
  }
}
