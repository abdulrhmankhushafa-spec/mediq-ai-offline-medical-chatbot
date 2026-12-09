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

/// خدمة حفظ ومقارنة الفحوصات المخبرية عبر الزمن محلياً في SQLite
class LabTrendService {
  LabTrendService._();
  static final LabTrendService instance = LabTrendService._();

  static const String _key = 'lab_trend_history_v1';
  List<LabTrendEntry> _history = [];

  List<LabTrendEntry> get history => List.unmodifiable(_history);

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

      // Find most recent previous reading for this marker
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

      // Prepend newest reading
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

    // Keep last 80 lab entries
    if (_history.length > 80) {
      _history = _history.sublist(0, 80);
    }

    await MediqDatabase.instance.setSetting(
      _key,
      jsonEncode(_history.map((e) => e.toJson()).toList()),
    );

    return enriched;
  }
}
