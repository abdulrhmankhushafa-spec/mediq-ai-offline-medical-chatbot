import 'hybrid_rag_engine.dart';
import 'medical_intent_classifier.dart';

enum RelevanceStatus {
  sufficient,
  insufficientRelevantEvidence,
  ambiguousQuery,
  emergencyPriority,
}

class ChunkRelevanceScore {
  final RetrievedMedicalChunk chunk;
  final double semanticScore;
  final double lexicalScore;
  final double topicAlignmentScore;
  final double combinedScore;
  final bool approved;
  final String reason;

  const ChunkRelevanceScore({
    required this.chunk,
    required this.semanticScore,
    required this.lexicalScore,
    required this.topicAlignmentScore,
    required this.combinedScore,
    required this.approved,
    required this.reason,
  });
}

class QueryRelevanceAssessment {
  final MedicalIntentClassification classification;
  final RelevanceStatus status;
  final List<RetrievedMedicalChunk> approvedChunks;
  final List<ChunkRelevanceScore> evaluatedChunks;
  final bool isFollowUpToPreviousTopic;
  final String? abstentionMessageAr;
  final String? abstentionMessageEn;

  const QueryRelevanceAssessment({
    required this.classification,
    required this.status,
    required this.approvedChunks,
    required this.evaluatedChunks,
    this.isFollowUpToPreviousTopic = false,
    this.abstentionMessageAr,
    this.abstentionMessageEn,
  });

  bool get hasApprovedEvidence => approvedChunks.isNotEmpty;
  bool get shouldAbstain => status == RelevanceStatus.insufficientRelevantEvidence;
  List<RetrievedMedicalChunk> get rejectedChunks =>
      evaluatedChunks.where((e) => !e.approved).map((e) => e.chunk).toList();
}

/// حارس الصلة الطبية بين السؤال ونتائج البحث (MedicalQueryRelevanceGuard — MEDIQ AI v2.4.0)
/// يمنع وصول أي سياق طبي غير مرتبط بالسؤال إلى Qwen 2.5 3B،
/// ويضمن ألا ينتج سؤال عن ارتفاع ضغط الدم إجابة عن الإسهال أو أي مرض غير مرتبط.
class MedicalQueryRelevanceGuard {
  MedicalQueryRelevanceGuard._();

  /// حدود قبول معايرة (لا تختار مقاطع ضعيفة لمجرد إكمال العدد)
  static const double minCombinedScore = 0.42;
  static const double minDomainFreeCombinedScore = 0.46;

  /// المجالات المتوافقة سريرياً (تسمح بوجودها معاً دون رفض خاطئ)
  static const Map<MedicalTopicDomain, Set<MedicalTopicDomain>> _compatibleDomains = {
    MedicalTopicDomain.hypertension: {
      MedicalTopicDomain.hypertension,
      MedicalTopicDomain.cardiology,
      MedicalTopicDomain.labs,
      MedicalTopicDomain.medications,
      MedicalTopicDomain.pregnancyPediatrics,
    },
    MedicalTopicDomain.hypotension: {
      MedicalTopicDomain.hypotension,
      MedicalTopicDomain.cardiology,
      MedicalTopicDomain.neurology,
    },
    MedicalTopicDomain.diabetes: {
      MedicalTopicDomain.diabetes,
      MedicalTopicDomain.hypoglycemia,
      MedicalTopicDomain.labs,
      MedicalTopicDomain.medications,
    },
    MedicalTopicDomain.hypoglycemia: {
      MedicalTopicDomain.hypoglycemia,
      MedicalTopicDomain.diabetes,
      MedicalTopicDomain.firstAid,
    },
    MedicalTopicDomain.diarrhea: {
      MedicalTopicDomain.diarrhea,
      MedicalTopicDomain.gastritis,
      MedicalTopicDomain.medications,
      MedicalTopicDomain.pregnancyPediatrics,
    },
    MedicalTopicDomain.gastritis: {
      MedicalTopicDomain.gastritis,
      MedicalTopicDomain.medications,
    },
    MedicalTopicDomain.headache: {
      MedicalTopicDomain.headache,
      MedicalTopicDomain.neurology,
      MedicalTopicDomain.medications,
    },
    MedicalTopicDomain.anemia: {
      MedicalTopicDomain.anemia,
      MedicalTopicDomain.labs,
      MedicalTopicDomain.medications,
    },
    MedicalTopicDomain.kidney: {
      MedicalTopicDomain.kidney,
      MedicalTopicDomain.labs,
      MedicalTopicDomain.medications,
    },
    MedicalTopicDomain.fever: {
      MedicalTopicDomain.fever,
      MedicalTopicDomain.medications,
      MedicalTopicDomain.pregnancyPediatrics,
    },
    MedicalTopicDomain.hairLoss: {
      MedicalTopicDomain.hairLoss,
      MedicalTopicDomain.dermatology,
      MedicalTopicDomain.anemia,
      MedicalTopicDomain.labs,
    },
    MedicalTopicDomain.allergyAsthma: {
      MedicalTopicDomain.allergyAsthma,
      MedicalTopicDomain.respiratory,
      MedicalTopicDomain.medications,
    },
  };

  /// تحديد ما إذا كان السؤال الجديد متابعة فعلية للموضوع السابق أم موضوعاً مستقلاً جديداً
  static bool isFollowUpToPreviousTopic({
    required String query,
    String? previousTopic,
  }) {
    if (previousTopic == null || previousTopic.trim().isEmpty) return false;

    final queryClass = MedicalIntentClassifier.classify(query);
    final prevClass = MedicalIntentClassifier.classify(previousTopic);

    // CRITICAL ISOLATION RULE:
    // If the new query explicitly identifies a concrete medical domain that differs
    // from the previous topic's domain (e.g. previous = diarrhea, new = hypertension),
    // it is ALWAYS an independent new topic, NEVER a follow-up!
    if (queryClass.topicDomain != MedicalTopicDomain.general &&
        prevClass.topicDomain != MedicalTopicDomain.general &&
        queryClass.topicDomain != prevClass.topicDomain) {
      return false;
    }

    // If the new query names a concrete medical entity/domain on its own, treat as independent
    // unless it explicitly uses anaphoric pronouns referring back without naming a new topic.
    if (queryClass.topicDomain != MedicalTopicDomain.general &&
        queryClass.extractedEntities.isNotEmpty) {
      return false;
    }

    final norm = MedicalIntentClassifier.normalizeQueryForClassification(query);
    const explicitFollowUpMarkers = [
      'اسبابه',
      'اسبابها',
      'اعراضه',
      'اعراضها',
      'علاجه',
      'علاجها',
      'الوقايه منه',
      'الوقايه منها',
      'كيف اتعامل معه',
      'كيف اتعامل معها',
      'هل هو خطير',
      'هل هي خطيره',
      'مضاعفاته',
      'مضاعفاتها',
      'جرعته',
      'جرعتها',
      'وماذا عن',
      'وما هي اسبابه',
      'كيف اقي نفسي منه',
      'كيف اقي نفسي منها',
      'اقي نفسي منه',
      'اقي نفسي منها',
      'اقي نفسي',
      'الاكل المسموح والممنوع',
      'الاكل المسموح',
      'المسموح والممنوع',
      'الطعام المسموح',
      'ما الاكل',
      'كيف يشخص',
      'كم يستمر',
      'متي اراجع الطبيب',
      'متي ازور الطبيب',
      'الاثار الجانبيه',
      'تداخلات دوائيه',
      'تداخلات دواييه',
      'افضل وقت لتناوله',
      'كيف احسن هذه النتايج',
      'كيف احسن هذه النتائج',
      'الفحوصات المكمله',
      'ماهو علاجه',
      'ما هو علاجه',
      'what about its',
      'its causes',
      'its symptoms',
      'its treatment',
      'is it dangerous',
      'how to treat it',
      'how to manage it',
      'how to prevent it',
      'what foods should i eat or avoid',
      'eat or avoid',
      'how is it diagnosed',
      'how long does it last',
      'when to visit a doctor',
      'when should i see a doctor',
      'what are the side effects',
      'any drug interactions',
      'best time to take it',
      'how can i improve these levels',
      'follow-up tests',
    ];
    return explicitFollowUpMarkers.any((m) => norm.contains(m));
  }

  /// فحص وتصفية نتائج البحث المسترجعة قبل تمريرها إلى Qwen 2.5 3B
  static QueryRelevanceAssessment evaluate({
    required String query,
    required List<RetrievedMedicalChunk> candidateChunks,
    String? previousTopic,
  }) {
    final classification = MedicalIntentClassifier.classify(query);
    final isFollowUp = isFollowUpToPreviousTopic(
      query: query,
      previousTopic: previousTopic,
    );

    if (classification.isEmergency) {
      final filtered = _scoreAndFilterChunks(query, classification, candidateChunks);
      return QueryRelevanceAssessment(
        classification: classification,
        status: RelevanceStatus.emergencyPriority,
        approvedChunks: filtered.where((e) => e.approved).map((e) => e.chunk).toList(),
        evaluatedChunks: filtered,
        isFollowUpToPreviousTopic: isFollowUp,
      );
    }

    if (classification.isAmbiguous && !isFollowUp) {
      return QueryRelevanceAssessment(
        classification: classification,
        status: RelevanceStatus.ambiguousQuery,
        approvedChunks: const [],
        evaluatedChunks: const [],
        isFollowUpToPreviousTopic: false,
      );
    }

    final evaluated = _scoreAndFilterChunks(query, classification, candidateChunks);
    final approved = evaluated.where((e) => e.approved).map((e) => e.chunk).toList();

    if (approved.isEmpty) {
      return QueryRelevanceAssessment(
        classification: classification,
        status: RelevanceStatus.insufficientRelevantEvidence,
        approvedChunks: const [],
        evaluatedChunks: evaluated,
        isFollowUpToPreviousTopic: isFollowUp,
        abstentionMessageAr:
            'لم تتوفر في قاعدة المعرفة المحلية معلومات طبية موثقة ومطابقة بدرجة كافية لموضوع سؤالك («${classification.canonicalTopicAr}»). '
            'حرصاً على سلامتك ودقة المعلومات، يمتنع النظام عن تقديم إجابة غير موثقة؛ يُنصح بمراجعة الطبيب أو صياغة السؤال بمزيد من التحديد.',
        abstentionMessageEn:
            'Insufficient verified local medical evidence closely matching your question topic ("${classification.canonicalTopicEn}"). '
            'To protect clinical accuracy, the system will not guess or substitute an unrelated topic; please consult a physician or clarify your question.',
      );
    }

    return QueryRelevanceAssessment(
      classification: classification,
      status: RelevanceStatus.sufficient,
      approvedChunks: approved,
      evaluatedChunks: evaluated,
      isFollowUpToPreviousTopic: isFollowUp,
    );
  }

  static List<ChunkRelevanceScore> _scoreAndFilterChunks(
    String query,
    MedicalIntentClassification classification,
    List<RetrievedMedicalChunk> candidates,
  ) {
    final normQuery = MedicalIntentClassifier.normalizeQueryForClassification(query);
    final queryTokens = normQuery
        .split(' ')
        .where((t) => t.length >= 3 && !_stopTokens.contains(t))
        .toSet();

    final results = <ChunkRelevanceScore>[];
    for (final chunk in candidates) {
      final semanticScore = chunk.vectorSimilarity.clamp(0.0, 1.0);

      // Lexical overlap against title + englishTerm + content preview
      final chunkHeader = MedicalIntentClassifier.normalizeQueryForClassification(
        '${chunk.title} ${chunk.englishTerm}',
      );
      final chunkPreview = MedicalIntentClassifier.normalizeQueryForClassification(
        chunk.content.length > 350 ? chunk.content.substring(0, 350) : chunk.content,
      );

      double lexicalHits = 0.0;
      for (final tok in queryTokens) {
        if (chunkHeader.contains(tok)) {
          lexicalHits += 1.0;
        } else if (chunkPreview.contains(tok)) {
          lexicalHits += 0.45;
        }
      }
      final lexicalScore = queryTokens.isEmpty
          ? (chunk.matchedLexical ? 0.6 : 0.0)
          : (lexicalHits / queryTokens.length).clamp(0.0, 1.0);

      // Topic domain alignment check
      final chunkDomains = MedicalIntentClassifier.inferChunkDomains(
        title: chunk.title,
        englishTerm: chunk.englishTerm,
        content: chunk.content,
        category: chunk.category,
      );

      double topicAlignmentScore = 0.55;
      bool hardTopicMismatch = false;
      String reason = 'aligned';

      if (classification.topicDomain != MedicalTopicDomain.general) {
        final queryDomains = classification.detectedDomains.isNotEmpty
            ? classification.detectedDomains
            : {classification.topicDomain};

        final directMatch = chunkDomains.any((d) => queryDomains.contains(d));
        final compatibleSet = <MedicalTopicDomain>{
          for (final qd in queryDomains) ...(_compatibleDomains[qd] ?? {qd}),
        };
        final compatibleMatch = chunkDomains.any((d) => compatibleSet.contains(d));

        if (directMatch) {
          topicAlignmentScore = 1.0;
          reason = 'direct_topic_match';
        } else if (compatibleMatch) {
          topicAlignmentScore = 0.72;
          reason = 'compatible_topic_match';
        } else if (chunkDomains.isNotEmpty) {
          // Chunk clearly belongs to a DIFFERENT medical domain (e.g., diarrhea for hypertension)!
          topicAlignmentScore = 0.0;
          hardTopicMismatch = true;
          reason = 'cross_topic_mismatch:${chunkDomains.first.name}_vs_${classification.topicDomain.name}';
        } else {
          // Chunk domain unknown: require strong lexical match against header/entities
          topicAlignmentScore = lexicalScore >= 0.5 ? 0.60 : 0.15;
          reason = lexicalScore >= 0.5 ? 'lexical_entity_match' : 'weak_topic_evidence';
        }
      } else {
        // Query domain is general (e.g., specific drug, endemic disease, or rare uncatalogued topic)
        if (!chunk.matchedLexical && lexicalScore < 0.25 && semanticScore < 0.50) {
          topicAlignmentScore = 0.15;
          reason = 'insufficient_general_match';
        } else {
          final lexBoost = chunk.matchedLexical ? 0.65 : lexicalScore;
          topicAlignmentScore = (lexBoost * 0.6 + semanticScore * 0.4).clamp(0.0, 1.0);
          reason = 'general_relevance_match';
        }
      }

      final combinedScore = hardTopicMismatch
          ? 0.0
          : (topicAlignmentScore * 0.48 +
              (chunk.matchedLexical && lexicalScore < 0.4 ? 0.5 : lexicalScore) * 0.30 +
              semanticScore * 0.22);

      final threshold = classification.topicDomain == MedicalTopicDomain.general
          ? minDomainFreeCombinedScore
          : minCombinedScore;

      final approved = !hardTopicMismatch &&
          combinedScore >= threshold &&
          (topicAlignmentScore >= 0.52 || lexicalScore >= 0.45 || chunk.matchedLexical);

      results.add(ChunkRelevanceScore(
        chunk: chunk,
        semanticScore: semanticScore,
        lexicalScore: lexicalScore,
        topicAlignmentScore: topicAlignmentScore,
        combinedScore: combinedScore,
        approved: approved,
        reason: approved ? reason : 'rejected:$reason',
      ));
    }

    // Sort approved chunks by combined relevance score descending
    results.sort((a, b) => b.combinedScore.compareTo(a.combinedScore));
    return results;
  }

  static const Set<String> _stopTokens = {
    'كيف', 'اتعامل', 'التعامل', 'اعالج', 'علاج', 'اسباب', 'اعراض', 'ماهي', 'ماهو',
    'الفرق', 'بين', 'ماذا', 'يعني', 'عندي', 'لدي', 'مرض', 'حاله', 'طبيه',
    'what', 'how', 'why', 'treat', 'manage', 'causes', 'symptoms', 'with', 'about', 'from',
  };
}
