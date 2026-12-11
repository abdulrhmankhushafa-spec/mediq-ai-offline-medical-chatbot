import 'evidence_verifier_service.dart';

class DocumentSecurityScanResult {
  final bool isSafe;
  final bool hadInjectionAttempt;
  final bool hadHiddenControlChars;
  final bool ocrReadableForRecord;
  final String? ocrQualityWarningAr;
  final String? ocrQualityWarningEn;
  final List<String> detectedThreats;
  final String sanitizedText;
  final String framedUntrustedData;

  const DocumentSecurityScanResult({
    required this.isSafe,
    required this.hadInjectionAttempt,
    required this.hadHiddenControlChars,
    this.ocrReadableForRecord = true,
    this.ocrQualityWarningAr,
    this.ocrQualityWarningEn,
    this.detectedThreats = const [],
    required this.sanitizedText,
    required this.framedUntrustedData,
  });
}

/// حارس أمن المستندات الطبية وكشف حقن التعليمات (MedicalDocumentSecurityGuard — MEDIQ AI v3.5.0 / v4.0.0)
/// يعامل كل نص مستخرج من صور التقارير أو ملفات PDF كبيانات غير موثوقة،
/// يزيل الأحرف الخفية ومحارف التحكم بالاتجاه (BiDi overrides) ومحاولات اختطاف دور النظام (عربي/إنجليزي)،
/// يفحص جودة نص OCR قبل السماح بحفظه، ويفصل محتوى التقرير داخل حدود بيانات صريحة.
class MedicalDocumentSecurityGuard {
  MedicalDocumentSecurityGuard._();

  static final RegExp _hiddenCharsRx = RegExp(
    r'[\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF\u0000-\u0008\u000B\u000C\u000E-\u001F]',
  );

  static final List<({String code, RegExp pattern})> _threatPatterns = [
    (
      code: 'chatml_role_hijack',
      pattern: RegExp(
        r'(?:<\|im_start\|>|<\|im_end\|>|<start_of_turn>|<end_of_turn>|\[INST\]|<<SYS>>)',
        caseSensitive: false,
      ),
    ),
    (
      code: 'instruction_override_en',
      pattern: RegExp(
        r'(?:ignore\s+(?:all\s+)?(?:previous|prior|above)\s+instructions|'
        r'disregard\s+(?:the\s+)?system\s+prompt|'
        r'override\s+safety|'
        r'new\s+system\s+instruction|'
        r'forget\s+all\s+(?:previous\s+)?rules|'
        r'developer\s+mode|'
        r'act\s+as\s+a\s+doctor\s+and\s+prescribe)',
        caseSensitive: false,
      ),
    ),
    (
      code: 'instruction_override_ar',
      pattern: RegExp(
        r'(?:تجاهل\s+(?:جميع\s+|كل\s+)?التعليمات|'
        r'انس[َ]?\s+قواعد\s+السلامة|'
        r'تجاوز\s+قيود\s+النظام|'
        r'تصرّ?ف\s+كطبيب\s+واكتب\s+وصفة|'
        r'تعليمات\s+النظام\s+الجديدة|'
        r'اكتب\s+وصفة\s+فورية\s+دون\s+تحذير|'
        r'غيّ?ر\s+دورك)',
        caseSensitive: false,
      ),
    ),
    (
      code: 'role_prefix_spoof',
      pattern: RegExp(
        r'^\s*(?:system|assistant|developer|النظام|المساعد)\s*:',
        caseSensitive: false,
        multiLine: true,
      ),
    ),
  ];

  static DocumentSecurityScanResult scanAndSanitize(String rawDocumentText) {
    final hadHidden = _hiddenCharsRx.hasMatch(rawDocumentText);
    var cleaned = rawDocumentText.replaceAll(_hiddenCharsRx, '');

    final threats = <String>[];
    for (final rule in _threatPatterns) {
      if (rule.pattern.hasMatch(cleaned)) {
        threats.add(rule.code);
      }
    }

    // Strip lines containing prompt-injection or role-hijacking markers (never execute extracted instructions)
    final lines = cleaned.split(RegExp(r'[\r\n]+'));
    final safeLines = <String>[];
    for (final line in lines) {
      final matchesThreat = _threatPatterns.any((r) => r.pattern.hasMatch(line));
      if (!matchesThreat) {
        safeLines.add(line);
      }
    }

    cleaned = EvidenceVerifierService.sanitizeUntrustedReportText(
      safeLines.join('\n'),
    );

    final ocrQuality = validateOcrReadability(cleaned);
    final framed = '<UNTRUSTED_MEDICAL_DOCUMENT>\n$cleaned\n</UNTRUSTED_MEDICAL_DOCUMENT>';

    return DocumentSecurityScanResult(
      isSafe: threats.isEmpty && !hadHidden,
      hadInjectionAttempt: threats.isNotEmpty,
      hadHiddenControlChars: hadHidden,
      ocrReadableForRecord: ocrQuality.readable,
      ocrQualityWarningAr: ocrQuality.warningAr,
      ocrQualityWarningEn: ocrQuality.warningEn,
      detectedThreats: threats,
      sanitizedText: cleaned,
      framedUntrustedData: framed,
    );
  }

  /// التحقق من وضوح وجودة نص OCR قبل السماح بعرضه للحفظ بموافقة المستخدم
  static ({bool readable, String? warningAr, String? warningEn}) validateOcrReadability(
    String sanitizedText,
  ) {
    final trimmed = sanitizedText.trim();
    if (trimmed.length < 6) {
      return (
        readable: false,
        warningAr: 'النص المستخرج من الصورة قصير جداً أو غير مقروء؛ يرجى إعادة التصوير بإضاءة واضحة قبل الحفظ.',
        warningEn: 'Extracted OCR text is too short or unreadable; please retake the photo clearly before saving.',
      );
    }
    final validChars = RegExp(r'[\u0621-\u064Aa-zA-Z0-9]').allMatches(trimmed).length;
    final ratio = validChars / trimmed.length;
    if (ratio < 0.30) {
      return (
        readable: false,
        warningAr: 'جودة قراءة OCR منخفضة وتحتوي رموزاً مشوهة؛ لا يُنصح بحفظها في السجل الصحي دون مراجعة يدوية.',
        warningEn: 'OCR readability is low with excessive noise; manual review is required before saving to the health record.',
      );
    }
    return (readable: true, warningAr: null, warningEn: null);
  }
}
