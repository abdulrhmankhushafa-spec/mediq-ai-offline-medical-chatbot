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

/// محرك البحث الهجين السريع (Hybrid Retrieval Engine v1.3)
/// - تطبيع اللهجات العربية والأخطاء الإملائية الشائعة قبل البحث
/// - كاش في الذاكرة لمتجهات 384d (~2ms)
/// - تثبيت موضوع المحادثة عند أسئلة المتابعة (مثل: "ماهو علاجه؟"، "كيف أقي نفسي منه؟")
/// - عتبة ثقة دقيقة لمنع استرجاع مواضيع غير ذات صلة
class HybridRagEngine {
  HybridRagEngine._();
  static final HybridRagEngine instance = HybridRagEngine._();

  static const double _weightFts = 0.55;
  static const double _weightVec = 0.45;
  static const int _rrfK = 60;

  List<_CachedEmbedding>? _cachedEmbeddings;

  /// قاموس تطبيع اللهجة اليمنية والعربية الدارجة إلى المصطلح الطبي الفصيح
  static const Map<String, String> _dialectMap = {
    'وجع راس': 'صداع',
    'وجع رأس': 'صداع',
    'راسي يوجعني': 'صداع',
    'رأسي يوجعني': 'صداع',
    'سخونة': 'حمى ارتفاع الحرارة',
    'سخونه': 'حمى ارتفاع الحرارة',
    'حرارة عالية': 'حمى ارتفاع الحرارة',
    'كحة': 'سعال',
    'كحه': 'سعال',
    'زكام': 'نزلة برد زكام',
    'رشح': 'نزلة برد التهاب الجيوب',
    'ضغطي طالع': 'ارتفاع ضغط الدم',
    'ضغطي مرتفع': 'ارتفاع ضغط الدم',
    'ضغطي نازل': 'انخفاض ضغط الدم',
    'ضغطي هابط': 'انخفاض ضغط الدم',
    'هبوط سكر': 'انخفاض سكر الدم',
    'سكر نازل': 'انخفاض سكر الدم',
    'سكر طالع': 'ارتفاع سكر الدم السكري',
    'صفار': 'يرقان البيليروبين',
    'مغص في المعدة': 'ألم البطن التهاب المعدة مغص',
    'مغص بالمعدة': 'ألم البطن التهاب المعدة مغص',
    'مغص في البطن': 'ألم البطن مغص القولون',
    'مغص': 'ألم البطن مغص',
    'وجع بطن': 'ألم البطن',
    'وجع معدة': 'التهاب المعدة ألم البطن',
    'حرقان': 'ارتجاع المريء الحموضة',
    'حرقان معدة': 'ارتجاع المريء الحموضة',
    'دوخة': 'الدوار الدوخة',
    'دوخه': 'الدوار الدوخة',
    'دوار': 'الدوار الدوخة',
    'ضيق نفس': 'ضيق التنفس الربو',
    'كتمة': 'ضيق التنفس الربو',
    'كتمه': 'ضيق التنفس الربو',
    'اسهال': 'الإسهال الجفاف',
    'إسهال': 'الإسهال الجفاف',
    'امساك': 'الإمساك',
    'إمساك': 'الإمساك',
    'استفراغ': 'القيء الغثيان',
    'طرش': 'القيء الغثيان',
    'تطريش': 'القيء الغثيان',
    'حكة': 'الحساسية الطفح الجلدي',
    'حكه': 'الحساسية الطفح الجلدي',
    'حساسية': 'الحساسية',
    'فقر دم': 'فقر الدم الأنيميا',
    'انيميا': 'فقر الدم الأنيميا',
    'أنيميا': 'فقر الدم الأنيميا',
    'التهاب بول': 'التهاب المسالك البولية',
    'حرقان بول': 'التهاب المسالك البولية',
    'وجع ضرس': 'ألم الأسنان',
    'وجع اسنان': 'ألم الأسنان',
    'وجع حلق': 'التهاب الحلق اللوزتين',
    'لوز': 'التهاب اللوزتين الحلق',
  };

  /// مسح الكاش عند تثبيت حزمة تحديث جديدة لقاعدة المعرفة
  void invalidateCache() {
    _cachedEmbeddings = null;
  }

  /// تطبيع اللهجة العامية والأخطاء الشائعة
  static String normalizeDialect(String input) {
    var out = input.trim();
    for (final entry in _dialectMap.entries) {
      if (out.contains(entry.key)) {
        out = out.replaceAll(entry.key, entry.value);
      }
    }
    return out;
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

  /// كشف دقيق لأسئلة المتابعة التي تشير للموضوع السابق (لمنع القفز لمواضيع خاطئة مثل "نفسي" → الصحة النفسية)
  static bool isFollowUpQuery(String q) {
    final trimmed = q.trim().toLowerCase().replaceAll('؟', '').replaceAll('?', '');
    final words = trimmed.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.length <= 6) {
      const followUpMarkers = [
        'علاجه', 'علاجها', 'اعراضه', 'أعراضه', 'اعراضها', 'أعراضها',
        'اسبابه', 'أسبابه', 'اسبابها', 'أسبابها', 'الوقاية منه', 'الوقاية منها',
        'كيف أقي نفسي منه', 'كيف اقي نفسي منه', 'كيف أقي نفسي منها', 'كيف اقي نفسي منها',
        'أقي نفسي منه', 'اقي نفسي منه', 'وقايته', 'الوقايه منه',
        'هل هو خطير', 'هل هي خطيرة', 'ماهو علاجه', 'ما هو علاجه',
        'كيف يعالج', 'كيف اعالجه', 'كيف أعالجه', 'كيف اتعامل معه', 'كيف أتعامل معه',
        'جرعته', 'مضاعفاته', 'فحوصاته', 'تشخيصه', 'الآثار الجانبية', 'الاثار الجانبية',
        'تداخلات دوائية', 'أفضل وقت لتناوله', 'افضل وقت لتناوله',
        'متى أراجع الطبيب', 'متى اراجع الطبيب', 'متى ازور الطبيب', 'متى أزور الطبيب',
        'كيف أحسن هذه النتائج', 'كيف احسن هذه النتائج', 'ما الفحوصات المكملة',
        'treatment', 'its treatment', 'symptoms', 'causes', 'prevention', 'prevent it',
        'how to prevent', 'side effects', 'how to treat', 'is it dangerous', 'cure',
        'when to visit a doctor', 'when should i see a doctor', 'drug interactions',
        'best time to take', 'improve these levels', 'follow-up tests',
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
      'لدي', 'عندي', 'احس', 'أحس', 'اشعر', 'أشعر', 'أقي', 'اقي', 'نفسي', 'منه', 'منها',
      'أراجع', 'اراجع', 'الطبيب', 'الوقاية', 'تجنب', 'افضل', 'أفضل', 'وقت',
      'what', 'is', 'are', 'the', 'of', 'for', 'how', 'to', 'treat', 'treatment',
      'symptoms', 'causes', 'about', 'me', 'tell', 'explain', 'and', 'or', 'in',
      'prevent', 'doctor', 'visit', 'have', 'my', 'it', 'its',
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

    final isFollowUp = conversationTopic != null &&
        conversationTopic.trim().isNotEmpty &&
        isFollowUpQuery(query);

    // If this is a follow-up question ("ماهو علاجه؟", "كيف أقي نفسي منه؟"),
    // lock the retrieval strictly onto the established conversationTopic so generic
    // words like "نفسي" never hijack the search to an unrelated article!
    final String effectiveQuery = isFollowUp
        ? normalizeDialect(conversationTopic.trim())
        : normalizeDialect(query.trim());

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

      final titleHit = queryTokens.isNotEmpty &&
          queryTokens.any((tok) => titleNorm.contains(tok));

      // Strict noise gate: prevent generic words from pulling unrelated articles
      if (!titleHit && vSim < 0.24) {
        if (fRank == null || vSim < 0.16) continue;
      }

      double score = 0.0;
      if (fRank != null) score += _weightFts / (_rrfK + fRank);
      if (vRank != null && vSim > 0.08) score += _weightVec / (_rrfK + vRank);
      if (titleHit) score += 0.015;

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
