import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'health_profile_service.dart';

/// خدمة تصدير المحادثات وتقارير الفحوصات الطبية إلى ملف PDF منسق يدعم العربية والإنجليزية محلياً
class PdfExportService {
  static Future<String> exportConsultationPdf({
    required String question,
    required String answerText,
    required bool isArabic,
    String source = '',
    List<Map<String, dynamic>> labCards = const [],
  }) async {
    final regularData = await rootBundle.load('assets/fonts/NotoKufiArabic-Regular.ttf');
    final boldData = await rootBundle.load('assets/fonts/NotoKufiArabic-Bold.ttf');
    final fontReg = pw.Font.ttf(regularData);
    final fontBold = pw.Font.ttf(boldData);

    final doc = pw.Document(
      theme: pw.ThemeData.withFont(base: fontReg, bold: fontBold),
    );

    final now = DateTime.now();
    final dateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    final profile = HealthProfileService.instance.current;
    final cleanAnswer = answerText
        .replaceAll('**', '')
        .replaceAll('⚠️', '[!]')
        .replaceAll('🚨', '[!!]')
        .replaceAll('✓', '[OK]')
        .replaceAll('↑', '(High)')
        .replaceAll('↓', '(Low)');

    final dir = isArabic ? pw.TextDirection.rtl : pw.TextDirection.ltr;

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        textDirection: dir,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          // Header banner
          pw.Container(
            padding: const pw.EdgeInsets.all(14),
            decoration: pw.BoxDecoration(
              color: PdfColor.fromHex('#0284C7'),
              borderRadius: pw.BorderRadius.circular(10),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'MEDIQ AI',
                      style: pw.TextStyle(
                        font: fontBold,
                        fontSize: 18,
                        color: PdfColors.white,
                      ),
                    ),
                    pw.Text(
                      isArabic
                          ? 'تقرير استشارة طبية محلية (بدون إنترنت)'
                          : 'Offline Medical Consultation Report',
                      style: pw.TextStyle(fontSize: 10, color: PdfColors.white),
                    ),
                  ],
                ),
                pw.Text(
                  dateStr,
                  style: pw.TextStyle(fontSize: 9.5, color: PdfColors.white),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 14),

          if (profile.isConfigured) ...[
            pw.Container(
              padding: const pw.EdgeInsets.all(10),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromHex('#F1F5F9'),
                borderRadius: pw.BorderRadius.circular(8),
              ),
              child: pw.Text(
                profile.compactPromptNote(inEnglish: !isArabic),
                textDirection: dir,
                style: const pw.TextStyle(fontSize: 9.5),
              ),
            ),
            pw.SizedBox(height: 12),
          ],

          // Question section
          pw.Text(
            isArabic ? 'السؤال / الاستفسار:' : 'Question / Inquiry:',
            textDirection: dir,
            style: pw.TextStyle(
              font: fontBold,
              fontSize: 12,
              color: PdfColor.fromHex('#0284C7'),
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColor.fromHex('#CBD5E1')),
              borderRadius: pw.BorderRadius.circular(8),
            ),
            child: pw.Text(
              question,
              textDirection: dir,
              style: pw.TextStyle(font: fontBold, fontSize: 11),
            ),
          ),
          pw.SizedBox(height: 14),

          // Structured Lab Cards table if present
          if (labCards.isNotEmpty) ...[
            pw.Text(
              isArabic ? 'نتائج الفحص المخبري:' : 'Detected Lab Results:',
              textDirection: dir,
              style: pw.TextStyle(
                font: fontBold,
                fontSize: 12,
                color: PdfColor.fromHex('#0284C7'),
              ),
            ),
            pw.SizedBox(height: 6),
            pw.TableHelper.fromTextArray(
              headers: isArabic
                  ? ['الحالة', 'النطاق الطبيعي', 'النتيجة', 'الفحص']
                  : ['Test', 'Value', 'Reference', 'Status'],
              data: labCards.map((c) {
                final name = isArabic ? '${c['nameAr']} (${c['nameEn']})' : '${c['nameEn']}';
                final val = '${c['value']} ${c['unit']}';
                final ref = '${c['refRange']}';
                final st = c['status'] == 'high'
                    ? (isArabic ? 'مرتفع' : 'High')
                    : c['status'] == 'low'
                        ? (isArabic ? 'منخفض' : 'Low')
                        : (isArabic ? 'طبيعي' : 'Normal');
                return isArabic ? [st, ref, val, name] : [name, val, ref, st];
              }).toList(),
              headerStyle: pw.TextStyle(font: fontBold, fontSize: 9.5, color: PdfColors.white),
              headerDecoration: pw.BoxDecoration(color: PdfColor.fromHex('#0F172A')),
              cellStyle: const pw.TextStyle(fontSize: 9),
              cellPadding: const pw.EdgeInsets.all(6),
            ),
            pw.SizedBox(height: 14),
          ],

          // Answer section
          pw.Text(
            isArabic ? 'الإجابة والتوضيح الطبي:' : 'Medical Guidance:',
            textDirection: dir,
            style: pw.TextStyle(
              font: fontBold,
              fontSize: 12,
              color: PdfColor.fromHex('#0284C7'),
            ),
          ),
          pw.SizedBox(height: 6),
          pw.Text(
            cleanAnswer,
            textDirection: dir,
            style: const pw.TextStyle(fontSize: 10.5, lineSpacing: 4),
          ),

          if (source.isNotEmpty) ...[
            pw.SizedBox(height: 14),
            pw.Text(
              '${isArabic ? 'المصدر الطبي المعتمد:' : 'Verified Source:'} $source',
              textDirection: dir,
              style: pw.TextStyle(fontSize: 9, color: PdfColor.fromHex('#475569')),
            ),
          ],

          pw.SizedBox(height: 18),
          pw.Divider(color: PdfColor.fromHex('#CBD5E1')),
          pw.Text(
            isArabic
                ? 'تنويه: هذا التقرير للتثقيف الصحي العام فقط ولا يُغني عن استشارة الطبيب المختص.'
                : 'Disclaimer: For general health education only; not a substitute for professional medical care.',
            textDirection: dir,
            style: pw.TextStyle(fontSize: 8.5, color: PdfColor.fromHex('#64748B')),
          ),
        ],
      ),
    );

    final bytes = await doc.save();
    final filename = 'MEDIQ_Report_${now.millisecondsSinceEpoch}.pdf';

    // Save to Downloads folder on Android if writable, otherwise app documents directory
    if (Platform.isAndroid) {
      final dlDir = Directory('/storage/emulated/0/Download');
      if (await dlDir.exists()) {
        try {
          final outPath = p.join(dlDir.path, filename);
          await File(outPath).writeAsBytes(bytes);
          return outPath;
        } catch (_) {}
      }
    }

    final docs = await getApplicationDocumentsDirectory();
    final fallbackPath = p.join(docs.path, filename);
    await File(fallbackPath).writeAsBytes(bytes);
    return fallbackPath;
  }
}
