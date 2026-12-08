import 'package:flutter/material.dart';
import '../data/database/mediq_database.dart';
import '../data/initial_medical_data.dart';
import '../services/knowledge_update_service.dart';
import '../services/local_auth_service.dart';
import '../services/local_llm_service.dart';
import '../services/medical_rag_service.dart';
import '../services/semantic_embedder_service.dart';

/// وحدة التحكم بالحالة والبيانات (MVVM ViewModel)
/// متصلة بقاعدة البيانات المحلية SQLite ومحرك البحث الهجين والنموذج اللغوي المحلي Qwen2.5-3B
class AppController extends ChangeNotifier {
  bool isInitialized = false;
  String initStatusText = 'جاري تهيئة قاعدة المعرفة الطبية المحلية...';

  bool isDarkMode = false;
  String language = 'العربية';
  String fontSizeLabel = 'متوسط';
  bool saveChats = true;
  bool notificationsEnabled = true;
  bool isOfflineReady = true;
  bool localLockEnabled = false;
  bool isAppUnlocked = true;

  String knowledgeVersion = '2026.1';
  int knowledgeRecordsCount = 54;
  String searchQuery = '';
  bool showFavoritesOnly = false;

  // الهوية الطبية والعلامات الحيوية
  Map<String, String> medicalId = InitialMedicalData.defaultMedicalId;
  List<Map<String, dynamic>> vitalsLog = InitialMedicalData.defaultVitalsLog;
  List<Map<String, dynamic>> medsList = InitialMedicalData.defaultMedsList;
  List<Map<String, String>> knowledgeDocs = InitialMedicalData.defaultKnowledgeDocs;
  final List<Map<String, dynamic>> chats = [];

  AppController() {
    LocalLlmService.instance.addListener(notifyListeners);
  }

  /// التهيئة الكاملة عند تشغيل التطبيق (SQLite + 384d Embedder + Auto-Detect Qwen2.5 GGUF)
  Future<void> initialize() async {
    if (isInitialized) return;

    try {
      initStatusText = 'جاري تجهيز قاعدة البيانات المحلية (SQLite FTS5)...';
      notifyListeners();
      await MediqDatabase.instance.database;

      initStatusText = 'جاري تحميل نموذج التضمين الدلالي (384d)...';
      notifyListeners();
      await SemanticEmbedderService.instance.initialize();

      // Load persisted settings
      final darkStr = await MediqDatabase.instance.getSetting('theme_dark');
      isDarkMode = darkStr == 'true';
      fontSizeLabel = await MediqDatabase.instance.getSetting('font_size') ?? 'متوسط';
      saveChats = (await MediqDatabase.instance.getSetting('save_chats')) != 'false';
      notificationsEnabled = (await MediqDatabase.instance.getSetting('notifications_enabled')) != 'false';
      localLockEnabled = (await MediqDatabase.instance.getSetting('local_lock_enabled')) == 'true';
      if (localLockEnabled) {
        isAppUnlocked = !(await LocalAuthService.instance.hasPinConfigured());
      }

      knowledgeVersion = await MediqDatabase.instance.getActiveKnowledgeVersion();
      knowledgeRecordsCount = await MediqDatabase.instance.getKnowledgeCount();

      // Load saved conversations from SQLite (or seed initial samples if empty)
      final savedChats = await MediqDatabase.instance.loadSavedConversations();
      chats.clear();
      if (savedChats.isNotEmpty) {
        chats.addAll(savedChats);
      } else {
        chats.addAll(InitialMedicalData.defaultChats);
      }

      initStatusText = 'جاري البحث التلقائي عن qwen2.5-3b-instruct-q4_k_m.gguf...';
      notifyListeners();
      // Start auto-detection of qwen2.5-3b-instruct-q4_k_m.gguf in Downloads (non-blocking)
      LocalLlmService.instance.autoDetectAndLoad(requestPermission: true);

      isInitialized = true;
      initStatusText = 'المساعد الطبي جاهز للعمل دون إنترنت ✓';
      notifyListeners();
    } catch (e) {
      isInitialized = true;
      initStatusText = 'جاهز للعمل المحلي';
      if (chats.isEmpty) {
        chats.addAll(InitialMedicalData.defaultChats);
      }
      notifyListeners();
    }
  }

  double get fontScale {
    switch (fontSizeLabel) {
      case 'صغير':
        return 0.90;
      case 'كبير':
        return 1.12;
      default:
        return 1.0;
    }
  }

  List<Map<String, dynamic>> get filteredChats {
    return chats.where((chat) {
      final q = searchQuery.trim();
      final matchesSearch = q.isEmpty ||
          chat['title'].toString().contains(q) ||
          chat['subtitle'].toString().contains(q) ||
          chat['question'].toString().contains(q) ||
          (chat['category']?.toString().contains(q) ?? false);
      final matchesFav = !showFavoritesOnly || (chat['isFavorite'] == true);
      return matchesSearch && matchesFav;
    }).toList();
  }

  void toggleTheme() {
    isDarkMode = !isDarkMode;
    MediqDatabase.instance.setSetting('theme_dark', isDarkMode.toString());
    notifyListeners();
  }

  void cycleFontSize() {
    fontSizeLabel = fontSizeLabel == 'صغير'
        ? 'متوسط'
        : fontSizeLabel == 'متوسط'
            ? 'كبير'
            : 'صغير';
    MediqDatabase.instance.setSetting('font_size', fontSizeLabel);
    notifyListeners();
  }

  void toggleSaveChats(bool v) {
    saveChats = v;
    MediqDatabase.instance.setSetting('save_chats', v.toString());
    notifyListeners();
  }

  void toggleNotifications(bool v) {
    notificationsEnabled = v;
    MediqDatabase.instance.setSetting('notifications_enabled', v.toString());
    notifyListeners();
  }

  Future<void> toggleLocalLock(bool v) async {
    localLockEnabled = v;
    if (!v) {
      await LocalAuthService.instance.disablePin();
      isAppUnlocked = true;
    } else {
      await MediqDatabase.instance.setSetting('local_lock_enabled', 'true');
    }
    notifyListeners();
  }

  void unlockApp() {
    isAppUnlocked = true;
    notifyListeners();
  }

  void toggleFavorite(String id) {
    final idx = chats.indexWhere((c) => c['id'] == id);
    if (idx != -1) {
      final newVal = !(chats[idx]['isFavorite'] ?? false);
      chats[idx]['isFavorite'] = newVal;
      MediqDatabase.instance.updateConversationFavorite(id, newVal);
      notifyListeners();
    }
  }

  void deleteChat(String id) {
    chats.removeWhere((c) => c['id'] == id);
    MediqDatabase.instance.deleteConversation(id);
    notifyListeners();
  }

  void clearAllChats() {
    chats.clear();
    MediqDatabase.instance.clearAllConversations();
    notifyListeners();
  }

  void setSearchQuery(String q) {
    searchQuery = q;
    notifyListeners();
  }

  void setShowFavoritesOnly(bool v) {
    showFavoritesOnly = v;
    notifyListeners();
  }

  void addVital(String type, String val, String status) {
    vitalsLog.insert(0, {'date': 'الآن', 'type': type, 'val': val, 'status': status});
    notifyListeners();
  }

  void toggleMed(int index) {
    medsList[index]['status'] = !medsList[index]['status'];
    notifyListeners();
  }

  /// تثبيت حزمة تحديث موقعة رقمياً (.mediqpkg)
  Future<KnowledgeUpdateResult> installSignedKnowledgePackage() async {
    final res = await KnowledgeUpdateService.instance.pickAndInstallSignedPackage();
    if (res.success) {
      knowledgeVersion = await MediqDatabase.instance.getActiveKnowledgeVersion();
      knowledgeRecordsCount = await MediqDatabase.instance.getKnowledgeCount();
      notifyListeners();
    }
    return res;
  }

  /// توليد الرد الطبي عبر خط معالجة RAG الهجين + النموذج المحلي Qwen2.5-3B
  Future<Map<String, dynamic>> generateReplyAsync(
    String q, {
    void Function(String partialText)? onStreamUpdate,
  }) async {
    final reply = await MedicalRagService.generateReplyAsync(
      query: q,
      knowledgeVersion: knowledgeVersion,
      onStreamUpdate: onStreamUpdate,
    );

    if (saveChats) {
      chats.insert(0, reply);
      await MediqDatabase.instance.saveConversationExchange(reply);
      notifyListeners();
    }
    return reply;
  }

  Map<String, dynamic> generateReply(String q) {
    final reply = MedicalRagService.generateReply(
      query: q,
      knowledgeVersion: knowledgeVersion,
    );
    if (saveChats) {
      chats.insert(0, reply);
      notifyListeners();
    }
    return reply;
  }
}

final AppController appController = AppController();
