import 'clinical_triage_engine.dart';
import 'health_profile_service.dart';

class SymptomIntakeRecord {
  final String primarySymptom;
  final String? location;
  final String? onset;
  final String? duration;
  final int? severity1To10;
  final List<String> associatedSymptoms;
  final List<String> aggravatingFactors;
  final List<String> relievingFactors;
  final String? relevantHistory;

  const SymptomIntakeRecord({
    required this.primarySymptom,
    this.location,
    this.onset,
    this.duration,
    this.severity1To10,
    this.associatedSymptoms = const [],
    this.aggravatingFactors = const [],
    this.relievingFactors = const [],
    this.relevantHistory,
  });
}

class SymptomAssessmentOutcome {
  final ClinicalTriageAssessment triage;
  final List<String> missingClinicalDimensions;
  final List<String> clarifyingQuestionsAr;
  final List<String> clarifyingQuestionsEn;
  final bool shouldSeekCareImmediately;
  final String probabilisticDisclaimerAr;
  final String probabilisticDisclaimerEn;

  const SymptomAssessmentOutcome({
    required this.triage,
    this.missingClinicalDimensions = const [],
    this.clarifyingQuestionsAr = const [],
    this.clarifyingQuestionsEn = const [],
    required this.shouldSeekCareImmediately,
    this.probabilisticDisclaimerAr =
        'هذا التقييم يهدف لجمع معلومات منظمة وتحديد مدى الاستعجال، ولا يُعد تشخيصاً طبياً نهائياً.',
    this.probabilisticDisclaimerEn =
        'This structured assessment helps organize symptom details and urgency, and is not a definitive medical diagnosis.',
  });
}

/// محلل الأعراض الذكي (SymptomAssessmentService — MEDIQ AI v3.2.0 / v4.0.0)
/// يجمع الأبعاد السريرية للأعراض (الموضع، البداية، المدة، الشدة، الأعراض المصاحبة، العوامل المفاقمة/المخففة، التاريخ)
/// ويربط مباشرة بمحرك الفرز الطبي المستقل دون إصدار تشخيص قطعي.
class SymptomAssessmentService {
  SymptomAssessmentService._();

  static SymptomAssessmentOutcome assess(
    SymptomIntakeRecord intake, {
    SmartHealthProfile? profile,
  }) {
    final combinedQuery = [
      intake.primarySymptom,
      if (intake.location != null) intake.location!,
      if (intake.duration != null) intake.duration!,
      ...intake.associatedSymptoms,
    ].join(' ');

    final triage = ClinicalTriageEngine.evaluate(
      query: combinedQuery,
      profile: profile,
    );

    final isSevere = (intake.severity1To10 ?? 0) >= 8;
    final seekNow = triage.urgency == TriageUrgencyLevel.emergency ||
        triage.urgency == TriageUrgencyLevel.urgentMedicalReview ||
        isSevere;

    // Never delay emergencies with clarifying questions!
    if (triage.urgency == TriageUrgencyLevel.emergency) {
      return SymptomAssessmentOutcome(
        triage: triage,
        shouldSeekCareImmediately: true,
      );
    }

    final missing = <String>[];
    final qAr = <String>[];
    final qEn = <String>[];

    if (intake.duration == null || intake.duration!.trim().isEmpty) {
      missing.add('duration');
      qAr.add('منذ متى بدأ هذا العرض وهل يستمر طوال اليوم أم يأتي على نوبات؟');
      qEn.add('How long has this symptom been present, and is it constant or intermittent?');
    }
    if (intake.severity1To10 == null) {
      missing.add('severity');
      qAr.add('كيف تقيّم شدة العرض من 1 إلى 10 وهل يزداد مع مجهود أو طعام معين؟');
      qEn.add('How severe is the symptom on a 1–10 scale, and what makes it better or worse?');
    }
    if (intake.associatedSymptoms.isEmpty && qAr.length < 2) {
      missing.add('associatedSymptoms');
      qAr.add('هل تصاحبه أعراض أخرى مثل حرارة أو دوخة أو ضيق نفس أو غثيان؟');
      qEn.add('Are there any associated symptoms such as fever, dizziness, shortness of breath, or nausea?');
    }
    if ((intake.location == null || intake.location!.trim().isEmpty) && qAr.length < 2) {
      missing.add('location');
      qAr.add('أين يتركز العرض تحديداً وهل يمتد إلى منطقة أخرى؟');
      qEn.add('Where is the symptom located and does it radiate anywhere?');
    }

    return SymptomAssessmentOutcome(
      triage: triage,
      missingClinicalDimensions: missing,
      clarifyingQuestionsAr: qAr.take(2).toList(),
      clarifyingQuestionsEn: qEn.take(2).toList(),
      shouldSeekCareImmediately: seekNow,
    );
  }
}
