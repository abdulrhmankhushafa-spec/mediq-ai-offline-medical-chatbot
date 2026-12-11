import 'dart:convert';
import '../data/database/mediq_database.dart';
import 'offline_security_privacy_service.dart';

/// نوع الحدث في التاريخ الطبي الزمني المتكامل (LongitudinalHealthRecordService — MEDIQ AI v3.2.0 / v4.0.0)
enum HealthRecordEntryType {
  diagnosis,
  symptom,
  medicationChange,
  labResult,
  vitalSign,
  doctorVisit,
  procedure,
}

/// مصدر المعلومة الصحية لضمان الشفافية الكاملة للمستخدم والطبيب
enum HealthRecordOrigin {
  userEntered,
  extractedFromReport,
  systemInferred,
}

class LongitudinalHealthEntry {
  final String id;
  final HealthRecordEntryType type;
  final HealthRecordOrigin origin;
  final String title;
  final String details;
  final DateTime occurredAt;
  final String? sourceLabel;
  final bool userConfirmed;

  const LongitudinalHealthEntry({
    required this.id,
    required this.type,
    required this.origin,
    required this.title,
    required this.details,
    required this.occurredAt,
    this.sourceLabel,
    bool? userConfirmed,
  }) : userConfirmed = userConfirmed ?? (origin != HealthRecordOrigin.systemInferred);

  String get originLabelAr {
    switch (origin) {
      case HealthRecordOrigin.userEntered:
        return 'أدخلها المستخدم';
      case HealthRecordOrigin.extractedFromReport:
        return 'مستخرجة من تقرير';
      case HealthRecordOrigin.systemInferred:
        return 'استنتجها النظام';
    }
  }

  LongitudinalHealthEntry copyWith({
    HealthRecordEntryType? type,
    HealthRecordOrigin? origin,
    String? title,
    String? details,
    DateTime? occurredAt,
    String? sourceLabel,
    bool? userConfirmed,
  }) {
    return LongitudinalHealthEntry(
      id: id,
      type: type ?? this.type,
      origin: origin ?? this.origin,
      title: title ?? this.title,
      details: details ?? this.details,
      occurredAt: occurredAt ?? this.occurredAt,
      sourceLabel: sourceLabel ?? this.sourceLabel,
      userConfirmed: userConfirmed ?? this.userConfirmed,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'origin': origin.name,
        'title': title,
        'details': details,
        'occurredAt': occurredAt.toIso8601String(),
        'sourceLabel': sourceLabel,
        'userConfirmed': userConfirmed,
      };

  factory LongitudinalHealthEntry.fromJson(Map<String, dynamic> json) {
    final typeName = (json['type'] ?? '').toString();
    final originName = (json['origin'] ?? '').toString();
    final parsedOrigin = HealthRecordOrigin.values.firstWhere(
      (e) => e.name == originName,
      orElse: () => HealthRecordOrigin.userEntered,
    );
    final rawConfirmed = json['userConfirmed'];
    return LongitudinalHealthEntry(
      id: (json['id'] ?? '').toString(),
      type: HealthRecordEntryType.values.firstWhere(
        (e) => e.name == typeName,
        orElse: () => HealthRecordEntryType.symptom,
      ),
      origin: parsedOrigin,
      title: (json['title'] ?? '').toString(),
      details: (json['details'] ?? '').toString(),
      occurredAt:
          DateTime.tryParse((json['occurredAt'] ?? '').toString()) ??
              DateTime.now(),
      sourceLabel: json['sourceLabel']?.toString(),
      userConfirmed: rawConfirmed is bool
          ? rawConfirmed
          : (parsedOrigin != HealthRecordOrigin.systemInferred),
    );
  }
}

/// خدمة التاريخ الطبي الزمني المتكامل (LongitudinalHealthRecordService — MEDIQ AI v4.0.0)
/// - حفظ دائم في قاعدة البيانات المحلية (مع قابلية حقن مخزن للاختبارات ومحاكاة إعادة التشغيل)
/// - منع تحويل المعلومات المستنتجة (systemInferred) إلى حقائق مؤكدة دون موافقة صريحة من المستخدم
/// - تطبيق صلاحيات OfflineSecurityPrivacyService قبل تمرير السجل للمحادثة

/// سجل مراجعة وتدقيق التعديلات على السجل الصحي الزمني (Phase 4 — MEDIQ AI v4.1)
class HealthRecordRevision {
  final String entryId;
  final String action; // 'created' | 'edited' | 'confirmed' | 'deleted'
  final DateTime timestamp;
  final String? previousTitle;
  final String? newTitle;
  final String? previousDetails;
  final String? newDetails;
  final String actor;

  const HealthRecordRevision({
    required this.entryId,
    required this.action,
    required this.timestamp,
    this.previousTitle,
    this.newTitle,
    this.previousDetails,
    this.newDetails,
    this.actor = 'user',
  });

  Map<String, dynamic> toJson() => {
        'entryId': entryId,
        'action': action,
        'timestamp': timestamp.toIso8601String(),
        'previousTitle': previousTitle,
        'newTitle': newTitle,
        'previousDetails': previousDetails,
        'newDetails': newDetails,
        'actor': actor,
      };

  factory HealthRecordRevision.fromJson(Map<String, dynamic> json) {
    return HealthRecordRevision(
      entryId: (json['entryId'] ?? '').toString(),
      action: (json['action'] ?? 'edited').toString(),
      timestamp: DateTime.tryParse((json['timestamp'] ?? '').toString()) ?? DateTime.now(),
      previousTitle: json['previousTitle']?.toString(),
      newTitle: json['newTitle']?.toString(),
      previousDetails: json['previousDetails']?.toString(),
      newDetails: json['newDetails']?.toString(),
      actor: (json['actor'] ?? 'user').toString(),
    );
  }
}

class LongitudinalHealthRecordService {
  LongitudinalHealthRecordService._();
  static final LongitudinalHealthRecordService instance =
      LongitudinalHealthRecordService._();

  static const String _storageKey = 'longitudinal_health_record_v4';

  final List<LongitudinalHealthEntry> _entries = [];
  final List<HealthRecordRevision> _revisions = [];

  List<HealthRecordRevision> get revisionHistory => List.unmodifiable(_revisions);
  Future<void> Function(String key, String value)? _customWriter;
  Future<String?> Function(String key)? _customReader;

  List<LongitudinalHealthEntry> get timeline => List.unmodifiable(_entries);

  List<LongitudinalHealthEntry> get confirmedFacts =>
      _entries.where((e) => e.userConfirmed).toList(growable: false);

  List<LongitudinalHealthEntry> get pendingInferredEntries =>
      _entries.where((e) => !e.userConfirmed).toList(growable: false);

  /// حقن مخزن مخصص للاختبارات الآلية (لمحاكاة الإغلاق وإعادة التشغيل بدون الاعتماد على نظام ملفات الجهاز)
  void configureStorageForTesting({
    Future<void> Function(String key, String value)? writer,
    Future<String?> Function(String key)? reader,
  }) {
    _customWriter = writer;
    _customReader = reader;
  }

  void clearAll() {
    _entries.clear();
    _revisions.clear();
  }

  void addEntry(LongitudinalHealthEntry entry) {
    // Enforce rule: systemInferred entries always start unconfirmed until explicit user approval
    final safeEntry = entry.origin == HealthRecordOrigin.systemInferred
        ? entry.copyWith(userConfirmed: false)
        : entry;
    _entries.removeWhere((e) => e.id == safeEntry.id);
    _entries.add(safeEntry);
    _entries.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    _revisions.add(HealthRecordRevision(
      entryId: safeEntry.id,
      action: 'created',
      timestamp: DateTime.now(),
      newTitle: safeEntry.title,
      newDetails: safeEntry.details,
      actor: safeEntry.origin == HealthRecordOrigin.systemInferred ? 'system' : 'user',
    ));
  }

  Future<void> addEntryAndPersist(LongitudinalHealthEntry entry) async {
    addEntry(entry);
    await persist();
  }

  /// اعتماد معلومة مستنتجة أو مستخرجة فقط بموافقة صريحة من المستخدم
  bool confirmInferredEntry(String id, {required bool userApproved}) {
    if (!userApproved) return false;
    final idx = _entries.indexWhere((e) => e.id == id);
    if (idx == -1) return false;
    final prev = _entries[idx];
    _entries[idx] = prev.copyWith(userConfirmed: true);
    _revisions.add(HealthRecordRevision(
      entryId: prev.id,
      action: 'confirmed',
      timestamp: DateTime.now(),
      previousTitle: prev.title,
      newTitle: prev.title,
      actor: 'user',
    ));
    return true;
  }

  /// حفظ نتائج مستخرجة من تقرير طبي فقط بعد موافقة صريحة من المستخدم
  bool addExtractedReportEntry(
    LongitudinalHealthEntry entry, {
    required bool userApproved,
  }) {
    if (!userApproved) return false;
    addEntry(entry.copyWith(
      origin: HealthRecordOrigin.extractedFromReport,
      userConfirmed: true,
    ));
    return true;
  }

  bool editEntry(LongitudinalHealthEntry updated) {
    final idx = _entries.indexWhere((e) => e.id == updated.id);
    if (idx == -1) return false;
    // Prevent silent promotion of unconfirmed inferred entries without explicit confirmation
    final existing = _entries[idx];
    final safeUpdated =
        (existing.origin == HealthRecordOrigin.systemInferred &&
                !existing.userConfirmed &&
                updated.origin != HealthRecordOrigin.systemInferred)
            ? updated.copyWith(
                origin: existing.origin,
                userConfirmed: false,
              )
            : updated;
    _entries[idx] = safeUpdated;
    _entries.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    _revisions.add(HealthRecordRevision(
      entryId: safeUpdated.id,
      action: 'edited',
      timestamp: DateTime.now(),
      previousTitle: existing.title,
      newTitle: safeUpdated.title,
      previousDetails: existing.details,
      newDetails: safeUpdated.details,
      actor: 'user',
    ));
    return true;
  }

  bool deleteEntry(String id) {
    final idx = _entries.indexWhere((e) => e.id == id);
    if (idx == -1) return false;
    final removed = _entries.removeAt(idx);
    _revisions.add(HealthRecordRevision(
      entryId: removed.id,
      action: 'deleted',
      timestamp: DateTime.now(),
      previousTitle: removed.title,
      previousDetails: removed.details,
      actor: 'user',
    ));
    return true;
  }

  /// حفظ دائم للسجل الصحي الزمني بالكامل في التخزين المحلي
  Future<void> persist() async {
    final encoded = jsonEncode(exportJson());
    if (_customWriter != null) {
      await _customWriter!(_storageKey, encoded);
      return;
    }
    try {
      await MediqDatabase.instance.setSetting(_storageKey, encoded);
    } catch (_) {}
  }

  /// تحميل السجل الصحي الزمني الدائم عند بدء تشغيل التطبيق
  Future<void> load() async {
    try {
      final raw = _customReader != null
          ? await _customReader!(_storageKey)
          : await MediqDatabase.instance.getSetting(_storageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          importJson(decoded);
        }
      }
    } catch (_) {}
  }

  /// بناء سياق مختصر من التاريخ الطبي لربطه بالمحادثة فقط عند موافقة المستخدم وصلاحية الخصوصية
  /// (يمرر الحقائق المؤكدة فقط ولا يمرر الاستنتاجات غير المعتمدة)
  String buildAuthorizedChatContext({
    required bool userConsented,
    bool inEnglish = false,
    int maxItems = 5,
    bool enforcePrivacyPermission = true,
  }) {
    if (!userConsented || _entries.isEmpty) return '';
    if (enforcePrivacyPermission &&
        !OfflineSecurityPrivacyService.instance
            .hasPermission(DataPermissionScope.longitudinalTimeline)) {
      OfflineSecurityPrivacyService.instance.recordAuditEvent(
        eventCode: 'timeline_read_blocked_by_permission',
        module: 'longitudinal_health_record',
        allowed: false,
      );
      return '';
    }

    final confirmed = confirmedFacts;
    if (confirmed.isEmpty) return '';

    OfflineSecurityPrivacyService.instance.recordAuditEvent(
      eventCode: 'timeline_read_authorized',
      module: 'longitudinal_health_record',
      allowed: true,
    );

    final recent = confirmed.take(maxItems).map((e) {
      final dateStr =
          '${e.occurredAt.year}-${e.occurredAt.month.toString().padLeft(2, '0')}-${e.occurredAt.day.toString().padLeft(2, '0')}';
      return '${e.title} ($dateStr)';
    }).join(inEnglish ? '; ' : '؛ ');
    return inEnglish
        ? 'Patient Timeline (Consented): $recent'
        : 'ملخص التاريخ الطبي (بموافقة المستخدم): $recent';
  }

  List<LongitudinalHealthEntry> filterByType(HealthRecordEntryType type) =>
      _entries.where((e) => e.type == type).toList();

  List<LongitudinalHealthEntry> filterByOrigin(HealthRecordOrigin origin) =>
      _entries.where((e) => e.origin == origin).toList();

  List<Map<String, dynamic>> exportJson() =>
      _entries.map((e) => e.toJson()).toList();

  void importJson(List<dynamic> rawList) {
    _entries.clear();
    for (final item in rawList) {
      if (item is Map) {
        _entries.add(
          LongitudinalHealthEntry.fromJson(Map<String, dynamic>.from(item)),
        );
      }
    }
    _entries.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
  }
}
