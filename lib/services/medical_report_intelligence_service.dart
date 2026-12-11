import 'evidence_verifier_service.dart';
import 'medical_conflict_resolver_service.dart';
import 'medical_ocr_analyzer.dart';

/// سجل فحص مخبري منظم مع التاريخ واسم المختبر والوحدة والمجال المرجعي (MEDIQ AI v2.3)
class StructuredLabEntry {
  final String testName;
  final double value;
  final String unit;
  final double? refMin;
  final double? refMax;
  final String status; // 'normal', 'high', 'low', 'unclassified_missing_unit'
  final bool hasMissingUnitWarning;
  final DateTime reportDate;
  final String labName;
  final bool userVerified;

  const StructuredLabEntry({
    required this.testName,
    required this.value,
    required this.unit,
    this.refMin,
    this.refMax,
    required this.status,
    required this.hasMissingUnitWarning,
    required this.reportDate,
    required this.labName,
    this.userVerified = false,
  });

  StructuredLabEntry copyWith({
    double? value,
    String? unit,
    double? refMin,
    double? refMax,
    String? status,
    bool? hasMissingUnitWarning,
    bool? userVerified,
  }) {
    return StructuredLabEntry(
      testName: testName,
      value: value ?? this.value,
      unit: unit ?? this.unit,
      refMin: refMin ?? this.refMin,
      refMax: refMax ?? this.refMax,
      status: status ?? this.status,
      hasMissingUnitWarning: hasMissingUnitWarning ?? this.hasMissingUnitWarning,
      reportDate: reportDate,
      labName: labName,
      userVerified: userVerified ?? this.userVerified,
    );
  }
}

class TimelineComparisonItem {
  final String testName;
  final bool comparable;
  final String? incompatibilityReason;
  final LabDeltaResult? deltaResult;
  final MedicalConflictReport rangeConflict;

  const TimelineComparisonItem({
    required this.testName,
    required this.comparable,
    this.incompatibilityReason,
    this.deltaResult,
    this.rangeConflict = MedicalConflictReport.none,
  });
}

class StructuredMedicalReport {
  final MedicalReportType reportType;
  final String sanitizedText;
  final String labName;
  final DateTime? reportDate;
  final OcrQualityAssessment ocrQuality;
  final List<StructuredLabEntry> entries;
  final List<String> unreadableLines;
  final bool hadPromptInjectionStripped;

  const StructuredMedicalReport({
    required this.reportType,
    required this.sanitizedText,
    required this.labName,
    required this.reportDate,
    required this.ocrQuality,
    required this.entries,
    required this.unreadableLines,
    required this.hadPromptInjectionStripped,
  });

  bool get needsUserReviewBeforeInterpretation =>
      ocrQuality.needsManualReview ||
      unreadableLines.isNotEmpty ||
      entries.any((e) => e.hasMissingUnitWarning);
}

/// خدمة ذكاء التقارير الطبية والمقارنة الزمنية (MedicalReportIntelligenceService — MEDIQ AI v2.3)
/// - تنقي نص التقرير من محاولات حقن الأوامر قبل التحليل
/// - تستخرج اسم المختبر، تاريخ التقرير، نوع التقرير، القيم، الوحدات، والمجالات المرجعية
/// - تمنع تفسير أي نتيجة تفتقد وحدتها أو بياناتها الضرورية دون تنبيه صريح
/// - تدعم التصحيح اليدوي للقيم من المستخدم قبل اعتماد التحليل
/// - تحتفظ بسجل زمني للمقارنة مع الفحوصات السابقة مع مراعاة اختلاف الوحدات والمختبرات
class MedicalReportIntelligenceService {
  MedicalReportIntelligenceService._();
  static final MedicalReportIntelligenceService instance =
      MedicalReportIntelligenceService._();

  final List<StructuredLabEntry> _timelineHistory = [];

  List<StructuredLabEntry> get timelineHistory => List.unmodifiable(_timelineHistory);

  void clearHistory() => _timelineHistory.clear();

  static final RegExp _dateRx = RegExp(
    r'\b(20\d{2})[-/](0?[1-9]|1[0-2])[-/](0?[1-9]|[12]\d|3[01])\b|\b(0?[1-9]|[12]\d|3[01])[-/](0?[1-9]|1[0-2])[-/](20\d{2})\b',
  );

  static final RegExp _labNameRx = RegExp(
    r'(?:^|\n)\s*(?:lab(?:oratory)?|مختبر|مختبرات|معمل)\s*[:\-]?\s*([^\n]{3,60})',
    caseSensitive: false,
  );

  static DateTime? extractReportDate(String rawText) {
    final m = _dateRx.firstMatch(rawText);
    if (m == null) return null;
    if (m.group(1) != null) {
      return DateTime.tryParse(
        '${m.group(1)}-${m.group(2)!.padLeft(2, '0')}-${m.group(3)!.padLeft(2, '0')}',
      );
    }
    if (m.group(6) != null) {
      return DateTime.tryParse(
        '${m.group(6)}-${m.group(5)!.padLeft(2, '0')}-${m.group(4)!.padLeft(2, '0')}',
      );
    }
    return null;
  }

  static String extractLabName(String rawText) {
    final m = _labNameRx.firstMatch(rawText);
    if (m != null && m.group(1) != null) {
      return m.group(1)!.trim();
    }
    return 'مختبر غير محدد';
  }

  static final RegExp _lineLabRx = RegExp(
    r'^\s*([A-Za-z][A-Za-z0-9\s\-]{1,22}|[\u0621-\u064A\s]{3,24})\s*[:\-]\s*(\d+(?:\.\d+)?)\s*([a-zA-Z%/^0-9\u0621-\u064A]+(?:/[a-zA-Z0-9]+)?)?',
  );

  /// تحليل نص تقرير مخبري وتحويله إلى بيانات منظمة قابلة للمراجعة والتصحيح اليدوي
  StructuredMedicalReport parseReport(String rawText, {DateTime? fallbackDate}) {
    final sanitized = EvidenceVerifierService.sanitizeUntrustedReportText(rawText);
    final strippedInjection = sanitized.length < rawText.trim().length &&
        rawText.trim().split(RegExp(r'[\r\n]+')).length >
            sanitized.split(RegExp(r'[\r\n]+')).length;

    final quality = MedicalOcrAnalyzer.assessOcrQuality(sanitized);
    final reportType = MedicalOcrAnalyzer.classifyReportType(sanitized);
    final reportDate = extractReportDate(sanitized) ?? fallbackDate ?? DateTime.now();
    final labName = extractLabName(sanitized);

    final lines = sanitized
        .split(RegExp(r'[\r\n]+'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final entries = <StructuredLabEntry>[];
    final unreadable = <String>[];

    for (final line in lines) {
      final cleanCount = RegExp(r'[\u0621-\u064Aa-zA-Z0-9]').allMatches(line).length;
      if (cleanCount < 2 || (cleanCount / line.length) < 0.35) {
        unreadable.add(line);
        continue;
      }

      // Skip metadata header lines
      if (RegExp(r'^(?:lab|laboratory|date|patient|مختبر|التاريخ|الاسم)', caseSensitive: false)
          .hasMatch(line)) {
        continue;
      }

      final m = _lineLabRx.firstMatch(line);
      if (m == null) continue;

      final name = m.group(1)!.trim();
      final val = double.tryParse(m.group(2)!);
      if (val == null) continue;

      final rawUnit = (m.group(3) ?? '').trim();
      final isRefWord = RegExp(r'^(?:ref|range|normal)$', caseSensitive: false).hasMatch(rawUnit);
      final unit = isRefWord ? '' : rawUnit;
      final missingUnit = unit.isEmpty;
      final customRange = MedicalOcrAnalyzer.extractCustomReferenceRange(line);

      String status;
      if (missingUnit) {
        status = 'unclassified_missing_unit';
      } else if (customRange != null) {
        if (val < customRange.min) {
          status = 'low';
        } else if (val > customRange.max) {
          status = 'high';
        } else {
          status = 'normal';
        }
      } else {
        status = 'normal';
      }

      entries.add(StructuredLabEntry(
        testName: name,
        value: val,
        unit: unit,
        refMin: customRange?.min,
        refMax: customRange?.max,
        status: status,
        hasMissingUnitWarning: missingUnit,
        reportDate: reportDate,
        labName: labName,
      ));
    }

    return StructuredMedicalReport(
      reportType: reportType,
      sanitizedText: sanitized,
      labName: labName,
      reportDate: reportDate,
      ocrQuality: quality,
      entries: entries,
      unreadableLines: unreadable,
      hadPromptInjectionStripped: strippedInjection,
    );
  }

  /// السماح للمستخدم بتصحيح القيم أو الوحدات المستخرجة يدوياً قبل اعتماد التفسير
  StructuredMedicalReport applyUserCorrections(
    StructuredMedicalReport report,
    Map<String, ({double? value, String? unit})> corrections,
  ) {
    final updated = report.entries.map((entry) {
      final corr = corrections[entry.testName];
      if (corr == null) return entry;
      final newVal = corr.value ?? entry.value;
      final newUnit = (corr.unit ?? entry.unit).trim();
      final missingUnit = newUnit.isEmpty;
      String newStatus = entry.status;
      if (missingUnit) {
        newStatus = 'unclassified_missing_unit';
      } else if (entry.refMin != null && entry.refMax != null) {
        if (newVal < entry.refMin!) {
          newStatus = 'low';
        } else if (newVal > entry.refMax!) {
          newStatus = 'high';
        } else {
          newStatus = 'normal';
        }
      } else {
        newStatus = 'normal';
      }
      return entry.copyWith(
        value: newVal,
        unit: newUnit,
        status: newStatus,
        hasMissingUnitWarning: missingUnit,
        userVerified: true,
      );
    }).toList();

    return StructuredMedicalReport(
      reportType: report.reportType,
      sanitizedText: report.sanitizedText,
      labName: report.labName,
      reportDate: report.reportDate,
      ocrQuality: report.ocrQuality,
      entries: updated,
      unreadableLines: report.unreadableLines,
      hadPromptInjectionStripped: report.hadPromptInjectionStripped,
    );
  }

  /// حفظ نتائج التقرير في السجل الزمني للتحاليل
  void recordEntriesToTimeline(List<StructuredLabEntry> entries) {
    _timelineHistory.addAll(entries);
    _timelineHistory.sort((a, b) => b.reportDate.compareTo(a.reportDate));
  }

  /// مقارنة نتائج التقرير الحالي بأقرب قياس سابق مع التحقق الصارم من تطابق الوحدات والمجالات المرجعية
  List<TimelineComparisonItem> compareWithHistory(
    List<StructuredLabEntry> currentEntries, {
    required bool inEnglish,
  }) {
    final results = <TimelineComparisonItem>[];
    for (final curr in currentEntries) {
      final prevMatches = _timelineHistory.where((h) =>
          h.testName.toLowerCase() == curr.testName.toLowerCase() &&
          h.reportDate.isBefore(curr.reportDate));
      if (prevMatches.isEmpty) continue;
      final prev = prevMatches.first;

      if (curr.unit.isEmpty || prev.unit.isEmpty) {
        results.add(TimelineComparisonItem(
          testName: curr.testName,
          comparable: false,
          incompatibilityReason: inEnglish
              ? 'Cannot compare ${curr.testName}: missing measurement unit.'
              : 'تعذر مقارنة ${curr.testName} لغياب وحدة القياس في أحد التقريرين.',
        ));
        continue;
      }

      if (curr.unit.toLowerCase() != prev.unit.toLowerCase()) {
        results.add(TimelineComparisonItem(
          testName: curr.testName,
          comparable: false,
          incompatibilityReason: inEnglish
              ? 'Unit mismatch for ${curr.testName} (${prev.unit} vs ${curr.unit}) — convert units before comparing.'
              : 'اختلاف وحدة القياس لفحص ${curr.testName} (${prev.unit} مقابل ${curr.unit}) — لا يمكن الطرح المباشر قبل توحيد الوحدة.',
        ));
        continue;
      }

      MedicalConflictReport rangeConflict = MedicalConflictReport.none;
      if (curr.refMin != null &&
          curr.refMax != null &&
          prev.refMin != null &&
          prev.refMax != null) {
        rangeConflict = MedicalConflictResolverService.resolveReferenceRangeConflict(
          testName: curr.testName,
          defaultMin: prev.refMin!,
          defaultMax: prev.refMax!,
          labMin: curr.refMin!,
          labMax: curr.refMax!,
        );
      }

      final delta = MedicalOcrAnalyzer.compareWithPreviousLab(
        testName: curr.testName,
        previousValue: prev.value,
        currentValue: curr.value,
        unit: curr.unit,
        inEnglish: inEnglish,
      );

      results.add(TimelineComparisonItem(
        testName: curr.testName,
        comparable: true,
        deltaResult: delta,
        rangeConflict: rangeConflict,
      ));
    }
    return results;
  }
}
