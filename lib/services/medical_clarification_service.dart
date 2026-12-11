import '../core/utils/arabic_normalizer.dart';
import 'medical_intent_classifier.dart';
import 'medical_safety_layer.dart';

class ClarificationSuggestion {
  final bool shouldAsk;
  final String? questionKey;
  final String? questionAr;
  final String? questionEn;
  final String? reason;

  const ClarificationSuggestion({
    required this.shouldAsk,
    this.questionKey,
    this.questionAr,
    this.questionEn,
    this.reason,
  });

  static const ClarificationSuggestion none = ClarificationSuggestion(shouldAsk: false);
}

/// نظام الأسئلة التوضيحية الذكي (MedicalClarificationService — MEDIQ AI v2.2 → v2.4)
/// - يحدد أهم سؤال توضيحي واحد فقط عند وجود نقص مؤثر أو غموض فعلي في السؤال
/// - يمنع تكرار نفس السؤال داخل الجلسة
/// - لا يؤخر أبداً التوجيه العاجل عند وجود علامات طوارئ (المستوى 3 أو 4)
/// - يميز بين السؤال التثقيفي العام والسؤال المرتبط بحالة مريض
class MedicalClarificationService {
  MedicalClarificationService._();
  static final MedicalClarificationService instance = MedicalClarificationService._();

  final Map<String, Set<String>> _askedKeysBySession = {};

  void clearSession(String sessionId) {
    _askedKeysBySession.remove(sessionId);
  }

  ClarificationSuggestion selectClarification({
    required String query,
    String sessionId = 'default_session',
  }) {
    // CRITICAL SAFETY RULE: Never delay urgent or emergency guidance with clarification questions
    final risk = MedicalSafetyLayer.evaluateClinicalRisk(query);
    if (risk.level == ClinicalRiskLevel.level4EmergencyImmediate ||
        risk.level == ClinicalRiskLevel.level3UrgentEvaluation) {
      return const ClarificationSuggestion(
        shouldAsk: false,
        reason: 'urgent_or_emergency_no_delay',
      );
    }

    final asked = _askedKeysBySession.putIfAbsent(sessionId, () => <String>{});
    final norm = ArabicNormalizer.normalizeForSearch(query);

    // 1. Hypoglycemia severity question without reading/symptoms
    if ((norm.contains('انخفاض السكر') || norm.contains('هبوط السكر') || norm.contains('hypoglycemia')) &&
        !RegExp(r'\b\d{2,3}\b').hasMatch(norm)) {
      const key = 'ask_glucose_reading';
      if (!asked.contains(key)) {
        asked.add(key);
        return const ClarificationSuggestion(
          shouldAsk: true,
          questionKey: key,
          questionAr: 'لتوضيح درجة الخطورة بدقة: كم قراءة السكر الحالية، وهل يوجد تعرق أو رعشة أو دوخة الآن؟',
          questionEn: 'To clarify severity accurately: what is the current blood sugar reading, and are there symptoms like sweating, shaking, or dizziness right now?',
          reason: 'missing_glucose_reading_and_symptoms',
        );
      }
    }

    // 2. Dizziness without BP/sugar/duration context
    if ((norm.contains('دوخه') || norm.contains('دوار') || norm.contains('dizziness')) &&
        !RegExp(r'(?:منذ|ساعه|يوم|اسبوع|\d{2,3}/\d{2,3})').hasMatch(norm)) {
      const key = 'ask_dizziness_context';
      if (!asked.contains(key)) {
        asked.add(key);
        return const ClarificationSuggestion(
          shouldAsk: true,
          questionKey: key,
          questionAr: 'هل تحدث الدوخة عند الوقوف أم بشكل مستمر، وهل قست ضغط الدم أو السكر مؤخراً؟',
          questionEn: 'Does the dizziness happen when standing up or continuously, and have you checked your blood pressure or sugar recently?',
          reason: 'missing_dizziness_triggers',
        );
      }
    }

    // 3. Blood pressure question without numeric reading
    if ((norm.contains('ضغطي') || norm.contains('ضغط الدم مرتفع عندي') || norm.contains('my blood pressure')) &&
        !RegExp(r'\b\d{2,3}\s*/\s*\d{2,3}\b').hasMatch(norm)) {
      const key = 'ask_bp_reading';
      if (!asked.contains(key)) {
        asked.add(key);
        return const ClarificationSuggestion(
          shouldAsk: true,
          questionKey: key,
          questionAr: 'ما هي آخر قراءة لضغط الدم (الانقباضي/الانبساطي)، وهل يصاحبها صداع أو زغللة في العين؟',
          questionEn: 'What was your latest blood pressure reading (systolic/diastolic), and is it accompanied by headache or blurred vision?',
          reason: 'missing_bp_reading',
        );
      }
    }

    // 4. Genuinely ambiguous query (no specific medical entity/location/drug) — v2.4.0
    final cls = MedicalIntentClassifier.classify(query);
    if (cls.isAmbiguous) {
      const key = 'ask_ambiguous_topic';
      if (!asked.contains(key)) {
        asked.add(key);
        return const ClarificationSuggestion(
          shouldAsk: true,
          questionKey: key,
          questionAr: 'سؤالك عام بعض الشيء — هل يمكنك تحديد العرض أو مكان الألم أو اسم الدواء/التحليل المقصود حتى أقدم لك إجابة طبية دقيقة؟',
          questionEn: 'Your question is quite general — could you specify the exact symptom, pain location, medication, or lab test so I can give an accurate medical answer?',
          reason: 'ambiguous_query_missing_entity',
        );
      }
    }

    return ClarificationSuggestion.none;
  }
}
