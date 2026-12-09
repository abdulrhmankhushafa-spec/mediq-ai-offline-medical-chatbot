import 'dart:convert';
import '../data/database/mediq_database.dart';

class LabTrendEntry {
  final String nameEn;
  final String nameAr;
  final double value;
  final String unit;
  final String status;
  final String date;

  const LabTrendEntry({
    required this.nameEn,
    required this.nameAr,
    required this.value,
    required this.unit,
    required this.status,
    required this.date,
  });

  Map<String, dynamic> toJson() => {
        'nameEn': nameEn,
        'nameAr': nameAr,
        'value': value,
        'unit': unit,
        'status': status,
        'date': date,
      };

  factory LabTrendEntry.fromJson(Map<String, dynamic> j) => LabTrendEntry(
        nameEn: j['nameEn']?.toString() ?? '',
        nameAr: j['nameAr']?.toString() ?? '',
        value: (j['value'] as num?)?.toDouble() ?? 0.0,
        unit: j['unit']?.toString() ?? '',
        status: j['status']?.toString() ?? 'normal',
        date: j['date']?.toString() ?? '',
      );
}

/// خدمة حفظ ومقارنة وتتبع الفحوصات المخبرية عبر الزمن محلياً في SQLite
class LabTrendService {
  LabTrendService._();
  static final LabTrendService instance = LabTrendService._();

  static const String _key = 'lab_trend_history_v1';
  List<LabTrendEntry> _history = [];

  List<LabTrendEntry> get history => List.unmodifiable(_history);

  List<String> get distinctTestNames {
    final seen = <String>{};
    final out = <String>[];
    for (final h in _history) {
      if (h.nameEn.isNotEmpty && seen.add(h.nameEn)) {
        out.add(h.nameEn);
      }
    }
    return out;
  }

  /// إرجاع قراءات فحص محدد مرتّبة زمنياً (من الأقدم إلى الأحدث للرسم البياني)
  List<LabTrendEntry> seriesForTest(String nameEn) {
    return _history
        .where((e) => e.nameEn == nameEn)
        .toList()
        .reversed
        .toList();
  }

  Future<void> load() async {
    try {
      final raw = await MediqDatabase.instance.getSetting(_key);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw) as List;
        _history = decoded
            .map((e) => LabTrendEntry.fromJson(e as Map<String, dynamic>))
            .toList();
      }
    } catch (_) {}
  }

  Future<void> _persist() async {
    if (_history.length > 100) {
      _history = _history.sublist(0, 100);
    }
    await MediqDatabase.instance.setSetting(
      _key,
      jsonEncode(_history.map((e) => e.toJson()).toList()),
    );
  }

  /// إدخال قراءة مخبرية يدوياً (مثل السكر المنزلي، الهيموجلوبين، التراكمي، الضغط)
  Future<void> addManualEntry({
    required String nameEn,
    required String nameAr,
    required double value,
    required String unit,
    required double minNormal,
    required double maxNormal,
  }) async {
    if (_history.isEmpty) await load();
    final now = DateTime.now();
    final dateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final status = value < minNormal
        ? 'low'
        : value > maxNormal
            ? 'high'
            : 'normal';

    _history.insert(
      0,
      LabTrendEntry(
        nameEn: nameEn,
        nameAr: nameAr,
        value: value,
        unit: unit,
        status: status,
        date: dateStr,
      ),
    );
    await _persist();
  }

  Future<void> deleteEntry(int index) async {
    if (index < 0 || index >= _history.length) return;
    _history.removeAt(index);
    await _persist();
  }

  List<Map<String, dynamic>> exportList() =>
      _history.map((e) => e.toJson()).toList();

  Future<void> importList(List<dynamic> items) async {
    _history = items
        .whereType<Map<String, dynamic>>()
        .map(LabTrendEntry.fromJson)
        .toList();
    await _persist();
  }

  /// تسجيل نتائج فحص جديد وإرجاع مقارنة مع آخر قراءة سابقة لكل مؤشر
  Future<List<Map<String, dynamic>>> recordAndCompare(
    List<Map<String, dynamic>> labCards,
  ) async {
    if (_history.isEmpty) await load();
    final now = DateTime.now();
    final dateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    final enriched = <Map<String, dynamic>>[];

    for (final card in labCards) {
      final nameEn = card['nameEn']?.toString() ?? '';
      final val = (card['value'] as num?)?.toDouble() ?? 0.0;
      final copy = Map<String, dynamic>.from(card);

      LabTrendEntry? prev;
      for (final h in _history) {
        if (h.nameEn == nameEn) {
          prev = h;
          break;
        }
      }

      if (prev != null) {
        final diff = val - prev.value;
        copy['prevValue'] = prev.value;
        copy['prevDate'] = prev.date;
        copy['delta'] = diff;
      }

      enriched.add(copy);

      _history.insert(
        0,
        LabTrendEntry(
          nameEn: nameEn,
          nameAr: card['nameAr']?.toString() ?? nameEn,
          value: val,
          unit: card['unit']?.toString() ?? '',
          status: card['status']?.toString() ?? 'normal',
          date: dateStr,
        ),
      );
    }

    await _persist();
    return enriched;
  }
}
