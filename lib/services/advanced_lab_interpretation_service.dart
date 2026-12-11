import 'medical_multimodal_analysis_service.dart';
import 'medical_report_intelligence_service.dart';

class LabComparisonCheck {
  final String testName;
  final bool comparable;
  final bool unitMismatchDetected;
  final bool differentLabMethodWarning;
  final double? delta;
  final String noteAr;
  final String noteEn;

  const LabComparisonCheck({
    required this.testName,
    required this.comparable,
    required this.unitMismatchDetected,
    required this.differentLabMethodWarning,
    this.delta,
    required this.noteAr,
    required this.noteEn,
  });
}

class AdvancedLabAnalysisResult {
  final StructuredMedicalReport? report;
  final List<String> unreadableValues;
  final List<LabComparisonCheck> historicalComparisons;
  final List<String> suggestedDoctorQuestionsAr;
  final List<String> suggestedDoctorQuestionsEn;

  const AdvancedLabAnalysisResult({
    this.report,
    this.unreadableValues = const [],
    this.historicalComparisons = const [],
    this.suggestedDoctorQuestionsAr = const [],
    this.suggestedDoctorQuestionsEn = const [],
  });
}

/// مساعد التحاليل الطبية المتقدم (AdvancedLabInterpretationService — MEDIQ AI v3.2.0 / v4.0.0)
/// يستخرج القيم والوحدات والمدى المرجعي من التقرير، يكشف القيم غير المقروءة واختلاف الوحدات/المختبرات،
/// يقارن بالنتائج السابقة بأمان، ويقترح أسئلة منظمة لمناقشتها مع الطبيب.
class AdvancedLabInterpretationService {
  AdvancedLabInterpretationService._();

  static LabComparisonCheck compareTwoEntries({
    required StructuredLabEntry current,
    required StructuredLabEntry previous,
  }) {
    final uCur = current.unit.trim().toLowerCase();
    final uPrev = previous.unit.trim().toLowerCase();
    final unitMismatch = uCur.isNotEmpty && uPrev.isNotEmpty && uCur != uPrev;
    final diffLab = current.labName.trim().isNotEmpty &&
        previous.labName.trim().isNotEmpty &&
        current.labName.trim().toLowerCase() != previous.labName.trim().toLowerCase();

    if (unitMismatch) {
      return LabComparisonCheck(
        testName: current.testName,
        comparable: false,
        unitMismatchDetected: true,
        differentLabMethodWarning: diffLab,
        noteAr:
            '⚠️ تعذّرت المقارنة الرقمية المباشرة لتحليل ${current.testName} بسبب اختلاف وحدة القياس (${previous.unit} مقابل ${current.unit}).',
        noteEn:
            '⚠️ Direct numeric comparison for ${current.testName} skipped due to unit mismatch (${previous.unit} vs ${current.unit}).',
      );
    }

    final delta = current.value - previous.value;
    final diffLabNoteAr = diffLab
        ? ' (ملاحظة: المختبران مختلفان — يجب مراعاة اختلاف المدى المرجعي وطريقة القياس)'
        : '';
    final diffLabNoteEn = diffLab
        ? ' (Note: Different laboratories — account for assay/reference-range differences)'
        : '';

    return LabComparisonCheck(
      testName: current.testName,
      comparable: true,
      unitMismatchDetected: false,
      differentLabMethodWarning: diffLab,
      delta: delta,
      noteAr:
          '${current.testName}: تغيّر من ${previous.value} إلى ${current.value} ${current.unit} (الفرق: ${delta >= 0 ? "+" : ""}${delta.toStringAsFixed(2)})$diffLabNoteAr.',
      noteEn:
          '${current.testName}: changed from ${previous.value} to ${current.value} ${current.unit} (delta: ${delta >= 0 ? "+" : ""}${delta.toStringAsFixed(2)})$diffLabNoteEn.',
    );
  }

  static AdvancedLabAnalysisResult analyzeReport({
    required String rawReportText,
    List<StructuredLabEntry> previousEntries = const [],
  }) {
    final unreadable =
        MedicalMultimodalAnalysisService.detectUnreadableOcrTokens(rawReportText);
    final parsed = rawReportText.trim().isNotEmpty
        ? MedicalReportIntelligenceService.instance.parseReport(rawReportText)
        : null;

    final comparisons = <LabComparisonCheck>[];
    final qAr = <String>[];
    final qEn = <String>[];

    if (parsed != null) {
      for (final entry in parsed.entries) {
        final prevMatches = previousEntries.where(
          (p) => p.testName.toLowerCase() == entry.testName.toLowerCase(),
        );
        if (prevMatches.isNotEmpty) {
          comparisons.add(compareTwoEntries(
            current: entry,
            previous: prevMatches.last,
          ));
        }
        if (entry.status == 'high' || entry.status == 'low') {
          final dirAr = entry.status == 'high' ? 'ارتفاع' : 'انخفاض';
          final dirEn = entry.status == 'high' ? 'elevation' : 'decrease';
          qAr.add(
            'ما الأسباب المحتملة لـ$dirAr قيمة ${entry.testName} (${entry.value} ${entry.unit}) في حالتي، وهل يلزم إعادة الفحص؟',
          );
          qEn.add(
            'What could explain the $dirEn in ${entry.testName} (${entry.value} ${entry.unit}) for me, and is a repeat test needed?',
          );
        }
      }
    }

    if (qAr.isEmpty) {
      qAr.add('هل تتوافق نتائج التحاليل الحالية مع أعراضي والأدوية التي أتناولها؟');
      qEn.add('Do these lab results align with my current symptoms and medications?');
    }

    return AdvancedLabAnalysisResult(
      report: parsed,
      unreadableValues: unreadable,
      historicalComparisons: comparisons,
      suggestedDoctorQuestionsAr: qAr.take(4).toList(),
      suggestedDoctorQuestionsEn: qEn.take(4).toList(),
    );
  }
}
