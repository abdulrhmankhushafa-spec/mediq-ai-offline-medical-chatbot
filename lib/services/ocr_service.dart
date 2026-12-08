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
/// - Android: Google ML Kit Text Recognition (يعمل محلياً دون إنترنت)
/// - Desktop: Tesseract OCR CLI المحلي (إن كان مثبتاً)
/// - يحفظ النص المستخلص تلقائياً في جدول Attachments بقاعدة البيانات المحلية.
class OcrService {
  OcrService._();
  static final OcrService instance = OcrService._();

  final ImagePicker _picker = ImagePicker();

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
          final extracted = recognized.text.trim();
          if (extracted.isEmpty) {
            return OcrExtractionResult(
              success: false,
              text: '',
              filePath: imagePath,
              engine: 'google_mlkit',
              error: 'لم يتم العثور على نص مطبوع واضح في الصورة. تأكد من الإضاءة ووضوح التقرير.',
            );
          }

          await MediqDatabase.instance.saveOcrAttachment(
            conversationId: conversationId,
            filePath: imagePath,
            extractedText: extracted,
            ocrEngine: 'google_mlkit',
          );

          return OcrExtractionResult(
            success: true,
            text: extracted,
            filePath: imagePath,
            engine: 'google_mlkit',
          );
        } finally {
          await recognizer.close();
        }
      } else {
        // Desktop: FilePicker + local Tesseract CLI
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
        final proc = await Process.run('tesseract', [imagePath, 'stdout', '-l', 'ara+eng']);
        if (proc.exitCode != 0) {
          return OcrExtractionResult(
            success: false,
            text: '',
            filePath: imagePath,
            engine: 'tesseract_desktop',
            error: 'تأكد من تثبيت Tesseract OCR على نظام سطح المكتب.',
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
}
