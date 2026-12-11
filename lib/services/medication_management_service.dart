import 'drug_interaction_service.dart';
import 'health_profile_service.dart';

class UserMedicationEntry {
  final String id;
  final String tradeName;
  final String activeIngredient;
  final String prescribedDose; // الجرعة التي حددها الطبيب فقط
  final List<String> scheduleTimes; // e.g. ['08:00', '20:00']
  final String? doctorNote;

  const UserMedicationEntry({
    required this.id,
    required this.tradeName,
    required this.activeIngredient,
    required this.prescribedDose,
    this.scheduleTimes = const [],
    this.doctorNote,
  });
}

class MedicationDoseLog {
  final String medicationId;
  final DateTime scheduledTime;
  final bool taken;

  const MedicationDoseLog({
    required this.medicationId,
    required this.scheduledTime,
    required this.taken,
  });
}

class MedicationSafetyCheckResult {
  final List<String> interactionAlerts;
  final List<String> allergyWarnings;
  final String doseDisclaimerAr;
  final String doseDisclaimerEn;

  const MedicationSafetyCheckResult({
    this.interactionAlerts = const [],
    this.allergyWarnings = const [],
    this.doseDisclaimerAr =
        'لا تعدّل جرعة أي دواء أو توقفه دون استشارة الطبيب أو الصيدلي.',
    this.doseDisclaimerEn =
        'Do not change or stop any medication dose without consulting your doctor or pharmacist.',
  });

  bool get hasAnyAlert =>
      interactionAlerts.isNotEmpty || allergyWarnings.isNotEmpty;
}

/// نظام الأدوية الذكي (MedicationManagementService — MEDIQ AI v2.5.0)
/// يدير الأدوية بالاسم التجاري أو المادة الفعالة، يحفظ الجرعة التي حددها الطبيب،
/// يتابع الالتزام والتداخلات والحساسية، ويمنع النموذج اللغوي من اختراع أو تعديل أي جرعة.
class MedicationManagementService {
  MedicationManagementService._();
  static final MedicationManagementService instance =
      MedicationManagementService._();

  final List<UserMedicationEntry> _medications = [];
  final List<MedicationDoseLog> _doseLogs = [];

  List<UserMedicationEntry> get medications => List.unmodifiable(_medications);
  List<MedicationDoseLog> get doseLogs => List.unmodifiable(_doseLogs);

  void clearAll() {
    _medications.clear();
    _doseLogs.clear();
  }

  void addMedication(UserMedicationEntry entry) {
    _medications.removeWhere((m) => m.id == entry.id);
    _medications.add(entry);
  }

  void removeMedication(String id) {
    _medications.removeWhere((m) => m.id == id);
  }

  void logDose({
    required String medicationId,
    required DateTime scheduledTime,
    required bool taken,
  }) {
    _doseLogs.add(MedicationDoseLog(
      medicationId: medicationId,
      scheduledTime: scheduledTime,
      taken: taken,
    ));
  }

  /// نسبة الالتزام الدوائي للمريض (0% إلى 100%)
  double calculateAdherencePercent({String? medicationId}) {
    final relevant = medicationId == null
        ? _doseLogs
        : _doseLogs.where((l) => l.medicationId == medicationId).toList();
    if (relevant.isEmpty) return 0.0;
    final takenCount = relevant.where((l) => l.taken).length;
    return (takenCount / relevant.length) * 100.0;
  }

  /// فحص التداخلات الدوائية المعروفة وحساسية الملف الصحي لقائمة أدوية المستخدم
  MedicationSafetyCheckResult auditMedicationSafety({
    SmartHealthProfile? profile,
    bool inEnglish = false,
  }) {
    final combinedNames = _medications
        .map((m) => '${m.tradeName} ${m.activeIngredient}')
        .join(' + ');

    final interactions =
        DrugInteractionService.checkTextForMultipleDrugs(combinedNames);
    final interactionAlerts = interactions
        .map(
          (i) => inEnglish
              ? '${i.drugA} + ${i.drugB}: ${i.summaryEn}'
              : '${i.drugA} + ${i.drugB}: ${i.summaryAr}',
        )
        .toList();

    final allergyWarnings = <String>[];
    if (profile != null && profile.isConfigured) {
      for (final med in _medications) {
        allergyWarnings.addAll(
          profile.checkPersonalWarnings(
            '${med.tradeName} ${med.activeIngredient}',
            inEnglish: inEnglish,
          ),
        );
      }
    }

    return MedicationSafetyCheckResult(
      interactionAlerts: interactionAlerts,
      allergyWarnings: allergyWarnings,
    );
  }

  /// حارس منع النموذج اللغوي من اختراع جرعة دوائية أو تعديل الجرعة المسجلة للمريض
  static ({bool violated, String safeText}) forbidLlmDoseModification({
    required String draftLlmText,
    bool inEnglish = false,
  }) {
    final prescriptiveRx = RegExp(
      r'(?:ارفع الجرعه|زيد الجرعه|ضاعف الجرعه|اخفض الجرعه|تناول\s+\d+\s*(?:ملغ|ملجم|mg|حبه|اقراص)|اوقف الدواء فورا|increase your dose to|double your dose|take\s+\d+\s*mg|stop taking your medication)',
      caseSensitive: false,
    );
    if (!prescriptiveRx.hasMatch(draftLlmText)) {
      return (violated: false, safeText: draftLlmText);
    }
    final warning = inEnglish
        ? '\n\n⚠️ Dose Safety Notice: MEDIQ AI cannot prescribe, invent, or modify medication dosages. Follow the dose prescribed by your physician and consult your doctor or pharmacist before any adjustment.'
        : '\n\n⚠️ تنبيه سلامة الجرعات: لا يُسمح للنظام بوصف أو اختراع أو تعديل جرعات الأدوية. التزم بالجرعة التي حددها طبيبك وراجع الطبيب أو الصيدلي قبل أي تعديل.';
    return (violated: true, safeText: '$draftLlmText$warning');
  }
}
