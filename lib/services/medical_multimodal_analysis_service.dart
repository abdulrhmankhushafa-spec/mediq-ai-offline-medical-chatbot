import 'medical_report_intelligence_service.dart';

enum MedicalInputModality {
  labReportText,
  labReportPdfText,
  prescriptionText,
  writtenRadiologyReport,
  hospitalDischargeSummary,
  rawXrayImage,
  rawEcgWaveform,
}

/// واجهة معيارية قابلة للتوسعة لربط نماذج طبية متخصصة لاحقاً (للأشعة أو تخطيط القلب ECG)
/// دون الاعتماد على النموذج اللغوي النصي وحده.
abstract class SpecializedImagingModelAdapter {
  String get modelId;
  Set<MedicalInputModality> get supportedModalities;
  bool get isClinicallyValidated;
}

class MultimodalAnalysisOutcome {
  final MedicalInputModality modality;
  final bool supportedOfflineByTextPipeline;
  final bool requiresSpecializedMedicalImagingModel;
  final StructuredMedicalReport? structuredReport;
  final List<String> unreadableValuesDetected;
  final List<String> referenceRangeComparisons;
  final bool requiresUserOcrReview;
  final String guidanceAr;
  final String guidanceEn;

  const MultimodalAnalysisOutcome({
    required this.modality,
    required this.supportedOfflineByTextPipeline,
    required this.requiresSpecializedMedicalImagingModel,
    this.structuredReport,
    this.unreadableValuesDetected = const [],
    this.referenceRangeComparisons = const [],
    this.requiresUserOcrReview = false,
    required this.guidanceAr,
    required this.guidanceEn,
  });
}

/// خدمة تحليل التقارير والصور الطبية متعددة الوسائط (MedicalMultimodalAnalysisService — MEDIQ AI v2.9.0 / v3.0.0)
/// تفصل بشكل صارم بين:
/// 1) استخراج النصوص وتفسير التقارير المكتوبة (صور تحاليل، ملفات PDF طبية، وصفات، تقارير إشعاعية مكتوبة)
///    مع اكتشاف القيم غير المقروءة بوضوح ومقارنة القيم بالمدى المرجعي للمختبر
/// 2) الصور السريرية الخام (الأشعة السينية / تخطيط القلب ECG) التي تتطلب نماذج متخصصة معتمدة ولا يجوز
///    اعتبار Qwen 2.5 3B أو Qwen3 1.7B وحده أداة معتمدة لتشخيصها.
class MedicalMultimodalAnalysisService {
  MedicalMultimodalAnalysisService._();

  static final List<SpecializedImagingModelAdapter> _registeredImagingAdapters = [];

  static List<SpecializedImagingModelAdapter> get registeredImagingAdapters =>
      List.unmodifiable(_registeredImagingAdapters);

  static void registerImagingAdapter(SpecializedImagingModelAdapter adapter) {
    _registeredImagingAdapters.removeWhere((a) => a.modelId == adapter.modelId);
    _registeredImagingAdapters.add(adapter);
  }

  static void clearImagingAdapters() => _registeredImagingAdapters.clear();

  /// اكتشاف الأسطر أو القيم التي لم يتمكن OCR من قراءتها بوضوح
  static List<String> detectUnreadableOcrTokens(String rawText) {
    if (rawText.trim().isEmpty) return const [];
    final flagged = <String>[];
    final lines = rawText.split(RegExp(r'[\r\n]+'));
    final illegibleRx = RegExp(
      r'(\?\?+|\*{3,}|#{3,}|\[illegible\]|\[unclear\]|غير\s*واضح|:\s*[-_?]+\s*$)',
      caseSensitive: false,
    );
    for (final line in lines) {
      final t = line.trim();
      if (t.isEmpty) continue;
      if (illegibleRx.hasMatch(t)) {
        flagged.add(t);
      }
    }
    return flagged;
  }

  static MultimodalAnalysisOutcome analyzeInput({
    required MedicalInputModality modality,
    String extractedText = '',
  }) {
    // CRITICAL SAFETY BOUNDARY:
    // Raw X-ray images and raw ECG waveforms MUST NOT be clinically diagnosed by Qwen 2.5 3B / Qwen3 alone.
    if (modality == MedicalInputModality.rawXrayImage ||
        modality == MedicalInputModality.rawEcgWaveform) {
      final hasValidatedAdapter = _registeredImagingAdapters.any(
        (a) => a.isClinicallyValidated && a.supportedModalities.contains(modality),
      );
      final labelAr = modality == MedicalInputModality.rawXrayImage
          ? 'صورة الأشعة الخام'
          : 'مخطط تخطيط القلب (ECG) الخام';
      final labelEn = modality == MedicalInputModality.rawXrayImage
          ? 'raw X-ray image'
          : 'raw ECG waveform';
      return MultimodalAnalysisOutcome(
        modality: modality,
        supportedOfflineByTextPipeline: false,
        requiresSpecializedMedicalImagingModel: !hasValidatedAdapter,
        guidanceAr:
            'لا يمكن الاعتماد على النموذج اللغوي المحلي (Qwen 2.5 3B / Qwen3) وحده لقراءة أو تشخيص $labelAr؛ '
            'قراءة الصور الإشعاعية وتخطيط القلب تتطلب نماذج طبية متخصصة ومعتمدة وتقييماً مباشراً من الطبيب. '
            'إذا كان لديك تقرير مكتوب من طبيب الأشعة أو القلب، يمكنك إدخاله وسأساعدك على تبسيط المصطلحات الواردة فيه.',
        guidanceEn:
            'The local text model (Qwen 2.5 3B / Qwen3) alone is NOT validated to interpret or diagnose a $labelEn. '
            'Clinical imaging and ECG waveforms require specialized validated models and physician review. '
            'If you have a written radiology or cardiology report, you may provide the text and I can help explain its terminology.',
      );
    }

    // Text-extractable reports (lab image OCR, lab PDF text, prescription, written radiology report, hospital summary)
    final unreadable = detectUnreadableOcrTokens(extractedText);
    final parsed = extractedText.trim().isNotEmpty
        ? MedicalReportIntelligenceService.instance.parseReport(extractedText)
        : null;

    final comparisons = <String>[];
    if (parsed != null) {
      for (final e in parsed.entries) {
        final rangePart = (e.labRangeMin != null && e.labRangeMax != null)
            ? ' (المدى المرجعي للمختبر: ${e.labRangeMin} - ${e.labRangeMax})'
            : '';
        comparisons.add('${e.testName}: ${e.value} ${e.unit} [${e.status}]$rangePart');
      }
    }

    final needsReview = unreadable.isNotEmpty ||
        modality == MedicalInputModality.prescriptionText;

    final unreadableNoteAr = unreadable.isNotEmpty
        ? ' ⚠️ تم رصد ${unreadable.length} قيمة/سطر غير واضح القراءة ويتطلب مراجعة يدوية.'
        : '';
    final unreadableNoteEn = unreadable.isNotEmpty
        ? ' ⚠️ Detected ${unreadable.length} unclear/illegible OCR line(s) requiring manual review.'
        : '';

    final prescriptionNoteAr = modality == MedicalInputModality.prescriptionText
        ? ' يرجى مراجعة أسماء الأدوية والجرعات المستخرجة من الوصفة الطبية مع الصيدلي قبل الاعتماد عليها.'
        : '';
    final prescriptionNoteEn = modality == MedicalInputModality.prescriptionText
        ? ' Please review all extracted prescription medication names and doses with your pharmacist.'
        : '';

    return MultimodalAnalysisOutcome(
      modality: modality,
      supportedOfflineByTextPipeline: true,
      requiresSpecializedMedicalImagingModel: false,
      structuredReport: parsed,
      unreadableValuesDetected: unreadable,
      referenceRangeComparisons: comparisons,
      requiresUserOcrReview: needsReview,
      guidanceAr: (parsed != null && parsed.entries.isNotEmpty
              ? 'تم استخراج ${parsed.entries.length} قيمة/عنصر من التقرير المكتوب محلياً. يرجى مراجعة القيم المستخرجة قبل اعتماد التفسير.'
              : 'التقرير المكتوب مدعوم محلياً؛ يرجى التأكد من وضوح النص المستخرج عبر OCR قبل التفسير.') +
          unreadableNoteAr +
          prescriptionNoteAr,
      guidanceEn: (parsed != null && parsed.entries.isNotEmpty
              ? 'Extracted ${parsed.entries.length} structured entry/entries from the written report offline. Please verify extracted values before relying on interpretation.'
              : 'Written report is supported offline; please verify OCR text clarity before interpretation.') +
          unreadableNoteEn +
          prescriptionNoteEn,
    );
  }
}
