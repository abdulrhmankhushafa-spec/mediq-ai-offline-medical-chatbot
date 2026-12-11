import 'medical_report_intelligence_service.dart';

enum MedicalInputModality {
  labReportText,
  prescriptionText,
  writtenRadiologyReport,
  hospitalDischargeSummary,
  rawXrayImage,
  rawEcgWaveform,
}

class MultimodalAnalysisOutcome {
  final MedicalInputModality modality;
  final bool supportedOfflineByTextPipeline;
  final bool requiresSpecializedMedicalImagingModel;
  final StructuredMedicalReport? structuredReport;
  final String guidanceAr;
  final String guidanceEn;

  const MultimodalAnalysisOutcome({
    required this.modality,
    required this.supportedOfflineByTextPipeline,
    required this.requiresSpecializedMedicalImagingModel,
    this.structuredReport,
    required this.guidanceAr,
    required this.guidanceEn,
  });
}

/// خدمة تحليل التقارير والصور الطبية متعددة الوسائط (MedicalMultimodalAnalysisService — MEDIQ AI v2.5.0)
/// تفصل بشكل صارم بين:
/// 1) استخراج النصوص وتفسير التقارير المكتوبة (مختبرات، وصفات، تقارير إشعاعية مكتوبة، تقارير مستشفيات)
/// 2) الصور السريرية الخام (الأشعة السينية / تخطيط القلب ECG) التي تتطلب نماذج متخصصة معتمدة ولا يجوز
///    اعتبار Qwen 2.5 3B وحده أداة معتمدة لتشخيصها.
class MedicalMultimodalAnalysisService {
  MedicalMultimodalAnalysisService._();

  static MultimodalAnalysisOutcome analyzeInput({
    required MedicalInputModality modality,
    String extractedText = '',
  }) {
    // CRITICAL SAFETY BOUNDARY:
    // Raw X-ray images and raw ECG waveforms MUST NOT be clinically diagnosed by Qwen 2.5 3B alone.
    if (modality == MedicalInputModality.rawXrayImage ||
        modality == MedicalInputModality.rawEcgWaveform) {
      final labelAr = modality == MedicalInputModality.rawXrayImage
          ? 'صورة الأشعة الخام'
          : 'مخطط تخطيط القلب (ECG) الخام';
      final labelEn = modality == MedicalInputModality.rawXrayImage
          ? 'raw X-ray image'
          : 'raw ECG waveform';
      return MultimodalAnalysisOutcome(
        modality: modality,
        supportedOfflineByTextPipeline: false,
        requiresSpecializedMedicalImagingModel: true,
        guidanceAr:
            'لا يمكن الاعتماد على النموذج اللغوي المحلي (Qwen 2.5 3B) وحده لقراءة أو تشخيص $labelAr؛ '
            'قراءة الصور الإشعاعية وتخطيط القلب تتطلب نماذج طبية متخصصة ومعتمدة وتقييماً مباشراً من الطبيب. '
            'إذا كان لديك تقرير مكتوب من طبيب الأشعة أو القلب، يمكنك إدخاله وسأساعدك على تبسيط المصطلحات الواردة فيه.',
        guidanceEn:
            'The local text model (Qwen 2.5 3B) alone is NOT validated to interpret or diagnose a $labelEn. '
            'Clinical imaging and ECG waveforms require specialized validated models and physician review. '
            'If you have a written radiology or cardiology report, you may provide the text and I can help explain its terminology.',
      );
    }

    // Text-extractable reports (lab, prescription, written radiology report, hospital summary)
    final parsed = extractedText.trim().isNotEmpty
        ? MedicalReportIntelligenceService.instance.parseReport(extractedText)
        : null;

    return MultimodalAnalysisOutcome(
      modality: modality,
      supportedOfflineByTextPipeline: true,
      requiresSpecializedMedicalImagingModel: false,
      structuredReport: parsed,
      guidanceAr: parsed != null && parsed.entries.isNotEmpty
          ? 'تم استخراج ${parsed.entries.length} قيمة/عنصر من التقرير المكتوب محلياً. يرجى مراجعة القيم المستخرجة قبل اعتماد التفسير.'
          : 'التقرير المكتوب مدعوم محلياً؛ يرجى التأكد من وضوح النص المستخرج عبر OCR قبل التفسير.',
      guidanceEn: parsed != null && parsed.entries.isNotEmpty
          ? 'Extracted ${parsed.entries.length} structured entry/entries from the written report offline. Please verify extracted values before relying on interpretation.'
          : 'Written report is supported offline; please verify OCR text clarity before interpretation.',
    );
  }
}
