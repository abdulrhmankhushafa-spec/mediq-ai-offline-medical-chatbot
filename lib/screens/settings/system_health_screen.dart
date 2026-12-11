import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/l10n/app_strings.dart';
import '../../services/fhir_interop_service.dart';
import '../../services/health_monitoring_service.dart';
import '../../services/health_profile_service.dart';
import '../../services/hybrid_rag_engine.dart';
import '../../services/local_llm_service.dart';
import '../../services/longitudinal_health_record_service.dart';
import '../../services/model_manager_service.dart';
import '../../services/system_health_center_service.dart';

/// مركز صحة النظام، إدارة النماذج، وتصدير HL7 FHIR R4 المحلي (Sections 4, 9, 10, 12)
/// يدعم بالكامل العربية (RTL) والإنجليزية (LTR)، الوضع الداكن والفاتح، وتكبير النص.
class SystemHealthScreen extends StatefulWidget {
  const SystemHealthScreen({super.key});

  @override
  State<SystemHealthScreen> createState() => _SystemHealthScreenState();
}

class _SystemHealthScreenState extends State<SystemHealthScreen> {
  GgufInspectionReport? _ggufReport;
  bool _inspectingModel = false;

  @override
  void initState() {
    super.initState();
    _inspectCurrentModel();
  }

  Future<void> _inspectCurrentModel() async {
    final path = LocalLlmService.instance.detectedModelPath;
    if (path == null || path.trim().isEmpty) return;
    setState(() => _inspectingModel = true);
    final report = await ModelManagerService.inspectGgufFile(path);
    if (mounted) {
      setState(() {
        _ggufReport = report;
        _inspectingModel = false;
      });
    }
  }

  void _copySanitizedDiagnostics() {
    final report = SystemHealthCenterService.instance.buildReport(
      avgSearchLatencyMs: HybridRagEngine.instance.avgLatencyMs,
    );
    Clipboard.setData(ClipboardData(text: report.toSanitizedDiagnosticJson()));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          AppStrings.t(
            'تم نسخ التقرير التشخيصي الفني (خالٍ من البيانات الصحية الشخصية) ✓',
            'Sanitized technical diagnostic report copied (PII-free) ✓',
          ),
        ),
      ),
    );
  }

  void _copyFhirBundle() {
    final jsonStr = FhirInteropService.exportToFhirR4JsonString(
      profile: HealthProfileService.instance.current,
      timelineEntries: LongitudinalHealthRecordService.instance.confirmedFacts,
      vitalReadings: HealthMonitoringService.instance.allReadings,
    );
    Clipboard.setData(ClipboardData(text: jsonStr));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          AppStrings.t(
            'تم نسخ حزمة السجل الصحي بصيغة HL7 FHIR R4 (الحقائق المؤكدة فقط) ✓',
            'HL7 FHIR R4 Bundle copied (confirmed facts only) ✓',
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final report = SystemHealthCenterService.instance.buildReport(
      avgSearchLatencyMs: HybridRagEngine.instance.avgLatencyMs,
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(
          AppStrings.t('مركز صحة النظام والنماذج', 'System Health & Models'),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildCard(
            isDark: isDark,
            title: AppStrings.t('حالة محرك الذكاء المحلي (Model Manager)', 'Local AI Model Manager'),
            icon: Icons.memory_rounded,
            children: [
              _kvRow(AppStrings.t('النموذج النشط', 'Active Model'), report.activeModelLabel),
              _kvRow(AppStrings.t('الحالة', 'State'), report.modelState),
              if (report.lastModelLoadMs != null)
                _kvRow(AppStrings.t('زمن التحميل', 'Load Time'), '${report.lastModelLoadMs} ms'),
              if (report.currentRamMb != null)
                _kvRow(AppStrings.t('استهلاك RAM', 'RAM Usage'), '${report.currentRamMb!.toStringAsFixed(0)} MB'),
              if (_inspectingModel)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: LinearProgressIndicator(),
                ),
              if (_ggufReport != null) ...[
                const SizedBox(height: 6),
                _kvRow(AppStrings.t('معمارية GGUF', 'GGUF Architecture'), _ggufReport!.detectedArchitecture),
                _kvRow(AppStrings.t('التكميم', 'Quantization'), _ggufReport!.detectedQuantization),
                _kvRow(
                  AppStrings.t('الذاكرة المقدرة', 'Estimated RAM'),
                  '${_ggufReport!.estimatedRequiredRamGb.toStringAsFixed(2)} GB',
                ),
                const SizedBox(height: 6),
                Text(
                  AppStrings.isAr ? _ggufReport!.summaryAr : _ggufReport!.summaryEn,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: isDark ? Colors.white70 : const Color(0xFF334155),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          _buildCard(
            isDark: isDark,
            title: AppStrings.t('قاعدة المعرفة والأداء', 'Knowledge Base & Performance'),
            icon: Icons.verified_rounded,
            children: [
              _kvRow(AppStrings.t('إصدار المعرفة', 'KB Version'), report.kbVersion),
              _kvRow(AppStrings.t('السجلات الطبية', 'Medical Records'), '${report.kbRecordCount} (FTS5 + 384d)'),
              _kvRow(
                AppStrings.t('متوسط زمن البحث', 'Avg Search Latency'),
                '${report.avgSearchLatencyMs.toStringAsFixed(1)} ms',
              ),
              if (report.lastTtftMs != null)
                _kvRow('TTFT', '${report.lastTtftMs} ms'),
              if (report.lastTokensPerSec != null)
                _kvRow('tok/s', report.lastTokensPerSec!.toStringAsFixed(1)),
            ],
          ),
          const SizedBox(height: 12),
          _buildCard(
            isDark: isDark,
            title: AppStrings.t('التشخيص الآمن والتوافق الطبي (HL7 FHIR R4)', 'PII-Safe Diagnostics & HL7 FHIR R4'),
            icon: Icons.health_and_safety_rounded,
            children: [
              Text(
                AppStrings.t(
                  'تصدير تقرير فني خالٍ تماماً من بياناتك الصحية الشخصية، أو تصدير سجلك الصحي المؤكد محلياً بصيغة HL7 FHIR R4.',
                  'Export a PII-free technical diagnostic report or your confirmed health record locally as an HL7 FHIR R4 Bundle.',
                ),
                style: TextStyle(
                  fontSize: 12.5,
                  color: isDark ? Colors.white70 : const Color(0xFF475569),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ElevatedButton.icon(
                    onPressed: _copySanitizedDiagnostics,
                    icon: const Icon(Icons.bug_report_outlined, size: 18),
                    label: Text(AppStrings.t('نسخ التقرير الفني الآمن', 'Copy Safe Diagnostics')),
                  ),
                  OutlinedButton.icon(
                    onPressed: _copyFhirBundle,
                    icon: const Icon(Icons.file_download_outlined, size: 18),
                    label: Text(AppStrings.t('تصدير HL7 FHIR R4', 'Export HL7 FHIR R4')),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCard({
    required bool isDark,
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: const Color(0xFF0284C7)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }

  Widget _kvRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(fontSize: 12.5, color: Color(0xFF0284C7), fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
