import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import '../data/database/mediq_database.dart';

class OcrExtractionResult {
  final bool success;
  final String text;
  final String filePath;
  final String engine;
  final String? error;

  const OcrExtractionResult({
    required this.success,
    required this.text,
    required this.filePath,
    required this.engine,
    this.error,
  });
}

/// خدمة استخلاص النصوص من الصور والتقارير الطبية المطبوعة (OCR)
/// - تعيد بناء صفوف الجداول المخبرية اعتماداً على إحداثيات (BoundingBox) لربط اسم كل فحص بقيمته بدقة!
/// - Android: Google ML Kit Text Recognition (محلي بدون إنترنت)
/// - Desktop: Tesseract OCR CLI المحلي
class OcrService {
  OcrService._();
  static final OcrService instance = OcrService._();

  final ImagePicker _picker = ImagePicker();

  /// إعادة ترتيب سطور التقرير المخبري أفقياً (صف بصف) حسب إحداثي Y ثم من اليسار لليمين حسب X
  /// يحل مشكلة قراءة الأعمدة المنفصلة في تقارير المختبرات المطبوعة
  String _reconstructTableRows(RecognizedText recognized) {
    final allLines = <TextLine>[];
    for (final block in recognized.blocks) {
      allLines.addAll(block.lines);
    }
    if (allLines.isEmpty) return recognized.text.trim();

    // Sort top-to-bottom by vertical center
    allLines.sort((a, b) => a.boundingBox.center.dy.compareTo(b.boundingBox.center.dy));

    final rows = <List<TextLine>>[];
    for (final line in allLines) {
      final cy = line.boundingBox.center.dy;
      final h = line.boundingBox.height.clamp(12.0, 60.0);
      final tolerance = h * 0.65;

      bool placed = false;
      for (final row in rows) {
        final rowCy = row.first.boundingBox.center.dy;
        if ((cy - rowCy).abs() <= tolerance) {
          row.add(line);
          placed = true;
          break;
        }
      }
      if (!placed) {
        rows.add([line]);
      }
    }

    final sb = StringBuffer();
    for (final row in rows) {
      row.sort((a, b) => a.boundingBox.left.compareTo(b.boundingBox.left));
      final rowText = row.map((l) => l.text.trim()).where((t) => t.isNotEmpty).join('   ');
      if (rowText.isNotEmpty) {
        sb.writeln(rowText);
      }
    }
    return sb.toString().trim();
  }

  Future<OcrExtractionResult> extractFromImage({
    required bool fromCamera,
    String? conversationId,
  }) async {
    try {
      String? imagePath;
      if (Platform.isAndroid || Platform.isIOS) {
        final XFile? file = await _picker.pickImage(
          source: fromCamera ? ImageSource.camera : ImageSource.gallery,
          imageQuality: 90,
          maxWidth: 1600,
          maxHeight: 1600,
        );
        if (file == null) {
          return const OcrExtractionResult(
            success: false,
            text: '',
            filePath: '',
            engine: 'google_mlkit',
            error: 'تم إلغاء اختيار الصورة.',
          );
        }
        imagePath = file.path;

        final inputImage = InputImage.fromFilePath(imagePath);
        final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
        try {
          final recognized = await recognizer.processImage(inputImage);
          var extracted = _reconstructTableRows(recognized);
          var usedEngine = 'google_mlkit';
          // If ML Kit Latin returned empty/tiny text (e.g. Arabic-only report/prescription), try local Arabic OCR fallback
          if (extracted.length < 6) {
            final arFallback = await _tryLocalArabicTesseract(imagePath);
            if (arFallback != null && arFallback.length > extracted.length) {
              extracted = arFallback;
              usedEngine = 'tesseract_arabic_fallback';
            }
          }
          if (extracted.isEmpty) {
            return OcrExtractionResult(
              success: false,
              text: '',
              filePath: imagePath,
              engine: usedEngine,
              error: 'لم يتم العثور على نص مطبوع واضح في الصورة. تأكد من الإضاءة أو استخدم أيقونة القلم لإدخال القيم.',
            );
          }

          await MediqDatabase.instance.saveOcrAttachment(
            conversationId: conversationId,
            filePath: imagePath,
            extractedText: extracted,
            ocrEngine: usedEngine,
          );

          return OcrExtractionResult(
            success: true,
            text: extracted,
            filePath: imagePath,
            engine: usedEngine,
          );
        } finally {
          await recognizer.close();
        }
      } else {
        final picked = await FilePicker.platform.pickFiles(type: FileType.image);
        if (picked == null || picked.files.single.path == null) {
          return const OcrExtractionResult(
            success: false,
            text: '',
            filePath: '',
            engine: 'tesseract_desktop',
            error: 'تم إلغاء اختيار الصورة.',
          );
        }
        imagePath = picked.files.single.path!;
        final tessBin = await _resolveTesseractBinary();
        if (tessBin == null) {
          return OcrExtractionResult(
            success: false,
            text: '',
            filePath: imagePath,
            engine: 'tesseract_desktop',
            error: 'تأكد من تثبيت Tesseract OCR على نظام سطح المكتب (مع حزمة اللغة العربية ara).',
          );
        }
        // Try Arabic + English table-mode (--psm 6) first; gracefully fall back to English if ara.traineddata is missing
        var proc = await Process.run(tessBin, [imagePath, 'stdout', '-l', 'ara+eng', '--psm', '6']);
        if (proc.exitCode != 0) {
          proc = await Process.run(tessBin, [imagePath, 'stdout', '-l', 'eng', '--psm', '6']);
        }
        if (proc.exitCode != 0) {
          return OcrExtractionResult(
            success: false,
            text: '',
            filePath: imagePath,
            engine: 'tesseract_desktop',
            error: 'تعذر قراءة الصورة عبر Tesseract OCR. تأكد من وضوح الصورة وتثبيت ملفات اللغة.',
          );
        }
        final extracted = proc.stdout.toString().trim();
        if (extracted.isNotEmpty) {
          await MediqDatabase.instance.saveOcrAttachment(
            conversationId: conversationId,
            filePath: imagePath,
            extractedText: extracted,
            ocrEngine: 'tesseract_desktop',
          );
        }
        return OcrExtractionResult(
          success: extracted.isNotEmpty,
          text: extracted,
          filePath: imagePath,
          engine: 'tesseract_desktop',
          error: extracted.isEmpty ? 'لم يتم استخلاص نص واضح من الصورة.' : null,
        );
      }
    } catch (e) {
      return OcrExtractionResult(
        success: false,
        text: '',
        filePath: '',
        engine: Platform.isAndroid ? 'google_mlkit' : 'tesseract_desktop',
        error: 'حدث خطأ أثناء قراءة التقرير: $e',
      );
    }
  }

  Future<String?> _resolveTesseractBinary() async {
    if (Platform.isWindows) {
      const winCandidates = [
        r'C:\Program Files\Tesseract-OCR\tesseract.exe',
        r'C:\Program Files (x86)\Tesseract-OCR\tesseract.exe',
      ];
      for (final c in winCandidates) {
        if (await File(c).exists()) return c;
      }
    }
    try {
      final probe = Platform.isWindows ? 'where' : 'which';
      final res = await Process.run(probe, ['tesseract']);
      if (res.exitCode == 0) {
        final found = res.stdout.toString().trim().split(RegExp(r'[\r\n]+')).first.trim();
        if (found.isNotEmpty) return found;
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _tryLocalArabicTesseract(String imagePath) async {
    try {
      final bin = await _resolveTesseractBinary();
      if (bin == null) return null;
      final res = await Process.run(bin, [imagePath, 'stdout', '-l', 'ara+eng', '--psm', '6']);
      if (res.exitCode == 0) {
        final out = res.stdout.toString().trim();
        if (out.isNotEmpty) return out;
      }
    } catch (_) {}
    return null;
  }
}
