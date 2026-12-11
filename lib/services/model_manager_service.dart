import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto_hash;
import 'model_orchestration_service.dart';

/// توافق ملف GGUF مع محرك التشغيل المحلي
enum ModelCompatibilityStatus {
  compatible,
  experimentalOnAndroid,
  incompatible,
  unreadableOrInvalid,
}

/// تقرير فحص متكامل لملف نموذج GGUF (Section 4 — Model Manager)
class GgufInspectionReport {
  final String filePath;
  final bool exists;
  final bool hasValidGgufMagic;
  final int? ggufVersion;
  final String detectedArchitecture; // e.g. 'qwen2', 'qwen3', 'gemma2', 'unknown'
  final String detectedQuantization; // e.g. 'Q4_K_M', 'Q4_0', 'Q8_0', 'unknown'
  final double fileSizeGb;
  final double estimatedRequiredRamGb;
  final double? availableSystemRamGb;
  final bool hasEnoughRam;
  final ModelCompatibilityStatus compatibility;
  final String? sha256Hex;
  final bool? sha256MatchesExpected;
  final String summaryAr;
  final String summaryEn;

  const GgufInspectionReport({
    required this.filePath,
    required this.exists,
    required this.hasValidGgufMagic,
    this.ggufVersion,
    required this.detectedArchitecture,
    required this.detectedQuantization,
    required this.fileSizeGb,
    required this.estimatedRequiredRamGb,
    this.availableSystemRamGb,
    required this.hasEnoughRam,
    required this.compatibility,
    this.sha256Hex,
    this.sha256MatchesExpected,
    required this.summaryAr,
    required this.summaryEn,
  });
}

/// مدير النماذج المحلية المتقدم (ModelManagerService — MEDIQ AI v4.2)
///
/// يغطي المتطلب رقم 4:
/// - قراءة ترويسة GGUF الثنائية (Magic + Version) والبيانات الوصفية (general.architecture + Quantization)
/// - تقدير الذاكرة المطلوبة ومقارنتها بالذاكرة الحرة الفعلية في النظام
/// - التحقق من التوافق مع محرك Android (llama_flutter_android) وWindows (llama.cpp)
/// - حساب والتحقق من بصمة SHA-256 عند توفر بصمة مرجعية موثوقة
/// - الحفاظ على النموذج الافتراضي Qwen 2.5 3B عند فشل تحميل النموذج البديل (Qwen3 1.7B)
class ModelManagerService {
  ModelManagerService._();
  static final ModelManagerService instance = ModelManagerService._();

  /// قراءة الذاكرة المتاحة فعلياً على النظام بالجيجابايت (Android/Linux عبر /proc/meminfo)
  static Future<double?> readAvailableRamGb() async {
    try {
      if (Platform.isAndroid || Platform.isLinux) {
        final meminfo = File('/proc/meminfo');
        if (await meminfo.exists()) {
          final text = await meminfo.readAsString();
          final availMatch = RegExp(r'MemAvailable:\s+(\d+)\s+kB').firstMatch(text);
          if (availMatch != null) {
            final kb = int.tryParse(availMatch.group(1)!) ?? 0;
            if (kb > 0) return kb / (1024.0 * 1024.0);
          }
          final freeMatch = RegExp(r'MemFree:\s+(\d+)\s+kB').firstMatch(text);
          if (freeMatch != null) {
            final kb = int.tryParse(freeMatch.group(1)!) ?? 0;
            if (kb > 0) return kb / (1024.0 * 1024.0);
          }
        }
      }
    } catch (_) {}
    return null;
  }

  /// تقدير الذاكرة العشوائية المطلوبة لتشغيل ملف GGUF (حجم الأوزان × 1.25 + 0.45 GB للـ KV Cache)
  static double estimateRequiredRamGb(double fileSizeGb) {
    if (fileSizeGb <= 0) return 0.0;
    return (fileSizeGb * 1.25) + 0.45;
  }

  /// استنتاج نوع التكميم (Quantization) من اسم الملف أو البيانات الوصفية
  static String detectQuantizationLabel(String filePath) {
    final upper = filePath.toUpperCase();
    final match = RegExp(r'(Q[2-8]_[01KM](?:_[SML])?|F16|BF16|IQ[1-4]_[A-Z]+)').firstMatch(upper);
    return match?.group(1) ?? 'unknown';
  }

  /// فحص بنية ملف GGUF ومعماريته وتوافقه مع الجهاز قبل التحميل
  static Future<GgufInspectionReport> inspectGgufFile(
    String filePath, {
    String? expectedSha256,
    bool computeHash = false,
    bool isAndroidOverride = false,
    double? simulatedAvailableRamGb,
  }) async {
    final isAndroidTarget = isAndroidOverride || Platform.isAndroid;
    final quant = detectQuantizationLabel(filePath);

    try {
      final f = File(filePath);
      if (!await f.exists()) {
        return GgufInspectionReport(
          filePath: filePath,
          exists: false,
          hasValidGgufMagic: false,
          detectedArchitecture: 'unknown',
          detectedQuantization: quant,
          fileSizeGb: 0.0,
          estimatedRequiredRamGb: 0.0,
          hasEnoughRam: false,
          compatibility: ModelCompatibilityStatus.unreadableOrInvalid,
          summaryAr: 'ملف النموذج غير موجود في المسار المحدد.',
          summaryEn: 'Model file does not exist at the specified path.',
        );
      }

      final bytesLen = await f.length();
      final sizeGb = bytesLen / (1024.0 * 1024.0 * 1024.0);
      final reqRam = estimateRequiredRamGb(sizeGb);
      final availRam = simulatedAvailableRamGb ?? await readAvailableRamGb();
      final enoughRam = availRam == null ? true : availRam >= reqRam;

      // قراءة الترويسة وأول 16 KB من البيانات الوصفية لاكتشاف النسخة والمعمارية
      final raf = await f.open(mode: FileMode.read);
      Uint8List headBytes;
      try {
        final toRead = bytesLen < 16384 ? bytesLen : 16384;
        headBytes = await raf.read(toRead);
      } finally {
        await raf.close();
      }

      if (headBytes.length < 8 ||
          headBytes[0] != 0x47 ||
          headBytes[1] != 0x47 ||
          headBytes[2] != 0x55 ||
          headBytes[3] != 0x46) {
        return GgufInspectionReport(
          filePath: filePath,
          exists: true,
          hasValidGgufMagic: false,
          detectedArchitecture: 'unknown',
          detectedQuantization: quant,
          fileSizeGb: sizeGb,
          estimatedRequiredRamGb: reqRam,
          availableSystemRamGb: availRam,
          hasEnoughRam: enoughRam,
          compatibility: ModelCompatibilityStatus.unreadableOrInvalid,
          summaryAr: 'الملف لا يحمل ترويسة GGUF صالحة (قد يكون تالفاً أو ليس نموذجاً محلياً).',
          summaryEn: 'File does not contain a valid GGUF magic header.',
        );
      }

      final bd = ByteData.sublistView(headBytes);
      final version = bd.getUint32(4, Endian.little);
      final arch = _extractArchitectureFromHeader(headBytes, filePath);

      String? shaHex;
      bool? shaMatch;
      if (computeHash || (expectedSha256 != null && expectedSha256.trim().isNotEmpty)) {
        final digest = await crypto_hash.sha256.bind(f.openRead()).first;
        shaHex = digest.toString();
        if (expectedSha256 != null && expectedSha256.trim().isNotEmpty) {
          shaMatch = shaHex.toLowerCase() == expectedSha256.trim().toLowerCase();
        }
      }

      ModelCompatibilityStatus compat;
      String sumAr;
      String sumEn;

      if (version < 2 || version > 3) {
        compat = ModelCompatibilityStatus.incompatible;
        sumAr = 'إصدار صيغة GGUF (v$version) غير مدعوم حالياً.';
        sumEn = 'GGUF format version v$version is not supported.';
      } else if (shaMatch == false) {
        compat = ModelCompatibilityStatus.unreadableOrInvalid;
        sumAr = 'فشل التحقق من بصمة SHA-256 لملف النموذج — قد يكون التنزيل غير مكتمل أو معدّلاً.';
        sumEn = 'SHA-256 verification failed — file may be incomplete or altered.';
      } else if (!enoughRam) {
        compat = ModelCompatibilityStatus.incompatible;
        sumAr =
            'الذاكرة المتاحة (${availRam!.toStringAsFixed(2)} GB) أقل من المطلوب لتشغيل هذا النموذج (${reqRam.toStringAsFixed(2)} GB).';
        sumEn =
            'Available RAM (${availRam!.toStringAsFixed(2)} GB) is below required (${reqRam.toStringAsFixed(2)} GB).';
      } else if (arch == 'qwen3' && isAndroidTarget) {
        compat = ModelCompatibilityStatus.experimentalOnAndroid;
        sumAr =
            'ملف GGUF v$version بمعمارية qwen3 ($quant): تجريبي على محرك Android المدمج؛ يُنصح بالإبقاء على Qwen 2.5 3B كخيار افتراضي مستقر.';
        sumEn =
            'GGUF v$version (qwen3, $quant): experimental on bundled Android runtime; Qwen 2.5 3B remains the recommended default.';
      } else {
        compat = ModelCompatibilityStatus.compatible;
        sumAr =
            'ملف GGUF v$version متوافق ($arch • $quant • الذاكرة المقدرة ${reqRam.toStringAsFixed(2)} GB).';
        sumEn =
            'Compatible GGUF v$version ($arch • $quant • est. RAM ${reqRam.toStringAsFixed(2)} GB).';
      }

      return GgufInspectionReport(
        filePath: filePath,
        exists: true,
        hasValidGgufMagic: true,
        ggufVersion: version,
        detectedArchitecture: arch,
        detectedQuantization: quant,
        fileSizeGb: sizeGb,
        estimatedRequiredRamGb: reqRam,
        availableSystemRamGb: availRam,
        hasEnoughRam: enoughRam,
        compatibility: compat,
        sha256Hex: shaHex,
        sha256MatchesExpected: shaMatch,
        summaryAr: sumAr,
        summaryEn: sumEn,
      );
    } on FileSystemException {
      return GgufInspectionReport(
        filePath: filePath,
        exists: true,
        hasValidGgufMagic: false,
        detectedArchitecture: 'unknown',
        detectedQuantization: quant,
        fileSizeGb: 0.0,
        estimatedRequiredRamGb: 0.0,
        hasEnoughRam: false,
        compatibility: ModelCompatibilityStatus.unreadableOrInvalid,
        summaryAr: 'تعذر قراءة الملف بسبب قيود Android Scoped Storage — اختره عبر زر «اختيار يدوي» (SAF).',
        summaryEn: 'Cannot read file due to Android Scoped Storage — select it via Manual Picker (SAF).',
      );
    }
  }

  /// استعادة النموذج الافتراضي Qwen 2.5 3B بأمان عند فشل تحميل النموذج البديل
  ActiveLocalModelSelection fallbackToDefaultOnAlternativeFailure(
    ActiveLocalModelSelection failedSelection,
  ) {
    if (failedSelection != ActiveLocalModelSelection.qwen25_3b) {
      ModelOrchestrationService.instance.selectSingleActiveModel(
        ActiveLocalModelSelection.qwen25_3b,
      );
    }
    return ModelOrchestrationService.instance.selectedModel;
  }

  static String _extractArchitectureFromHeader(Uint8List bytes, String filePath) {
    // فحص سلسلة ASCII داخل ترويسة GGUF بحثاً عن general.architecture
    final ascii = String.fromCharCodes(bytes.map((b) => (b >= 32 && b <= 126) ? b : 32));
    final lowerAscii = ascii.toLowerCase();
    final idx = lowerAscii.indexOf('general.architecture');
    if (idx != -1) {
      final window = lowerAscii.substring(
        idx,
        (idx + 64) < lowerAscii.length ? (idx + 64) : lowerAscii.length,
      );
      if (window.contains('qwen3')) return 'qwen3';
      if (window.contains('qwen2')) return 'qwen2';
      if (window.contains('gemma2')) return 'gemma2';
      if (window.contains('gemma')) return 'gemma';
      if (window.contains('llama')) return 'llama';
    }
    // استدلال ثانوي من اسم الملف
    final lowerPath = filePath.toLowerCase();
    if (lowerPath.contains('qwen3')) return 'qwen3';
    if (lowerPath.contains('qwen2.5') || lowerPath.contains('qwen2')) return 'qwen2';
    if (lowerPath.contains('gemma')) return 'gemma';
    return 'unknown';
  }
}
