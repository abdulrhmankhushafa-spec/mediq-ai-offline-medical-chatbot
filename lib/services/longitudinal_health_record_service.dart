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

  const LongitudinalHealthEntry({
    required this.id,
    required this.type,
    required this.origin,
    required this.title,
    required this.details,
    required this.occurredAt,
    this.sourceLabel,
  });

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

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'origin': origin.name,
        'title': title,
        'details': details,
        'occurredAt': occurredAt.toIso8601String(),
        'sourceLabel': sourceLabel,
      };

  factory LongitudinalHealthEntry.fromJson(Map<String, dynamic> json) {
    final typeName = (json['type'] ?? '').toString();
    final originName = (json['origin'] ?? '').toString();
    return LongitudinalHealthEntry(
      id: (json['id'] ?? '').toString(),
      type: HealthRecordEntryType.values.firstWhere(
        (e) => e.name == typeName,
        orElse: () => HealthRecordEntryType.symptom,
      ),
      origin: HealthRecordOrigin.values.firstWhere(
        (e) => e.name == originName,
        orElse: () => HealthRecordOrigin.userEntered,
      ),
      title: (json['title'] ?? '').toString(),
      details: (json['details'] ?? '').toString(),
      occurredAt:
          DateTime.tryParse((json['occurredAt'] ?? '').toString()) ??
              DateTime.now(),
      sourceLabel: json['sourceLabel']?.toString(),
    );
  }
}

/// خدمة التاريخ الطبي الزمني المتكامل (LongitudinalHealthRecordService)
/// تنظم التشخيصات والأعراض والأدوية والتحاليل والقياسات والزيارات والعمليات زمنياً مع توثيق مصدر كل معلومة.
class LongitudinalHealthRecordService {
  LongitudinalHealthRecordService._();
  static final LongitudinalHealthRecordService instance =
      LongitudinalHealthRecordService._();

  final List<LongitudinalHealthEntry> _entries = [];

  List<LongitudinalHealthEntry> get timeline => List.unmodifiable(_entries);

  void clearAll() => _entries.clear();

  void addEntry(LongitudinalHealthEntry entry) {
    _entries.removeWhere((e) => e.id == entry.id);
    _entries.add(entry);
    _entries.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
  }

  bool editEntry(LongitudinalHealthEntry updated) {
    final idx = _entries.indexWhere((e) => e.id == updated.id);
    if (idx == -1) return false;
    _entries[idx] = updated;
    _entries.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    return true;
  }

  bool deleteEntry(String id) {
    final before = _entries.length;
    _entries.removeWhere((e) => e.id == id);
    return _entries.length < before;
  }

  /// بناء سياق مختصر من التاريخ الطبي لربطه بالمحادثة فقط عند موافقة المستخدم الصريحة
  String buildAuthorizedChatContext({
    required bool userConsented,
    bool inEnglish = false,
    int maxItems = 5,
  }) {
    if (!userConsented || _entries.isEmpty) return '';
    final recent = _entries.take(maxItems).map((e) {
      final dateStr = '${e.occurredAt.year}-${e.occurredAt.month.toString().padLeft(2, '0')}-${e.occurredAt.day.toString().padLeft(2, '0')}';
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
