import 'dart:convert';
import 'package:flutter/material.dart';
import '../core/utils/arabic_normalizer.dart';
import '../data/database/mediq_database.dart';
import '../services/drug_interaction_service.dart';
import '../data/initial_medical_data.dart';
import '../services/health_profile_service.dart';
import '../services/health_monitoring_service.dart';
import '../services/medical_quality_evaluation_service.dart';
import '../services/medication_management_service.dart';
import '../services/personal_health_profile_service.dart';
import '../services/hybrid_rag_engine.dart';
import '../services/knowledge_update_service.dart';
import '../services/lab_trend_service.dart';
import '../services/local_auth_service.dart';
import '../services/local_llm_service.dart';
import '../services/longitudinal_health_record_service.dart';
import '../services/model_orchestration_service.dart';
import '../services/offline_security_privacy_service.dart';
import '../services/medical_rag_service.dart';
import '../services/semantic_embedder_service.dart';

/// وحدة التحكم بالحالة والبيانات (MVVM ViewModel v1.3)
class AppController extends ChangeNotifier {
  bool isInitialized = false;
  String initStatusText = 'جاري تهيئة المساعد الطبي الذكي...';

  bool isDarkMode = false;
  String language = 'العربية'; // 'العربية' | 'English'
  String responseMode = 'fast'; // 'instant' (5ms KB) | 'fast' (185 tok) | 'detailed' (400 tok)
  String fontSizeLabel = 'متوسط';
  bool saveChats = true;
  bool notificationsEnabled = true;
  bool isOfflineReady = true;
  bool localLockEnabled = false;
  bool isAppUnlocked = true;
  int autoLockMinutes = 0; // 0 = off, 1, 5, 15 minutes

  String knowledgeVersion = '2026.3';
  int knowledgeRecordsCount = 659;
  String searchQuery = '';
  bool showFavoritesOnly = false;

  SmartHealthProfile healthProfile = const SmartHealthProfile();
  Map<String, String> medicalId = InitialMedicalData.defaultMedicalId;
  List<Map<String, dynamic>> vitalsLog = InitialMedicalData.defaultVitalsLog;
  List<Map<String, dynamic>> medsList = InitialMedicalData.defaultMedsList;
  List<Map<String, String>> knowledgeDocs = InitialMedicalData.defaultKnowledgeDocs;
  final List<Map<String, dynamic>> chats = [];

  bool get isArabic => language == 'العربية';
  bool get detailedResponseMode => responseMode == 'detailed';

  bool _wasLlmReady = false;

  AppController() {
    LocalLlmService.instance.addListener(_onLlmStateChanged);
  }

  void _onLlmStateChanged() {
    final nowReady = LocalLlmService.instance.isReady;
    if (nowReady && !_wasLlmReady) {
      MedicalRagService.clearAnswerCache();
    }
    _wasLlmReady = nowReady;
    notifyListeners();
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

      // Single batched SQLite query instead of 14 sequential queries for faster cold start
      final settings = await MediqDatabase.instance.getAllSettings();
      isDarkMode = settings['theme_dark'] == 'true';
      final savedLang = settings['app_lang'];
      if (savedLang == 'English' || savedLang == 'العربية') {
        language = savedLang!;
      }
      final savedMode = settings['response_mode'];
      if (savedMode == 'instant' || savedMode == 'fast' || savedMode == 'detailed') {
        responseMode = savedMode!;
      } else {
        responseMode = settings['detailed_mode'] == 'true' ? 'detailed' : 'fast';
      }
      fontSizeLabel = settings['font_size'] ?? 'متوسط';
      saveChats = settings['save_chats'] != 'false';
      notificationsEnabled = settings['notifications_enabled'] != 'false';
      localLockEnabled = settings['local_lock_enabled'] == 'true';
      if (localLockEnabled) {
        isAppUnlocked = !(await LocalAuthService.instance.hasPinConfigured());
      }

      healthProfile = await HealthProfileService.instance.load();
      knowledgeVersion = await MediqDatabase.instance.getActiveKnowledgeVersion();
      knowledgeRecordsCount = await MediqDatabase.instance.getKnowledgeCount();

      final savedVitalsRaw = settings['vitals_log_json'];
      if (savedVitalsRaw != null && savedVitalsRaw.trim().isNotEmpty) {
        try {
          vitalsLog = (jsonDecode(savedVitalsRaw) as List)
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
        } catch (_) {}
      }
      final savedMedIdRaw = settings['medical_id_json'];
      if (savedMedIdRaw != null && savedMedIdRaw.trim().isNotEmpty) {
        try {
          medicalId = Map<String, String>.from(
            (jsonDecode(savedMedIdRaw) as Map).map((k, v) => MapEntry(k.toString(), v.toString())),
          );
        } catch (_) {}
      }
      final savedMedsRaw = settings['meds_list_json'];
      if (savedMedsRaw != null && savedMedsRaw.trim().isNotEmpty) {
        try {
          medsList = (jsonDecode(savedMedsRaw) as List)
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
        } catch (_) {}
      }

      // Load v3.0.0 operating mode, extended profile, monitoring readings & managed medications
      final savedOpMode = settings['operating_mode'];
      if (savedOpMode == MediqOperatingMode.healthProfile.name) {
        PersonalHealthProfileService.instance.setOperatingMode(MediqOperatingMode.healthProfile);
      } else {
        PersonalHealthProfileService.instance.setOperatingMode(MediqOperatingMode.educational);
      }
      final savedExtProfile = settings['extended_health_profile_json'];
      if (savedExtProfile != null && savedExtProfile.trim().isNotEmpty) {
        try {
          final parsed = ExtendedPersonalHealthProfile.fromJson(
            Map<String, dynamic>.from(jsonDecode(savedExtProfile) as Map),
          );
          PersonalHealthProfileService.instance.updateProfile(
            parsed.copyWith(baseProfile: healthProfile),
          );
        } catch (_) {
          PersonalHealthProfileService.instance.updateProfile(
            ExtendedPersonalHealthProfile(baseProfile: healthProfile),
          );
        }
      } else {
        PersonalHealthProfileService.instance.updateProfile(
          ExtendedPersonalHealthProfile(baseProfile: healthProfile),
        );
      }
      final savedReadings = settings['health_monitoring_readings_json'];
      if (savedReadings != null && savedReadings.trim().isNotEmpty) {
        try {
          HealthMonitoringService.instance.importFromJsonList(jsonDecode(savedReadings) as List);
        } catch (_) {}
      }
      final savedManagedMeds = settings['managed_medications_json'];
      final savedDoseLogs = settings['medication_dose_logs_json'];
      if (savedManagedMeds != null && savedManagedMeds.trim().isNotEmpty) {
        try {
          MedicationManagementService.instance.importFromJson(
            medications: jsonDecode(savedManagedMeds) as List,
            doseLogs: (savedDoseLogs != null && savedDoseLogs.trim().isNotEmpty)
                ? (jsonDecode(savedDoseLogs) as List)
                : const [],
          );
        } catch (_) {}
      }

      final savedChats = await MediqDatabase.instance.loadSavedConversations();
      chats.clear();
      if (savedChats.isNotEmpty) {
        chats.addAll(savedChats);
      } else {
        chats.addAll(InitialMedicalData.defaultChats);
      }

      // Load v4.0.0 single-active-model selection, auto-lock timeout & longitudinal health record
      final savedActiveModel = settings['active_local_model'];
      if (savedActiveModel == ActiveLocalModelSelection.qwen3_1_7b.name) {
        ModelOrchestrationService.instance
            .selectSingleActiveModel(ActiveLocalModelSelection.qwen3_1_7b);
      } else {
        ModelOrchestrationService.instance
            .selectSingleActiveModel(ActiveLocalModelSelection.qwen25_3b);
      }
      autoLockMinutes = int.tryParse(settings['auto_lock_minutes'] ?? '0') ?? 0;
      await LongitudinalHealthRecordService.instance.load();
      await OfflineSecurityPrivacyService.instance.loadState();
      if (LongitudinalHealthRecordService.instance.timeline.isEmpty) {
        final savedTimeline = settings['longitudinal_health_record_json'];
        if (savedTimeline != null && savedTimeline.trim().isNotEmpty) {
          try {
            LongitudinalHealthRecordService.instance.importJson(
              jsonDecode(savedTimeline) as List,
            );
            await LongitudinalHealthRecordService.instance.persist();
          } catch (_) {}
        }
      }

      LocalLlmService.instance.detectOnlyOnStartup();
      // Warm up Hybrid RAG embeddings cache in the background so the very first query is instant (< 5ms)
      HybridRagEngine.instance.warmupCache();

      isInitialized = true;
      initStatusText = isArabic ? 'جاهز للعمل دون إنترنت ✓' : 'Ready Offline ✓';
      notifyListeners();
    } catch (e) {
      debugPrint('AppController.initialize error: $e');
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
    final q = ArabicNormalizer.normalize(searchQuery.trim());
    return chats.where((chat) {
      final matchesSearch = q.isEmpty ||
          ArabicNormalizer.normalize(chat['title'].toString()).contains(q) ||
          ArabicNormalizer.normalize(chat['subtitle'].toString()).contains(q) ||
          ArabicNormalizer.normalize(chat['question'].toString()).contains(q) ||
          ArabicNormalizer.normalize(chat['category']?.toString() ?? '').contains(q);
      final matchesFav = !showFavoritesOnly || (chat['isFavorite'] == true);
      return matchesSearch && matchesFav;
    }).toList();
  }

  /// حفظ تقييم المستخدم للإجابة في SQLite لتحسين الجودة لاحقاً
  Future<void> submitAnswerFeedback({
    required String messageId,
    required String query,
    required String topic,
    required bool isPositive,
    String note = '',
  }) async {
    await MediqDatabase.instance.saveFeedback(
      query: query,
      topic: topic,
      helpful: isPositive,
    );
    MedicalQualityEvaluationService.instance.recordUserFeedback(
      queryId: messageId,
      query: query,
      isCorrect: isPositive,
      reason: note.isEmpty ? null : note,
    );
    if (!isPositive) {
      await MediqDatabase.instance.logClinicalError(
        category: 'userReportedError',
        specialty: topic,
        reason: note.isEmpty ? 'user_marked_unhelpful' : note,
      );
    }
  }

  /// فحص التداخلات الدوائية بين جميع أدوية المستخدم المسجّلة في قائمته
  List<DrugInteractionMatch> checkMedsListInteractions() {
    final combined = medsList.map((m) => m['name']?.toString() ?? '').join(' ');
    if (combined.trim().isEmpty) return const [];
    return DrugInteractionService.checkTextForMultipleDrugs(combined);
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

  void cycleResponseMode() {
    if (responseMode == 'fast') {
      responseMode = 'detailed';
    } else if (responseMode == 'detailed') {
      responseMode = 'instant';
    } else {
      responseMode = 'fast';
    }
    MediqDatabase.instance.setSetting('response_mode', responseMode);
    notifyListeners();
  }

  void toggleResponseMode() => cycleResponseMode();

  void setResponseMode(String mode) {
    if (mode != 'instant' && mode != 'fast' && mode != 'detailed') return;
    responseMode = mode;
    MediqDatabase.instance.setSetting('response_mode', responseMode);
    notifyListeners();
  }

  void setFontSizeLabel(String label) {
    if (label != 'صغير' && label != 'متوسط' && label != 'كبير') return;
    fontSizeLabel = label;
    MediqDatabase.instance.setSetting('font_size', fontSizeLabel);
    notifyListeners();
  }

  MediqOperatingMode get operatingMode => PersonalHealthProfileService.instance.operatingMode;
  ExtendedPersonalHealthProfile get extendedHealthProfile => PersonalHealthProfileService.instance.profile;

  Future<void> setOperatingMode(MediqOperatingMode mode) async {
    PersonalHealthProfileService.instance.setOperatingMode(mode);
    await MediqDatabase.instance.setSetting('operating_mode', mode.name);
    MedicalRagService.clearAnswerCache();
    notifyListeners();
  }

  Future<void> setAllowProfileInChat(bool allow) async {
    final updated = PersonalHealthProfileService.instance.profile.copyWith(allowUseInChat: allow);
    await saveExtendedHealthProfile(updated);
  }

  Future<void> saveExtendedHealthProfile(ExtendedPersonalHealthProfile updated) async {
    PersonalHealthProfileService.instance.updateProfile(updated);
    await MediqDatabase.instance.setSetting(
      'extended_health_profile_json',
      jsonEncode(updated.toJson()),
    );
    MedicalRagService.clearAnswerCache();
    notifyListeners();
  }

  Future<void> persistHealthMonitoring() async {
    await MediqDatabase.instance.setSetting(
      'health_monitoring_readings_json',
      jsonEncode(HealthMonitoringService.instance.exportToJsonList()),
    );
    notifyListeners();
  }

  Future<void> persistManagedMedications() async {
    await MediqDatabase.instance.setSetting(
      'managed_medications_json',
      jsonEncode(MedicationManagementService.instance.exportMedicationsJson()),
    );
    await MediqDatabase.instance.setSetting(
      'medication_dose_logs_json',
      jsonEncode(MedicationManagementService.instance.exportDoseLogsJson()),
    );
    notifyListeners();
  }

  MedicationSafetyCheckResult auditMedicationSafety() {
    return MedicationManagementService.instance.auditMedicationSafety(
      profile: healthProfile,
      inEnglish: !isArabic,
    );
  }

  Future<void> saveHealthProfile(SmartHealthProfile profile) async {
    await HealthProfileService.instance.save(profile);
    healthProfile = profile;
    final updatedExt = PersonalHealthProfileService.instance.profile.copyWith(
      baseProfile: profile,
    );
    PersonalHealthProfileService.instance.updateProfile(updatedExt);
    await MediqDatabase.instance.setSetting(
      'extended_health_profile_json',
      jsonEncode(updatedExt.toJson()),
    );
    MedicalRagService.clearAnswerCache();
    notifyListeners();
  }

  Future<void> updateMedicalId(Map<String, String> updated) async {
    medicalId = Map<String, String>.from(updated);
    await MediqDatabase.instance.setSetting('medical_id_json', jsonEncode(medicalId));
    notifyListeners();
  }

  Future<void> restoreVitalsAndMeds({
    List<Map<String, dynamic>>? vitals,
    List<Map<String, dynamic>>? meds,
  }) async {
    if (vitals != null) {
      vitalsLog = vitals;
      await MediqDatabase.instance.setSetting('vitals_log_json', jsonEncode(vitalsLog));
    }
    if (meds != null) {
      medsList = meds;
      await MediqDatabase.instance.setSetting('meds_list_json', jsonEncode(medsList));
    }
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
    OfflineSecurityPrivacyService.instance.recordAuditEvent(
      eventCode: 'app_unlocked',
      module: 'app_lock',
      allowed: true,
    );
    notifyListeners();
  }

  void lockApp() {
    if (!localLockEnabled) return;
    isAppUnlocked = false;
    OfflineSecurityPrivacyService.instance.wipeSensitiveSessionTempData();
    OfflineSecurityPrivacyService.instance.recordAuditEvent(
      eventCode: 'app_auto_locked',
      module: 'app_lock',
      allowed: true,
    );
    OfflineSecurityPrivacyService.instance.persistState();
    MediqDatabase.instance.flushAndProtectWalFiles();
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
    MediqDatabase.instance.setSetting('vitals_log_json', jsonEncode(vitalsLog));
    notifyListeners();
  }

  void addMed(String name, String timing) {
    medsList.insert(0, {'name': name, 'time': timing, 'status': false});
    MediqDatabase.instance.setSetting('meds_list_json', jsonEncode(medsList));
    notifyListeners();
  }

  void toggleMed(int index) {
    if (index < 0 || index >= medsList.length) return;
    medsList[index]['status'] = !(medsList[index]['status'] == true);
    MediqDatabase.instance.setSetting('meds_list_json', jsonEncode(medsList));
    notifyListeners();
  }

  Future<KnowledgeUpdateResult> installSignedKnowledgePackage() async {
    final res = await KnowledgeUpdateService.instance.pickAndInstallSignedPackage();
    if (res.success) {
      HybridRagEngine.instance.invalidateCache();
      MedicalRagService.clearAnswerCache();
      knowledgeVersion = await MediqDatabase.instance.getActiveKnowledgeVersion();
      knowledgeRecordsCount = await MediqDatabase.instance.getKnowledgeCount();
      notifyListeners();
    }
    return res;
  }

  Future<Map<String, dynamic>> generateReplyAsync(
    String q, {
    String? conversationId,
    List<Map<String, String>> history = const [],
    String? conversationTopic,
    String? ocrRawText,
    String? imagePath,
    bool bypassCache = false,
    List<Map<String, dynamic>> recentLabCards = const [],
    List<String> sessionNegatedTerms = const [],
    String? responseModeOverride,
    void Function(String partialText)? onStreamUpdate,
  }) async {
    final reply = await MedicalRagService.generateReplyAsync(
      query: q,
      knowledgeVersion: knowledgeVersion,
      history: history,
      conversationTopic: conversationTopic,
      ocrRawText: ocrRawText,
      imagePath: imagePath,
      responseMode: responseModeOverride ?? responseMode,
      bypassCache: bypassCache,
      recentLabCards: recentLabCards,
      sessionNegatedTerms: sessionNegatedTerms,
      onStreamUpdate: onStreamUpdate,
    );

    final effectiveConvId = (conversationId != null &&
            conversationId.isNotEmpty &&
            !conversationId.startsWith('new'))
        ? conversationId
        : reply['id'].toString();
    reply['conversationId'] = effectiveConvId;

    final rawLabCards = (reply['labCards'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
    if (rawLabCards.isNotEmpty) {
      final enriched = await LabTrendService.instance.recordAndCompare(rawLabCards);
      reply['labCards'] = enriched;
    }

    if (saveChats) {
      final existingIdx = chats.indexWhere((c) => c['id'].toString() == effectiveConvId);
      if (existingIdx != -1) {
        final existing = chats[existingIdx];
        final list = List<Map<String, dynamic>>.from(
          (existing['exchanges'] as List?)?.cast<Map<String, dynamic>>() ??
              [Map<String, dynamic>.from(existing)],
        );
        list.add(reply);
        existing['exchanges'] = list;
        existing['time'] = isArabic ? 'الآن' : 'Now';
        chats.removeAt(existingIdx);
        chats.insert(0, existing);
      } else {
        final convEntry = Map<String, dynamic>.from(reply);
        convEntry['id'] = effectiveConvId;
        convEntry['exchanges'] = [reply];
        chats.insert(0, convEntry);
      }
      await MediqDatabase.instance.saveConversationExchange(
        reply,
        conversationId: effectiveConvId,
      );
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

  /// كشف الاتجاهات الخطرة في سجل القراءات الحيوية (ضغط متكرر مرتفع / سكر مرتفع / أكسجين منخفض)
  List<String> analyzeVitalsTrends({bool? inEnglish}) {
    final isEn = inEnglish ?? !isArabic;
    final alerts = <String>[];
    int highBpCount = 0;
    int highSugarCount = 0;
    int lowSpo2Count = 0;

    for (final v in vitalsLog.take(10)) {
      final type = (v['type'] ?? '').toString().toLowerCase();
      final val = (v['val'] ?? '').toString();
      if (type.contains('ضغط') || type.contains('bp') || type.contains('pressure')) {
        final m = RegExp(r'(\d{2,3})\s*/\s*(\d{2,3})').firstMatch(val);
        if (m != null) {
          final sys = int.tryParse(m.group(1)!) ?? 0;
          final dia = int.tryParse(m.group(2)!) ?? 0;
          if (sys >= 140 || dia >= 90) highBpCount++;
        }
      } else if (type.contains('سكر') || type.contains('sugar') || type.contains('glucose')) {
        final m = RegExp(r'(\d{2,3})').firstMatch(val);
        if (m != null && (int.tryParse(m.group(1)!) ?? 0) >= 180) highSugarCount++;
      } else if (type.contains('اكسجين') || type.contains('أكسجين') || type.contains('spo2')) {
        final m = RegExp(r'(\d{2,3})').firstMatch(val);
        if (m != null && (int.tryParse(m.group(1)!) ?? 100) <= 94) lowSpo2Count++;
      }
    }

    if (highBpCount >= 2) {
      alerts.add(
        isEn
            ? '⚠️ Blood pressure was elevated (≥140/90) in $highBpCount recent readings — share your log with a doctor.'
            : '⚠️ تم رصد ارتفاع متكرر في ضغط الدم (140/90 أو أكثر) في $highBpCount قراءات أخيرة — يُنصح بعرض السجل على الطبيب.',
      );
    }
    if (highSugarCount >= 2) {
      alerts.add(
        isEn
            ? '⚠️ Blood sugar was high (≥180 mg/dL) in $highSugarCount recent readings — check HbA1c and review treatment.'
            : '⚠️ تم رصد ارتفاع متكرر في سكر الدم (180 أو أكثر) في $highSugarCount قراءات أخيرة — يُنصح بمراجعة الطبيب وفحص التراكمي.',
      );
    }
    if (lowSpo2Count >= 1) {
      alerts.add(
        isEn
            ? '🚨 Low oxygen saturation (≤94% SpO2) recorded recently — monitor closely and seek medical evaluation.'
            : '🚨 تم تسجيل انخفاض في نسبة الأكسجين (94% أو أقل) مؤخراً — يُنصح بالتقييم الطبي الفوري عند وجود ضيق تنفس.',
      );
    }
    return alerts;
  }

  /// النموذج المحلي الوحيد النشط حالياً (Qwen 2.5 3B أو Qwen3 1.7B)
  ActiveLocalModelSelection get selectedLocalModel =>
      ModelOrchestrationService.instance.selectedModel;

  Future<void> setSelectedLocalModel(ActiveLocalModelSelection model) async {
    await LocalLlmService.instance.switchActiveModel(model);
    notifyListeners();
  }

  Future<void> setAutoLockMinutes(int minutes) async {
    autoLockMinutes = minutes.clamp(0, 60);
    await MediqDatabase.instance.setSetting('auto_lock_minutes', '$autoLockMinutes');
    notifyListeners();
  }

  Future<void> persistLongitudinalHealthRecord() async {
    await MediqDatabase.instance.setSetting(
      'longitudinal_health_record_json',
      jsonEncode(LongitudinalHealthRecordService.instance.exportJson()),
    );
    notifyListeners();
  }
}

final AppController appController = AppController();
