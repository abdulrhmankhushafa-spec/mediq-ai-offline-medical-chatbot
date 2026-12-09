import 'package:flutter/material.dart';
import '../data/database/mediq_database.dart';
import '../data/initial_medical_data.dart';
import '../services/health_profile_service.dart';
import '../services/hybrid_rag_engine.dart';
import '../services/knowledge_update_service.dart';
import '../services/local_auth_service.dart';
import '../services/local_llm_service.dart';
import '../services/medical_rag_service.dart';
import '../services/semantic_embedder_service.dart';

/// وحدة التحكم بالحالة والبيانات (MVVM ViewModel)
class AppController extends ChangeNotifier {
  bool isInitialized = false;
  String initStatusText = 'جاري تهيئة المساعد الطبي الذكي...';

  bool isDarkMode = false;
  String language = 'العربية'; // 'العربية' | 'English'
  bool detailedResponseMode = false; // false = Fast (170 tok), true = Detailed (400 tok)
  String fontSizeLabel = 'متوسط';
  bool saveChats = true;
  bool notificationsEnabled = true;
  bool isOfflineReady = true;
  bool localLockEnabled = false;
  bool isAppUnlocked = true;

  String knowledgeVersion = '2026.1';
  int knowledgeRecordsCount = 119;
  String searchQuery = '';
  bool showFavoritesOnly = false;

  SmartHealthProfile healthProfile = const SmartHealthProfile();
  Map<String, String> medicalId = InitialMedicalData.defaultMedicalId;
  List<Map<String, dynamic>> vitalsLog = InitialMedicalData.defaultVitalsLog;
  List<Map<String, dynamic>> medsList = InitialMedicalData.defaultMedsList;
  List<Map<String, String>> knowledgeDocs = InitialMedicalData.defaultKnowledgeDocs;
  final List<Map<String, dynamic>> chats = [];

  bool get isArabic => language == 'العربية';

  AppController() {
    LocalLlmService.instance.addListener(notifyListeners);
  }

  Future<void> initialize() async {
    if (isInitialized) return;

    try {
      initStatusText = 'جاري تجهيز قاعدة البيانات المحلية...';
      notifyListeners();
      await MediqDatabase.instance.database;

      initStatusText = 'جاري تحميل محرك الفهم الدلالي...';
      notifyListeners();
      await SemanticEmbedderService.instance.initialize();

      // Load persisted settings & Smart Health Profile
      final darkStr = await MediqDatabase.instance.getSetting('theme_dark');
      isDarkMode = darkStr == 'true';
      final savedLang = await MediqDatabase.instance.getSetting('app_lang');
      if (savedLang == 'English' || savedLang == 'العربية') {
        language = savedLang!;
      }
      detailedResponseMode =
          (await MediqDatabase.instance.getSetting('detailed_mode')) == 'true';
      fontSizeLabel = await MediqDatabase.instance.getSetting('font_size') ?? 'متوسط';
      saveChats = (await MediqDatabase.instance.getSetting('save_chats')) != 'false';
      notificationsEnabled =
          (await MediqDatabase.instance.getSetting('notifications_enabled')) != 'false';
      localLockEnabled =
          (await MediqDatabase.instance.getSetting('local_lock_enabled')) == 'true';
      if (localLockEnabled) {
        isAppUnlocked = !(await LocalAuthService.instance.hasPinConfigured());
      }

      healthProfile = await HealthProfileService.instance.load();
      knowledgeVersion = await MediqDatabase.instance.getActiveKnowledgeVersion();
      knowledgeRecordsCount = await MediqDatabase.instance.getKnowledgeCount();

      final savedChats = await MediqDatabase.instance.loadSavedConversations();
      chats.clear();
      if (savedChats.isNotEmpty) {
        chats.addAll(savedChats);
      } else {
        chats.addAll(InitialMedicalData.defaultChats);
      }

      initStatusText = 'جاري تجهيز النموذج المحلي...';
      notifyListeners();
      LocalLlmService.instance.autoDetectAndLoad(requestPermission: true);

      isInitialized = true;
      initStatusText = isArabic ? 'جاهز للعمل دون إنترنت ✓' : 'Ready Offline ✓';
      notifyListeners();
    } catch (_) {
      isInitialized = true;
      initStatusText = isArabic ? 'جاهز للعمل المحلي' : 'Ready Offline';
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
      final q = searchQuery.trim().toLowerCase();
      final matchesSearch = q.isEmpty ||
          chat['title'].toString().toLowerCase().contains(q) ||
          chat['subtitle'].toString().toLowerCase().contains(q) ||
          chat['question'].toString().toLowerCase().contains(q) ||
          (chat['category']?.toString().toLowerCase().contains(q) ?? false);
      final matchesFav = !showFavoritesOnly || (chat['isFavorite'] == true);
      return matchesSearch && matchesFav;
    }).toList();
  }

  void toggleLanguage() {
    language = isArabic ? 'English' : 'العربية';
    MediqDatabase.instance.setSetting('app_lang', language);
    notifyListeners();
  }

  void setLanguage(String lang) {
    if (lang != 'العربية' && lang != 'English') return;
    language = lang;
    MediqDatabase.instance.setSetting('app_lang', language);
    notifyListeners();
  }

  void toggleResponseMode() {
    detailedResponseMode = !detailedResponseMode;
    MediqDatabase.instance.setSetting('detailed_mode', detailedResponseMode.toString());
    notifyListeners();
  }

  Future<void> saveHealthProfile(SmartHealthProfile profile) async {
    await HealthProfileService.instance.save(profile);
    healthProfile = profile;
    notifyListeners();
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
    vitalsLog.insert(0, {'date': isArabic ? 'الآن' : 'Now', 'type': type, 'val': val, 'status': status});
    notifyListeners();
  }

  void toggleMed(int index) {
    medsList[index]['status'] = !medsList[index]['status'];
    notifyListeners();
  }

  Future<KnowledgeUpdateResult> installSignedKnowledgePackage() async {
    final res = await KnowledgeUpdateService.instance.pickAndInstallSignedPackage();
    if (res.success) {
      HybridRagEngine.instance.invalidateCache();
      knowledgeVersion = await MediqDatabase.instance.getActiveKnowledgeVersion();
      knowledgeRecordsCount = await MediqDatabase.instance.getKnowledgeCount();
      notifyListeners();
    }
    return res;
  }

  Future<Map<String, dynamic>> generateReplyAsync(
    String q, {
    List<Map<String, String>> history = const [],
    String? conversationTopic,
    String? ocrRawText,
    String? imagePath,
    void Function(String partialText)? onStreamUpdate,
  }) async {
    final reply = await MedicalRagService.generateReplyAsync(
      query: q,
      knowledgeVersion: knowledgeVersion,
      history: history,
      conversationTopic: conversationTopic,
      ocrRawText: ocrRawText,
      imagePath: imagePath,
      detailedMode: detailedResponseMode,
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
