import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:llama_flutter_android/llama_flutter_android.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import '../data/database/mediq_database.dart';

enum LlmLoadState {
  idle,
  searching,
  notFound,
  permissionNeeded,
  loading,
  ready,
  error,
}

/// محرك تشغيل النموذج اللغوي المحلي (Qwen2.5-3B-Instruct 4-bit GGUF)
/// - مُحسّن للهواتف: 4 أنوية أداء + contextSize 768 (مع سقوط تلقائي لـ 512 عند انخفاض الـ RAM)
/// - يمنع خطأ "تعذر تحميل النموذج" بتنظيف الـ controller قبل إعادة التحميل
/// - يمنع الانتظار الطويل (لا يعيد المحاولة 75 ثانية عند انتهاء المهلة)
class LocalLlmService extends ChangeNotifier {
  LocalLlmService._();
  static final LocalLlmService instance = LocalLlmService._();

  static const String targetModelFilename = 'qwen2.5-3b-instruct-q4_k_m.gguf';
  static const List<String> supportedModelFilenames = [
    'qwen2.5-1.5b-instruct-q4_k_m.gguf',
    'qwen2.5-3b-instruct-q4_k_m.gguf',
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
  int lastGenerationTokens = 0;
  int loadedThreads = 4;
  int loadedContextSize = 768;
  bool _hasLoadedOnce = false;

  bool get isReady => state == LlmLoadState.ready;
  bool get isGenerating => _isGenerating;
  String get detectedModelName =>
      detectedModelPath != null ? p.basename(detectedModelPath!) : targetModelFilename;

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
      }
      final docsDir = await getApplicationDocumentsDirectory();
      dirs.add(docsDir.path);
    } else if (Platform.isLinux || Platform.isMacOS) {
      final home = Platform.environment['HOME'] ?? '';
      if (home.isNotEmpty) {
        dirs.add(p.join(home, 'Downloads'));
      }
    }

    for (final dir in dirs) {
      for (final fname in supportedModelFilenames) {
        paths.add(p.join(dir, fname));
      }
    }

    // Fallback scan: accept any .gguf model (> 300 MB) in Download/Downloads folders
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
        statusMessage = 'تم العثور على النموذج (${modelSizeGb!.toStringAsFixed(2)} GB) — اضغط «فحص التنزيلات» لتحميله عند الحاجة';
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
          statusMessage = 'يرجى منح صلاحية الملفات للتعرف التلقائي على $targetModelFilename';
          notifyListeners();
          return false;
        }
      }
    }

    final foundPath = await _findExistingModelFile();
    if (foundPath == null) {
      state = LlmLoadState.notFound;
      statusMessage = 'لم يتم العثور على $targetModelFilename في مجلد التنزيلات';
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

  Future<bool> loadModelFromPath(String modelPath) async {
    try {
      final f = File(modelPath);
      if (!await f.exists()) {
        state = LlmLoadState.notFound;
        statusMessage = 'الملف المحدد غير موجود';
        notifyListeners();
        return false;
      }

      detectedModelPath = modelPath;
      final bytes = await f.length();
      modelSizeGb = bytes / (1024 * 1024 * 1024);
      await MediqDatabase.instance.setSetting('custom_model_path', modelPath);

      if (!Platform.isAndroid) {
        state = LlmLoadState.ready;
        statusMessage = 'تم التعرف على النموذج (${modelSizeGb!.toStringAsFixed(2)} GB)';
        notifyListeners();
        return true;
      }

      state = LlmLoadState.loading;
      statusMessage = 'جاري تحميل النموذج المحلي (${modelSizeGb!.toStringAsFixed(2)} GB)...';
      notifyListeners();

      // Only dispose previous native controller if a model was actually loaded before
      // (calling dispose() on an unloaded LlamaController can cause a native JNI crash on Android!)
      if (_hasLoadedOnce) {
        try {
          await _controller.dispose();
        } catch (_) {}
        _controller = LlamaController();
        _hasLoadedOnce = false;
      }

      // Dynamic context & thread tuning: 1.5B models (<= 1.4 GB) run comfortably with 1024 ctx;
      // 3B models use 768 ctx with automatic 512 fallback on low-RAM devices.
      final isLightweightModel = (modelSizeGb ?? 2.0) <= 1.45;
      final preferredCtx = isLightweightModel ? 1024 : 896;
      final cores = Platform.numberOfProcessors;
      final preferredThreads = cores >= 8 ? 6 : 4;
      try {
        await _controller.loadModel(
          modelPath: modelPath,
          threads: preferredThreads,
          contextSize: preferredCtx,
        );
        loadedThreads = preferredThreads;
        loadedContextSize = preferredCtx;
      } catch (_) {
        // Automatic low-RAM retry with smaller 512 context
        // Avoid calling dispose() on an unloaded native controller to prevent JNI crashes
        _controller = LlamaController();
        await _controller.loadModel(
          modelPath: modelPath,
          threads: 4,
          contextSize: 512,
        );
        loadedThreads = 4;
        loadedContextSize = 512;
      }

      _hasLoadedOnce = true;
      lastGenerationError = null;
      state = LlmLoadState.ready;
      statusMessage = 'النموذج المحلي جاهز ويعمل بسرعة عالية ✓';
      notifyListeners();
      return true;
    } catch (e) {
      state = LlmLoadState.error;
      statusMessage = 'تعذر تحميل النموذج المحلي (تأكد من توفر ذاكرة RAM كافية وأغلق التطبيقات الثقيلة)';
      lastGenerationError = e.toString();
      notifyListeners();
      return false;
    }
  }

  Future<void> unloadModel() async {
    await stopGeneration();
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

  String _buildRawChatMlPrompt({
    required String systemPrompt,
    required List<Map<String, String>> history,
    required String userPrompt,
  }) {
    final sb = StringBuffer();
    sb.writeln('<|im_start|>system');
    sb.writeln(systemPrompt);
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

  /// توليد سريع ومستقر دون انتظار مزدوج (مهلة 22 ثانية لأول رمز، و12 ثانية بين الرموز)
  Stream<String> generateChatStream({
    required String systemPrompt,
    required String userPrompt,
    List<Map<String, String>> history = const [],
    int maxTokens = 200,
    double temperature = 0.20,
  }) async* {
    if (!Platform.isAndroid || state != LlmLoadState.ready) {
      return;
    }

    if (_isGenerating) {
      await stopGeneration();
    }

    _isGenerating = true;
    lastGenerationError = null;
    notifyListeners();

    // Keep ONLY the last 1 turn (max 110 chars each) so prefill stays under ~100 tokens!
    final compactHistory = <Map<String, String>>[];
    final recent = history.length > 2 ? history.sublist(history.length - 2) : history;
    for (final h in recent) {
      var content = (h['content'] ?? '').trim().replaceAll('\n', ' ');
      if (content.isEmpty) continue;
      if (content.length > 110) {
        content = '${content.substring(0, 110)}...';
      }
      compactHistory.add({'role': h['role'] ?? 'user', 'content': content});
    }

    try {
      await _controller.clearContext();
    } catch (_) {}

    final attemptSw = Stopwatch()..start();
    int emittedCount = 0;
    bool timedOut = false;

    try {
      final rawPrompt = _buildRawChatMlPrompt(
        systemPrompt: systemPrompt,
        history: compactHistory,
        userPrompt: userPrompt,
      );

      final rawStream = _controller.generate(
        prompt: rawPrompt,
        temperature: temperature,
        topP: 0.85,
        repeatPenalty: 1.06,
        maxTokens: maxTokens,
      );

      bool gotFirstToken = false;
      final iterator = StreamIterator<String>(rawStream);
      try {
        while (true) {
          final hasNext = await iterator.moveNext().timeout(
            Duration(seconds: gotFirstToken ? 15 : 35),
            onTimeout: () {
              timedOut = true;
              lastGenerationError = 'timeout';
              stopGeneration();
              return false;
            },
          );
          if (!hasNext) break;
          gotFirstToken = true;

          final token = iterator.current;
          if (token.contains('<|im_end|>') || token.contains('<|endoftext|>')) {
            final clean = token
                .replaceAll('<|im_end|>', '')
                .replaceAll('<|endoftext|>', '')
                .replaceAll('<|im_start|>', '');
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

    // Only try generateChat if generate() failed IMMEDIATELY (< 2s) — never double-wait on timeout!
    if (emittedCount == 0 && !timedOut && attemptSw.elapsedMilliseconds < 2500 && state == LlmLoadState.ready) {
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
          repeatPenalty: 1.06,
          maxTokens: maxTokens,
        );
        bool gotFirst = false;
        final iterator = StreamIterator<String>(chatStream);
        try {
          while (true) {
            final hasNext = await iterator.moveNext().timeout(
              Duration(seconds: gotFirst ? 12 : 20),
              onTimeout: () {
                stopGeneration();
                return false;
              },
            );
            if (!hasNext) break;
            gotFirst = true;
            final token = iterator.current;
            if (token.contains('<|im_end|>') || token.contains('<|endoftext|>')) {
              final clean = token
                  .replaceAll('<|im_end|>', '')
                  .replaceAll('<|endoftext|>', '')
                  .replaceAll('<|im_start|>', '');
              if (clean.isNotEmpty) yield clean;
              break;
            }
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
    }
    _isGenerating = false;
    notifyListeners();
  }

  /// حارس ما بعد التوليد (Post-LLM Clinical Guard): يقص حلقات التكرار ويزيل الرموز الشاذة
  static String cleanPostGenerationOutput(String raw, {required bool isEn}) {
    var out = raw
        .replaceAll(RegExp(r'[\u4E00-\u9FFF\u3040-\u30FF\uAC00-\uD7AF]+'), '')
        .replaceAll(RegExp(r'<\|[^|]+\|>'), '')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    if (out.isEmpty) return '';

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
    return deduped.join('\n').trim();
  }

  Stream<String> generateGroundedResponse({
    required String systemPrompt,
    required String userPrompt,
    int maxTokens = 200,
    double temperature = 0.20,
  }) {
    return generateChatStream(
      systemPrompt: systemPrompt,
      userPrompt: userPrompt,
      maxTokens: maxTokens,
      temperature: temperature,
    );
  }

  Future<void> stopGeneration() async {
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
    if (Platform.isAndroid) {
      _controller.dispose();
    }
    super.dispose();
  }
}
