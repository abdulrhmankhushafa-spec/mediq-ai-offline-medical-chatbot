import 'personal_health_profile_service.dart';

enum MedicalMemoryLayer {
  /// ذاكرة المحادثة الحالية فقط (مؤقتة وتُعزل عند تغيير الموضوع)
  sessionConversation,

  /// المعلومات الصحية المستقرة للمستخدم (تتطلب موافقة صريحة ولا تُخلط في الوضع التثقيفي)
  personalHealthProfile,

  /// المعرفة الطبية العامة من قاعدة المعرفة المحلية الموثقة (659 سجلاً)
  generalMedicalKnowledge,
}

class MemoryFactItem {
  final String key;
  final String value;
  final MedicalMemoryLayer layer;
  final bool userApproved;
  final DateTime updatedAt;

  const MemoryFactItem({
    required this.key,
    required this.value,
    required this.layer,
    required this.userApproved,
    required this.updatedAt,
  });
}

/// مدير الذاكرة الطبية المنظمة (MedicalMemoryManager — MEDIQ AI v3.4.0 / v4.0.0)
/// يفصل بصرامة بين:
/// 1) ذاكرة المحادثة الحالية
/// 2) المعلومات الصحية المستقرة للمستخدم
/// 3) المعرفة الطبية العامة من قاعدة المعرفة
/// ويمنع انتقال أي معلومة من ذاكرة المحادثة إلى الملف الصحي دون تحقق وموافقة صريحة من المستخدم.
class MedicalMemoryManager {
  MedicalMemoryManager._();
  static final MedicalMemoryManager instance = MedicalMemoryManager._();

  final Map<String, MemoryFactItem> _sessionMemory = {};
  final Map<String, MemoryFactItem> _personalMemory = {};
  final Map<String, MemoryFactItem> _generalKnowledgeCache = {};

  Map<String, MemoryFactItem> get sessionMemory => Map.unmodifiable(_sessionMemory);
  Map<String, MemoryFactItem> get personalMemory => Map.unmodifiable(_personalMemory);
  Map<String, MemoryFactItem> get generalKnowledgeCache =>
      Map.unmodifiable(_generalKnowledgeCache);

  void clearSessionMemory() => _sessionMemory.clear();

  void clearAll() {
    _sessionMemory.clear();
    _personalMemory.clear();
    _generalKnowledgeCache.clear();
  }

  void putSessionFact(String key, String value) {
    _sessionMemory[key] = MemoryFactItem(
      key: key,
      value: value,
      layer: MedicalMemoryLayer.sessionConversation,
      userApproved: false,
      updatedAt: DateTime.now(),
    );
  }

  void putGeneralKnowledgeFact(String key, String value) {
    _generalKnowledgeCache[key] = MemoryFactItem(
      key: key,
      value: value,
      layer: MedicalMemoryLayer.generalMedicalKnowledge,
      userApproved: true,
      updatedAt: DateTime.now(),
    );
  }

  /// بوابة الترقية الصارمة: لا تُنقل معلومة من المحادثة إلى الملف الصحي إلا بموافقة المستخدم الصريحة
  bool promoteSessionFactToPersonalHealth({
    required String key,
    required bool userExplicitlyApproved,
  }) {
    if (!userExplicitlyApproved) return false;
    final item = _sessionMemory[key];
    if (item == null) return false;
    _personalMemory[key] = MemoryFactItem(
      key: item.key,
      value: item.value,
      layer: MedicalMemoryLayer.personalHealthProfile,
      userApproved: true,
      updatedAt: DateTime.now(),
    );
    return true;
  }

  /// قراءة السياق الشخصي مسموحة فقط في وضع الملف الصحي ومع موافقة المستخدم
  Map<String, String> readAuthorizedPersonalMemory({
    required MediqOperatingMode operatingMode,
    required bool allowPersonalDataInChat,
  }) {
    if (operatingMode != MediqOperatingMode.healthProfile ||
        !allowPersonalDataInChat) {
      return const {};
    }
    return {
      for (final e in _personalMemory.entries)
        if (e.value.userApproved) e.key: e.value.value,
    };
  }
}
