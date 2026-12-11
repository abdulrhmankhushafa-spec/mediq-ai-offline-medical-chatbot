import 'health_profile_service.dart';

/// وضعا التشغيل المنفصلان في MEDIQ AI v2.5.0:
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

  const ExtendedPersonalHealthProfile({
    this.baseProfile = const SmartHealthProfile(),
    this.weightKg,
    this.heightCm,
    this.pastSurgeries = const [],
    this.medicalHistoryNotes = const [],
    this.latestLabSummaries = const {},
    this.allowUseInChat = true,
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
  }) {
    return ExtendedPersonalHealthProfile(
      baseProfile: baseProfile ?? this.baseProfile,
      weightKg: weightKg ?? this.weightKg,
      heightCm: heightCm ?? this.heightCm,
      pastSurgeries: pastSurgeries ?? this.pastSurgeries,
      medicalHistoryNotes: medicalHistoryNotes ?? this.medicalHistoryNotes,
      latestLabSummaries: latestLabSummaries ?? this.latestLabSummaries,
      allowUseInChat: allowUseInChat ?? this.allowUseInChat,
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
      };
}

/// خدمة الملف الصحي الذكي والفصل بين الوضع التثقيفي ووضع الملف الصحي (MEDIQ AI v2.5.0)
/// تبني على SmartHealthProfile الحالي دون تكرار، وتمنح المستخدم تحكماً كاملاً في الحفظ والتعديل والحذف.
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
  /// (في «الوضع التثقيفي» يُرجع نصاً فارغاً لمنع اختلاط البيانات الشخصية بالأسئلة العامة)
  String buildModeAwarePromptContext({
    required bool inEnglish,
    MediqOperatingMode? overrideMode,
  }) {
    final activeMode = overrideMode ?? _operatingMode;
    if (activeMode == MediqOperatingMode.educational || !_profile.allowUseInChat) {
      return '';
    }

    final parts = <String>[];
    final baseNote = _profile.baseProfile.compactPromptNote(inEnglish: inEnglish);
    if (baseNote.isNotEmpty) parts.add(baseNote);

    if (_profile.weightKg != null && _profile.heightCm != null) {
      final bmiVal = _profile.bmi;
      parts.add(
        inEnglish
            ? 'Weight: ${_profile.weightKg!.toStringAsFixed(1)} kg, Height: ${_profile.heightCm!.toStringAsFixed(0)} cm${bmiVal != null ? " (BMI ${bmiVal.toStringAsFixed(1)})" : ""}.'
            : 'الوزن: ${_profile.weightKg!.toStringAsFixed(1)} كجم، الطول: ${_profile.heightCm!.toStringAsFixed(0)} سم${bmiVal != null ? " (مؤشر الكتلة ${bmiVal.toStringAsFixed(1)})" : ""}.',
      );
    }
    if (_profile.pastSurgeries.isNotEmpty) {
      parts.add(
        inEnglish
            ? 'Past surgeries: ${_profile.pastSurgeries.join(", ")}.'
            : 'عمليات سابقة: ${_profile.pastSurgeries.join("، ")}.',
      );
    }
    if (_profile.latestLabSummaries.isNotEmpty) {
      final labs = _profile.latestLabSummaries.entries
          .map((e) => '${e.key}: ${e.value}')
          .join(inEnglish ? ', ' : '، ');
      parts.add(inEnglish ? 'Recent labs: $labs.' : 'أحدث التحاليل: $labs.');
    }

    return parts.join(' ');
  }
}
