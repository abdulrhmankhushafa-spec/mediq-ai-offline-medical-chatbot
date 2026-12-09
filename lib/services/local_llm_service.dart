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
/// يتعرف تلقائياً على الملف: qwen2.5-3b-instruct-q4_k_m.gguf في مجلد التنزيلات (Downloads)
/// مُحسّن للسرعة القصوى على الهواتف دون تعليق، مع دعم المحادثة متعددة الجولات والبث المباشر.
class LocalLlmService extends ChangeNotifier {
  LocalLlmService._();
  static final LocalLlmService instance = LocalLlmService._();

  static const String targetModelFilename = 'qwen2.5-3b-instruct-q4_k_m.gguf';

  final LlamaController _controller = LlamaController();

  LlmLoadState state = LlmLoadState.idle;
  String? detectedModelPath;
  String statusMessage = 'لم يتم فحص النموذج المحلي بعد';
  double? modelSizeGb;
  bool _isGenerating = false;

  bool get isReady => state == LlmLoadState.ready;
  bool get isGenerating => _isGenerating;

  Future<List<String>> _candidateModelPaths() async {
    final paths = <String>[];

    final saved = await MediqDatabase.instance.getSetting('custom_model_path');
    if (saved != null && saved.trim().isNotEmpty) {
      paths.add(saved.trim());
    }

    if (Platform.isAndroid) {
      paths.addAll([
        '/storage/emulated/0/Download/$targetModelFilename',
        '/sdcard/Download/$targetModelFilename',
        '/storage/emulated/0/Downloads/$targetModelFilename',
        '/sdcard/Downloads/$targetModelFilename',
      ]);
      try {
        final extDir = await getExternalStorageDirectory();
        if (extDir != null) {
          paths.add(p.join(extDir.path, targetModelFilename));
        }
        final docsDir = await getApplicationDocumentsDirectory();
        paths.add(p.join(docsDir.path, targetModelFilename));
      } catch (_) {}
    } else if (Platform.isWindows) {
      final userProfile = Platform.environment['USERPROFILE'] ?? '';
      if (userProfile.isNotEmpty) {
        paths.add(p.join(userProfile, 'Downloads', targetModelFilename));
      }
      final docsDir = await getApplicationDocumentsDirectory();
      paths.add(p.join(docsDir.path, targetModelFilename));
    } else if (Platform.isLinux || Platform.isMacOS) {
      final home = Platform.environment['HOME'] ?? '';
      if (home.isNotEmpty) {
        paths.add(p.join(home, 'Downloads', targetModelFilename));
      }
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

      // Optimal thread count: keep 2 cores free for Flutter UI so it never freezes
      final cpuCount = Platform.numberOfProcessors;
      final optimalThreads = (cpuCount - 2).clamp(4, 6);

      // contextSize 1024 cuts KV-cache RAM & prefill latency dramatically on mobile
      await _controller.loadModel(
        modelPath: modelPath,
        threads: optimalThreads,
        contextSize: 1024,
      );

      state = LlmLoadState.ready;
      statusMessage = 'النموذج المحلي جاهز ويعمل بسرعة عالية ✓';
      notifyListeners();
      return true;
    } catch (e) {
      state = LlmLoadState.error;
      statusMessage = 'تعذر تحميل النموذج المحلي: $e';
      notifyListeners();
      return false;
    }
  }

  /// توليد إجابة طبية سريعة مع دعم سياق المحادثة وحماية ضد التعليق (Watchdog Timeout)
  Stream<String> generateChatStream({
    required String systemPrompt,
    required String userPrompt,
    List<Map<String, String>> history = const [],
    int maxTokens = 280,
    double temperature = 0.3,
  }) async* {
    if (!Platform.isAndroid || state != LlmLoadState.ready) {
      return;
    }

    // Ensure any previous generation is cleanly stopped before starting a new one
    if (_isGenerating) {
      await stopGeneration();
    }

    _isGenerating = true;
    notifyListeners();

    final messages = <ChatMessage>[
      ChatMessage(role: 'system', content: systemPrompt),
    ];

    // Keep last 2 turns max (compact) so prompt prefill stays blazing fast
    final recent = history.length > 4 ? history.sublist(history.length - 4) : history;
    for (final h in recent) {
      final role = h['role'] ?? 'user';
      var content = (h['content'] ?? '').trim();
      if (content.isEmpty) continue;
      if (content.length > 220) {
        content = '${content.substring(0, 220)}...';
      }
      messages.add(ChatMessage(role: role, content: content));
    }
    messages.add(ChatMessage(role: 'user', content: userPrompt));

    try {
      final rawStream = _controller.generateChat(
        messages: messages,
        template: 'chatml',
        temperature: temperature,
        topP: 0.85,
        repeatPenalty: 1.12,
        maxTokens: maxTokens,
      );

      // Guard against native hangs: 35s max for first token, 15s between subsequent tokens
      bool gotFirstToken = false;
      final iterator = StreamIterator<String>(rawStream);
      try {
        while (true) {
          final hasNext = await iterator.moveNext().timeout(
            Duration(seconds: gotFirstToken ? 15 : 35),
            onTimeout: () {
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
            if (clean.isNotEmpty) yield clean;
            break;
          }
          yield token;
        }
      } finally {
        await iterator.cancel();
      }
    } catch (_) {
      // Safe fallback handled by MedicalRagService
    } finally {
      _isGenerating = false;
      notifyListeners();
    }
  }

  /// واجهة توافق مع الإصدار السابق
  Stream<String> generateGroundedResponse({
    required String systemPrompt,
    required String userPrompt,
    int maxTokens = 280,
    double temperature = 0.3,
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
