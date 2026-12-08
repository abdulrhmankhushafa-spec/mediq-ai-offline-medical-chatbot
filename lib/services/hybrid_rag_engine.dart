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

  const HybridSearchResult({
    required this.chunks,
    required this.retrievalLatencyMs,
  });
}

/// محرك البحث الهجين (Hybrid Retrieval Engine)
/// يدمج بين البحث النصي الكامل (SQLite FTS5) والبحث الدلالي بالمتجهات (384d Cosine Similarity)
/// عبر خوارزمية دمج الرتب التبادلي الموزون (Weighted Reciprocal Rank Fusion - RRF)
/// كما هو محدد في الفصل الثالث (3.9.3).
class HybridRagEngine {
  HybridRagEngine._();
  static final HybridRagEngine instance = HybridRagEngine._();

  static const double _weightFts = 0.55;
  static const double _weightVec = 0.45;
  static const int _rrfK = 60;

  Future<HybridSearchResult> search(String query, {int topK = 3}) async {
    final sw = Stopwatch()..start();
    await SemanticEmbedderService.instance.initialize();

    final normalized = SemanticEmbedderService.normalizeText(query);
    if (normalized.isEmpty) {
      sw.stop();
      return HybridSearchResult(chunks: const [], retrievalLatencyMs: sw.elapsedMilliseconds);
    }

    // 1. Lexical Search via SQLite FTS5
    final ftsRows = await MediqDatabase.instance.searchFts5(normalized, limit: 15);
    final ftsRankById = <String, int>{};
    for (int i = 0; i < ftsRows.length; i++) {
      final id = ftsRows[i]['id']?.toString() ?? '';
      if (id.isNotEmpty) ftsRankById[id] = i + 1;
    }

    // 2. Dense Semantic Vector Search via 384d Cosine Similarity
    final queryVec = SemanticEmbedderService.instance.embed(query);
    final allEmbRows = await MediqDatabase.instance.getAllEmbeddingsWithMeta();

    final scoredVec = <({Map<String, dynamic> row, double sim})>[];
    for (final row in allEmbRows) {
      final blob = row['vector_blob'];
      if (blob is Uint8List && blob.isNotEmpty) {
        final docVec = SemanticEmbedderService.blobToFloat32(blob);
        final sim = SemanticEmbedderService.cosineSimilarity(queryVec, docVec);
        scoredVec.add((row: row, sim: sim));
      }
    }
    scoredVec.sort((a, b) => b.sim.compareTo(a.sim));

    final vecRankById = <String, int>{};
    final vecSimById = <String, double>{};
    final metaById = <String, Map<String, dynamic>>{};

    for (int i = 0; i < scoredVec.length; i++) {
      final id = scoredVec[i].row['knowledge_id']?.toString() ?? '';
      if (id.isEmpty) continue;
      vecRankById[id] = i + 1;
      vecSimById[id] = scoredVec[i].sim;
      metaById[id] = scoredVec[i].row;
    }
    for (final row in ftsRows) {
      final id = row['id']?.toString() ?? '';
      if (id.isNotEmpty && !metaById.containsKey(id)) {
        metaById[id] = row;
      }
    }

    // 3. Weighted Reciprocal Rank Fusion (RRF)
    final candidateIds = <String>{
      ...ftsRankById.keys,
      ...scoredVec.take(15).map((e) => e.row['knowledge_id'].toString()),
    };

    final fused = <RetrievedMedicalChunk>[];
    for (final id in candidateIds) {
      final fRank = ftsRankById[id];
      final vRank = vecRankById[id];
      final vSim = vecSimById[id] ?? 0.0;

      // Filter out weak noise when neither lexical nor semantic similarity is meaningful
      if (fRank == null && vSim < 0.14) continue;

      double score = 0.0;
      if (fRank != null) score += _weightFts / (_rrfK + fRank);
      if (vRank != null && vSim > 0.05) score += _weightVec / (_rrfK + vRank);

      final m = metaById[id]!;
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
    sw.stop();

    return HybridSearchResult(
      chunks: fused.take(topK).toList(),
      retrievalLatencyMs: sw.elapsedMilliseconds,
    );
  }
}
