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
  final double clinicalPassRatePercent;
  final int estimatedRamMb;
  final int modelLoadTimeMs;
  final DateTime recordedAt;

  const ModelBenchmarkEntry({
    required this.model,
    required this.avgTokensPerSecond,
    required this.avgLatencyMs,
    required this.clinicalPassRatePercent,
    required this.estimatedRamMb,
    this.modelLoadTimeMs = 0,
    required this.recordedAt,
  });
}

class ModelRoutingDecision {
  final MedicalTaskRoute route;
  final ActiveLocalModelSelection activeModel;
  final String preferredFilename;
  final String reasonAr;

  const ModelRoutingDecision({
    required this.route,
    required this.activeModel,
    required this.preferredFilename,
    required this.reasonAr,
  });
}

/// مدير النموذج المحلي الأحادي والتوجيه الآمن (ModelOrchestrationService — MEDIQ AI v3.4.0 / v4.0.0)
/// - يحترم قرار المستخدم باختيار نموذج واحد فقط في كل مرة: إما Qwen 2.5 3B أو Qwen3 1.7B (دون تشغيل النموذجين معاً).
/// - يوجّه حالات الطوارئ مباشرة إلى محرك الفرز وقواعد السلامة المستقل.
/// - يسجل قياسات الأداء والجودة لكل نموذج بشكل مستقل لمساعدة المستخدم على اختيار الأنسب لجهازه.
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

  /// توجيه الطلب: الطوارئ إلى محرك السلامة المستقل، وغير الطوارئ إلى النموذج الوحيد المختار
  ModelRoutingDecision routeQuery({required String query, ModelTaskType taskType = ModelTaskType.medicalChat}) {
    final triage = ClinicalTriageEngine.evaluate(query: query);
    if (taskType == ModelTaskType.emergency || triage.urgency == TriageUrgencyLevel.emergency) {
      return ModelRoutingDecision(
        route: MedicalTaskRoute.independentEmergencySafetyEngine,
        activeModel: _selectedModel,
        preferredFilename: activePreferredFilename,
        reasonAr: 'تم رصد علامة خطر طارئة — التوجيه الفوري لمحرك السلامة المستقل دون انتظار النموذج.',
      );
    }

    return ModelRoutingDecision(
      route: MedicalTaskRoute.activeSelectedLocalModel,
      activeModel: _selectedModel,
      preferredFilename: activePreferredFilename,
      reasonAr: 'استخدام النموذج المحلي الوحيد المحدد: $activeDisplayLabel.',
    );
  }
}
