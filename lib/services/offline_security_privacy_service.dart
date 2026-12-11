import 'dart:convert';
import '../data/database/mediq_database.dart';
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

  factory PrivacyAuditEvent.fromJson(Map<String, dynamic> json) {
    return PrivacyAuditEvent(
      eventCode: (json['eventCode'] ?? 'unknown').toString(),
      module: (json['module'] ?? 'unknown').toString(),
      allowed: json['allowed'] == true,
      timestamp: DateTime.tryParse((json['timestamp'] ?? '').toString()) ??
          DateTime.now(),
    );
  }
}

/// منظومة الأمن والخصوصية المحلية (OfflineSecurityPrivacyService — MEDIQ AI v4.0.0)
/// - تشفير الحمولة الحساسة عبر AES-256-GCM (PBKDF2-HMAC-SHA256) مع توافق عكسي وترحيل للنسخ القديمة
/// - صلاحيات وصول الخدمات للبيانات الصحية قابلة للحفظ والاستعادة
/// - سجل تدقيق آمن خالٍ من البيانات الصحية (PHI-Free Audit Log) قابل للحفظ والاستعادة
/// - التحقق من استعادة النسخ الاحتياطية المشفرة وحماية الجلسات المؤقتة
class OfflineSecurityPrivacyService {
  OfflineSecurityPrivacyService._();
  static final OfflineSecurityPrivacyService instance =
      OfflineSecurityPrivacyService._();

  static const String _storageKey = 'privacy_permissions_and_audit_v4';

  final Map<DataPermissionScope, bool> _permissions = {
    DataPermissionScope.personalHealthProfile: false,
    DataPermissionScope.longitudinalTimeline: false,
    DataPermissionScope.medicationSchedule: true,
    DataPermissionScope.chatHistory: true,
    DataPermissionScope.ocrDocuments: true,
  };

  final List<PrivacyAuditEvent> _auditLog = [];
  final Map<String, String> _ephemeralSessionBuffer = {};

  Future<void> Function(String key, String value)? _customWriter;
  Future<String?> Function(String key)? _customReader;

  List<PrivacyAuditEvent> get auditLog => List.unmodifiable(_auditLog);

  void configureStorageForTesting({
    Future<void> Function(String key, String value)? writer,
    Future<String?> Function(String key)? reader,
  }) {
    _customWriter = writer;
    _customReader = reader;
  }

  bool hasPermission(DataPermissionScope scope) => _permissions[scope] ?? false;

  void setPermission(DataPermissionScope scope, bool allowed) {
    _permissions[scope] = allowed;
    recordAuditEvent(
      eventCode: 'permission_${scope.name}_${allowed ? "granted" : "revoked"}',
      module: 'privacy_permissions',
      allowed: allowed,
    );
  }

  Future<void> setPermissionAndPersist(DataPermissionScope scope, bool allowed) async {
    setPermission(scope, allowed);
    await persistState();
  }

  /// تصدير الصلاحيات وسجل التدقيق (خالٍ تماماً من البيانات الصحية) للنسخ الاحتياطي
  Map<String, dynamic> exportStateJson() => {
        'permissions': {
          for (final entry in _permissions.entries) entry.key.name: entry.value,
        },
        'auditLog': _auditLog.map((e) => e.toJson()).toList(),
      };

  /// استعادة الصلاحيات وسجل التدقيق من النسخ الاحتياطي أو التخزين المحلي
  void importStateJson(Map<String, dynamic> data) {
    final perms = data['permissions'];
    if (perms is Map) {
      for (final scope in DataPermissionScope.values) {
        final v = perms[scope.name];
        if (v is bool) {
          _permissions[scope] = v;
        }
      }
    }
    final logs = data['auditLog'];
    if (logs is List) {
      _auditLog.clear();
      for (final item in logs) {
        if (item is Map) {
          _auditLog.add(PrivacyAuditEvent.fromJson(Map<String, dynamic>.from(item)));
        }
      }
      if (_auditLog.length > 200) {
        _auditLog.removeRange(0, _auditLog.length - 200);
      }
    }
  }

  Future<void> persistState() async {
    final encoded = jsonEncode(exportStateJson());
    if (_customWriter != null) {
      await _customWriter!(_storageKey, encoded);
      return;
    }
    try {
      await MediqDatabase.instance.setSetting(_storageKey, encoded);
    } catch (_) {}
  }

  Future<void> loadState() async {
    try {
      final raw = _customReader != null
          ? await _customReader!(_storageKey)
          : await MediqDatabase.instance.getSetting(_storageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          importStateJson(Map<String, dynamic>.from(decoded));
        }
      }
    } catch (_) {}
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

  /// تشفير سجل حساس محلياً عبر AES-256-GCM المعتمد (v4.0.0)
  Future<String> encryptSensitiveRecordAesGcm(String plainJson, String secretKey) async {
    recordAuditEvent(
      eventCode: 'encrypt_sensitive_payload_aesgcm',
      module: 'local_storage',
      allowed: true,
    );
    return LocalAuthService.encryptLocalBackupAesGcm(plainJson, secretKey);
  }

  /// فك تشفير سجل حساس (يدعم AES-256-GCM V2 والترحيل العكسي من V1)
  Future<String?> decryptSensitiveRecordAesGcm(String cipherText, String secretKey) async {
    final decrypted = await LocalAuthService.decryptLocalBackupAny(cipherText, secretKey);
    recordAuditEvent(
      eventCode: decrypted != null ? 'decrypt_aesgcm_ok' : 'decrypt_aesgcm_rejected',
      module: 'local_storage',
      allowed: decrypted != null,
    );
    return decrypted;
  }

  /// واجهة متوافقة عكسياً (للاختبارات المتزامنة القديمة)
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

  /// اختبار سلامة استعادة النسخ الاحتياطي المشفر بـ AES-256-GCM قبل الاعتماد
  Future<bool> verifyBackupRecoveryRoundTripAesGcm({
    required String samplePayloadJson,
    required String passphrase,
  }) async {
    final encrypted = await LocalAuthService.encryptLocalBackupAesGcm(
      samplePayloadJson,
      passphrase,
    );
    if (!LocalBackupService.isEncryptedBackupContent(encrypted)) return false;
    final restored = await LocalAuthService.decryptLocalBackupAny(encrypted, passphrase);
    final ok = restored == samplePayloadJson;
    recordAuditEvent(
      eventCode: ok ? 'backup_recovery_aesgcm_verified' : 'backup_recovery_aesgcm_failed',
      module: 'backup_recovery',
      allowed: ok,
    );
    return ok;
  }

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
