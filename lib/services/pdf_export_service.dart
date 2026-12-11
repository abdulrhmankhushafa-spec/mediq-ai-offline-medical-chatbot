import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'health_monitoring_service.dart';
import 'health_profile_service.dart';
import 'medication_management_service.dart';
import 'personal_health_profile_service.dart';
import 'lab_trend_service.dart';

/// خدمة تصدير المحادثات وتقارير الفحوصات وملخص زيارة الطبيب إلى PDF يدعم العربية والإنجليزية محلياً
class PdfExportService {
  static String _sanitizeForPdf(String text) {
    return text
        .replaceAll('**', '')
        .replaceAll('*', '')
        .replaceAll('#', '')
        .replaceAll('⚠️', '[!]')
        .replaceAll('🚨', '[!!]')
        .replaceAll('✓', '[OK]')
        .replaceAll('↑', '(High)')
        .replaceAll('↓', '(Low)')
        .replaceAll('—', '-')
        .replaceAll('–', '-')
        .replaceAll('\u200E', '')
        .replaceAll('\u200F', '')
        // Strip non-BMP emojis and special symbols not present in NotoSansArabic
        .replaceAll(RegExp(r'[\u{1F000}-\u{1FFFF}\u2600-\u27BF]', unicode: true), '')
        .trim();
  }

  static Future<String> _savePdfBytes(List<int> bytes, String prefix) async {
    final filename = '${prefix}_${DateTime.now().millisecondsSinceEpoch}.pdf';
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

  static Future<String> exportConsultationPdf({
    required String question,
    required String answerText,
    required bool isArabic,
    String source = '',
    List<Map<String, dynamic>> labCards = const [],
  }) async {
    return exportThreadSummaryPdf(
      exchanges: [
        {
          'question': question,
          'answerText': answerText,
          'source': source,
          'labCards': labCards,
        }
      ],
      isArabic: isArabic,
      reportTitleAr: 'تقرير استشارة طبية محلية (بدون إنترنت)',
      reportTitleEn: 'Offline Medical Consultation Report',
      filePrefix: 'MEDIQ_Report',
    );
  }

  /// تصدير المحادثة الكاملة + الملف الصحي + جميع الفحوصات الممسوحة في ملف "ملخص زيارة الطبيب"
  static Future<String> exportThreadSummaryPdf({
    required List<Map<String, dynamic>> exchanges,
    required bool isArabic,
    String reportTitleAr = 'ملخص زيارة الطبيب — MEDIQ AI',
    String reportTitleEn = 'Doctor Visit Summary — MEDIQ AI',
    String filePrefix = 'MEDIQ_Doctor_Summary',
  }) async {
    final regularData = await rootBundle.load('assets/fonts/NotoSansArabic-Regular.ttf');
    final boldData = await rootBundle.load('assets/fonts/NotoSansArabic-Bold.ttf');
    final fallbackData = await rootBundle.load('assets/fonts/DejaVuSans.ttf');
    final fontReg = pw.Font.ttf(regularData);
    final fontBold = pw.Font.ttf(boldData);
    final fontFallback = pw.Font.ttf(fallbackData);

    final doc = pw.Document(
      theme: pw.ThemeData.withFont(
        base: fontReg,
        bold: fontBold,
        fontFallback: [fontFallback],
      ),
    );

    final now = DateTime.now();
    final dateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    final profile = HealthProfileService.instance.current;
    final dir = isArabic ? pw.TextDirection.rtl : pw.TextDirection.ltr;

    final allLabs = <Map<String, dynamic>>[];
    for (final ex in exchanges) {
      final cards = (ex['labCards'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
      allLabs.addAll(cards);
    }
    // Also include up to 8 recent saved readings from LabTrendService if not already listed
    await LabTrendService.instance.load();
    final existingNames = allLabs.map((c) => '${c['nameEn']}_${c['value']}').toSet();
    for (final h in LabTrendService.instance.history.take(8)) {
      final k = '${h.nameEn}_${h.value}';
      if (existingNames.add(k)) {
        allLabs.add({
          'nameEn': '${h.nameEn} (${h.date})',
          'nameAr': '${h.nameAr} (${h.date})',
          'value': h.value,
          'unit': h.unit,
          'refRange': '-',
          'status': h.status,
        });
      }
    }

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        textDirection: dir,
        margin: const pw.EdgeInsets.all(26),
        build: (context) => [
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
                        font: fontFallback,
                        fontWeight: pw.FontWeight.bold,
                        fontSize: 18,
                        color: PdfColors.white,
                      ),
                    ),
                    pw.Text(
                      isArabic ? reportTitleAr : reportTitleEn,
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
              width: double.infinity,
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

          if (allLabs.isNotEmpty) ...[
            pw.Text(
              isArabic ? 'ملخص الفحوصات المخبرية الممسوحة:' : 'Scanned Lab Results Summary:',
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
              data: allLabs.map((c) {
                final name = isArabic ? '${c['nameAr']} (${c['nameEn']})' : '${c['nameEn']}';
                final val = '${c['value']} ${c['unit']}';
                final ref = (c['refRange'] ?? c['range'] ?? '-').toString();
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

          ...exchanges.asMap().entries.expand((entry) {
            final idx = entry.key + 1;
            final ex = entry.value;
            final q = ex['question']?.toString().trim() ?? '';
            final a = _sanitizeForPdf(
              (ex['answerText']?.toString().trim().isNotEmpty == true)
                  ? ex['answerText'].toString()
                  : (ex['answerIntro']?.toString() ?? ''),
            );
            final src = ex['source']?.toString().trim() ?? '';
            return [
              pw.Container(
                width: double.infinity,
                padding: const pw.EdgeInsets.all(9),
                decoration: pw.BoxDecoration(
                  color: PdfColor.fromHex('#E0F2FE'),
                  borderRadius: pw.BorderRadius.circular(8),
                ),
                child: pw.Text(
                  exchanges.length > 1 ? '${isArabic ? 'سؤال' : 'Q'}$idx: $q' : q,
                  textDirection: dir,
                  style: pw.TextStyle(font: fontBold, fontSize: 10.5),
                ),
              ),
              pw.SizedBox(height: 6),
              pw.Text(
                a,
                textDirection: dir,
                style: const pw.TextStyle(fontSize: 10, lineSpacing: 3.5),
              ),
              if (src.isNotEmpty) ...[
                pw.SizedBox(height: 4),
                pw.Text(
                  '${isArabic ? 'المصدر:' : 'Source:'} $src',
                  textDirection: dir,
                  style: pw.TextStyle(fontSize: 8.5, color: PdfColor.fromHex('#475569')),
                ),
              ],
              pw.SizedBox(height: 12),
            ];
          }),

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
    return _savePdfBytes(bytes, filePrefix);
  }

  /// مشاركة ملف الـ PDF مباشرة عبر واتساب / تيليجرام / تطبيقات الهاتف
  static Future<void> sharePdfFile(String filePath, {required bool isArabic}) async {
    await Share.shareXFiles(
      [XFile(filePath)],
      text: isArabic
          ? 'ملخص التقرير الطبي — MEDIQ AI'
          : 'Medical Summary Report — MEDIQ AI',
    );
  }

  /// تصدير ملخص صحي شامل لزيارة الطبيب (الملف الصحي + القياسات الحيوية + الأدوية + أحدث التحاليل)
  static Future<String> exportDoctorVisitHealthSummaryPdf({
    required bool isArabic,
    List<Map<String, dynamic>> vitalsLog = const [],
    List<Map<String, dynamic>> medsList = const [],
  }) async {
    final regularData = await rootBundle.load('assets/fonts/NotoSansArabic-Regular.ttf');
    final boldData = await rootBundle.load('assets/fonts/NotoSansArabic-Bold.ttf');
    final fallbackData = await rootBundle.load('assets/fonts/DejaVuSans.ttf');
    final fontReg = pw.Font.ttf(regularData);
    final fontBold = pw.Font.ttf(boldData);
    final fontFallback = pw.Font.ttf(fallbackData);

    final profile = await HealthProfileService.instance.load();
    final extProfile = PersonalHealthProfileService.instance.profile;
    await LabTrendService.instance.load();
    final monitoringSummary = HealthMonitoringService.instance.generateDoctorVisitSummary(
      inEnglish: !isArabic,
    );
    final managedMeds = MedicationManagementService.instance.medications;

    final doc = pw.Document(
      theme: pw.ThemeData.withFont(
        base: fontReg,
        bold: fontBold,
        fontFallback: [fontFallback],
      ),
    );

    final now = DateTime.now();
    final dateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        textDirection: isArabic ? pw.TextDirection.rtl : pw.TextDirection.ltr,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          pw.Text(
            _sanitizeForPdf(
              isArabic
                  ? 'MEDIQ AI v3.0.0 — ملخص الملف الصحي لزيارة الطبيب'
                  : 'MEDIQ AI v3.0.0 — Personal Health Summary for Doctor Visit',
            ),
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 6),
          pw.Text(
            _sanitizeForPdf(
              isArabic
                  ? 'تاريخ التقرير: $dateStr | سجل متابعة شخصي محلي — لا يُعد تشخيصاً طبياً'
                  : 'Report Date: $dateStr | Offline Personal Log — Not a Medical Diagnosis',
            ),
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
          ),
          pw.Divider(),
          pw.SizedBox(height: 8),
          pw.Text(
            _sanitizeForPdf(isArabic ? '1. الملخص الصحي الشخصي' : '1. Personal Health Profile'),
            style: pw.TextStyle(fontSize: 12.5, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            _sanitizeForPdf(
              profile.compactPromptNote(inEnglish: !isArabic).isNotEmpty
                  ? profile.compactPromptNote(inEnglish: !isArabic)
                  : (isArabic ? 'لم يتم إدخال بيانات ملف صحي بعد.' : 'No health profile entered yet.'),
            ),
            style: const pw.TextStyle(fontSize: 10.5),
          ),
          if (extProfile.pastSurgeries.isNotEmpty)
            pw.Text(
              _sanitizeForPdf(
                isArabic
                    ? 'عمليات سابقة: ${extProfile.pastSurgeries.join("، ")}'
                    : 'Past surgeries: ${extProfile.pastSurgeries.join(", ")}',
              ),
              style: const pw.TextStyle(fontSize: 10.5),
            ),
          pw.SizedBox(height: 10),
          pw.Text(
            _sanitizeForPdf(isArabic ? '2. القياسات الحيوية والاتجاهات' : '2. Vital Signs & Trends'),
            style: pw.TextStyle(fontSize: 12.5, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          pw.Text(_sanitizeForPdf(monitoringSummary), style: const pw.TextStyle(fontSize: 10)),
          for (final v in vitalsLog.take(8))
            pw.Text(
              _sanitizeForPdf('- ${v['type'] ?? ''}: ${v['val'] ?? ''} (${v['date'] ?? ''})'),
              style: const pw.TextStyle(fontSize: 10),
            ),
          pw.SizedBox(height: 10),
          pw.Text(
            _sanitizeForPdf(isArabic ? '3. الأدوية والجرعات الموصوفة' : '3. Prescribed Medications'),
            style: pw.TextStyle(fontSize: 12.5, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          for (final m in managedMeds)
            pw.Text(
              _sanitizeForPdf('- ${m.tradeName} (${m.activeIngredient}): ${m.prescribedDose}'),
              style: const pw.TextStyle(fontSize: 10),
            ),
          for (final m in medsList.take(10))
            pw.Text(
              _sanitizeForPdf('- ${m['name'] ?? ''} | ${m['time'] ?? ''}'),
              style: const pw.TextStyle(fontSize: 10),
            ),
        ],
      ),
    );

    final bytes = await doc.save();
    return _savePdfBytes(bytes, 'MEDIQ_Health_Visit_Summary');
  }
}
