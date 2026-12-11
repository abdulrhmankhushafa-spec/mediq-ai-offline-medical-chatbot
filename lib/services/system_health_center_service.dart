import 'dart:convert';
import 'dart:io';
import 'local_llm_service.dart';
import 'mediq_performance_monitor.dart';
import 'model_orchestration_service.dart';

/// سياسة خصوصية المنتج المحلية (Section 11 — Auto-lock & Sensitive Screen Policy)
class ProductPrivacyPolicy {
  final int autoLockTimeoutMinutes;
  final bool blockScreenshotsOnSensitiveScreens;
  final bool maskHealthDataInNotifications;
  final bool redactPiiInDiagnostics;

  const ProductPrivacyPolicy({
    this.autoLockTimeoutMinutes = 5,
    this.blockScreenshotsOnSensitiveScreens = true,
    this.maskHealthDataInNotifications = true,
    this.redactPiiInDiagnostics = true,
  });

  Map<String, dynamic> toJson() => {
        'autoLockTimeoutMinutes': autoLockTimeoutMinutes,
        'blockScreenshotsOnSensitiveScreens': blockScreenshotsOnSensitiveScreens,
        'maskHealthDataInNotifications': maskHealthDataInNotifications,
        'redactPiiInDiagnostics': redactPiiInDiagnostics,
      };
}

/// لقطة صحة النظام والتشخيص الفني الآمن (Section 9 — MEDIQ System Health Center)
class SystemHealthReport {
  final DateTime generatedAt;
  final String activeModelLabel;
  final String modelState;
  final String kbVersion;
  final int kbRecordCount;
  final bool databaseHealthy;
  final double avgSearchLatencyMs;
  final int? lastModelLoadMs;
  final int? lastTtftMs;
  final double? lastTokensPerSec;
  final double? currentRamMb;
  final String? lastBackupTimestamp;
  final List<String> sanitizedRecentErrors;
  final ProductPrivacyPolicy privacyPolicy;

  const SystemHealthReport({
    required this.generatedAt,
    required this.activeModelLabel,
    required this.modelState,
    required this.kbVersion,
    required this.kbRecordCount,
    required this.databaseHealthy,
    required this.avgSearchLatencyMs,
    this.lastModelLoadMs,
    this.lastTtftMs,
    this.lastTokensPerSec,
    this.currentRamMb,
    this.lastBackupTimestamp,
    this.sanitizedRecentErrors = const [],
    this.privacyPolicy = const ProductPrivacyPolicy(),
  });

  String toSanitizedDiagnosticJson() {
    final map = <String, dynamic>{
      'generatedAt': generatedAt.toIso8601String(),
      'activeModelLabel': activeModelLabel,
      'modelState': modelState,
      'kbVersion': kbVersion,
      'kbRecordCount': kbRecordCount,
      'databaseHealthy': databaseHealthy,
      'avgSearchLatencyMs': avgSearchLatencyMs,
      'lastModelLoadMs': lastModelLoadMs,
      'lastTtftMs': lastTtftMs,
      'lastTokensPerSec': lastTokensPerSec,
      'currentRamMb': currentRamMb,
      'lastBackupTimestamp': lastBackupTimestamp,
      'recentErrors': sanitizedRecentErrors.map(SystemHealthCenterService.redactSensitiveData).toList(),
      'privacyPolicy': privacyPolicy.toJson(),
    };
    return const JsonEncoder.withIndent('  ').convert(map);
  }
}

/// مركز صحة وأداء النظام والتشخيص الآمن (SystemHealthCenterService — MEDIQ AI v4.2)
///
/// يغطي القسمين 9 و 11:
/// - يجمع مؤشرات النموذج، قاعدة البيانات، البحث، RAM، زمن التحميل، TTFT، tok/s، والنسخ الاحتياطي
/// - ينقّح تلقائياً جميع السجلات وتقارير الأعطال لمنع تسريب أسماء المرضى أو أرقام الهواتف أو البريد أو البيانات الصحية
class SystemHealthCenterService {
  SystemHealthCenterService._();
  static final SystemHealthCenterService instance = SystemHealthCenterService._();

  final List<String> _recentErrors = [];
  ProductPrivacyPolicy _privacyPolicy = const ProductPrivacyPolicy();

  ProductPrivacyPolicy get privacyPolicy => _privacyPolicy;

  void updatePrivacyPolicy(ProductPrivacyPolicy policy) {
    _privacyPolicy = policy;
  }

  /// تسجيل خطأ فني بعد تنقيحه فوراً من أي بيانات شخصية أو صحية
  void recordTechnicalError(String rawError) {
    final safe = redactSensitiveData(rawError);
    _recentErrors.add('[${DateTime.now().toIso8601String()}] $safe');
    if (_recentErrors.length > 30) {
      _recentErrors.removeAt(0);
    }
  }

  void clearTechnicalErrors() => _recentErrors.clear();

  /// إزالة أي بيانات شخصية أو صحية محتملة قبل حفظ أو تصدير أي سجل تشخيصي
  static String redactSensitiveData(String input) {
    var out = input;
    // إزالة عناوين البريد الإلكتروني
    out = out.replaceAll(
      RegExp(r'[a-zA-Z0-9._%+\-]+@[a-zA-Z0-9.\-]+\.[a-zA-Z]{2,}'),
      '[REDACTED_EMAIL]',
    );
    // إزالة أي مفاتيح أو توكنات محتملة قبل استبدال الأرقام
    out = out.replaceAll(
      RegExp(r'(?:ghp_[A-Za-z0-9]+|github_pat_[A-Za-z0-9_]+|Bearer\s+[A-Za-z0-9\.\-_]+)', caseSensitive: false),
      '[REDACTED_SECRET]',
    );
    // إزالة أرقام الهواتف أو الهويات الطويلة (7 أرقام فأكثر)
    out = out.replaceAll(RegExp(r'(?:\+?\d[\d\-\s]{6,}\d)'), '[REDACTED_NUMBER]');
    // إزالة الحقول المسمّاة للمريض في نصوص JSON/السجلات
    out = out.replaceAll(
      RegExp(r'(?:patient_?name|اسم المريض|الاسم)\s*[:=]\s*[^\n,،}]+', caseSensitive: false),
      '[REDACTED_PATIENT_NAME]',
    );
    out = out.replaceAll(
      RegExp(r'(?:diagnosis|تشخيص|medication|دواء|query|السؤال)\s*[:=]\s*[^\n,،}]+', caseSensitive: false),
      '[REDACTED_HEALTH_DATA]',
    );
    return out;
  }

  /// بناء تقرير تشخيصي فني كامل خالٍ من البيانات الصحية الشخصية
  SystemHealthReport buildReport({
    String kbVersion = '2026.3',
    int kbRecordCount = 659,
    bool databaseHealthy = true,
    double avgSearchLatencyMs = 0.0,
    String? lastBackupTimestamp,
  }) {
    String modelStateName = 'idle';
    int? modelLoadMs;
    try {
      final llm = LocalLlmService.instance;
      modelStateName = llm.state.name;
      modelLoadMs = llm.lastLoadTimeMs;
    } catch (_) {
      // Safe fallback when invoked in headless Dart tests without Flutter platform binding
    }
    final perf = MediqPerformanceMonitor.instance;
    final selectedLabel = ModelOrchestrationService.displayLabelFor(
      ModelOrchestrationService.instance.selectedModel,
    );

    return SystemHealthReport(
      generatedAt: DateTime.now(),
      activeModelLabel: selectedLabel,
      modelState: modelStateName,
      kbVersion: kbVersion,
      kbRecordCount: kbRecordCount,
      databaseHealthy: databaseHealthy,
      avgSearchLatencyMs: avgSearchLatencyMs,
      lastModelLoadMs: modelLoadMs,
      lastTtftMs: perf.avgTtftMs > 0 ? perf.avgTtftMs.round() : null,
      lastTokensPerSec: perf.avgTokensPerSecond > 0 ? perf.avgTokensPerSecond : null,
      currentRamMb: ProcessInfo.currentRss > 0 ? ProcessInfo.currentRss / (1024.0 * 1024.0) : null,
      lastBackupTimestamp: lastBackupTimestamp,
      sanitizedRecentErrors: List.unmodifiable(_recentErrors),
      privacyPolicy: _privacyPolicy,
    );
  }
}
