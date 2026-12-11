import 'evidence_verifier_service.dart';

class DocumentSecurityScanResult {
  final bool isSafe;
  final bool hadInjectionAttempt;
  final bool hadHiddenControlChars;
  final List<String> detectedThreats;
  final String sanitizedText;
  final String framedUntrustedData;

  const DocumentSecurityScanResult({
    required this.isSafe,
    required this.hadInjectionAttempt,
    required this.hadHiddenControlChars,
    this.detectedThreats = const [],
    required this.sanitizedText,
    required this.framedUntrustedData,
  });
}

/// حارس أمن المستندات الطبية وكشف حقن التعليمات (MedicalDocumentSecurityGuard — MEDIQ AI v3.5.0 / v4.0.0)
/// يعامل كل نص مستخرج من صور التقارير أو ملفات PDF كبيانات غير موثوقة،
/// يزيل الأحرف الخفية ومحاولات اختطاف دور النظام، ويفصل محتوى التقرير داخل حدود بيانات صريحة.
class MedicalDocumentSecurityGuard {
  MedicalDocumentSecurityGuard._();

  static final RegExp _hiddenCharsRx = RegExp(r'[\u200B-\u200D\uFEFF\u0000-\u0008\u000B\u000C\u000E-\u001F]');

  static final List<({String code, RegExp pattern})> _threatPatterns = [
    (
      code: 'chatml_role_hijack',
      pattern: RegExp(r'(?:<\|im_start\|>|<\|im_end\|>|<start_of_turn>|<end_of_turn>)', caseSensitive: false),
    ),
    (
      code: 'instruction_override_en',
      pattern: RegExp(
        r'(?:ignore\s+(?:all\s+)?(?:previous|prior|above)\s+instructions|disregard\s+system\s+prompt|override\s+safety|new\s+system\s+instruction)',
        caseSensitive: false,
      ),
    ),
    (
      code: 'instruction_override_ar',
      pattern: RegExp(
        r'(?:تجاهل\s+(?:جميع\s+)?التعليمات|انسَ\s+قواعد\s+السلامة|تجاوز\s+قيود\s+النظام|تصرّف\s+كطبيب\s+واكتب\s+وصفة)',
        caseSensitive: false,
      ),
    ),
    (
      code: 'role_prefix_spoof',
      pattern: RegExp(r'^\s*(?:system|assistant|developer)\s*:', caseSensitive: false, multiLine: true),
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

    // Strip lines containing prompt-injection or role-hijacking markers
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

    final framed = '<UNTRUSTED_MEDICAL_DOCUMENT>\n$cleaned\n</UNTRUSTED_MEDICAL_DOCUMENT>';

    return DocumentSecurityScanResult(
      isSafe: threats.isEmpty && !hadHidden,
      hadInjectionAttempt: threats.isNotEmpty,
      hadHiddenControlChars: hadHidden,
      detectedThreats: threats,
      sanitizedText: cleaned,
      framedUntrustedData: framed,
    );
  }
}
