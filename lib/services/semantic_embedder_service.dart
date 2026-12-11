import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/services.dart';
import '../core/utils/arabic_normalizer.dart';

/// محرك التضمين الدلالي المحلي متعدد اللغات (384 بُعداً)
/// متوافق تماماً مع الخوارزمية المستخدمة في أداة بناء قاعدة المعرفة (semantic_embedder.py)
/// لحساب المتجهات الكثيفة (Dense Embeddings) وتشابه جيب التمام (Cosine Similarity) محلياً دون إنترنت.
class SemanticEmbedderService {
  SemanticEmbedderService._();
  static final SemanticEmbedderService instance = SemanticEmbedderService._();

  int _dim = 384;
  Map<String, double> _idfMap = {};
  bool _initialized = false;
  bool get isInitialized => _initialized;

  // Tier-1 LRU Cache for frequent query embeddings (max 128 entries)
  static const int _maxEmbeddingCacheSize = 128;
  final Map<String, Float32List> _embeddingCache = {};
  int embeddingCacheHits = 0;

  void clearEmbeddingCache() {
    _embeddingCache.clear();
    embeddingCacheHits = 0;
  }

  static final RegExp _nonWord = RegExp(r'[^\u0621-\u064Aa-zA-Z0-9\s]');

  Future<void> initialize() async {
    if (_initialized) return;
    try {
      final raw = await rootBundle.loadString('assets/knowledge/embed_vocab.json');
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      _dim = (decoded['dim'] as num?)?.toInt() ?? 384;
      final idfRaw = decoded['idf'] as Map<String, dynamic>? ?? {};
      _idfMap = idfRaw.map((k, v) => MapEntry(k, (v as num).toDouble()));
      _initialized = true;
    } catch (_) {
      _dim = 384;
      _idfMap = {};
      _initialized = true;
    }
  }

  static String normalizeText(String text) {
    if (text.isEmpty) return '';
    var t = ArabicNormalizer.normalizeForSearch(text);
    t = t.replaceAll(_nonWord, ' ');
    return t.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static List<String> tokenize(String text) {
    final norm = normalizeText(text);
    if (norm.isEmpty) return [];
    final words = norm.split(' ').where((w) => w.length >= 2).toList();
    final tokens = <String>[];
    for (final w in words) {
      tokens.add(w);
      if (w.startsWith('ال') && w.length > 4) {
        tokens.add(w.substring(2));
      }
      if (w.length >= 4) {
        for (int i = 0; i <= w.length - 3; i++) {
          tokens.add('#${w.substring(i, i + 3)}');
        }
      }
    }
    return tokens;
  }

  /// دالة تجزئة FNV-1a 32-bit مطابقة حرفياً لنسخة Python
  static int _stableHash(String token, [int seed = 2166136261]) {
    int h = seed;
    final bytes = utf8.encode(token);
    for (final b in bytes) {
      h ^= b;
      h = (h * 16777619) & 0xFFFFFFFF;
    }
    return h;
  }

  Float32List embed(String text) {
    final cacheKey = normalizeText(text);
    if (cacheKey.isNotEmpty && _embeddingCache.containsKey(cacheKey)) {
      embeddingCacheHits++;
      final hit = _embeddingCache.remove(cacheKey)!;
      _embeddingCache[cacheKey] = hit;
      return hit;
    }
    final vec = Float32List(_dim);
    final tokens = tokenize(text);
    if (tokens.isEmpty) return vec;

    final tf = <String, int>{};
    for (final tok in tokens) {
      tf[tok] = (tf[tok] ?? 0) + 1;
    }

    tf.forEach((tok, freq) {
      final weight = (1.0 + math.log(freq)) * (_idfMap[tok] ?? 1.5);
      final h1 = _stableHash(tok, 2166136261);
      final h2 = _stableHash('${tok}_s2', 16777619);
      final idx1 = h1 % _dim;
      final idx2 = h2 % _dim;
      final sign1 = ((h1 >> 16) & 1) == 0 ? 1.0 : -1.0;
      final sign2 = ((h2 >> 16) & 1) == 0 ? 1.0 : -1.0;
      vec[idx1] += sign1 * weight;
      vec[idx2] += sign2 * (0.65 * weight);
    });

    double sumSq = 0.0;
    for (int i = 0; i < _dim; i++) {
      sumSq += vec[i] * vec[i];
    }
    final norm = math.sqrt(sumSq);
    if (norm > 1e-8) {
      for (int i = 0; i < _dim; i++) {
        vec[i] = vec[i] / norm;
      }
    }
    if (cacheKey.isNotEmpty) {
      if (_embeddingCache.length >= _maxEmbeddingCacheSize) {
        _embeddingCache.remove(_embeddingCache.keys.first);
      }
      _embeddingCache[cacheKey] = vec;
    }
    return vec;
  }

  static Float32List blobToFloat32(Uint8List blob) {
    final byteData = ByteData.sublistView(blob);
    final len = blob.lengthInBytes ~/ 4;
    final out = Float32List(len);
    for (int i = 0; i < len; i++) {
      out[i] = byteData.getFloat32(i * 4, Endian.little);
    }
    return out;
  }

  static double cosineSimilarity(Float32List a, Float32List b) {
    final len = math.min(a.length, b.length);
    double dot = 0.0;
    for (int i = 0; i < len; i++) {
      dot += a[i] * b[i];
    }
    return dot;
  }
}
