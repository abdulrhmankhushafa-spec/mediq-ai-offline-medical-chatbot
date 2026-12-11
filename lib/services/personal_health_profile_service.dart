import 'health_profile_service.dart';

/// وضعا التشغيل المنفصلان في MEDIQ AI v2.5.0 → v3.0.0:
/// - [educational]: الوضع التثقيفي العام — يجيب عن الأسئلة الطبية العامة دون خلط البيانات الشخصية
/// - [healthProfile]: وضع الملف الصحي — يراعي بيانات المستخدم وتقاريره وأدويته التي وافق على حفظها
enum MediqOperatingMode {
  educational,
  healthProfile,
}

class ExtendedPersonalHealthProfile {
  final SmartHealthProfile baseProfile;
  final double? weightKg;
  final double? heightCm;
  final List<String> pastSurgeries;
  final List<String> medicalHistoryNotes;
  final Map<String, String> latestLabSummaries;
  final bool allowUseInChat;
  final bool includeConditionsInChat;
  final bool includeAllergiesInChat;
  final bool includeMedicationsInChat;
  final bool includeLabsAndVitalsInChat;

  const ExtendedPersonalHealthProfile({
    this.baseProfile = const SmartHealthProfile(),
    this.weightKg,
    this.heightCm,
    this.pastSurgeries = const [],
    this.medicalHistoryNotes = const [],
    this.latestLabSummaries = const {},
    this.allowUseInChat = true,
    this.includeConditionsInChat = true,
    this.includeAllergiesInChat = true,
    this.includeMedicationsInChat = true,
    this.includeLabsAndVitalsInChat = true,
  });

  double? get bmi {
    if (weightKg == null || heightCm == null || heightCm! <= 0) return null;
    final hMeters = heightCm! / 100.0;
    return weightKg! / (hMeters * hMeters);
  }

  ExtendedPersonalHealthProfile copyWith({
    SmartHealthProfile? baseProfile,
    double? weightKg,
    double? heightCm,
    List<String>? pastSurgeries,
    List<String>? medicalHistoryNotes,
    Map<String, String>? latestLabSummaries,
    bool? allowUseInChat,
    bool? includeConditionsInChat,
    bool? includeAllergiesInChat,
    bool? includeMedicationsInChat,
    bool? includeLabsAndVitalsInChat,
  }) {
    return ExtendedPersonalHealthProfile(
      baseProfile: baseProfile ?? this.baseProfile,
      weightKg: weightKg ?? this.weightKg,
      heightCm: heightCm ?? this.heightCm,
      pastSurgeries: pastSurgeries ?? this.pastSurgeries,
      medicalHistoryNotes: medicalHistoryNotes ?? this.medicalHistoryNotes,
      latestLabSummaries: latestLabSummaries ?? this.latestLabSummaries,
      allowUseInChat: allowUseInChat ?? this.allowUseInChat,
      includeConditionsInChat:
          includeConditionsInChat ?? this.includeConditionsInChat,
      includeAllergiesInChat:
          includeAllergiesInChat ?? this.includeAllergiesInChat,
      includeMedicationsInChat:
          includeMedicationsInChat ?? this.includeMedicationsInChat,
      includeLabsAndVitalsInChat:
          includeLabsAndVitalsInChat ?? this.includeLabsAndVitalsInChat,
    );
  }

  Map<String, dynamic> toJson() => {
        'baseProfile': baseProfile.toJson(),
        'weightKg': weightKg,
        'heightCm': heightCm,
        'pastSurgeries': pastSurgeries,
        'medicalHistoryNotes': medicalHistoryNotes,
        'latestLabSummaries': latestLabSummaries,
        'allowUseInChat': allowUseInChat,
        'includeConditionsInChat': includeConditionsInChat,
        'includeAllergiesInChat': includeAllergiesInChat,
        'includeMedicationsInChat': includeMedicationsInChat,
        'includeLabsAndVitalsInChat': includeLabsAndVitalsInChat,
      };

  factory ExtendedPersonalHealthProfile.fromJson(Map<String, dynamic> json) {
    final baseRaw = json['baseProfile'];
    final labsRaw = json['latestLabSummaries'];
    return ExtendedPersonalHealthProfile(
      baseProfile: baseRaw is Map
          ? SmartHealthProfile.fromJson(Map<String, dynamic>.from(baseRaw))
          : const SmartHealthProfile(),
      weightKg: (json['weightKg'] is num)
          ? (json['weightKg'] as num).toDouble()
          : double.tryParse(json['weightKg']?.toString() ?? ''),
      heightCm: (json['heightCm'] is num)
          ? (json['heightCm'] as num).toDouble()
          : double.tryParse(json['heightCm']?.toString() ?? ''),
      pastSurgeries: (json['pastSurgeries'] as List? ?? const [])
          .map((e) => e.toString())
          .where((e) => e.trim().isNotEmpty)
          .toList(),
      medicalHistoryNotes: (json['medicalHistoryNotes'] as List? ?? const [])
          .map((e) => e.toString())
          .where((e) => e.trim().isNotEmpty)
          .toList(),
      latestLabSummaries: labsRaw is Map
          ? labsRaw.map((k, v) => MapEntry(k.toString(), v.toString()))
          : const {},
      allowUseInChat: json['allowUseInChat'] != false,
      includeConditionsInChat: json['includeConditionsInChat'] != false,
      includeAllergiesInChat: json['includeAllergiesInChat'] != false,
      includeMedicationsInChat: json['includeMedicationsInChat'] != false,
      includeLabsAndVitalsInChat: json['includeLabsAndVitalsInChat'] != false,
    );
  }
}

/// خدمة الملف الصحي الذكي والفصل بين الوضع التثقيفي ووضع الملف الصحي (MEDIQ AI v2.5.0 → v3.0.0)
/// تبني على SmartHealthProfile الحالي دون تكرار، وتمنح المستخدم تحكماً كاملاً في الحفظ والتعديل والحذف
/// وتحديد الحقول التي يُسمح للنموذج باستخدامها فقط.
class PersonalHealthProfileService {
  PersonalHealthProfileService._();
  static final PersonalHealthProfileService instance =
      PersonalHealthProfileService._();

  MediqOperatingMode _operatingMode = MediqOperatingMode.educational;
  ExtendedPersonalHealthProfile _profile = const ExtendedPersonalHealthProfile();

  MediqOperatingMode get operatingMode => _operatingMode;
  ExtendedPersonalHealthProfile get profile => _profile;

  void setOperatingMode(MediqOperatingMode mode) {
    _operatingMode = mode;
  }

  void updateProfile(ExtendedPersonalHealthProfile updated) {
    _profile = updated;
  }

  void clearProfile() {
    _profile = const ExtendedPersonalHealthProfile();
  }

  /// إرجاع سياق الملف الصحي للمحادثة فقط في وضع «الملف الصحي» وبموافقة المستخدم
  /// مع احترام تفضيلات الحقول المسموح بمشاركتها مع النموذج المحلي.
  String buildModeAwarePromptContext({
    required bool inEnglish,
    MediqOperatingMode? overrideMode,
  }) {
    final activeMode = overrideMode ?? _operatingMode;
    if (activeMode == MediqOperatingMode.educational || !_profile.allowUseInChat) {
      return '';
    }

    final filteredBase = SmartHealthProfile(
      id: _profile.baseProfile.id,
      name: _profile.baseProfile.name,
      age: _profile.baseProfile.age,
      gender: _profile.baseProfile.gender,
      isPregnant: _profile.baseProfile.isPregnant,
      chronicConditions: _profile.includeConditionsInChat
          ? _profile.baseProfile.chronicConditions
          : const [],
      drugAllergies: _profile.includeAllergiesInChat
          ? _profile.baseProfile.drugAllergies
          : const [],
      currentMeds: _profile.includeMedicationsInChat
          ? _profile.baseProfile.currentMeds
          : '',
    );

    final parts = <String>[];
    final baseNote = filteredBase.compactPromptNote(inEnglish: inEnglish);
    if (baseNote.isNotEmpty) parts.add(baseNote);

    if (_profile.includeLabsAndVitalsInChat &&
        _profile.weightKg != null &&
        _profile.heightCm != null) {
      final bmiVal = _profile.bmi;
      parts.add(
        inEnglish
            ? 'Weight: ${_profile.weightKg!.toStringAsFixed(1)} kg, Height: ${_profile.heightCm!.toStringAsFixed(0)} cm${bmiVal != null ? " (BMI ${bmiVal.toStringAsFixed(1)})" : ""}.'
            : 'الوزن: ${_profile.weightKg!.toStringAsFixed(1)} كجم، الطول: ${_profile.heightCm!.toStringAsFixed(0)} سم${bmiVal != null ? " (مؤشر الكتلة ${bmiVal.toStringAsFixed(1)})" : ""}.',
      );
    }
    if (_profile.includeConditionsInChat && _profile.pastSurgeries.isNotEmpty) {
      parts.add(
        inEnglish
            ? 'Past surgeries: ${_profile.pastSurgeries.join(", ")}.'
            : 'عمليات سابقة: ${_profile.pastSurgeries.join("، ")}.',
      );
    }
    if (_profile.includeLabsAndVitalsInChat &&
        _profile.latestLabSummaries.isNotEmpty) {
      final labs = _profile.latestLabSummaries.entries
          .map((e) => '${e.key}: ${e.value}')
          .join(inEnglish ? ', ' : '، ');
      parts.add(inEnglish ? 'Recent labs: $labs.' : 'أحدث التحاليل: $labs.');
    }

    return parts.join(' ');
  }
}
