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
/// ويشغله محلياً عبر مكتبة llama.cpp (llama_flutter_android) دون اتصال بالإنترنت.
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

  /// المسارات القياسية للبحث التلقائي عن qwen2.5-3b-instruct-q4_k_m.gguf
  Future<List<String>> _candidateModelPaths() async {
    final paths = <String>[];

    // 1. Custom saved path from settings (if previously picked)
    final saved = await MediqDatabase.instance.getSetting('custom_model_path');
    if (saved != null && saved.trim().isNotEmpty) {
      paths.add(saved.trim());
    }

    if (Platform.isAndroid) {
      // Standard Android Downloads locations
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

  /// طلب صلاحية الوصول للتخزين على أندرويد لقراءة ملف النموذج من مجلد التنزيلات تلقائياً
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

  /// البحث التلقائي عن qwen2.5-3b-instruct-q4_k_m.gguf وتحميله في الذاكرة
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
        // Still try direct stat in case app-scoped path has it
        final foundWithoutPerm = await _findExistingModelFile();
        if (foundWithoutPerm == null) {
          state = LlmLoadState.permissionNeeded;
          statusMessage = 'يرجى منح صلاحية الوصول للملفات للتعرف التلقائي على $targetModelFilename في التنزيلات';
          notifyListeners();
          return false;
        }
      }
    }

    final foundPath = await _findExistingModelFile();
    if (foundPath == null) {
      state = LlmLoadState.notFound;
      statusMessage = 'لم يتم العثور على $targetModelFilename في مجلد التنزيلات (سيعمل النظام بمحرك RAG الموثق)';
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

  /// تحميل ملف GGUF من مسار محدد
  Future<bool> loadModelFromPath(String modelPath) async {
    try {
      final f = File(modelPath);
      if (!await f.exists()) {
        state = LlmLoadState.notFound;
        statusMessage = 'الملف المحدد غير موجود: $modelPath';
        notifyListeners();
        return false;
      }

      detectedModelPath = modelPath;
      final bytes = await f.length();
      modelSizeGb = bytes / (1024 * 1024 * 1024);
      await MediqDatabase.instance.setSetting('custom_model_path', modelPath);

      if (!Platform.isAndroid) {
        // Desktop fallback: file detected & verified; native inference uses Android plugin
        state = LlmLoadState.ready;
        statusMessage = 'تم التعرف على النموذج المحلي (${modelSizeGb!.toStringAsFixed(2)} GB)';
        notifyListeners();
        return true;
      }

      state = LlmLoadState.loading;
      statusMessage = 'جاري تحميل النموذج اللغوي المحلي (${modelSizeGb!.toStringAsFixed(2)} GB)...';
      notifyListeners();

      await _controller.loadModel(
        modelPath: modelPath,
        threads: 4,
        contextSize: 2048,
      );

      state = LlmLoadState.ready;
      statusMessage = 'النموذج اللغوي المحلي جاهز ويعمل دون إنترنت ✓';
      notifyListeners();
      return true;
    } catch (e) {
      state = LlmLoadState.error;
      statusMessage = 'تعذر تحميل النموذج المحلي: $e';
      notifyListeners();
      return false;
    }
  }

  /// توليد إجابة طبية مقيدة بالسياق المسترجع عبر Qwen2.5-3B (ChatML)
  Stream<String> generateGroundedResponse({
    required String systemPrompt,
    required String userPrompt,
    int maxTokens = 450,
    double temperature = 0.25,
  }) async* {
    if (!Platform.isAndroid || state != LlmLoadState.ready) {
      return;
    }
    _isGenerating = true;
    notifyListeners();
    try {
      final stream = _controller.generateChat(
        messages: [
          ChatMessage(role: 'system', content: systemPrompt),
          ChatMessage(role: 'user', content: userPrompt),
        ],
        template: 'chatml',
        temperature: temperature,
        topP: 0.9,
        repeatPenalty: 1.15,
        maxTokens: maxTokens,
      );
      await for (final token in stream) {
        yield token;
      }
    } finally {
      _isGenerating = false;
      notifyListeners();
    }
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
