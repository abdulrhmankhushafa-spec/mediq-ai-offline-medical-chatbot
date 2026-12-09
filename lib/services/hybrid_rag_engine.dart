import 'dart:typed_data';
import '../data/database/mediq_database.dart';
import 'semantic_embedder_service.dart';

class RetrievedMedicalChunk {
  final String id;
  final String category;
  final String title;
  final String englishTerm;
  final String content;
  final String redFlags;
  final String sourceName;
  final String sourceDoc;
  final double rrfScore;
  final double vectorSimilarity;
  final bool matchedLexical;

  const RetrievedMedicalChunk({
    required this.id,
    required this.category,
    required this.title,
    required this.englishTerm,
    required this.content,
    required this.redFlags,
    required this.sourceName,
    required this.sourceDoc,
    required this.rrfScore,
    required this.vectorSimilarity,
    required this.matchedLexical,
  });

  String get formattedSource =>
      sourceDoc.isNotEmpty ? '$sourceName — $sourceDoc' : sourceName;
}

class HybridSearchResult {
  final List<RetrievedMedicalChunk> chunks;
  final int retrievalLatencyMs;
  final bool isHighConfidence;

  const HybridSearchResult({
    required this.chunks,
    required this.retrievalLatencyMs,
    this.isHighConfidence = false,
  });
}

class _CachedEmbedding {
  final String id;
  final Float32List vec;
  final Map<String, dynamic> meta;

  const _CachedEmbedding({
    required this.id,
    required this.vec,
    required this.meta,
  });
}

/// محرك البحث الهجين السريع (Hybrid Retrieval Engine)
/// - يخزن المتجهات الدلالية (384d) في الذاكرة لتقليص زمن البحث إلى ~2ms
/// - يفهم أسئلة المتابعة (مثل: "ماهو علاجه" / "what is its treatment") بدمجها مع موضوع المحادثة السابق
/// - يطبق عتبة ثقة دقيقة لمنع استرجاع مواضيع غير ذات صلة
class HybridRagEngine {
  HybridRagEngine._();
  static final HybridRagEngine instance = HybridRagEngine._();

  static const double _weightFts = 0.55;
  static const double _weightVec = 0.45;
  static const int _rrfK = 60;

  List<_CachedEmbedding>? _cachedEmbeddings;

  /// مسح الكاش عند تثبيت حزمة تحديث جديدة لقاعدة المعرفة
  void invalidateCache() {
    _cachedEmbeddings = null;
  }

  Future<List<_CachedEmbedding>> _getEmbeddingsCache() async {
    if (_cachedEmbeddings != null) return _cachedEmbeddings!;
    final rows = await MediqDatabase.instance.getAllEmbeddingsWithMeta();
    final list = <_CachedEmbedding>[];
    for (final row in rows) {
      final id = row['knowledge_id']?.toString() ?? '';
      final blob = row['vector_blob'];
      if (id.isNotEmpty && blob is Uint8List && blob.isNotEmpty) {
        list.add(
          _CachedEmbedding(
            id: id,
            vec: SemanticEmbedderService.blobToFloat32(blob),
            meta: row,
          ),
        );
      }
    }
    _cachedEmbeddings = list;
    return list;
  }

  /// كشف الأسئلة القصيرة التي تعتمد على السياق السابق (مثل: "ماهو علاجه"، "وما أعراضه؟"، "treatment?")
  static bool _isFollowUpQuery(String q) {
    final trimmed = q.trim().toLowerCase();
    final words = trimmed.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.length <= 4) {
      const followUpMarkers = [
        'علاجه', 'علاجها', 'اعراضه', 'أعراضه', 'اسبابه', 'أسبابه', 'الوقاية منه',
        'هل هو خطير', 'ماهو علاجه', 'ما هو علاجه', 'كيف يعالج', 'كيف اعالجه',
        'جرعته', 'مضاعفاته', 'فحوصاته', 'تشخيصه', 'متى ازور الطبيب',
        'treatment', 'its treatment', 'symptoms', 'causes', 'prevention',
        'side effects', 'how to treat', 'is it dangerous', 'cure',
      ];
      if (followUpMarkers.any((m) => trimmed.contains(m))) return true;
    }
    return false;
  }

  /// استخراج الكلمات المفتاحية المفيدة باستبعاد كلمات التوقف العامة
  static Set<String> _meaningfulTokens(String text) {
    const stopWords = {
      'ما', 'ماهو', 'ماهي', 'هو', 'هي', 'في', 'من', 'عن', 'على', 'الى', 'إلى',
      'هل', 'كيف', 'متى', 'لماذا', 'علاج', 'علاجه', 'دواء', 'اعراض', 'أعراض',
      'اسباب', 'أسباب', 'فحص', 'مرض', 'المرض', 'طبي', 'معلومة', 'اشرح', 'لي',
      'what', 'is', 'are', 'the', 'of', 'for', 'how', 'to', 'treat', 'treatment',
      'symptoms', 'causes', 'about', 'me', 'tell', 'explain', 'and', 'or', 'in',
    };
    return SemanticEmbedderService.normalizeText(text)
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 2 && !stopWords.contains(w))
        .toSet();
  }

  Future<HybridSearchResult> search(
    String query, {
    int topK = 3,
    String? conversationTopic,
  }) async {
    final sw = Stopwatch()..start();
    await SemanticEmbedderService.instance.initialize();

    // Expand short follow-up queries with the previous conversation topic
    String effectiveQuery = query.trim();
    if (conversationTopic != null &&
        conversationTopic.trim().isNotEmpty &&
        _isFollowUpQuery(effectiveQuery)) {
      effectiveQuery = '${conversationTopic.trim()} $effectiveQuery';
    }

    final normalized = SemanticEmbedderService.normalizeText(effectiveQuery);
    if (normalized.isEmpty) {
      sw.stop();
      return HybridSearchResult(
        chunks: const [],
        retrievalLatencyMs: sw.elapsedMilliseconds,
        isHighConfidence: false,
      );
    }

    final queryTokens = _meaningfulTokens(effectiveQuery);

    // 1. Lexical Search via SQLite FTS5
    final ftsRows = await MediqDatabase.instance.searchFts5(normalized, limit: 12);
    final ftsRankById = <String, int>{};
    for (int i = 0; i < ftsRows.length; i++) {
      final id = ftsRows[i]['id']?.toString() ?? '';
      if (id.isNotEmpty) ftsRankById[id] = i + 1;
    }

    // 2. Cached 384d Dense Semantic Vector Search (~2ms)
    final queryVec = SemanticEmbedderService.instance.embed(effectiveQuery);
    final cached = await _getEmbeddingsCache();

    final scoredVec = <({_CachedEmbedding item, double sim})>[];
    for (final item in cached) {
      final sim = SemanticEmbedderService.cosineSimilarity(queryVec, item.vec);
      scoredVec.add((item: item, sim: sim));
    }
    scoredVec.sort((a, b) => b.sim.compareTo(a.sim));

    final vecRankById = <String, int>{};
    final vecSimById = <String, double>{};
    final metaById = <String, Map<String, dynamic>>{};

    for (int i = 0; i < scoredVec.length; i++) {
      final id = scoredVec[i].item.id;
      vecRankById[id] = i + 1;
      vecSimById[id] = scoredVec[i].sim;
      metaById[id] = scoredVec[i].item.meta;
    }
    for (final row in ftsRows) {
      final id = row['id']?.toString() ?? '';
      if (id.isNotEmpty && !metaById.containsKey(id)) {
        metaById[id] = row;
      }
    }

    // 3. Weighted RRF + Title/Topic Relevance Boost + Noise Filtering
    final candidateIds = <String>{
      ...ftsRankById.keys,
      ...scoredVec.take(12).map((e) => e.item.id),
    };

    final fused = <RetrievedMedicalChunk>[];
    for (final id in candidateIds) {
      final fRank = ftsRankById[id];
      final vRank = vecRankById[id];
      final vSim = vecSimById[id] ?? 0.0;
      final m = metaById[id]!;

      final titleNorm = SemanticEmbedderService.normalizeText(
        '${m['title'] ?? ''} ${m['english_term'] ?? ''}',
      );

      // Check whether any meaningful query token actually hits the title or English term
      final titleHit = queryTokens.isNotEmpty &&
          queryTokens.any((tok) => titleNorm.contains(tok));

      // Strict noise gate: prevent generic words like "علاج" from pulling unrelated articles
      if (!titleHit && vSim < 0.24) {
        if (fRank == null || vSim < 0.16) continue;
      }

      double score = 0.0;
      if (fRank != null) score += _weightFts / (_rrfK + fRank);
      if (vRank != null && vSim > 0.08) score += _weightVec / (_rrfK + vRank);
      if (titleHit) score += 0.015; // Strong boost when title directly matches the medical topic

      fused.add(
        RetrievedMedicalChunk(
          id: id,
          category: m['category']?.toString() ?? 'طب عام',
          title: m['title']?.toString() ?? '',
          englishTerm: m['english_term']?.toString() ?? '',
          content: m['content']?.toString() ?? '',
          redFlags: m['red_flags']?.toString() ?? '',
          sourceName: m['source_name']?.toString() ?? 'المراجع الطبية المعتمدة',
          sourceDoc: m['source_doc']?.toString() ?? '',
          rrfScore: score,
          vectorSimilarity: vSim,
          matchedLexical: fRank != null,
        ),
      );
    }

    fused.sort((a, b) => b.rrfScore.compareTo(a.rrfScore));
    final topChunks = fused.take(topK).toList();
    final highConf = topChunks.isNotEmpty &&
        (topChunks.first.vectorSimilarity >= 0.25 || topChunks.first.rrfScore >= 0.020);

    sw.stop();
    return HybridSearchResult(
      chunks: topChunks,
      retrievalLatencyMs: sw.elapsedMilliseconds,
      isHighConfidence: highConf,
    );
  }
}
