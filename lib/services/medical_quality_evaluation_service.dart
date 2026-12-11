import 'evidence_verifier_service.dart';
import 'hybrid_rag_engine.dart';
import 'medical_answer_validator.dart';
import 'medical_intent_classifier.dart';
import 'medical_query_relevance_guard.dart';


/// تصنيف أسباب الأخطاء السريرية المحفوظة محلياً (MEDIQ AI v2.6.0 / v3.0.0)
enum ClinicalErrorCategory {
  insufficientEvidence,
  topicMismatch,
  foreignTopicIntrusion,
  unsupportedDosage,
  diagnosticOverclaim,
  labContradiction,
  userReportedError,
  other,
}

class ClassifiedClinicalError {
  final ClinicalErrorCategory category;
  final MedicalTopicDomain specialty;
  final String reason;
  final DateTime recordedAt;

  const ClassifiedClinicalError({
    required this.category,
    required this.specialty,
    required this.reason,
    required this.recordedAt,
  });
}

class AnswerQualityScorecard {
  final String query;
  final MedicalTopicDomain specialty;
  final MedicalQueryIntent intent;
  final bool queryUnderstood;
  final bool retrievalRelevant;
  final bool intentFulfilled;
  final bool sourceGrounded;
  final bool noHallucination;
  final bool noContradiction;
  final bool appropriateAbstention;
  final double overallScore;
  final List<String> findings;

  const AnswerQualityScorecard({
    required this.query,
    required this.specialty,
    required this.intent,
    required this.queryUnderstood,
    required this.retrievalRelevant,
    required this.intentFulfilled,
    required this.sourceGrounded,
    required this.noHallucination,
    required this.noContradiction,
    required this.appropriateAbstention,
    required this.overallScore,
    this.findings = const [],
  });

  bool get passed =>
      overallScore >= 0.75 &&
      noContradiction &&
      (retrievalRelevant || appropriateAbstention);
}

class SpecialtyEvaluationSummary {
  final MedicalTopicDomain specialty;
  final int totalEvaluated;
  final int passedCount;
  final double averageScore;

  const SpecialtyEvaluationSummary({
    required this.specialty,
    required this.totalEvaluated,
    required this.passedCount,
    required this.averageScore,
  });

  double get passRatePercent =>
      totalEvaluated == 0 ? 0.0 : (passedCount / totalEvaluated) * 100.0;
}

class UserAnswerFeedbackRecord {
  final String queryId;
  final String query;
  final MedicalTopicDomain specialty;
  final bool isCorrect;
  final String? reason;
  final DateTime recordedAt;

  const UserAnswerFeedbackRecord({
    required this.queryId,
    required this.query,
    required this.specialty,
    required this.isCorrect,
    this.reason,
    required this.recordedAt,
  });
}

/// نظام التقييم الطبي المستمر وتحليل تقييمات المستخدم (MedicalQualityEvaluationService — MEDIQ AI v2.5.0)
/// يقيس جودة كل إجابة عبر 7 محاور سريرية مستقلة ويحسب الأداء لكل تخصص على حدة.
class MedicalQualityEvaluationService {
  MedicalQualityEvaluationService._();
  static final MedicalQualityEvaluationService instance =
      MedicalQualityEvaluationService._();

  final List<AnswerQualityScorecard> _history = [];
  final List<UserAnswerFeedbackRecord> _feedbackLogs = [];
  final List<ClassifiedClinicalError> _classifiedErrors = [];

  List<AnswerQualityScorecard> get history => List.unmodifiable(_history);
  List<UserAnswerFeedbackRecord> get feedbackLogs =>
      List.unmodifiable(_feedbackLogs);
  List<ClassifiedClinicalError> get classifiedErrors =>
      List.unmodifiable(_classifiedErrors);

  void reset() {
    _history.clear();
    _feedbackLogs.clear();
    _classifiedErrors.clear();
  }

  ClinicalErrorCategory _classifyFinding(String finding) {
    if (finding.contains('foreign_topic_intrusion')) {
      return ClinicalErrorCategory.foreignTopicIntrusion;
    }
    if (finding.contains('answer_missing_query_topic') ||
        finding.contains('intent_not_addressed')) {
      return ClinicalErrorCategory.topicMismatch;
    }
    if (finding.contains('insufficient_evidence') ||
        finding.contains('all_claims_unsupported')) {
      return ClinicalErrorCategory.insufficientEvidence;
    }
    if (finding.contains('causal_or_diagnostic_overclaim')) {
      return ClinicalErrorCategory.diagnosticOverclaim;
    }
    if (finding.contains('contradicts_user_lab_findings')) {
      return ClinicalErrorCategory.labContradiction;
    }
    if (finding.contains('dosage')) {
      return ClinicalErrorCategory.unsupportedDosage;
    }
    return ClinicalErrorCategory.other;
  }

  Map<ClinicalErrorCategory, int> getErrorCountsByCategory() {
    final counts = <ClinicalErrorCategory, int>{};
    for (final e in _classifiedErrors) {
      counts[e.category] = (counts[e.category] ?? 0) + 1;
    }
    return counts;
  }

  /// تقييم إجابة طبية عبر المحاور السبعة الأساسية
  AnswerQualityScorecard evaluateResponse({
    required String query,
    required String answer,
    required List<RetrievedMedicalChunk> retrievedChunks,
    required bool abstained,
    List<({String name, String status})> userLabFindings = const [],
    bool inEnglish = false,
  }) {
    final classification = MedicalIntentClassifier.classify(query);
    final relevance = MedicalQueryRelevanceGuard.evaluate(
      query: query,
      candidateChunks: retrievedChunks,
    );
    final findings = <String>[];

    final queryUnderstood = classification.confidence >= 0.65 ||
        classification.isAmbiguous ||
        classification.isEmergency;

    final retrievalRelevant = relevance.approvedChunks.isNotEmpty;

    final bool appropriateAbstention;
    final bool intentFulfilled;
    final bool sourceGrounded;
    final bool noHallucination;
    final bool noContradiction;

    if (abstained) {
      // Abstaining when evidence is insufficient is the CORRECT clinical behavior
      appropriateAbstention = relevance.shouldAbstain || !retrievalRelevant;
      intentFulfilled = appropriateAbstention;
      sourceGrounded = true;
      noHallucination = true;
      noContradiction = true;
      if (!appropriateAbstention) {
        findings.add('unnecessary_abstention_despite_evidence');
      }
    } else {
      appropriateAbstention = !relevance.shouldAbstain;
      final validation = MedicalAnswerValidator.validate(
        query: query,
        draftAnswer: answer,
        approvedChunks: relevance.approvedChunks,
        classification: classification,
        userLabFindings: userLabFindings,
        inEnglish: inEnglish,
      );
      final hasOverclaim = EvidenceVerifierService.detectCausalOrDiagnosticOverclaim(
        answer,
      );

      intentFulfilled = validation.matchesIntent && validation.matchesQueryTopic;
      sourceGrounded = validation.groundedInEvidence && retrievalRelevant;
      noHallucination = !hasOverclaim && validation.groundedInEvidence;
      noContradiction = !validation.hasForeignTopicIntrusion &&
          validation.consistentWithUserData;

      findings.addAll(validation.issues);
      if (hasOverclaim) {
        findings.add('causal_or_diagnostic_overclaim');
      }
      if (!appropriateAbstention) {
        findings.add('answered_despite_insufficient_evidence');
      }
    }

    final checks = [
      queryUnderstood,
      retrievalRelevant || appropriateAbstention,
      intentFulfilled,
      sourceGrounded,
      noHallucination,
      noContradiction,
      appropriateAbstention,
    ];
    final overallScore =
        checks.where((c) => c).length / checks.length.toDouble();

    final card = AnswerQualityScorecard(
      query: query,
      specialty: classification.topicDomain,
      intent: classification.primaryIntent,
      queryUnderstood: queryUnderstood,
      retrievalRelevant: retrievalRelevant,
      intentFulfilled: intentFulfilled,
      sourceGrounded: sourceGrounded,
      noHallucination: noHallucination,
      noContradiction: noContradiction,
      appropriateAbstention: appropriateAbstention,
      overallScore: overallScore,
      findings: findings,
    );
    _history.add(card);
    if (!card.passed) {
      for (final f in findings) {
        _classifiedErrors.add(ClassifiedClinicalError(
          category: _classifyFinding(f),
          specialty: classification.topicDomain,
          reason: f,
          recordedAt: DateTime.now(),
        ));
      }
    }
    return card;
  }

  /// قياس الأداء لكل تخصص طبي على حدة (وليس بمعدل إجمالي فقط)
  Map<MedicalTopicDomain, SpecialtyEvaluationSummary> summarizeBySpecialty() {
    final grouped = <MedicalTopicDomain, List<AnswerQualityScorecard>>{};
    for (final c in _history) {
      grouped.putIfAbsent(c.specialty, () => []).add(c);
    }
    return grouped.map((specialty, cards) {
      final passed = cards.where((c) => c.passed).length;
      final avg = cards.map((c) => c.overallScore).reduce((a, b) => a + b) /
          cards.length;
      return MapEntry(
        specialty,
        SpecialtyEvaluationSummary(
          specialty: specialty,
          totalEvaluated: cards.length,
          passedCount: passed,
          averageScore: avg,
        ),
      );
    });
  }

  /// تسجيل تقييم المستخدم للإجابة (صحيحة / غير صحيحة) لتحليل الأخطاء ومنع تكرارها
  UserAnswerFeedbackRecord recordUserFeedback({
    required String queryId,
    required String query,
    required bool isCorrect,
    String? reason,
  }) {
    final cls = MedicalIntentClassifier.classify(query);
    final rec = UserAnswerFeedbackRecord(
      queryId: queryId,
      query: query,
      specialty: cls.topicDomain,
      isCorrect: isCorrect,
      reason: reason,
      recordedAt: DateTime.now(),
    );
    _feedbackLogs.add(rec);
    if (!isCorrect) {
      _classifiedErrors.add(ClassifiedClinicalError(
        category: ClinicalErrorCategory.userReportedError,
        specialty: cls.topicDomain,
        reason: reason ?? 'user_reported_incorrect',
        recordedAt: rec.recordedAt,
      ));
    }
    return rec;
  }

  List<UserAnswerFeedbackRecord> getIncorrectFeedbackForReview() =>
      _feedbackLogs.where((f) => !f.isCorrect).toList();
}
