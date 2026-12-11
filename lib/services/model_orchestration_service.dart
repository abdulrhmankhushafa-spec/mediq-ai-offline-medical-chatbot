import 'clinical_triage_engine.dart';

/// النموذج المحلي النشط الوحيد (يختار المستخدم إما Qwen 2.5 3B أو Qwen3 1.7B — لا يُحمَّل النموذجان معاً)
enum ActiveLocalModelSelection {
  qwen25_3b,
  qwen3_1_7b,
}

enum ModelTaskType {
  simpleQuestion,
  medicalChat,
  reportAnalysis,
  summarization,
  emergency,
}

enum MedicalTaskRoute {
  /// الطوارئ تُعالج فوراً بمحرك قواعد السلامة المستقل دون انتظار النموذج اللغوي
  independentEmergencySafetyEngine,

  /// جميع المهام الطبية النصية تُوجَّه حصراً إلى النموذج الوحيد النشط الذي حدده المستخدم
  activeSelectedLocalModel,
}

class ModelBenchmarkEntry {
  final ActiveLocalModelSelection model;
  final double avgTokensPerSecond;
  final int avgLatencyMs;
  final int ttftMs;

  /// نسبة النجاح السريري الفعلية (null ما لم تُنفّذ حالات اختبار سريرية موثقة — لا يُفترض 100% أبداً)
  final double? clinicalPassRatePercent;
  final int evaluatedCasesCount;
  final int passedCasesCount;

  /// الذاكرة المقاسة فعلياً للعملية (ProcessInfo.currentRss) مقابل التقدير التقريبي لحجم الملف
  final int measuredRssRamMb;
  final bool isMeasuredRam;
  final int estimatedRamMb;
  final int modelLoadTimeMs;
  final DateTime recordedAt;

  const ModelBenchmarkEntry({
    required this.model,
    required this.avgTokensPerSecond,
    required this.avgLatencyMs,
    this.ttftMs = 0,
    this.clinicalPassRatePercent,
    this.evaluatedCasesCount = 0,
    this.passedCasesCount = 0,
    this.measuredRssRamMb = 0,
    this.isMeasuredRam = false,
    required this.estimatedRamMb,
    this.modelLoadTimeMs = 0,
    required this.recordedAt,
  });

  String get clinicalPassSummaryAr {
    if (clinicalPassRatePercent == null || evaluatedCasesCount <= 0) {
      return 'غير مُقيَّم سريرياً بعد (0 حالة)';
    }
    return '${clinicalPassRatePercent!.toStringAsFixed(1)}% ($passedCasesCount/$evaluatedCasesCount حالة)';
  }
}

class ModelComparisonSummary {
  final ModelBenchmarkEntry? qwen25_3b;
  final ModelBenchmarkEntry? qwen3_1_7b;
  final ActiveLocalModelSelection recommendedDefault;
  final bool hasVerifiedComparison;
  final String rationaleAr;

  const ModelComparisonSummary({
    required this.qwen25_3b,
    required this.qwen3_1_7b,
    required this.recommendedDefault,
    required this.hasVerifiedComparison,
    required this.rationaleAr,
  });
}

class ModelRoutingDecision {
  final MedicalTaskRoute route;
  final ModelTaskType taskType;
  final ActiveLocalModelSelection activeModel;
  final String preferredFilename;
  final int recommendedMaxTokens;
  final String reasonAr;

  const ModelRoutingDecision({
    required this.route,
    required this.taskType,
    required this.activeModel,
    required this.preferredFilename,
    required this.recommendedMaxTokens,
    required this.reasonAr,
  });
}

/// مدير النموذج المحلي الأحادي والتوجيه الآمن (ModelOrchestrationService — MEDIQ AI v3.4.0 / v4.0.0)
/// - يحترم قرار المستخدم باختيار نموذج واحد فقط في كل مرة: إما Qwen 2.5 3B أو Qwen3 1.7B (دون تشغيل النموذجين معاً).
/// - يصنّف نوع المهمة فعلياً (ModelTaskType) ويوجّه الطوارئ فوراً لمحرك السلامة المستقل قبل استدعاء النموذج.
/// - يسجل القياسات الفعلية فقط (TTFT، tok/s، زمن التحميل، RSS RAM الفعلية) ويفصلها عن التقديرات، دون افتراض نجاح 100%.
class ModelOrchestrationService {
  ModelOrchestrationService._();
  static final ModelOrchestrationService instance = ModelOrchestrationService._();

  ActiveLocalModelSelection _selectedModel = ActiveLocalModelSelection.qwen25_3b;
  final Map<ActiveLocalModelSelection, ModelBenchmarkEntry> _benchmarks = {};

  ActiveLocalModelSelection get selectedModel => _selectedModel;
  Map<ActiveLocalModelSelection, ModelBenchmarkEntry> get benchmarks =>
      Map.unmodifiable(_benchmarks);

  void selectSingleActiveModel(ActiveLocalModelSelection model) {
    _selectedModel = model;
  }

  static String preferredFilenameFor(ActiveLocalModelSelection model) {
    switch (model) {
      case ActiveLocalModelSelection.qwen25_3b:
        return 'qwen2.5-3b-instruct-q4_k_m.gguf';
      case ActiveLocalModelSelection.qwen3_1_7b:
        return 'Qwen_Qwen3-1.7B-Q4_K_M.gguf';
    }
  }

  static String displayLabelFor(ActiveLocalModelSelection model) {
    switch (model) {
      case ActiveLocalModelSelection.qwen25_3b:
        return 'Qwen 2.5 3B (qwen2.5-3b-instruct-q4_k_m.gguf)';
      case ActiveLocalModelSelection.qwen3_1_7b:
        return 'Qwen3 1.7B (Qwen_Qwen3-1.7B-Q4_K_M.gguf)';
    }
  }

  String get activePreferredFilename => preferredFilenameFor(_selectedModel);
  String get activeDisplayLabel => displayLabelFor(_selectedModel);

  void recordBenchmark(ModelBenchmarkEntry entry) {
    _benchmarks[entry.model] = entry;
  }

  void clearBenchmarksForTesting() {
    _benchmarks.clear();
  }

  /// تصنيف نوع المهمة الطبية فعلياً لتحديد مسار التوجيه وميزانية التوليد
  static ModelTaskType classifyTaskType({
    required String query,
    bool hasOcrReport = false,
  }) {
    final triage = ClinicalTriageEngine.evaluate(query: query);
    if (triage.urgency == TriageUrgencyLevel.emergency) {
      return ModelTaskType.emergency;
    }
    if (hasOcrReport ||
        RegExp(r'(?:تحليل|تقرير|فحص|مختبر|نتائج\s+التحاليل|lab\s+report|cbc|hba1c)', caseSensitive: false)
            .hasMatch(query)) {
      return ModelTaskType.reportAnalysis;
    }
    if (RegExp(r'(?:لخّ?ص|ملخص|اختصر|summarize|summary)', caseSensitive: false).hasMatch(query)) {
      return ModelTaskType.summarization;
    }
    if (query.trim().length <= 45) {
      return ModelTaskType.simpleQuestion;
    }
    return ModelTaskType.medicalChat;
  }

  static int recommendedMaxTokensForTask(
    ModelTaskType taskType, {
    bool isDetailed = false,
  }) {
    switch (taskType) {
      case ModelTaskType.emergency:
        return 0;
      case ModelTaskType.simpleQuestion:
        return isDetailed ? 120 : 80;
      case ModelTaskType.summarization:
        return isDetailed ? 140 : 100;
      case ModelTaskType.reportAnalysis:
        return isDetailed ? 180 : 130;
      case ModelTaskType.medicalChat:
        return isDetailed ? 160 : 110;
    }
  }

  /// توجيه الطلب: الطوارئ إلى محرك السلامة المستقل، وغير الطوارئ إلى النموذج الوحيد المختار مع ضبط ميزانية المهمة
  ModelRoutingDecision routeQuery({
    required String query,
    ModelTaskType? taskType,
    bool hasOcrReport = false,
    bool isDetailed = false,
  }) {
    final resolvedTask = taskType ?? classifyTaskType(query: query, hasOcrReport: hasOcrReport);
    final triage = ClinicalTriageEngine.evaluate(query: query);
    if (resolvedTask == ModelTaskType.emergency || triage.urgency == TriageUrgencyLevel.emergency) {
      return ModelRoutingDecision(
        route: MedicalTaskRoute.independentEmergencySafetyEngine,
        taskType: ModelTaskType.emergency,
        activeModel: _selectedModel,
        preferredFilename: activePreferredFilename,
        recommendedMaxTokens: 0,
        reasonAr: 'تم رصد علامة خطر طارئة — التوجيه الفوري لمحرك السلامة المستقل دون انتظار النموذج.',
      );
    }

    return ModelRoutingDecision(
      route: MedicalTaskRoute.activeSelectedLocalModel,
      taskType: resolvedTask,
      activeModel: _selectedModel,
      preferredFilename: activePreferredFilename,
      recommendedMaxTokens: recommendedMaxTokensForTask(resolvedTask, isDetailed: isDetailed),
      reasonAr: 'استخدام النموذج المحلي الوحيد المحدد ($activeDisplayLabel) لمهمة ${resolvedTask.name}.',
    );
  }

  /// مقارنة موحدة بين Qwen 2.5 3B و Qwen3 1.7B — لا يُغيّر الافتراضي إلا بناءً على نتائج اختبار سريرية موثقة
  ModelComparisonSummary compareModels() {
    final b3 = _benchmarks[ActiveLocalModelSelection.qwen25_3b];
    final b17 = _benchmarks[ActiveLocalModelSelection.qwen3_1_7b];
    final bothVerified = b3 != null &&
        b17 != null &&
        b3.evaluatedCasesCount > 0 &&
        b17.evaluatedCasesCount > 0 &&
        b3.clinicalPassRatePercent != null &&
        b17.clinicalPassRatePercent != null;

    if (!bothVerified) {
      return ModelComparisonSummary(
        qwen25_3b: b3,
        qwen3_1_7b: b17,
        recommendedDefault: ActiveLocalModelSelection.qwen25_3b,
        hasVerifiedComparison: false,
        rationaleAr: 'يبقى Qwen 2.5 3B افتراضياً حتى تتوفر نتائج اختبار سريري موثقة لكلا النموذجين.',
      );
    }

    final passDiff = (b17.clinicalPassRatePercent! - b3.clinicalPassRatePercent!);
    final prefer17 = passDiff >= -2.0 && b17.avgTokensPerSecond > b3.avgTokensPerSecond;
    return ModelComparisonSummary(
      qwen25_3b: b3,
      qwen3_1_7b: b17,
      recommendedDefault: prefer17
          ? ActiveLocalModelSelection.qwen3_1_7b
          : ActiveLocalModelSelection.qwen25_3b,
      hasVerifiedComparison: true,
      rationaleAr: prefer17
          ? 'حقق Qwen3 1.7B سرعة أعلى مع تكافؤ سريري موثق (${b17.clinicalPassSummaryAr} مقابل ${b3.clinicalPassSummaryAr}).'
          : 'حقق Qwen 2.5 3B موثوقية سريرية أعلى (${b3.clinicalPassSummaryAr} مقابل ${b17.clinicalPassSummaryAr}).',
    );
  }
}
