enum VitalMetricType {
  bloodPressure,
  bloodGlucose,
  weight,
  pulse,
  temperature,
  oxygenSaturation,
}

enum VitalTrendDirection {
  insufficientData,
  stable,
  rising,
  falling,
}

enum VitalAlertLevel {
  normal,
  monitor,
  needsMedicalEvaluation,
  urgentEmergency,
}

class VitalReadingRecord {
  final VitalMetricType type;
  final double primaryValue; // systolic for BP, mg/dL for glucose, kg, bpm, C, %
  final double? secondaryValue; // diastolic for BP
  final String unit;
  final DateTime recordedAt;
  final String? note;

  const VitalReadingRecord({
    required this.type,
    required this.primaryValue,
    this.secondaryValue,
    required this.unit,
    required this.recordedAt,
    this.note,
  });

  String formatValue() {
    if (type == VitalMetricType.bloodPressure && secondaryValue != null) {
      return '${primaryValue.toStringAsFixed(0)}/${secondaryValue!.toStringAsFixed(0)} $unit';
    }
    return '${primaryValue.toStringAsFixed(1)} $unit';
  }

  Map<String, dynamic> toJson() => {
        'type': type.name,
        'primaryValue': primaryValue,
        'secondaryValue': secondaryValue,
        'unit': unit,
        'recordedAt': recordedAt.toIso8601String(),
        'note': note,
      };

  factory VitalReadingRecord.fromJson(Map<String, dynamic> json) {
    final typeName = (json['type'] ?? '').toString();
    final matchedType = VitalMetricType.values.firstWhere(
      (e) => e.name == typeName,
      orElse: () => VitalMetricType.bloodPressure,
    );
    return VitalReadingRecord(
      type: matchedType,
      primaryValue: (json['primaryValue'] is num)
          ? (json['primaryValue'] as num).toDouble()
          : double.tryParse(json['primaryValue']?.toString() ?? '') ?? 0.0,
      secondaryValue: (json['secondaryValue'] is num)
          ? (json['secondaryValue'] as num).toDouble()
          : double.tryParse(json['secondaryValue']?.toString() ?? ''),
      unit: (json['unit'] ?? '').toString(),
      recordedAt:
          DateTime.tryParse((json['recordedAt'] ?? '').toString()) ??
              DateTime.now(),
      note: json['note']?.toString(),
    );
  }
}

class VitalTrendReport {
  final VitalMetricType type;
  final VitalReadingRecord? latest;
  final VitalReadingRecord? previous;
  final double? deltaPrimary;
  final VitalTrendDirection trend;
  final VitalAlertLevel alertLevel;
  final String summaryAr;
  final String summaryEn;

  const VitalTrendReport({
    required this.type,
    this.latest,
    this.previous,
    this.deltaPrimary,
    required this.trend,
    required this.alertLevel,
    required this.summaryAr,
    required this.summaryEn,
  });
}

/// نظام المتابعة الصحية الزمنية للقياسات الحيوية (HealthMonitoringService — MEDIQ AI v2.7.0 / v3.0.0)
/// يتابع الضغط والسكر والوزن والنبض والحرارة والأكسجين، يكشف الاتجاهات والقيم غير المعتادة
/// دون إصدار تشخيص طبي تلقائي، ويولّد ملخصاً منظماً لزيارة الطبيب مع حفظ محلي كامل.
class HealthMonitoringService {
  HealthMonitoringService._();
  static final HealthMonitoringService instance = HealthMonitoringService._();

  final List<VitalReadingRecord> _readings = [];

  List<VitalReadingRecord> get allReadings => List.unmodifiable(_readings);

  void clearAll() => _readings.clear();

  void recordReading(VitalReadingRecord reading) {
    _readings.add(reading);
    _readings.sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
  }

  List<Map<String, dynamic>> exportToJsonList() =>
      _readings.map((r) => r.toJson()).toList();

  void importFromJsonList(List<dynamic> rawList) {
    _readings.clear();
    for (final item in rawList) {
      if (item is Map) {
        _readings.add(VitalReadingRecord.fromJson(Map<String, dynamic>.from(item)));
      }
    }
    _readings.sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
  }

  List<VitalReadingRecord> readingsFor(VitalMetricType type) =>
      _readings.where((r) => r.type == type).toList();

  /// تقييم مستوى التنبيه للقراءة الواحدة دون إصدار تشخيص تلقائي
  static VitalAlertLevel evaluateReadingAlert(VitalReadingRecord r) {
    switch (r.type) {
      case VitalMetricType.bloodPressure:
        final sys = r.primaryValue;
        final dia = r.secondaryValue ?? 80;
        if (sys >= 180 || dia >= 120 || sys < 85) {
          return VitalAlertLevel.urgentEmergency;
        }
        if (sys >= 140 || dia >= 90 || sys < 95) {
          return VitalAlertLevel.needsMedicalEvaluation;
        }
        if (sys >= 130 || dia >= 80) return VitalAlertLevel.monitor;
        return VitalAlertLevel.normal;
      case VitalMetricType.bloodGlucose:
        if (r.primaryValue < 54 || r.primaryValue >= 300) {
          return VitalAlertLevel.urgentEmergency;
        }
        if (r.primaryValue < 70 || r.primaryValue >= 180) {
          return VitalAlertLevel.needsMedicalEvaluation;
        }
        if (r.primaryValue >= 126) return VitalAlertLevel.monitor;
        return VitalAlertLevel.normal;
      case VitalMetricType.oxygenSaturation:
        if (r.primaryValue < 90) return VitalAlertLevel.urgentEmergency;
        if (r.primaryValue < 94) return VitalAlertLevel.needsMedicalEvaluation;
        return VitalAlertLevel.normal;
      case VitalMetricType.temperature:
        if (r.primaryValue >= 40.0 || r.primaryValue < 35.0) {
          return VitalAlertLevel.urgentEmergency;
        }
        if (r.primaryValue >= 38.5) {
          return VitalAlertLevel.needsMedicalEvaluation;
        }
        if (r.primaryValue >= 37.6) return VitalAlertLevel.monitor;
        return VitalAlertLevel.normal;
      case VitalMetricType.pulse:
        if (r.primaryValue >= 130 || r.primaryValue < 45) {
          return VitalAlertLevel.urgentEmergency;
        }
        if (r.primaryValue > 100 || r.primaryValue < 55) {
          return VitalAlertLevel.needsMedicalEvaluation;
        }
        return VitalAlertLevel.normal;
      case VitalMetricType.weight:
        return VitalAlertLevel.normal;
    }
  }

  /// تحليل الاتجاه الزمني ومقارنة القراءة الحالية بالسابقة
  VitalTrendReport analyzeTrend(VitalMetricType type) {
    final list = readingsFor(type);
    if (list.isEmpty) {
      return VitalTrendReport(
        type: type,
        trend: VitalTrendDirection.insufficientData,
        alertLevel: VitalAlertLevel.normal,
        summaryAr: 'لا توجد قراءات مسجلة بعد لهذا القياس.',
        summaryEn: 'No readings recorded yet for this metric.',
      );
    }

    final latest = list.last;
    final previous = list.length >= 2 ? list[list.length - 2] : null;
    final alert = evaluateReadingAlert(latest);
    final delta = previous == null ? null : latest.primaryValue - previous.primaryValue;

    VitalTrendDirection trend = VitalTrendDirection.insufficientData;
    if (delta != null) {
      final threshold = type == VitalMetricType.temperature ? 0.4 : 3.0;
      if (delta.abs() < threshold) {
        trend = VitalTrendDirection.stable;
      } else if (delta > 0) {
        trend = VitalTrendDirection.rising;
      } else {
        trend = VitalTrendDirection.falling;
      }
    }

    final alertNoteAr = alert == VitalAlertLevel.urgentEmergency
        ? ' ⚠️ قراءة مرتفعة/منخفضة بدرجة تستدعي تقييماً طبياً عاجلاً.'
        : (alert == VitalAlertLevel.needsMedicalEvaluation
            ? ' ℹ️ قراءة خارج النطاق المعتاد وتستدعي المتابعة مع الطبيب (ملاحظة رصدية وليست تشخيصاً).'
            : '');
    final alertNoteEn = alert == VitalAlertLevel.urgentEmergency
        ? ' ⚠️ Reading requires urgent medical evaluation.'
        : (alert == VitalAlertLevel.needsMedicalEvaluation
            ? ' ℹ️ Reading is outside the typical range and warrants physician review (observational trend, not a diagnosis).'
            : '');

    return VitalTrendReport(
      type: type,
      latest: latest,
      previous: previous,
      deltaPrimary: delta,
      trend: trend,
      alertLevel: alert,
      summaryAr: 'آخر قراءة: ${latest.formatValue()}$alertNoteAr',
      summaryEn: 'Latest reading: ${latest.formatValue()}$alertNoteEn',
    );
  }

  /// توليد ملخص طبي منظم لزيارة الطبيب من القياسات المسجلة
  String generateDoctorVisitSummary({required bool inEnglish}) {
    final buf = StringBuffer();
    buf.writeln(
      inEnglish
          ? 'MEDIQ AI — Doctor Visit Vital Summary (Observational Log, Not a Diagnosis)'
          : 'MEDIQ AI — ملخص القياسات الحيوية لزيارة الطبيب (سجل متابعة وليس تشخيصاً طبياً)',
    );
    for (final metric in VitalMetricType.values) {
      final report = analyzeTrend(metric);
      if (report.latest != null) {
        buf.writeln(
          '- ${metric.name}: ${inEnglish ? report.summaryEn : report.summaryAr}',
        );
      }
    }
    return buf.toString().trim();
  }
}
