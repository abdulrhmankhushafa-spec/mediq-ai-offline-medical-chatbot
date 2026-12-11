import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:llama_flutter_android/llama_flutter_android.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import '../core/utils/arabic_normalizer.dart';
import '../data/database/mediq_database.dart';
import 'model_orchestration_service.dart';


/// أوضاع التشغيل التكيفية حسب قدرة الجهاز (MEDIQ AI v2.1)
enum DevicePerformanceMode {
  economy,
  balanced,
  advanced,
}

class DeviceModeConfig {
  final DevicePerformanceMode mode;
  final int contextLength;
  final int maxOutputTokens;
  final int ragTopK;
  final int recommendedThreads;
  final bool enableReranker;
  final double temperature;
  final double topP;
  final double repeatPenalty;

  const DeviceModeConfig({
    required this.mode,
    required this.contextLength,
    required this.maxOutputTokens,
    required this.ragTopK,
    required this.recommendedThreads,
    required this.enableReranker,
    this.temperature = 0.2,
    this.topP = 0.85,
    this.repeatPenalty = 1.1,
  });

  static const DeviceModeConfig economy = DeviceModeConfig(
    mode: DevicePerformanceMode.economy,
    contextLength: 2048,
    maxOutputTokens: 320,
    ragTopK: 3,
    recommendedThreads: 2,
    enableReranker: false,
  );

  static const DeviceModeConfig balanced = DeviceModeConfig(
    mode: DevicePerformanceMode.balanced,
    contextLength: 4096,
    maxOutputTokens: 512,
    ragTopK: 5,
    recommendedThreads: 4,
    enableReranker: true,
  );

  static const DeviceModeConfig advanced = DeviceModeConfig(
    mode: DevicePerformanceMode.advanced,
    contextLength: 4096,
    maxOutputTokens: 640,
    ragTopK: 7,
    recommendedThreads: 6,
    enableReranker: true,
  );

  static DeviceModeConfig forMode(DevicePerformanceMode mode) {
    switch (mode) {
      case DevicePerformanceMode.economy:
        return economy;
      case DevicePerformanceMode.balanced:
        return balanced;
      case DevicePerformanceMode.advanced:
        return advanced;
    }
  }
}

enum LlmLoadState {
  idle,
  searching,
  notFound,
  permissionNeeded,
  loading,
  ready,
  error,
}

/// محرك تشغيل النماذج اللغوية المحلية (Qwen2.5 / Qwen3 / MedGemma GGUF 4-bit)
/// - مُحسّن لمعالجات الهواتف (big.LITTLE): 4 خيوط أداء افتراضياً (قابلة للتعديل من الإعدادات)
/// - يكتشف قالب النموذج تلقائياً (ChatML لـ Qwen2.5/Qwen3 مع /no_think، وقالب Gemma لـ MedGemma)
/// - يقص الجمل المبتورة تلقائياً وينظّف مخرجات النموذج من الرموز المشوهة ووسوم التفكير
class LocalLlmService extends ChangeNotifier {
  LocalLlmService._();
  static final LocalLlmService instance = LocalLlmService._();

  static const String targetModelFilename = 'qwen2.5-3b-instruct-q4_k_m.gguf';
  static const String preferredFastModelFilename = 'Qwen_Qwen3-1.7B-Q4_K_M.gguf';
  static const List<String> supportedModelFilenames = [
    'Qwen_Qwen3-1.7B-Q4_K_M.gguf',
    'qwen_qwen3-1.7b-q4_k_m.gguf',
    'qwen3-1.7b-q4_k_m.gguf',
    'qwen2.5-3b-instruct-q4_k_m.gguf',
    'Qwen2.5-3B-Instruct-Q4_K_M.gguf',
    'qwen2.5-1.5b-instruct-q4_k_m.gguf',
    'medgemma-4b-it-q4_k_m.gguf',
    'qwen3-4b-q4_k_m.gguf',
    'qwen2.5-1.5b-instruct-q4_0.gguf',
    'qwen2.5-3b-instruct-q4_0.gguf',
  ];

  LlamaController _controller = LlamaController();

  LlmLoadState state = LlmLoadState.idle;
  String? detectedModelPath;
  String statusMessage = 'لم يتم فحص النموذج المحلي بعد';
  String? lastGenerationError;
  double? modelSizeGb;
  bool _isGenerating = false;
  double lastTokensPerSecond = 0.0;
  int lastTtftMs = 0;
  int lastLoadTimeMs = 0;
  String? desktopLlamaBinaryPath;
  String? desktopLlamaServerPath;
  Process? _desktopProcess;
  Process? _desktopServerProcess;
  String? _desktopServerLoadedModelPath;
  int _desktopServerPort = 18085;
  Future<bool>? _desktopServerStartFuture;
  int _generationEpoch = 0;
  int lastGenerationTokens = 0;
  int loadedThreads = 4;
  int loadedContextSize = 768;
  bool _hasLoadedOnce = false;
  DevicePerformanceMode performanceMode = DevicePerformanceMode.balanced;
  DeviceModeConfig get activeModeConfig => DeviceModeConfig.forMode(performanceMode);

  /// اختيار وضع التشغيل تلقائياً بناءً على أنوية المعالج والمنصة (مع إمكانية تغييره من المستخدم)
  DevicePerformanceMode selectAutomaticPerformanceMode() {
    final cores = Platform.numberOfProcessors;
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      performanceMode = cores >= 8
          ? DevicePerformanceMode.advanced
          : DevicePerformanceMode.balanced;
    } else {
      if (cores <= 4) {
        performanceMode = DevicePerformanceMode.economy;
      } else if (cores >= 8) {
        performanceMode = DevicePerformanceMode.balanced;
      } else {
        performanceMode = DevicePerformanceMode.balanced;
      }
    }
    return performanceMode;
  }

  Future<void> setPerformanceMode(DevicePerformanceMode mode) async {
    performanceMode = mode;
    final cfg = DeviceModeConfig.forMode(mode);
    loadedThreads = cfg.recommendedThreads;
    await MediqDatabase.instance.setSetting('device_performance_mode', mode.name);
    notifyListeners();
  }

  bool get isReady => state == LlmLoadState.ready;
  bool get isGenerating => _isGenerating;
  String get detectedModelName =>
      detectedModelPath != null
          ? p.basename(detectedModelPath!)
          : ModelOrchestrationService.instance.activePreferredFilename;

  bool get _isGemmaModel {
    final name = detectedModelName.toLowerCase();
    return name.contains('gemma') || name.contains('medgemma');
  }

  bool get _isQwen3Model {
    final name = detectedModelName.toLowerCase();
    return name.contains('qwen3') || name.contains('qwen-3');
  }

  String get detectedModelFamilyLabel {
    if (_isGemmaModel) return 'MedGemma / Gemma';
    if (_isQwen3Model) return 'Qwen3 (Fast No-Think)';
    return 'Qwen2.5 / ChatML';
  }

  Future<int> getSavedThreadPreference() async {
    final raw = await MediqDatabase.instance.getSetting('llm_threads');
    final parsed = int.tryParse(raw ?? '');
    if (parsed != null && parsed >= 2 && parsed <= 8) return parsed;
    // 4 performance threads is consistently fastest on Android big.LITTLE CPUs
    final cores = Platform.numberOfProcessors;
    return cores >= 4 ? 4 : cores.clamp(2, 4);
  }

  Future<void> setPreferredThreads(int threads) async {
    final clamped = threads.clamp(2, 8);
    await MediqDatabase.instance.setSetting('llm_threads', '$clamped');
    loadedThreads = clamped;
    notifyListeners();
  }

  Future<List<String>> _candidateModelPaths() async {
    final paths = <String>[];

    final saved = await MediqDatabase.instance.getSetting('custom_model_path');
    if (saved != null && saved.trim().isNotEmpty) {
      paths.add(saved.trim());
    }

    final dirs = <String>[];
    if (Platform.isAndroid) {
      dirs.addAll([
        '/storage/emulated/0/Download',
        '/sdcard/Download',
        '/storage/emulated/0/Downloads',
        '/sdcard/Downloads',
      ]);
      try {
        final extDir = await getExternalStorageDirectory();
        if (extDir != null) dirs.add(extDir.path);
        final docsDir = await getApplicationDocumentsDirectory();
        dirs.add(docsDir.path);
      } catch (_) {}
    } else if (Platform.isWindows) {
      final userProfile = Platform.environment['USERPROFILE'] ?? '';
      if (userProfile.isNotEmpty) {
        dirs.add(p.join(userProfile, 'Downloads'));
        dirs.add(p.join(userProfile, 'Documents', 'MEDIQ_Models'));
      }
      final exeDir = p.dirname(Platform.resolvedExecutable);
      dirs.add(exeDir);
      dirs.add(p.join(exeDir, 'models'));
      final docsDir = await getApplicationDocumentsDirectory();
      dirs.add(docsDir.path);
    } else if (Platform.isLinux || Platform.isMacOS) {
      final home = Platform.environment['HOME'] ?? '';
      if (home.isNotEmpty) {
        dirs.add(p.join(home, 'Downloads'));
      }
    }

    final activeSelection = ModelOrchestrationService.instance.selectedModel;
    final prioritizedNames = activeSelection == ActiveLocalModelSelection.qwen25_3b
        ? const [
            'qwen2.5-3b-instruct-q4_k_m.gguf',
            'Qwen2.5-3B-Instruct-Q4_K_M.gguf',
            'qwen2.5-3b-instruct-q4_0.gguf',
          ]
        : const [
            'Qwen_Qwen3-1.7B-Q4_K_M.gguf',
            'qwen_qwen3-1.7b-q4_k_m.gguf',
            'qwen3-1.7b-q4_k_m.gguf',
          ];

    for (final dir in dirs) {
      for (final fname in prioritizedNames) {
        paths.add(p.join(dir, fname));
      }
    }
    for (final dir in dirs) {
      for (final fname in supportedModelFilenames) {
        paths.add(p.join(dir, fname));
      }
    }

    // Fallback scan: accept any .gguf model (> 10 MB) in Download/Downloads folders
    for (final dir in dirs.take(2)) {
      try {
        final d = Directory(dir);
        if (await d.exists()) {
          await for (final entity in d.list(followLinks: false)) {
            if (entity is File && entity.path.toLowerCase().endsWith('.gguf')) {
              paths.add(entity.path);
            }
          }
        }
      } catch (_) {}
    }

    return paths.toSet().toList();
  }

  Future<bool> ensureStoragePermission({bool requestIfDenied = false}) async {
    if (!Platform.isAndroid) return true;
    try {
      var manageStatus = await Permission.manageExternalStorage.status;
      if (manageStatus.isGranted) return true;

      var storageStatus = await Permission.storage.status;
      if (storageStatus.isGranted) return true;

      if (!requestIfDenied) return false;

      manageStatus = await Permission.manageExternalStorage.request();
      if (manageStatus.isGranted) return true;

      storageStatus = await Permission.storage.request();
      return storageStatus.isGranted;
    } catch (_) {
      return false;
    }
  }

  /// فحص خفيف عند الإقلاع بدون حجز 2.5GB رام تلقائياً (يمنع الإغلاق الإجباري OOM)
  Future<void> detectOnlyOnStartup() async {
    try {
      final foundPath = await _findExistingModelFile();
      if (foundPath != null) {
        detectedModelPath = foundPath;
        final bytes = await File(foundPath).length();
        modelSizeGb = bytes / (1024 * 1024 * 1024);
        state = LlmLoadState.idle;
        statusMessage =
            'تم العثور على النموذج ($detectedModelName — ${modelSizeGb!.toStringAsFixed(2)} GB) — اضغط «فحص التنزيلات» لتحميله';
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<bool> autoDetectAndLoad({bool requestPermission = false}) async {
    if (state == LlmLoadState.loading || state == LlmLoadState.ready) {
      return state == LlmLoadState.ready;
    }

    state = LlmLoadState.searching;
    statusMessage = 'جاري البحث التلقائي عن النموذج في مجلد التنزيلات...';
    notifyListeners();

    if (Platform.isAndroid) {
      final hasPerm = await ensureStoragePermission(requestIfDenied: requestPermission);
      if (!hasPerm) {
        final foundWithoutPerm = await _findExistingModelFile();
        if (foundWithoutPerm == null) {
          state = LlmLoadState.permissionNeeded;
          statusMessage = 'يرجى منح صلاحية الملفات للتعرف التلقائي على النموذج المحلي (.gguf)';
          notifyListeners();
          return false;
        }
      }
    }

    final foundPath = await _findExistingModelFile();
    if (foundPath == null) {
      state = LlmLoadState.notFound;
      statusMessage = 'لم يتم العثور على ملف نموذج (.gguf) في مجلد التنزيلات';
      notifyListeners();
      return false;
    }

    return loadModelFromPath(foundPath);
  }

  Future<String?> _findExistingModelFile() async {
    final candidates = await _candidateModelPaths();
    for (final candidate in candidates) {
      try {
        final f = File(candidate);
        if (await f.exists()) {
          final len = await f.length();
          if (len > 10 * 1024 * 1024) {
            return candidate;
          }
        }
      } catch (_) {}
    }
    return null;
  }

  /// التحقق من سلامة ملف GGUF وقابليته للقراءة قبل تمريره للمحرك الأصلي
  /// يتحقق من وجود الملف، الحد الأدنى للحجم، صلاحية القراءة (Android Scoped Storage)، وترويسة GGUF السحرية (0x47 0x47 0x55 0x46)
  static Future<({bool isValid, String? errorCode, String? userMessageAr})> validateGgufFile(
    String modelPath, {
    bool allowSmallForTest = false,
  }) async {
    try {
      final f = File(modelPath);
      if (!await f.exists()) {
        return (
          isValid: false,
          errorCode: 'file_not_found',
          userMessageAr: 'الملف المحدد غير موجود في المسار المختار.',
        );
      }
      final sizeBytes = await f.length();
      if (!allowSmallForTest && sizeBytes < 50 * 1024 * 1024) {
        return (
          isValid: false,
          errorCode: 'file_too_small',
          userMessageAr: 'حجم ملف النموذج أصغر من المتوقع (قد يكون التنزيل غير مكتمل).',
        );
      }
      final raf = await f.open(mode: FileMode.read);
      try {
        final header = await raf.read(4);
        if (header.length < 4 ||
            header[0] != 0x47 ||
            header[1] != 0x47 ||
            header[2] != 0x55 ||
            header[3] != 0x46) {
          return (
            isValid: false,
            errorCode: 'invalid_gguf_magic',
            userMessageAr: 'الملف المختار ليس ملف GGUF صالحاً أو أنه تالف. يرجى التأكد من اكتمال التنزيل.',
          );
        }
      } finally {
        await raf.close();
      }
      return (isValid: true, errorCode: null, userMessageAr: null);
    } on FileSystemException catch (_) {
      return (
        isValid: false,
        errorCode: 'scoped_storage_denied',
        userMessageAr:
            'قيود تخزين Android تمنع فتح الملف مباشرة من مجلد Download. اضغط زر «اختيار يدوي» لاختيار ملف النموذج ومنح التطبيق إذن القراءة.',
      );
    } catch (_) {
      return (
        isValid: false,
        errorCode: 'read_error',
        userMessageAr: 'تعذر قراءة ملف النموذج. جرّب اختياره عبر زر «اختيار يدوي».',
      );
    }
  }

  /// تحويل خطأ المحرك الأصلي إلى رسالة عربية واضحة بدون إظهار Stacktrace خام للمستخدم
  static String formatFriendlyLoadError(Object error, String modelPath) {
    final lowerPath = modelPath.toLowerCase();
    final lowerErr = error.toString().toLowerCase();
    final isQwen3 = lowerPath.contains('qwen3') || lowerPath.contains('1.7b');
    final isInDownload = lowerPath.contains('/download/');

    if (lowerErr.contains('permission') || lowerErr.contains('eacces')) {
      return 'قيود تخزين Android منعت قراءة الملف من التنزيلات — اضغط «اختيار يدوي» لاختيار الملف مباشرة.';
    }
    if (isQwen3) {
      return 'محرك llama_flutter_android المدمج يدعم معمارية Qwen 2.5 3B الافتراضية بشكل كامل، بينما قد لا يدعم بعض ملفات Qwen3 1.7B على Android. جرّب التبديل إلى Qwen 2.5 3B أو استخدام «اختيار يدوي».';
    }
    if (isInDownload) {
      return 'تعذر فتح النموذج مباشرة من مجلد Download بسبب قيود Android — اضغط «اختيار يدوي» لاختيار الملف.';
    }
    return 'تعذر تحميل النموذج المحلي (تأكد من توفر ذاكرة RAM كافية وأن ملف GGUF مكتمل التنزيل).';
  }

  Future<bool> loadModelFromPath(String modelPath) async {
    try {
      final validation = await validateGgufFile(modelPath);
      if (!validation.isValid) {
        state = validation.errorCode == 'file_not_found'
            ? LlmLoadState.notFound
            : (validation.errorCode == 'scoped_storage_denied'
                ? LlmLoadState.permissionNeeded
                : LlmLoadState.error);
        statusMessage = validation.userMessageAr ?? 'تعذر التحقق من ملف النموذج';
        lastGenerationError = validation.userMessageAr;
        notifyListeners();
        return false;
      }

      final f = File(modelPath);
      detectedModelPath = modelPath;
      final bytes = await f.length();
      modelSizeGb = bytes / (1024 * 1024 * 1024);
      await MediqDatabase.instance.setSetting('custom_model_path', modelPath);

      if (!Platform.isAndroid) {
        final binPath = await _findDesktopLlamaBinary();
        if (binPath == null) {
          state = LlmLoadState.error;
          lastGenerationError = 'desktop_llama_binary_missing';
          statusMessage =
              'تم العثور على ملف GGUF (${modelSizeGb!.toStringAsFixed(2)} GB) لكن محرك llama-cli غير موجود بجانب التطبيق أو في PATH.';
          notifyListeners();
          return false;
        }
        desktopLlamaBinaryPath = binPath;
        loadedThreads = await getSavedThreadPreference();
        loadedContextSize = (modelSizeGb ?? 2.0) <= 1.55 ? 1024 : 768;
        state = LlmLoadState.ready;
        lastGenerationError = null;
        statusMessage =
            'النموذج جاهز على سطح المكتب عبر llama.cpp ($detectedModelFamilyLabel — ${modelSizeGb!.toStringAsFixed(2)} GB)';
        notifyListeners();
        return true;
      }

      final loadSw = Stopwatch()..start();
      state = LlmLoadState.loading;
      statusMessage = 'جاري تحميل النموذج المحلي (${modelSizeGb!.toStringAsFixed(2)} GB)...';
      notifyListeners();

      if (_hasLoadedOnce) {
        try {
          await _controller.dispose();
        } catch (_) {}
        _controller = LlamaController();
        _hasLoadedOnce = false;
      }

      // Optimal context & big.LITTLE thread tuning:
      // 1.5B–1.7B models run very fast with 1024 ctx; 3B–4B models use 768 ctx (fast prefill) with 512 fallback.
      final isLightweightModel = (modelSizeGb ?? 2.0) <= 1.55;
      final preferredCtx = isLightweightModel ? 768 : 512;
      final preferredThreads = await getSavedThreadPreference();
      try {
        await _controller.loadModel(
          modelPath: modelPath,
          threads: preferredThreads,
          contextSize: preferredCtx,
        );
        loadedThreads = preferredThreads;
        loadedContextSize = preferredCtx;
      } catch (_) {
        _controller = LlamaController();
        await _controller.loadModel(
          modelPath: modelPath,
          threads: 4,
          contextSize: 512,
        );
        loadedThreads = 4;
        loadedContextSize = 512;
      }

      loadSw.stop();
      lastLoadTimeMs = loadSw.elapsedMilliseconds;
      _hasLoadedOnce = true;
      lastGenerationError = null;
      state = LlmLoadState.ready;
      statusMessage =
          'النموذج جاهز ($detectedModelFamilyLabel • $loadedThreads خيوط) ✓';
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('LocalLlmService.loadModelFromPath failed: $e');
      final friendly = formatFriendlyLoadError(e, modelPath);
      state = LlmLoadState.error;
      statusMessage = friendly;
      lastGenerationError = friendly;
      notifyListeners();
      return false;
    }
  }

  Future<void> _stopPersistentDesktopServer() async {
    try {
      _desktopServerProcess?.kill();
    } catch (_) {}
    _desktopServerProcess = null;
    _desktopServerLoadedModelPath = null;
  }

  Future<void> unloadModel() async {
    await stopGeneration();
    await _stopPersistentDesktopServer();
    if (Platform.isAndroid && _hasLoadedOnce) {
      try {
        await _controller.dispose();
      } catch (_) {}
      _controller = LlamaController();
      _hasLoadedOnce = false;
    }
    state = LlmLoadState.idle;
    statusMessage = 'تم إفراغ النموذج من الذاكرة (RAM) — يمكنك إعادة تحميله في أي وقت';
    notifyListeners();
  }

  /// التبديل الصارم لنموذج محلي واحد فقط (إما Qwen 2.5 3B أو Qwen3 1.7B — لا يُحمَّل النموذجان معاً أبداً)
  Future<void> switchActiveModel(ActiveLocalModelSelection selection) async {
    ModelOrchestrationService.instance.selectSingleActiveModel(selection);
    await MediqDatabase.instance.setSetting('active_local_model', selection.name);
    if (isReady || _hasLoadedOnce) {
      await unloadModel();
    }
    // Clear stale custom_model_path if it points to the other model family
    final savedCustom = await MediqDatabase.instance.getSetting('custom_model_path');
    if (savedCustom != null && savedCustom.trim().isNotEmpty) {
      final lower = savedCustom.toLowerCase();
      final wants3b = selection == ActiveLocalModelSelection.qwen25_3b;
      final matchesChoice = wants3b
          ? (lower.contains('qwen2.5-3b') || lower.contains('3b'))
          : (lower.contains('qwen3') || lower.contains('1.7b'));
      if (!matchesChoice) {
        await MediqDatabase.instance.setSetting('custom_model_path', '');
      }
    }
    detectedModelPath = null;
    modelSizeGb = null;
    statusMessage =
        'تم تحديد النموذج النشط: ${ModelOrchestrationService.displayLabelFor(selection)} — اضغط «فحص التنزيلات» لتحميله';
    notifyListeners();
    await detectOnlyOnStartup();
  }

  /// يبني الـ Prompt المناسب تلقائياً حسب عائلة النموذج (Gemma/MedGemma أو Qwen3 أو Qwen2.5 ChatML)
  String _buildModelPrompt({
    required String systemPrompt,
    required List<Map<String, String>> history,
    required String userPrompt,
  }) {
    if (_isGemmaModel) {
      final sb = StringBuffer();
      var firstUser = true;
      for (final h in history) {
        final role = h['role'] == 'assistant' ? 'model' : 'user';
        final content = (h['content'] ?? '').trim();
        if (content.isEmpty) continue;
        sb.writeln('<start_of_turn>$role');
        if (role == 'user' && firstUser) {
          sb.writeln('$systemPrompt\n\n$content');
          firstUser = false;
        } else {
          sb.writeln(content);
        }
        sb.writeln('<end_of_turn>');
      }
      sb.writeln('<start_of_turn>user');
      if (firstUser) {
        sb.writeln('$systemPrompt\n\n$userPrompt');
      } else {
        sb.writeln(userPrompt);
      }
      sb.writeln('<end_of_turn>');
      sb.writeln('<start_of_turn>model');
      return sb.toString();
    }

    // ChatML (Qwen2.5 & Qwen3 with /no_think for fast direct medical answers)
    final effectiveSystem = _isQwen3Model ? '$systemPrompt\n/no_think' : systemPrompt;
    final sb = StringBuffer();
    sb.writeln('<|im_start|>system');
    sb.writeln(effectiveSystem);
    sb.writeln('<|im_end|>');
    for (final h in history) {
      final role = h['role'] == 'assistant' ? 'assistant' : 'user';
      final content = (h['content'] ?? '').trim();
      if (content.isEmpty) continue;
      sb.writeln('<|im_start|>$role');
      sb.writeln(content);
      sb.writeln('<|im_end|>');
    }
    sb.writeln('<|im_start|>user');
    sb.writeln(userPrompt);
    sb.writeln('<|im_end|>');
    sb.writeln('<|im_start|>assistant');
    return sb.toString();
  }


  static String _stripStopTokens(String text) {
    var out = text;
    for (final stop in const [
      '<|im_end|>',
      '<|endoftext|>',
      '<|eot_id|>',
      '</s>',
      '<|im_start|>',
    ]) {
      final idx = out.indexOf(stop);
      if (idx >= 0) {
        out = out.substring(0, idx);
      }
    }
    return out;
  }

  static bool _containsStopToken(String token) {
    return token.contains('<|im_end|>') ||
        token.contains('<|endoftext|>') ||
        token.contains('<end_of_turn>');
  }

  static String _stripControlTokens(String token) {
    return token
        .replaceAll('<|im_end|>', '')
        .replaceAll('<|endoftext|>', '')
        .replaceAll('<|im_start|>', '')
        .replaceAll('<end_of_turn>', '')
        .replaceAll('<start_of_turn>', '');
  }

  /// توليد سريع ومستقر دون انتظار مزدوج (مهلة 28 ثانية لأول رمز، و14 ثانية بين الرموز)
  Stream<String> generateChatStream({
    required String systemPrompt,
    required String userPrompt,
    List<Map<String, String>> history = const [],
    int maxTokens = 140,
    double temperature = 0.15,
  }) async* {
    if (state != LlmLoadState.ready) {
      return;
    }

    final myEpoch = ++_generationEpoch;
    if (_isGenerating) {
      await stopGeneration();
    }
    if (myEpoch != _generationEpoch) return;

    _isGenerating = true;
    lastGenerationError = null;
    lastTtftMs = 0;
    notifyListeners();

    // Keep ONLY the last 1 turn (max 95 chars each) so prefill stays ultra-fast!
    final compactHistory = <Map<String, String>>[];
    final recent = history.length > 2 ? history.sublist(history.length - 2) : history;
    for (final h in recent) {
      var content = (h['content'] ?? '').trim().replaceAll('\n', ' ');
      if (content.isEmpty) continue;
      if (content.length > 95) {
        content = '${content.substring(0, 95)}...';
      }
      compactHistory.add({'role': h['role'] ?? 'user', 'content': content});
    }

    final attemptSw = Stopwatch()..start();

    // Real Desktop (Windows/Linux/macOS): prefer persistent local llama-server (keeps model warm in RAM), fallback to llama-cli
    if (!Platform.isAndroid) {
      final model = detectedModelPath;
      desktopLlamaServerPath ??= await _findDesktopLlamaServerBinary();
      final bin = desktopLlamaBinaryPath;
      if ((desktopLlamaServerPath == null && bin == null) || model == null) {
        _isGenerating = false;
        notifyListeners();
        return;
      }
      int emittedDesktop = 0;
      try {
        final rawPrompt = _buildModelPrompt(
          systemPrompt: systemPrompt,
          history: compactHistory,
          userPrompt: userPrompt,
        );

        // Path A: Persistent local-only llama-server.exe (127.0.0.1) — avoids reloading GGUF from disk per query
        if (desktopLlamaServerPath != null) {
          final serverReady = await _ensurePersistentDesktopServerStarted(
            serverBin: desktopLlamaServerPath!,
            modelPath: model,
          );
          if (serverReady) {
            final httpClient = HttpClient()..connectionTimeout = const Duration(seconds: 5);
            try {
              final req = await httpClient.postUrl(
                Uri.parse('http://127.0.0.1:$_desktopServerPort/completion'),
              );
              req.headers.contentType = ContentType.json;
              req.write(jsonEncode({
                'prompt': rawPrompt,
                'n_predict': maxTokens,
                'temperature': temperature,
                'top_p': 0.85,
                'repeat_penalty': 1.10,
                'stream': true,
              }));
              final resp = await req.close();
              if (resp.statusCode == 200) {
                await for (final line in resp.transform(utf8.decoder).transform(const LineSplitter())) {
                  if (myEpoch != _generationEpoch) break;
                  if (!line.startsWith('data:')) continue;
                  final payload = line.substring(5).trim();
                  if (payload.isEmpty || payload == '[DONE]') break;
                  try {
                    final map = jsonDecode(payload) as Map<String, dynamic>;
                    final content = (map['content'] ?? '').toString();
                    if (content.isNotEmpty) {
                      if (_containsStopToken(content)) {
                        final cleanPart = _stripStopTokens(content);
                        if (cleanPart.isNotEmpty) {
                          if (emittedDesktop == 0) lastTtftMs = attemptSw.elapsedMilliseconds;
                          emittedDesktop++;
                          yield cleanPart;
                        }
                        break;
                      }
                      if (emittedDesktop == 0) lastTtftMs = attemptSw.elapsedMilliseconds;
                      emittedDesktop++;
                      yield content;
                    }
                    if (map['stop'] == true) break;
                  } catch (_) {}
                }
              }
            } finally {
              httpClient.close(force: true);
            }
          }
        }

        // Path B: Fallback to llama-cli.exe if llama-server.exe is not installed or emitted nothing
        if (emittedDesktop == 0 && bin != null) {
        final proc = await Process.start(bin, [
          '-m', model,
          '-p', rawPrompt,
          '-n', maxTokens.toString(),
          '-t', loadedThreads.toString(),
          '-c', loadedContextSize.toString(),
          '--temp', temperature.toStringAsFixed(2),
          '--top-p', '0.85',
          '--repeat-penalty', '1.10',
          '--no-display-prompt',
          '--no-cnv',
          '--log-disable',
        ]);
        _desktopProcess = proc;
        // Close stdin immediately so llama-cli never blocks waiting for interactive input on Windows
        try {
          await proc.stdin.close();
        } catch (_) {}
        final stderrBuf = StringBuffer();
        final stderrSub = proc.stderr.transform(utf8.decoder).listen(stderrBuf.write);
        try {
          await for (final chunk in proc.stdout.transform(utf8.decoder)) {
          if (myEpoch != _generationEpoch) break;
          if (_containsStopToken(chunk)) {
            final cleanPart = _stripStopTokens(chunk);
            if (cleanPart.isNotEmpty) {
              if (emittedDesktop == 0) lastTtftMs = attemptSw.elapsedMilliseconds;
              emittedDesktop++;
              yield cleanPart;
            }
            break;
          }
          if (chunk.isNotEmpty) {
            if (emittedDesktop == 0) lastTtftMs = attemptSw.elapsedMilliseconds;
            emittedDesktop++;
            yield chunk;
          }
        }
        } finally {
          await stderrSub.cancel();
        }
        if (emittedDesktop == 0 && stderrBuf.isNotEmpty) {
          lastGenerationError = 'desktop_llama_stderr: ${stderrBuf.toString().trim()}';
        }
        }
        attemptSw.stop();
        if (emittedDesktop > 0 && attemptSw.elapsedMilliseconds > 0) {
          lastGenerationTokens = emittedDesktop;
          lastTokensPerSecond = emittedDesktop / (attemptSw.elapsedMilliseconds / 1000.0);
          final rssMb = (ProcessInfo.currentRss / (1024 * 1024)).round();
          ModelOrchestrationService.instance.recordBenchmark(
            ModelBenchmarkEntry(
              model: ModelOrchestrationService.instance.selectedModel,
              avgTokensPerSecond: lastTokensPerSecond,
              avgLatencyMs: attemptSw.elapsedMilliseconds,
              ttftMs: lastTtftMs,
              clinicalPassRatePercent: null,
              evaluatedCasesCount: 0,
              passedCasesCount: 0,
              measuredRssRamMb: rssMb,
              isMeasuredRam: rssMb > 0,
              estimatedRamMb: ((modelSizeGb ?? 1.8) * 1024).round(),
              modelLoadTimeMs: lastLoadTimeMs,
              recordedAt: DateTime.now(),
            ),
          );
        }
      } catch (e) {
        lastGenerationError = 'desktop_exec_error: $e';
      } finally {
        try {
          _desktopProcess?.kill();
        } catch (_) {}
        _desktopProcess = null;
        _isGenerating = false;
        notifyListeners();
      }
      return;
    }

    try {
      await _controller.clearContext();
    } catch (_) {}
    int emittedCount = 0;
    bool timedOut = false;

    try {
      final rawPrompt = _buildModelPrompt(
        systemPrompt: systemPrompt,
        history: compactHistory,
        userPrompt: userPrompt,
      );

      final rawStream = _controller.generate(
        prompt: rawPrompt,
        temperature: temperature,
        topP: 0.80,
        repeatPenalty: 1.08,
        maxTokens: maxTokens,
      );

      bool gotFirstToken = false;
      final iterator = StreamIterator<String>(rawStream);
      try {
        while (true) {
          final hasNext = await iterator.moveNext().timeout(
            Duration(seconds: gotFirstToken ? 10 : 18),
            onTimeout: () async {
              timedOut = true;
              lastGenerationError = 'timeout';
              await stopGeneration();
              return false;
            },
          );
          if (!hasNext) break;
          if (!gotFirstToken) {
            gotFirstToken = true;
            lastTtftMs = attemptSw.elapsedMilliseconds;
          }
          if (myEpoch != _generationEpoch) break;

          final token = iterator.current;
          if (_containsStopToken(token)) {
            final clean = _stripControlTokens(token);
            if (clean.isNotEmpty) {
              emittedCount++;
              yield clean;
            }
            break;
          }
          emittedCount++;
          yield token;
        }
      } finally {
        await iterator.cancel();
      }
    } catch (e) {
      lastGenerationError = e.toString();
    }

    // Fallback to generateChat ONLY if generate() failed immediately (< 2.5s) and not Gemma
    if (emittedCount == 0 &&
        !timedOut &&
        !_isGemmaModel &&
        attemptSw.elapsedMilliseconds < 2500 &&
        state == LlmLoadState.ready) {
      try {
        final messages = <ChatMessage>[
          ChatMessage(role: 'system', content: systemPrompt),
          ...compactHistory.map(
            (h) => ChatMessage(role: h['role'] ?? 'user', content: h['content'] ?? ''),
          ),
          ChatMessage(role: 'user', content: userPrompt),
        ];
        final chatStream = _controller.generateChat(
          messages: messages,
          template: 'chatml',
          temperature: temperature,
          topP: 0.85,
          repeatPenalty: 1.08,
          maxTokens: maxTokens,
        );
        bool gotFirst = false;
        final iterator = StreamIterator<String>(chatStream);
        try {
          while (true) {
            final hasNext = await iterator.moveNext().timeout(
              Duration(seconds: gotFirst ? 12 : 20),
              onTimeout: () async {
                await stopGeneration();
                return false;
              },
            );
            if (!hasNext) break;
            gotFirst = true;
            final token = iterator.current;
            if (_containsStopToken(token)) {
              final clean = _stripControlTokens(token);
              if (clean.isNotEmpty) {
                emittedCount++;
                yield clean;
              }
              break;
            }
            emittedCount++;
            yield token;
          }
        } finally {
          await iterator.cancel();
        }
      } catch (e) {
        lastGenerationError = e.toString();
      }
    }

    attemptSw.stop();
    if (emittedCount > 0 && attemptSw.elapsedMilliseconds > 0) {
      lastGenerationTokens = emittedCount;
      lastTokensPerSecond = emittedCount / (attemptSw.elapsedMilliseconds / 1000.0);
      final rssMb = (ProcessInfo.currentRss / (1024 * 1024)).round();
      ModelOrchestrationService.instance.recordBenchmark(
        ModelBenchmarkEntry(
          model: ModelOrchestrationService.instance.selectedModel,
          avgTokensPerSecond: lastTokensPerSecond,
          avgLatencyMs: attemptSw.elapsedMilliseconds,
          ttftMs: lastTtftMs,
          clinicalPassRatePercent: null,
          evaluatedCasesCount: 0,
          passedCasesCount: 0,
          measuredRssRamMb: rssMb,
          isMeasuredRam: rssMb > 0,
          estimatedRamMb: ((modelSizeGb ?? 1.8) * 1024).round(),
          modelLoadTimeMs: lastLoadTimeMs,
          recordedAt: DateTime.now(),
        ),
      );
    }
    _isGenerating = false;
    notifyListeners();
  }

  /// حارس ما بعد التوليد (Post-LLM Clinical Guard):
  /// - يزيل وسوم التفكير (<think>...</think>) والرموز الصينية والكلمات الهجينة مثل "ومرapid"
  /// - يقص حلقات التكرار
  /// - يقص الجمل المبتورة عند بلوغ maxTokens بحيث تنتهي الإجابة بجملة مكتملة وأنيقة
  static String cleanPostGenerationOutput(String raw, {required bool isEn}) {
    var out = raw
        .replaceAll(RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<think>[\s\S]*$', caseSensitive: false), '')
        .replaceAll(RegExp(r'[\u4E00-\u9FFF\u3040-\u30FF\uAC00-\uD7AF]+'), '')
        .replaceAll(RegExp(r'<\|[^|]+\|>'), '')
        .replaceAll('<end_of_turn>', '')
        .replaceAll('<start_of_turn>', '')
        // Fix Arabic+Latin glued token glitches like "ومرapid"
        .replaceAllMapped(RegExp(r'([\u0621-\u064A]{1,6})([a-z]{3,})'), (_) => '')
        .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    if (out.isEmpty) return '';

    out = ArabicNormalizer.sanitizeRtlMath(out);

    final lines = out.split('\n');
    final deduped = <String>[];
    String? prevNorm;
    for (final line in lines) {
      final t = line.trim();
      if (t.isEmpty) {
        if (deduped.isNotEmpty && deduped.last.isNotEmpty) deduped.add('');
        continue;
      }
      final normLine = t.replaceAll(RegExp(r'[\s\*\-•:]+'), '').toLowerCase();
      if (normLine.length >= 12 && normLine == prevNorm) {
        continue;
      }
      deduped.add(line);
      prevNorm = normLine;
    }

    // Drop dangling trailing header or incomplete trailing line (e.g. "السبب:\nالإسهال المائي")
    while (deduped.isNotEmpty) {
      final last = deduped.last.trim();
      if (last.isEmpty) {
        deduped.removeLast();
        continue;
      }
      // Trailing header ending with ":" (like "السبب:" or "الأعراض:")
      if (last.endsWith(':') && deduped.length > 1) {
        deduped.removeLast();
        continue;
      }
      break;
    }

    var joined = deduped.join('\n').trim();
    // Smart Sentence Trimmer: if output doesn't end with proper punctuation and is multi-sentence,
    // trim back to the last complete sentence/bullet boundary so it never looks cut off mid-thought.
    if (joined.length > 80 && !RegExp(r'[.؟!?»"\)\]]\s*$').hasMatch(joined)) {
      final lastPeriod = joined.lastIndexOf(RegExp(r'[.؟!]\s*(?:\n|$)'));
      if (lastPeriod >= (joined.length * 0.55).floor()) {
        joined = joined.substring(0, lastPeriod + 1).trim();
      } else {
        // Check if last line is a short dangling fragment after a heading
        final splitLines = joined.split('\n');
        if (splitLines.length >= 3 && splitLines.last.trim().length < 28) {
          splitLines.removeLast();
          while (splitLines.isNotEmpty &&
              (splitLines.last.trim().isEmpty || splitLines.last.trim().endsWith(':'))) {
            splitLines.removeLast();
          }
          if (splitLines.isNotEmpty) {
            joined = splitLines.join('\n').trim();
          }
        }
      }
    }

    return joined;
  }

  Stream<String> generateGroundedResponse({
    required String systemPrompt,
    required String userPrompt,
    int maxTokens = 140,
    double temperature = 0.15,
  }) {
    return generateChatStream(
      systemPrompt: systemPrompt,
      userPrompt: userPrompt,
      maxTokens: maxTokens,
      temperature: temperature,
    );
  }

  /// فحص جاهزية محرك الاستدلال المحلي على Windows/Desktop (التحقق من وجود المحرك وملف النموذج)
  Future<({bool binaryFound, String? binaryPath, bool modelFound, String? modelPath, String modelFamily})>
      verifyDesktopInferenceSetup() async {
    final bin = await _findDesktopLlamaBinary();
    final mod = detectedModelPath ?? await _findExistingModelFile();
    return (
      binaryFound: bin != null,
      binaryPath: bin,
      modelFound: mod != null,
      modelPath: mod,
      modelFamily: detectedModelFamilyLabel,
    );
  }

  /// التحقق من دعم اسم ملف النموذج (Qwen3 1.7B و Qwen2.5 3B وغيرها من GGUF)
  static bool isSupportedModelFilename(String filename) {
    final lower = p.basename(filename).toLowerCase();
    if (!lower.endsWith('.gguf')) return false;
    return supportedModelFilenames.any((m) => m.toLowerCase() == lower) ||
        lower.contains('qwen3') ||
        lower.contains('qwen2.5') ||
        lower.contains('medgemma');
  }

  Future<String?> _findDesktopLlamaBinary() async {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final userProfile = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '';
    final localAppData = Platform.environment['LOCALAPPDATA'] ?? '';
    final binNames = Platform.isWindows
        ? const ['llama-cli.exe', 'main.exe']
        : const ['llama-cli', 'main'];
    final candidates = <String>[
      for (final name in binNames) p.join(exeDir, name),
      for (final name in binNames) p.join(exeDir, 'llama', name),
      for (final name in binNames) p.join(exeDir, 'bin', name),
      for (final name in binNames) p.join(Directory.current.path, 'llama', name),
      if (userProfile.isNotEmpty) ...[
        for (final name in binNames) p.join(userProfile, 'Downloads', name),
        for (final name in binNames) p.join(userProfile, 'llama.cpp', name),
      ],
      if (localAppData.isNotEmpty)
        for (final name in binNames) p.join(localAppData, 'llama.cpp', name),
    ];
    for (final c in candidates) {
      if (await File(c).exists()) return c;
    }
    // Check system PATH
    try {
      final probe = Platform.isWindows ? 'where' : 'which';
      final res = await Process.run(probe, [binNames.first]);
      if (res.exitCode == 0) {
        final firstLine = res.stdout.toString().trim().split(RegExp(r'[\r\n]+')).first.trim();
        if (firstLine.isNotEmpty && await File(firstLine).exists()) {
          return firstLine;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _findDesktopLlamaServerBinary() async {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final userProfile = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '';
    final localAppData = Platform.environment['LOCALAPPDATA'] ?? '';
    final serverName = Platform.isWindows ? 'llama-server.exe' : 'llama-server';
    final candidates = <String>[
      p.join(exeDir, serverName),
      p.join(exeDir, 'llama', serverName),
      p.join(exeDir, 'bin', serverName),
      p.join(Directory.current.path, 'llama', serverName),
      if (userProfile.isNotEmpty) ...[
        p.join(userProfile, 'Downloads', serverName),
        p.join(userProfile, 'llama.cpp', serverName),
      ],
      if (localAppData.isNotEmpty) p.join(localAppData, 'llama.cpp', serverName),
    ];
    for (final c in candidates) {
      if (await File(c).exists()) return c;
    }
    return null;
  }

  /// بناء وسائط تشغيل خادم llama-server.exe المحلي (ملزم حصراً بـ 127.0.0.1 دون أي تعرض شبكي)
  static List<String> buildDesktopServerArgs({
    required String modelPath,
    required int port,
    required int threads,
    required int contextSize,
  }) {
    return [
      '-m', modelPath,
      '--host', '127.0.0.1',
      '--port', '$port',
      '-t', '$threads',
      '-c', '$contextSize',
    ];
  }

  /// اختيار منفذ محلي شاغر على 127.0.0.1 لمنع تعارض المنافذ على Windows
  Future<int> _pickAvailableLoopbackPort() async {
    try {
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final freePort = socket.port;
      await socket.close();
      return freePort;
    } catch (_) {
      return 18085;
    }
  }

  Future<bool> _checkDesktopServerHealth(int port) async {
    final client = HttpClient()..connectionTimeout = const Duration(milliseconds: 400);
    try {
      final req = await client.getUrl(Uri.parse('http://127.0.0.1:$port/health'));
      final resp = await req.close();
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<bool> _ensurePersistentDesktopServerStarted({
    required String serverBin,
    required String modelPath,
  }) async {
    // Prevent duplicate concurrent server spawns for the same model
    if (_desktopServerStartFuture != null && _desktopServerLoadedModelPath == modelPath) {
      return _desktopServerStartFuture!;
    }
    if (_desktopServerProcess != null && _desktopServerLoadedModelPath == modelPath) {
      if (await _checkDesktopServerHealth(_desktopServerPort)) {
        return true;
      }
      // Server crashed or became unresponsive — clean restart
      await _stopPersistentDesktopServer();
    }

    final future = () async {
      await _stopPersistentDesktopServer();
      try {
        final loadSw = Stopwatch()..start();
        _desktopServerPort = await _pickAvailableLoopbackPort();
        final proc = await Process.start(
          serverBin,
          buildDesktopServerArgs(
            modelPath: modelPath,
            port: _desktopServerPort,
            threads: loadedThreads,
            contextSize: loadedContextSize,
          ),
        );
        _desktopServerProcess = proc;
        _desktopServerLoadedModelPath = modelPath;
        proc.exitCode.then((_) {
          if (_desktopServerProcess == proc) {
            _desktopServerProcess = null;
            _desktopServerLoadedModelPath = null;
          }
        });
        for (int i = 0; i < 24; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
          if (_desktopServerProcess != proc) return false;
          if (await _checkDesktopServerHealth(_desktopServerPort)) {
            loadSw.stop();
            lastLoadTimeMs = loadSw.elapsedMilliseconds;
            return true;
          }
        }
      } catch (_) {}
      await _stopPersistentDesktopServer();
      return false;
    }();

    _desktopServerStartFuture = future;
    try {
      return await future;
    } finally {
      if (_desktopServerStartFuture == future) {
        _desktopServerStartFuture = null;
      }
    }
  }

  /// استجابة فورية لضغط الذاكرة العشوائية (RAM) لمنع الإغلاق القسري OOM
  Future<void> handleMemoryPressure() async {
    await stopGeneration();
    if (state == LlmLoadState.ready) {
      await unloadModel();
    }
  }

  Future<void> stopGeneration() async {
    try {
      _desktopProcess?.kill();
      _desktopProcess = null;
    } catch (_) {}
    if (Platform.isAndroid && _isGenerating) {
      try {
        await _controller.stop();
      } catch (_) {}
    }
    _isGenerating = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _stopPersistentDesktopServer();
    if (Platform.isAndroid) {
      _controller.dispose();
    }
    super.dispose();
  }
}
