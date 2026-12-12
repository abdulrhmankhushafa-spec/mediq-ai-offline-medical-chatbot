import 'dart:math';
import 'dart:typed_data';
import '../core/utils/arabic_normalizer.dart';
import 'arabic_medical_intelligence_service.dart';
import '../core/utils/medical_dictionary.dart';
import '../data/database/mediq_database.dart';
import 'health_profile_service.dart';
import 'medical_query_relevance_guard.dart';
import 'mediq_performance_monitor.dart';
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
  final bool insufficientRelevantEvidence;
  final List<RetrievedMedicalChunk> rejectedChunks;

  const HybridSearchResult({
    required this.chunks,
    required this.retrievalLatencyMs,
    this.isHighConfidence = false,
    this.insufficientRelevantEvidence = false,
    this.rejectedChunks = const [],
  });
}

class _CachedEmbedding {
  final String id;
  final Float32List unitVec;
  final Map<String, dynamic> meta;
  final Set<String> stemmedTitleTokens;
  final Set<String> pureTitleStems;

  const _CachedEmbedding({
    required this.id,
    required this.unitVec,
    required this.meta,
    required this.stemmedTitleTokens,
    required this.pureTitleStems,
  });
}

/// محرك البحث الهجين ثلاثي المراحل (Hybrid Retrieval Engine v1.5)
/// المرحلة 1: التطبيع والتجذير العربي الخفيف (Arabic Light Stemmer) + تصحيح إملائي تقريبي (Levenshtein Fuzzy)
/// المرحلة 2: استرجاع مزدوج (SQLite FTS5 BM25 + 384d Pre-normalized Cosine RRF) خلال ~2ms
/// المرحلة 3: إعادة الترتيب السريري (Two-Stage Clinical Re-Ranker) مع بوابة ثقة ديناميكية
class HybridRagEngine {
  HybridRagEngine._();
  static final HybridRagEngine instance = HybridRagEngine._();

  static const double _weightFts = 0.55;
  static const double _weightVec = 0.45;
  static const int _rrfK = 60;

  List<_CachedEmbedding>? _cachedEmbeddings;
  Float32List? _flatVectors;
  int _vecDim = 384;
  Set<String>? _kbVocab;
  bool _warmingUp = false;

  static const Map<String, String> _dialectMap = {
    'وجع في السطر': 'ألم الصدر',
    'ألم في السطر': 'ألم الصدر',
    'الم في السطر': 'ألم الصدر',
    'وجع سطر': 'ألم الصدر',
    'وجع في الصدر': 'ألم الصدر',
    'ألم في الصدر': 'ألم الصدر',
    'الم في الصدر': 'ألم الصدر',
    'وجع صدر': 'ألم الصدر',
    'وجع في البطن': 'ألم البطن',
    'ألم في البطن': 'ألم البطن',
    'الم في البطن': 'ألم البطن',
    'وجع بطن': 'ألم البطن',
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
    'صفار العين': 'يرقان البيليروبين',
    'صفار الجلد': 'يرقان البيليروبين',
    'بوصفار': 'يرقان البيليروبين',
    'مغص في المعدة': 'ألم البطن التهاب المعدة مغص',
    'مغص بالمعدة': 'ألم البطن التهاب المعدة مغص',
    'مغص في البطن': 'ألم البطن مغص القولون',
    'مغص': 'ألم البطن مغص',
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
    'حرقان في البول': 'التهاب المسالك البولية',
    'حرقان بالبول': 'التهاب المسالك البولية',
    'حرقة في البول': 'التهاب المسالك البولية',
    'حرقه في البول': 'التهاب المسالك البولية',
    'حرقان عند التبول': 'التهاب المسالك البولية',
    'a1c': 'hba1c السكر التراكمي',
    'b-12': 'b12 فيتامين ب12',
    'hematocrit': 'cbc تعداد الدم الكامل',
    'hct': 'cbc تعداد الدم الكامل',
    'الهيماتوكريت': 'cbc تعداد الدم الكامل',
    'mcv': 'cbc تعداد الدم الكامل',
    'mch': 'cbc تعداد الدم الكامل',
    'rbc': 'cbc تعداد الدم الكامل',
    'wbc': 'cbc تعداد الدم الكامل',
    'platelets': 'cbc تعداد الدم الكامل',
    'plt': 'cbc تعداد الدم الكامل',
    'وجع ضرس': 'ألم الأسنان',
    'وجع اسنان': 'ألم الأسنان',
    'وجع حلق': 'التهاب الحلق اللوزتين',
    'التهاب اللوز': 'التهاب اللوزتين الحلق',
    'وجع لوز': 'التهاب اللوزتين الحلق',
    'لوزتين': 'التهاب اللوزتين الحلق',
    'اللوزتين': 'التهاب اللوزتين الحلق',
    'كوفيد 19': 'إنفلونزا زكام فيروس تنفسي',
    'كوفيد-19': 'إنفلونزا زكام فيروس تنفسي',
    'كوفيد': 'إنفلونزا زكام فيروس تنفسي',
    'كورونا': 'إنفلونزا زكام فيروس تنفسي',
    'covid-19': 'influenza flu viral respiratory',
    'covid 19': 'influenza flu viral respiratory',
    'covid': 'influenza flu viral respiratory',
    'أوجمنتين': 'أموكسيسيلين مضاد حيوي',
    'اوجمنتين': 'أموكسيسيلين مضاد حيوي',
    'augmentin': 'amoxicillin antibiotics',
    'كلافوكس': 'أموكسيسيلين مضاد حيوي',
    'بانادول': 'بنادول باراسيتامول',
    'كتافلام': 'كاتافلام ديكلوفيناك',
    'فيتامين ب 12': 'فيتامين b12',
    'فيتامين ب12': 'فيتامين b12',
    'فيتامين d3': 'فيتامين د',
    'فيتامين د3': 'فيتامين د',
    'd3': 'فيتامين د',
    'بطني يمغصني': 'مغص آلام البطن',
    'لوية بطن': 'مغص آلام البطن',
    'لويه بطن': 'مغص آلام البطن',
    'طراش': 'قيء غثيان',
    'حمو': 'حموضة الارتجاع المريئي',
    'حرقان فم المعدة': 'حموضة الارتجاع المريئي التهاب المعدة',
    'حرقان فم المعده': 'حموضة الارتجاع المريئي التهاب المعدة',
    'تقطيع بول': 'التهاب المسالك البولية',
    'تقطيع في البول': 'التهاب المسالك البولية',
    'سخونة ورعشة': 'حمى ارتفاع الحرارة',
    'سخونه ورعشه': 'حمى ارتفاع الحرارة',
    'هبوط ودوخة': 'دوخة هبوط الضغط',
    'هبوط ودوخه': 'دوخة هبوط الضغط',
    'المكرفس': 'حمى شيكونغونيا آلام المفاصل',
    'المكرفص': 'حمى شيكونغونيا آلام المفاصل',
    'أبو الوجيه': 'شلل العصب السابع بيل',
    'ابو الوجيه': 'شلل العصب السابع بيل',
    'خشمي': 'أنفي',
    'بطني يمشي': 'إسهال',
    'بطني يمشيني': 'إسهال',
    'صدع': 'صداع',
    'نغزة في الصدر': 'ألم الصدر',
    'نغزه في الصدر': 'ألم الصدر',
    'كسل غدة': 'قصور الغدة الدرقية',
    'كسل غده': 'قصور الغدة الدرقية',
    'نشاط غدة': 'فرط نشاط الغدة الدرقية',
    'جرثومة معدة': 'جرثومة المعدة الملوية البوابية',
    'جرثومه معده': 'جرثومة المعدة الملوية البوابية',
    'ضيق صدر': 'ضيق التنفس ألم الصدر',
    'ألم ظهر': 'ألم الظهر',
    'الم ظهر': 'ألم الظهر',
    'وجع ظهر': 'ألم الظهر',
    'وجع في ظهري': 'ألم الظهر',
    'الم في ظهري': 'ألم الظهر',
    'ألم في ظهري': 'ألم الظهر',
  };

  // Telemetry for Settings Audit Dashboard
  int totalSearches = 0;
  int totalLatencyMs = 0;
  int lastLatencyMs = 0;
  double get avgLatencyMs => totalSearches == 0 ? 0.0 : totalLatencyMs / totalSearches;

  /// تسخين مبكر للـ Embeddings عند تشغيل التطبيق ليكون أول سؤال فورياً
  Future<void> prewarm() async {
    try {
      await SemanticEmbedderService.instance.initialize();
      await _getEmbeddingsCache();
    } catch (_) {}
  }

  bool enableReranker = true;
  int lastRerankLatencyMs = 0;

  // Tier-2 LRU Cache for frequent hybrid search results (max 64 entries)
  static const int _maxSearchCacheSize = 64;
  final Map<String, HybridSearchResult> _searchResultCache = {};
  int searchCacheHits = 0;

  void invalidateCache() {
    _cachedEmbeddings = null;
    _flatVectors = null;
    _kbVocab = null;
    _searchResultCache.clear();
    searchCacheHits = 0;
  }

  /// إعادة ترتيب نتائج البحث محلياً (Lightweight Local Clinical Reranker — MEDIQ AI v2.1)
  /// يرفع ترتيب النتائج الأكثر صلة بالنية السريرية والكيانات الطبية دون تحميل نموذج ثقيل إضافي.
  static List<RetrievedMedicalChunk> rerankChunks(
    String query,
    List<RetrievedMedicalChunk> chunks,
  ) {
    if (chunks.length <= 1) return chunks;
    final normQ = ArabicNormalizer.normalizeForSearch(query);
    final dictHits = MedicalDictionary.matchEntries(query);
    final asksCauses = RegExp(r'(?:اسباب|سبب|لماذا|causes|why|etiology)', caseSensitive: false).hasMatch(normQ);
    final asksSymptoms = RegExp(r'(?:اعراض|علامات|symptoms|signs)', caseSensitive: false).hasMatch(normQ);
    final asksTreatment = RegExp(r'(?:علاج|دواء|جرعه|treatment|dose|drug|medication)', caseSensitive: false).hasMatch(normQ);
    final asksLab = RegExp(r'(?:تحليل|فحص|انزيمات|نسبه|lab|test|level|range)', caseSensitive: false).hasMatch(normQ);

    final scored = <({RetrievedMedicalChunk chunk, double rerankScore})>[];
    for (int i = 0; i < chunks.length; i++) {
      final c = chunks[i];
      double bonus = 0.0;
      final normTitle = ArabicNormalizer.normalizeForSearch('${c.title} ${c.englishTerm}');
      final normContent = ArabicNormalizer.normalizeForSearch(c.content);

      // 1. Exact MedicalDictionary entity alignment
      for (final d in dictHits) {
        final arN = ArabicNormalizer.normalizeForSearch(d.canonicalAr);
        final enN = ArabicNormalizer.normalizeForSearch(d.canonicalEn);
        if (normTitle.contains(arN) || normTitle.contains(enN)) {
          bonus += 0.35;
        } else if (normContent.contains(arN) || normContent.contains(enN)) {
          bonus += 0.12;
        }
      }

      // 2. Intent-section alignment
      if (asksCauses && (normContent.contains('اسباب') || normContent.contains('سبب') || normContent.contains('cause'))) {
        bonus += 0.12;
      }
      if (asksSymptoms && (normContent.contains('اعراض') || normContent.contains('symptom'))) {
        bonus += 0.12;
      }
      if (asksTreatment && (c.category == 'drugs' || normContent.contains('علاج') || normContent.contains('جرع'))) {
        bonus += 0.14;
      }
      if (asksLab && (c.category == 'labs' || normContent.contains('فحص') || normContent.contains('تحليل'))) {
        bonus += 0.15;
      }

      // 3. Lexical + vector agreement boost
      if (c.matchedLexical && c.vectorSimilarity >= 0.25) {
        bonus += 0.10;
      }

      // Preserve strong base RRF ordering with controlled clinical rerank adjustment
      final combined = c.rrfScore * (1.0 + bonus) + (bonus * 0.015) - (i * 0.0005);
      scored.add((chunk: c, rerankScore: combined));
    }

    scored.sort((a, b) => b.rerankScore.compareTo(a.rerankScore));
    return scored.map((e) => e.chunk).toList();
  }

  void clearMemoryCache() {
    _cachedEmbeddings = null;
    _flatVectors = null;
    _kbVocab = null;
  }

  Future<void> warmupCache() async {
    if (_cachedEmbeddings != null || _warmingUp) return;
    _warmingUp = true;
    try {
      await SemanticEmbedderService.instance.initialize();
      await _getEmbeddingsCache();
    } catch (_) {
    } finally {
      _warmingUp = false;
    }
  }

  static const Map<String, String> _possessiveBodyStems = {
    'ظهري': 'ظهر', 'ظهرك': 'ظهر', 'ظهره': 'ظهر',
    'صدري': 'صدر', 'صدرك': 'صدر', 'صدره': 'صدر',
    'بطني': 'بطن', 'بطنك': 'بطن', 'بطنه': 'بطن',
    'راسي': 'راس', 'راسك': 'راس', 'راسه': 'راس',
    'رقبتي': 'رقبه', 'عنقي': 'عنق',
    'حلقي': 'حلق', 'حلقك': 'حلق',
    'عيني': 'عين', 'عينك': 'عين',
    'اذني': 'اذن', 'اذنك': 'اذن',
    'انفي': 'انف', 'خشمي': 'انف',
    'فمي': 'فم', 'سني': 'سن', 'ضرسي': 'ضرس',
    'يدي': 'يد', 'رجلي': 'رجل', 'قدمي': 'قدم', 'ساقي': 'ساق',
    'ركبتي': 'ركبه', 'كتفي': 'كتف', 'مفصلي': 'مفصل',
    'معدتي': 'معده', 'معدتك': 'معده',
    'كليتي': 'كليه', 'خاصرتي': 'خاصره', 'جنبي': 'جنب',
    'لثتي': 'لثه', 'لساني': 'لسان', 'شفتي': 'شفه', 'وجهي': 'وجه',
    'حرارتي': 'حراره', 'حرارته': 'حراره',
    'ضغطي': 'ضغط', 'ضغطه': 'ضغط', 'نبضي': 'نبض',
  };

  /// 1. خوارزمية التجذير والتطبيع العربي الخفيف (Arabic Light Stemmer)
  static String lightStemArabic(String word) {
    var w = ArabicNormalizer.normalize(word);
    final poss = _possessiveBodyStems[w];
    if (poss != null) return poss;

    if (w.length <= 3) return w;

    // Strip common prefixes (longest first)
    const prefixes = ['وال', 'بال', 'كال', 'فال', 'لل', 'ال'];
    for (final pre in prefixes) {
      if (w.startsWith(pre) && w.length - pre.length >= 3) {
        w = w.substring(pre.length);
        break;
      }
    }
    if (w.startsWith('و') && w.length >= 5) {
      w = w.substring(1);
    }

    // Strip common suffixes
    const suffixes = ['ات', 'ون', 'ين', 'ان', 'ها', 'هم', 'هن', 'كم', 'نا'];
    for (final suf in suffixes) {
      if (w.endsWith(suf) && w.length - suf.length >= 3) {
        w = w.substring(0, w.length - suf.length);
        break;
      }
    }
    return w;
  }

  /// 2. مسافة ليفنشتاين (Levenshtein Edit Distance) للتصحيح الإملائي السريع
  static int _levenshtein(String a, String b) {
    if (a == b) return 0;
    final m = a.length;
    final n = b.length;
    if ((m - n).abs() > 2) return 3;
    var prev = List<int>.generate(n + 1, (j) => j);
    var curr = List<int>.filled(n + 1, 0);
    for (int i = 1; i <= m; i++) {
      curr[0] = i;
      for (int j = 1; j <= n; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        final del = prev[j] + 1;
        final ins = curr[j - 1] + 1;
        final sub = prev[j - 1] + cost;
        curr[j] = del < ins ? (del < sub ? del : sub) : (ins < sub ? ins : sub);
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[n];
  }

  static const Set<String> _protectedCommonWords = {
    'نسبه', 'معدل', 'قيمه', 'درجه', 'قراءه', 'مستوي', 'حدود', 'طبيعي', 'طبيعيه',
    'مرتفع', 'مرتفعه', 'منخفض', 'منخفضه', 'عالي', 'عاليه', 'نازل', 'نازله',
    'تحليل', 'فحص', 'فحوص', 'علاج', 'دواء', 'ادويه', 'حبوب', 'جرعه', 'وقت',
    'اعراض', 'اسباب', 'وقايه', 'طريقه', 'استخدام', 'استعمال', 'تداخل', 'اثار',
    'جانبي', 'جانبيه', 'حامل', 'اطفال', 'طفل', 'رضيع', 'مرضع', 'بديل', 'سعر',
    'خطير', 'خطيره', 'مضاعف', 'تشخيص', 'يستمر', 'يشفي', 'طبيب', 'طوارئ',
    'عندي', 'لدي', 'يوجد', 'هناك', 'اشعر', 'احس', 'اعاني', 'بسبب', 'متكرر',
    'normal', 'level', 'rate', 'range', 'value', 'high', 'low', 'test', 'check',
  };

  /// تصحيح إملائي احتياطي آمن (يُستدعى فقط عند فشل البحث الأصلي ولا يمس الكلمات الشائعة أو القصيرة)
  String _fuzzyCorrectQuery(String query) {
    final vocab = _kbVocab;
    if (vocab == null || vocab.isEmpty) return query;

    final words = query.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final corrected = <String>[];
    for (final w in words) {
      final stem = lightStemArabic(w);
      if (stem.length < 5 || _protectedCommonWords.contains(stem) || vocab.contains(stem)) {
        corrected.add(w);
        continue;
      }
      final maxDist = stem.length >= 7 ? 2 : 1;
      String best = w;
      int bestDist = maxDist + 1;
      for (final cand in vocab) {
        if ((cand.length - stem.length).abs() > maxDist) continue;
        final d = _levenshtein(stem, cand);
        if (d < bestDist) {
          bestDist = d;
          best = cand;
          if (d == 1) break;
        }
      }
      corrected.add(bestDist <= maxDist ? best : w);
    }
    return corrected.join(' ');
  }

  static Float32List _toUnitVector(Float32List v) {
    double sumSq = 0.0;
    for (int i = 0; i < v.length; i++) {
      sumSq += v[i] * v[i];
    }
    if (sumSq <= 1e-12) return v;
    final invNorm = 1.0 / sqrt(sumSq);
    final out = Float32List(v.length);
    for (int i = 0; i < v.length; i++) {
      out[i] = v[i] * invNorm;
    }
    return out;
  }

  static double _fastDot(Float32List a, Float32List b) {
    final len = a.length < b.length ? a.length : b.length;
    double dot = 0.0;
    for (int i = 0; i < len; i++) {
      dot += a[i] * b[i];
    }
    return dot;
  }

  static final RegExp _dialectRegex = _buildDialectRegex();

  static RegExp _buildDialectRegex() {
    // Longest phrases first so 'حرقان بول' always matches before 'حرقان'
    final keys = _dialectMap.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final pattern = keys.map(RegExp.escape).join('|');
    // Match only on word boundaries (never inside words like 'الوزن' or 'تحديد')
    return RegExp(
      '(?<![\u0621-\u064A\u0660-\u0669a-zA-Z0-9])(?:$pattern)(?![\u0621-\u064A\u0660-\u0669a-zA-Z0-9])',
      caseSensitive: false,
    );
  }

  static String normalizeDialect(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return '';
    // Single-pass replacement prevents cascading double-expansion
    final dialectExpanded = trimmed.replaceAllMapped(_dialectRegex, (m) {
      final matched = m.group(0) ?? '';
      return _dialectMap[matched] ?? _dialectMap[matched.toLowerCase()] ?? matched;
    });
    final acronymExpanded = ArabicNormalizer.expandMedicalAcronyms(dialectExpanded);
    final smartExpanded = ArabicMedicalIntelligenceService.analyzeAndExpand(acronymExpanded);
    return smartExpanded.correctedTypos.isNotEmpty || smartExpanded.detectedDialects.isNotEmpty
        ? smartExpanded.normalizedQuery
        : acronymExpanded;
  }

  Future<List<_CachedEmbedding>> _getEmbeddingsCache() async {
    if (_cachedEmbeddings != null) return _cachedEmbeddings!;
    final rows = await MediqDatabase.instance.getAllEmbeddingsWithMeta();
    final list = <_CachedEmbedding>[];
    final vocab = <String>{};

    for (final row in rows) {
      final id = row['knowledge_id']?.toString() ?? '';
      final blob = row['vector_blob'];
      if (id.isNotEmpty && blob is Uint8List && blob.isNotEmpty) {
        final rawVec = SemanticEmbedderService.blobToFloat32(blob);
        final titleText = '${row['title'] ?? ''} ${row['english_term'] ?? ''} ${row['keywords'] ?? ''}';
        final stemmedTokens = titleText
            .split(RegExp(r'[\s،,()\-/]+'))
            .map(lightStemArabic)
            .where((t) => t.length >= 3)
            .toSet();
        final pureStems = '${row['title'] ?? ''} ${row['english_term'] ?? ''}'
            .split(RegExp(r'[\s،,()\-/]+'))
            .map(lightStemArabic)
            .where((t) => t.length >= 2)
            .toSet();
        vocab.addAll(stemmedTokens);

        list.add(
          _CachedEmbedding(
            id: id,
            unitVec: _toUnitVector(rawVec),
            meta: row,
            stemmedTitleTokens: stemmedTokens,
            pureTitleStems: pureStems,
          ),
        );
      }
    }
    if (list.isNotEmpty) {
      _vecDim = list.first.unitVec.length;
      final flat = Float32List(list.length * _vecDim);
      for (int i = 0; i < list.length; i++) {
        flat.setRange(i * _vecDim, (i + 1) * _vecDim, list[i].unitVec);
      }
      _flatVectors = flat;
    }
    _cachedEmbeddings = list;
    _kbVocab = vocab;
    return list;
  }

  static String stripDiacritics(String input) {
    return ArabicNormalizer.normalize(input);
  }

  /// كشف المتابعة الشامل بالقواعد اللغوية (الضمائر العائدة + أسماء الإشارة + مؤشرات المتابعة)
  static bool isFollowUpQuery(String q) {
    final trimmed = stripDiacritics(q)
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[؟?!.,،]'), '');
    final words = trimmed.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty || words.length > 9) return false;

    // Tokens that belong to follow-up / intent phrasing rather than a new medical entity
    const followUpNonEntityTokens = {
      'علاجه', 'علاجها', 'اعراضه', 'اعراضها', 'اسبابه', 'اسبابها', 'وقايه', 'وقايته', 'وقايتها',
      'خطير', 'خطيره', 'اعالجه', 'اعالجها', 'اتعامل', 'معه', 'معها', 'جرعته', 'جرعتها',
      'مضاعفاته', 'مضاعفاتها', 'فحوصاته', 'فحوصاتها', 'تشخيصه', 'تشخيصها', 'لتناوله', 'لتناولها',
      'احسن', 'نتايج', 'نتائج', 'بديله', 'بديلها', 'استخدامه', 'استخدامها', 'استعماله', 'استعمالها',
      'تناوله', 'تناولها', 'اضراره', 'اضرارها', 'فوايده', 'فوايدها', 'فوائده', 'فوائدها', 'تاثيره', 'تاثيرها',
      'مكوناته', 'مكوناتها', 'فعاليته', 'فعاليتها', 'مفعوله', 'مفعولها', 'سعره', 'سعرها',
      'خطورته', 'خطورتها', 'مخاطره', 'مخاطرها', 'تخزينه', 'تخزينها', 'حفظه', 'حفظها',
      'هذا', 'هذه', 'ذلك', 'تلك', 'له', 'لها', 'به', 'بها', 'فيه', 'فيها', 'عليه', 'عليها',
      'عنه', 'عنها', 'اليه', 'اليها', 'دوايه', 'دوايها', 'دوائه', 'دوائها', 'مضاعف', 'تشخيص', 'فحوص', 'جرعه',
      'اثار', 'جانبي', 'جانبيه', 'تداخل', 'تفاعلات', 'تفاعل', 'يتعارض', 'دواييه', 'دوايي', 'دوائيه', 'دوائي',
      'طريقه', 'استخدام', 'استعمال', 'يستخدم', 'يوخذ', 'قبل', 'بعد', 'اكل', 'مسموح', 'ممنوع',
      'يستمر', 'يدوم', 'يشفي', 'مكمله', 'يناسب', 'ينفع', 'حامل', 'اطفال', 'بديل',
      'يعالج', 'يشخص', 'عاده', 'ازور', 'اراجع', 'متي', 'طبيب', 'دكتور',
      'وش', 'ايش', 'شو', 'ايه', 'ازاي', 'شنو', 'يضر', 'تضر', 'يوثر', 'توثر', 'اقي', 'نفسي', 'طعام', 'ممنوعه', 'مسموحه', 'مضاعفات', 'حوامل',
      'dangerous', 'diagnosed', 'improve', 'these', 'levels',
      'side', 'effect', 'effects', 'drug', 'interaction', 'interactions', 'any', 'best',
      'time', 'take', 'follow', 'up', 'test', 'tests', 'allowed', 'food', 'foods', 'safe',
      'pregnancy', 'alternative', 'alternatives', 'cure', 'use', 'prevention', 'when',
      'should', 'see', 'long', 'does', 'last', 'them', 'this', 'that',
    };
    final namedEntityTokens = _meaningfulTokens(trimmed)
        .where((t) => !followUpNonEntityTokens.contains(t))
        .toSet();
    // If the user explicitly names a medical entity (e.g., "ما هي أعراض فقر الدم وعلاجه؟" or "فقر الدم وأسبابه"),
    // any pronoun like "علاجه" refers to THAT entity in the same sentence, NOT to the previous turn!
    if (namedEntityTokens.isNotEmpty) {
      return false;
    }

    // 1) Explicit anaphoric follow-ups (always refer to previous topic via pronouns/demonstratives)
    const explicitAnaphoricMarkers = [
      'علاجه', 'علاجها', 'اعراضه', 'اعراضها', 'اسبابه', 'اسبابها',
      'الوقايه منه', 'الوقايه منها', 'كيف اقي نفسي منه', 'كيف اقي نفسي منها',
      'اقي نفسي منه', 'اقي نفسي منها', 'وقايته', 'وقايتها',
      'هل هو خطير', 'هل هي خطيره', 'ماهو علاجه', 'ما هو علاجه',
      'كيف اعالجه', 'كيف اتعامل معه', 'كيف اتعامل معها',
      'جرعته', 'جرعتها', 'مضاعفاته', 'مضاعفاتها', 'فحوصاته', 'فحوصاتها',
      'تشخيصه', 'تشخيصها', 'افضل وقت لتناوله', 'وقت لتناوله',
      'كيف احسن هذه النتايج', 'كيف احسن هذه النتائج', 'ما بديله',
      'its treatment', 'prevent it', 'how to prevent it', 'is it dangerous',
      'how to take it', 'best time to take it', 'improve these levels',
      'how is it diagnosed', 'how long does it last',
    ];
    if (explicitAnaphoricMarkers.any((m) => trimmed.contains(m))) return true;

    // 2) Generic intent-only phrases: ONLY follow-ups when NO new disease/drug entity is named!
    const intentOnlyMarkers = [
      'كيف يعالج', 'كيف يشخص', 'الاثار الجانبيه', 'اثار جانبيه', 'اعراض جانبيه',
      'تداخلات', 'تفاعلات', 'يتعارض', 'طريقه استخدام', 'كيف يستخدم', 'كيف استعمل',
      'كيف يوخذ', 'قبل ام بعد الاكل', 'الاكل المسموح', 'الاكل الممنوع',
      'كم يستمر', 'كم يدوم', 'متي يشفي', 'متي اراجع الطبيب', 'متي ازور الطبيب',
      'ما الفحوصات المكمله', 'الفحوصات المكمله', 'هل يناسب الحامل', 'هل ينفع للحامل',
      'هل يضر الحامل', 'هل يضر الحوامل', 'هل يوثر على الحامل', 'هل له مضاعفات', 'هل لها مضاعفات',
      'هل ينفع للاطفال', 'هل يضر بالاطفال', 'ما البديل',
      'treatment', 'symptoms', 'causes', 'prevention', 'how to prevent',
      'side effects', 'how to treat', 'how to use', 'cure',
      'when to visit a doctor', 'when should i see a doctor', 'drug interactions',
      'any drug interactions', 'best time to take', 'follow-up tests',
      'allowed foods', 'safe in pregnancy', 'alternatives',
    ];
    const genericIntentTokens = {
      'اثار', 'جانبي', 'جانبيه', 'تداخل', 'تفاعلات', 'تفاعل', 'يتعارض', 'دواييه', 'دوايي', 'دوائيه', 'دوائي',
      'طريقه', 'استخدام', 'استعمال', 'يستخدم', 'يوخذ', 'قبل', 'بعد', 'اكل', 'مسموح', 'ممنوع',
      'يستمر', 'يدوم', 'يشفي', 'فحوص', 'مكمله', 'يناسب', 'ينفع', 'حامل', 'اطفال', 'بديل',
      'يعالج', 'يشخص', 'عاده', 'ازور', 'اراجع', 'متي', 'طبيب', 'دكتور',
      'وش', 'ايش', 'شو', 'ايه', 'ازاي', 'شنو', 'يضر', 'تضر', 'يوثر', 'توثر', 'مضاعف', 'مضاعفات', 'حوامل', 'طعام', 'ممنوعه', 'مسموحه',
      'side', 'effect', 'effects', 'drug', 'interaction',
      'interactions', 'any', 'best', 'time', 'take', 'follow', 'up', 'test', 'tests',
      'allowed', 'food', 'foods', 'safe', 'pregnancy', 'alternative', 'alternatives',
      'cure', 'use', 'prevention', 'when', 'should', 'see', 'long', 'does', 'last',
    };
    if (intentOnlyMarkers.any((m) => trimmed.contains(m))) {
      final entityTokens = _meaningfulTokens(trimmed)
          .where((t) => !genericIntentTokens.contains(t))
          .toSet();
      if (entityTokens.isEmpty) return true;
    }

    // Guard: Explicit new-topic introductory questions ("ما هو السكري؟", "ما هي أعراض الربو؟", "What is ...?")
    // must NOT be hijacked as follow-ups to the previous topic when they name a concrete subject.
    final isNewTopicIntro = RegExp(
      r'^(?:ما\s*هو|ما\s*هي|ماهو|ماهي|ايش\s*هو|ايش\s*هي|وش\s*هو|وش\s*هي|what\s+is|what\s+are)\s+',
      caseSensitive: false,
    ).hasMatch(trimmed);
    if (isNewTopicIntro && _meaningfulTokens(trimmed).isNotEmpty) {
      return false;
    }

    // Linguistic Rule 1: Standalone Arabic/English anaphoric pronouns (excluding generic copulas هو/هي/هذا/هذه)
    const standaloneAnaphora = {
      'منه', 'منها', 'له', 'لها', 'معه', 'معها', 'عنه', 'عنها',
      'فيه', 'فيها', 'عليه', 'عليها', 'اليه', 'اليها', 'به', 'بها',
      'ذلك', 'تلك',
      'it', 'its', 'them',
    };
    if (words.any((w) => standaloneAnaphora.contains(w))) return true;

    // Linguistic Rule 2: Arabic noun/verb with attached 3rd-person pronoun suffix (ـه / ـها)
    // e.g. استخدامه، استعماله، تناوله، بديله، فوائده، أضراره، مكوناته، تأثيره، سعره
    const nonPronounEndingHe = {
      'معده', 'كحه', 'سخونه', 'دوخه', 'حكه', 'كتمه', 'قرحه', 'جلطه',
      'حرقه', 'حموضه', 'حساسيه', 'صحه', 'وصفه', 'رعشه', 'غده', 'كليه',
      'ريه', 'رئه', 'بشره', 'ذاكره', 'فتره', 'مره', 'نظره', 'خبره', 'جرعه',
      'طريقه', 'حاله', 'نتيجه', 'فايده', 'فائده', 'مشكله', 'نوبه', 'سكته',
    };
    for (final w in words) {
      if (w.length >= 4 && !nonPronounEndingHe.contains(w)) {
        if (w.endsWith('ها') ||
            (w.endsWith('ه') &&
                (w.startsWith('استخدام') ||
                    w.startsWith('استعمال') ||
                    w.startsWith('تناول') ||
                    w.startsWith('بديل') ||
                    w.startsWith('اضرار') ||
                    w.startsWith('فوايد') || w.startsWith('فوائد') ||
                    w.startsWith('تاثير') ||
                    w.startsWith('مكونات') ||
                    w.startsWith('فعاليت') ||
                    w.startsWith('مفعول') ||
                    w.startsWith('علاج') ||
                    w.startsWith('دواي') || w.startsWith('دوائ') ||
                    w.startsWith('سعر') ||
                    w.startsWith('خطورت') ||
                    w.startsWith('مخاطر') ||
                    w.startsWith('تخزين') ||
                    w.startsWith('حفظ')))) {
          return true;
        }
      }
    }
    return false;
  }

  static Set<String> _meaningfulTokens(String text) {
    const stopWords = {
      'ما', 'ماهو', 'ماهي', 'هو', 'هي', 'في', 'من', 'عن', 'على', 'علي', 'الى', 'إلى', 'الي',
      'هل', 'كيف', 'متى', 'متي', 'لماذا', 'علاج', 'علاجه', 'دواء', 'اعراض', 'أعراض',
      'اسباب', 'أسباب', 'فحص', 'فحوص', 'فحوصات', 'تحليل', 'تحاليل', 'مرض', 'المرض', 'طبي', 'معلومة', 'معلومه', 'اشرح', 'لي',
      'لدي', 'عندي', 'احس', 'أحس', 'اشعر', 'أشعر', 'هناك', 'يوجد', 'مع',
      'أقي', 'اقي', 'نفسي', 'منه', 'منها',
      'أراجع', 'اراجع', 'ازور', 'الطبيب', 'طبيب', 'دكتور', 'الدكتور', 'الوقاية', 'وقايه', 'تجنب', 'افضل', 'أفضل', 'وقت',
      'كم', 'نسبة', 'نسبه', 'معدل', 'قيمة', 'قيمه', 'درجة', 'درجه', 'مستوى', 'مستوي',
      'حد', 'حدود', 'مقدار', 'كمية', 'كميه', 'قراءة', 'قراءه', 'طبيعي', 'طبيعيه',
      'عادي', 'عاديه', 'سليم', 'سليمه', 'جيد', 'جيده', 'نتايج', 'النتايج', 'نتائج', 'النتائج',
      'فايده', 'فائده', 'فوايد', 'فوائد', 'اهميه', 'نقصه', 'نقصها', 'علاجها', 'اعراضه', 'اعراضها', 'اسبابه', 'اسبابها', 'مصادره', 'مصادرها', 'وقايته', 'وقايتها', 'فوايده', 'فوائده', 'benefits', 'benefit', 'importance',
      'what', 'is', 'are', 'the', 'of', 'for', 'how', 'much', 'normal', 'level', 'rate', 'range', 'to', 'treat', 'treatment',
      'symptoms', 'causes', 'about', 'me', 'tell', 'explain', 'and', 'or', 'in',
      'with', 'prevent', 'doctor', 'visit', 'have', 'my', 'it', 'its',
      'side', 'effects', 'effect', 'dosage', 'dose',
      'اسعاف', 'اولي', 'اوليه', 'اثار', 'جانبيه', 'جانبي',
    };
    return SemanticEmbedderService.normalizeText(text)
        .split(RegExp(r'\s+'))
        .map(lightStemArabic)
        .where((w) => w.length >= 2 && !stopWords.contains(w))
        .toSet();
  }

  static const Set<String> _intentOnlyClauseTokens = {
    'اعراض', 'اعراضه', 'اعراضها', 'علاج', 'علاجه', 'علاجها', 'اسباب', 'اسبابه', 'اسبابها',
    'فايده', 'فائده', 'فوايد', 'فوائد', 'فوايده', 'فوائده', 'اهميه', 'اهميته', 'نقص', 'نقصه', 'نقصها',
    'وقايه', 'وقايته', 'وقايتها', 'جرعه', 'جرعته', 'جرعتها', 'مصادر', 'مصادره', 'مصادرها',
    'اضرار', 'اضراره', 'اضرارها', 'مضاعف', 'مضاعفاته', 'مضاعفاتها', 'تشخيص', 'تشخيصه', 'تشخيصها',
    'اثار', 'جانبي', 'جانبيه', 'تداخل', 'تفاعلات', 'بديل', 'بديله', 'طريقه', 'استخدامه', 'استعماله',
    'symptoms', 'causes', 'treatment', 'benefits', 'prevention', 'side', 'effects', 'dosage', 'deficiency',
  };

  static final RegExp _negationClauseRx = RegExp(
    r'(?:^|[\s،,.])(?:لا\s*يوجد|لا\s*توجد|لا\s*اعاني\s+من|لا\s*أعاني\s+من|بدون|بلا|دون|ما\s*عندي|مافي|ما\s*في|ليس\s*لدي|ليس\s*عندي|ليست\s*عندي|مو\s+عندي|عدم\s+وجود|ليست|ليس|مش|مو|غير|no\s+|without\s+|not\s+having\s+|not\s+)\s*([^،,.؟?!\n]{2,35}?)(?=\s+و|[،,.؟?!\n]|$)',
    caseSensitive: false,
  );

  static const Set<String> _bareModifierTokens = {
    'ليس', 'ليست', 'مش', 'مو', 'غير', 'لا', 'بدون', 'بلا', 'ما',
    'حاد', 'حاده', 'مزمن', 'مزمنه', 'خفيف', 'خفيفه', 'شديد', 'شديده',
    'متوسط', 'متوسطه', 'بسيط', 'بسيطه', 'قليل', 'كثير', 'متقطع', 'مستمر',
    'قوي', 'قويه', 'ضعيف', 'مؤقت', 'دائم', 'طفيف', 'عادي',
    'not', 'mild', 'severe', 'acute', 'chronic', 'moderate', 'slight',
  };

  /// كشف العبارات القصيرة التي تحتوي فقط على صفة أو نفي (مثل "ليس حاد" أو "خفيف")
  /// لمنعها من خطف الموضوع النشط نحو سجل غير مرتبط مثل السعال الحاد!
  static bool isBareModifierOnly(String rawQuery) {
    final norm = stripDiacritics(rawQuery)
        .replaceAll(RegExp(r'[؟?!.,،]'), ' ')
        .trim();
    final words = norm.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty || words.length > 4) return false;
    return words.every((w) => _bareModifierTokens.contains(w));
  }

  /// استخراج الكلمات/الأعراض المنفية في السؤال (مثل "لا يوجد حموضة" -> ["حموضه"])
  static List<String> extractNegatedTerms(String rawQuery) {
    final norm = SemanticEmbedderService.normalizeText(rawQuery);
    final negated = <String>[];
    for (final m in _negationClauseRx.allMatches(norm)) {
      final phrase = (m.group(1) ?? '').trim();
      if (phrase.isNotEmpty) {
        negated.add(phrase);
      }
    }
    return negated;
  }

  /// إزالة العبارات المنفية قبل البحث حتى لا ترفع أمراضاً غير موجودة (مثل الارتجاع عند نفي الحموضة)
  static String stripNegatedClauses(String rawQuery) {
    final norm = SemanticEmbedderService.normalizeText(rawQuery);
    final stripped = norm.replaceAll(_negationClauseRx, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    return stripped.isEmpty ? rawQuery : stripped;
  }

  /// هل الجملة عبارة عن توضيح أو تعديل أعراض ضمن محادثة جارية؟ (مثل "لا يوجد حموضة والألم أسفل المعدة")
  static bool isClinicalRefinementQuery(String rawQuery) {
    final norm = SemanticEmbedderService.normalizeText(rawQuery);
    if (extractNegatedTerms(norm).isNotEmpty) return true;
    return RegExp(
      r'^(?:لكن|بس|ايضا|كمان|و?الالم\s+(?:في|اسفل|اعلى|يمين|يسار)|منذ\s+|صار\s*له|معه\s+|يصاحبه|بدات|بدا\s+منذ|actually|but\s+|the\s+pain\s+is|since\s+)',
      caseSensitive: false,
    ).hasMatch(norm);
  }

  static List<String> extractSymptomClauses(String rawQuery) {
    final positiveOnly = stripNegatedClauses(rawQuery);
    final norm = normalizeDialect(positiveOnly);
    final rawParts = norm.split(RegExp(r'(?:\s+مع\s+|\s+و(?=[\u0600-\u06FF])|[،,؛;]|\s+and\s+|\s+with\s+)', caseSensitive: false));
    final clauses = <String>[];
    for (var part in rawParts) {
      part = part
          .replaceAll(RegExp(r'^(هناك|يوجد|لدي|عندي|أعاني من|اعاني من|أشعر بـ?|اشعر بـ?|أحس بـ?|احس بـ?)\s*'), '')
          .trim();
      if (part.length < 2) continue;
      final tokens = _meaningfulTokens(part);
      if (tokens.isEmpty) continue;
      // Do not treat an intent-only tail clause (e.g. "وأعراض نقصه" or "وعلاجه") as a separate disease/symptom!
      final nonIntent = tokens.where((t) => !_intentOnlyClauseTokens.contains(t)).toList();
      if (nonIntent.isEmpty) continue;
      clauses.add(part);
    }
    return clauses;
  }

  Future<HybridSearchResult> searchMultiSymptom(
    String query, {
    String? conversationTopic,
    List<String> sessionNegatedTerms = const [],
  }) async {
    final sw = Stopwatch()..start();
    final allNegated = <String>{
      ...extractNegatedTerms(query),
      ...sessionNegatedTerms,
    }.toList();
    final positiveQuery = stripNegatedClauses(query);

    final bareModifier = isBareModifierOnly(query);
    if (bareModifier && conversationTopic != null && conversationTopic.trim().isNotEmpty) {
      final topicNorm = stripDiacritics(conversationTopic);
      // If user says "ليس حاد" while discussing diarrhea/cholera, route to general diarrhea instead of jumping to cough!
      final anchoredTopic = topicNorm.contains('كوليرا') || topicNorm.contains('اسهال')
          ? 'الإسهال'
          : conversationTopic;
      return search(
        anchoredTopic,
        topK: 1,
        conversationTopic: anchoredTopic,
        negatedTerms: allNegated,
      );
    }

    final isFollowUp = conversationTopic != null &&
        conversationTopic.trim().isNotEmpty &&
        (isFollowUpQuery(query) ||
            MedicalQueryRelevanceGuard.isFollowUpToPreviousTopic(
              query: query,
              previousTopic: conversationTopic,
            )) &&
        !isClinicalRefinementQuery(query) &&
        MedicalQueryRelevanceGuard.isFollowUpToPreviousTopic(
          query: query,
          previousTopic: conversationTopic,
        );

    if (isFollowUp) {
      return search(
        positiveQuery,
        topK: 1,
        conversationTopic: conversationTopic,
        negatedTerms: allNegated,
      );
    }

    final clauses = extractSymptomClauses(positiveQuery);
    if (clauses.length <= 1) {
      final res = await search(
        positiveQuery,
        topK: 2,
        conversationTopic: conversationTopic,
        negatedTerms: allNegated,
      );
      if (res.chunks.isNotEmpty) {
        final top = res.chunks.first;
        return HybridSearchResult(
          chunks: [top],
          retrievalLatencyMs: res.retrievalLatencyMs,
          isHighConfidence: res.isHighConfidence,
        );
      }
      return res;
    }

    // Parallel clause retrieval for 2x+ faster multi-symptom lookup
    final activeClauses = clauses.take(3).toList();
    final clauseResults = await Future.wait(
      activeClauses.map((c) => search(c, topK: 1, negatedTerms: allNegated)),
    );

    final seenIds = <String>{};
    final combined = <RetrievedMedicalChunk>[];
    for (final res in clauseResults) {
      if (res.chunks.isNotEmpty) {
        final top = res.chunks.first;
        if ((top.vectorSimilarity >= 0.25 || top.rrfScore >= 0.020) &&
            seenIds.add(top.id)) {
          combined.add(top);
        }
      }
    }

    // Fallback ONLY if clauses yielded nothing — never force-fill unrelated 2nd/3rd diseases!
    if (combined.isEmpty) {
      final fullRes = await search(positiveQuery, topK: 1, negatedTerms: allNegated);
      combined.addAll(fullRes.chunks);
    }

    sw.stop();
    lastLatencyMs = sw.elapsedMilliseconds;
    totalSearches++;
    totalLatencyMs += lastLatencyMs;
    final top2 = combined.take(2).toList();
    return HybridSearchResult(
      chunks: top2,
      retrievalLatencyMs: sw.elapsedMilliseconds,
      isHighConfidence: top2.isNotEmpty,
    );
  }

  Future<HybridSearchResult> search(
    String query, {
    int topK = 3,
    String? conversationTopic,
    List<String> negatedTerms = const [],
  }) async {
    final sw = Stopwatch()..start();
    await SemanticEmbedderService.instance.initialize();
    final cached = await _getEmbeddingsCache();

    final isFollowUp = conversationTopic != null &&
        conversationTopic.trim().isNotEmpty &&
        isFollowUpQuery(query) &&
        MedicalQueryRelevanceGuard.isFollowUpToPreviousTopic(
          query: query,
          previousTopic: conversationTopic,
        );

    final String rawEffective = isFollowUp
        ? normalizeDialect(conversationTopic.trim())
        : normalizeDialect(query.trim());

    final bool canUseTier2Cache = !isFollowUp && negatedTerms.isEmpty;
    final String tier2Key = '${rawEffective}__k${topK}__r${enableReranker ? 1 : 0}';
    if (canUseTier2Cache && _searchResultCache.containsKey(tier2Key)) {
      searchCacheHits++;
      final cachedHit = _searchResultCache.remove(tier2Key)!;
      _searchResultCache[tier2Key] = cachedHit;
      sw.stop();
      lastLatencyMs = sw.elapsedMilliseconds;
      totalSearches++;
      totalLatencyMs += lastLatencyMs;
      return cachedHit;
    }

    // Pass 1: Search with the user's exact query FIRST (no speculative fuzzy mutation!)
    final effectiveNegated = <String>{
      ...extractNegatedTerms(query),
      ...negatedTerms,
    }.toList();
    final pass1 = await _executeSearchPass(
      rawEffective,
      cached: cached,
      topK: topK,
      isFollowUp: isFollowUp,
      negatedTerms: effectiveNegated,
    );

    if (pass1.isHighConfidence) {
      List<RetrievedMedicalChunk> finalChunks = pass1.chunks;
      if (enableReranker && finalChunks.length > 1) {
        final rSw = Stopwatch()..start();
        finalChunks = rerankChunks(query, finalChunks);
        rSw.stop();
        lastRerankLatencyMs = rSw.elapsedMilliseconds;
      }
      // Topic-Constrained Relevance Guard (v2.4.0): reject cross-topic mismatches
      final guardEval = MedicalQueryRelevanceGuard.evaluate(
        query: isFollowUp ? rawEffective : query,
        candidateChunks: finalChunks,
        previousTopic: conversationTopic,
      );
      if (guardEval.approvedChunks.isNotEmpty) {
        finalChunks = guardEval.approvedChunks;
        sw.stop();
        lastLatencyMs = sw.elapsedMilliseconds;
        totalSearches++;
        totalLatencyMs += lastLatencyMs;
        final res = HybridSearchResult(
          chunks: finalChunks,
          retrievalLatencyMs: sw.elapsedMilliseconds,
          isHighConfidence: true,
          rejectedChunks: guardEval.rejectedChunks,
        );
        if (canUseTier2Cache) {
          if (_searchResultCache.length >= _maxSearchCacheSize) {
            _searchResultCache.remove(_searchResultCache.keys.first);
          }
          _searchResultCache[tier2Key] = res;
        }
        return res;
      }
      // If Pass 1 returned ONLY cross-topic mismatched chunks, do NOT pass them!
      // Fall through to Pass 2/3 or return InsufficientRelevantEvidence.
    }

    // Pass 2: Safe Fallback Fuzzy Correction ONLY when Pass 1 found no confident match
    final fuzzyQuery = _fuzzyCorrectQuery(rawEffective);
    if (fuzzyQuery != rawEffective) {
      final pass2 = await _executeSearchPass(
        fuzzyQuery,
        cached: cached,
        topK: topK,
        isFollowUp: isFollowUp,
        negatedTerms: effectiveNegated,
      );
      if (pass2.isHighConfidence) {
        final guard2 = MedicalQueryRelevanceGuard.evaluate(
          query: isFollowUp ? rawEffective : query,
          candidateChunks: pass2.chunks,
          previousTopic: conversationTopic,
        );
        if (guard2.approvedChunks.isNotEmpty) {
          sw.stop();
          lastLatencyMs = sw.elapsedMilliseconds;
          totalSearches++;
          totalLatencyMs += lastLatencyMs;
          return HybridSearchResult(
            chunks: guard2.approvedChunks,
            retrievalLatencyMs: sw.elapsedMilliseconds,
            isHighConfidence: true,
            rejectedChunks: guard2.rejectedChunks,
          );
        }
      }
    }

    // Pass 3: MedicalDictionary synonym & phonetic expansion fallback (topic-constrained)
    final dictExpanded = MedicalDictionary.expandQueryForSearch(rawEffective);
    if (dictExpanded != rawEffective) {
      final pass3 = await _executeSearchPass(
        dictExpanded,
        cached: cached,
        topK: topK,
        isFollowUp: isFollowUp,
        negatedTerms: effectiveNegated,
      );
      if (pass3.isHighConfidence) {
        final reranked = (enableReranker && pass3.chunks.length > 1)
            ? rerankChunks(query, pass3.chunks)
            : pass3.chunks;
        final guard3 = MedicalQueryRelevanceGuard.evaluate(
          query: isFollowUp ? rawEffective : query,
          candidateChunks: reranked,
          previousTopic: conversationTopic,
        );
        if (guard3.approvedChunks.isNotEmpty) {
          sw.stop();
          lastLatencyMs = sw.elapsedMilliseconds;
          totalSearches++;
          totalLatencyMs += lastLatencyMs;
          return HybridSearchResult(
            chunks: guard3.approvedChunks,
            retrievalLatencyMs: sw.elapsedMilliseconds,
            isHighConfidence: true,
            rejectedChunks: guard3.rejectedChunks,
          );
        }
      }
    }

    sw.stop();
    lastLatencyMs = sw.elapsedMilliseconds;
    totalSearches++;
    totalLatencyMs += lastLatencyMs;
    return HybridSearchResult(
      chunks: const [],
      retrievalLatencyMs: sw.elapsedMilliseconds,
      isHighConfidence: false,
      insufficientRelevantEvidence: true,
    );
  }

  /// استخراج المحدّد الطبي الدقيق (نوع الفيتامين / نوع التهاب الكبد / نوع السكري)
  /// يمنع مطابقة فيتامين A مع فيتامين D، أو التهاب الكبد A مع B، أو السكري النوع 1 مع 2!
  static ({String family, String code})? extractMedicalQualifier(String text) =>
      _extractMedicalQualifier(text);

  static ({String family, String code})? _extractMedicalQualifier(String text) {
    final t = ArabicNormalizer.normalize(text);
    const endB = r'(?=$|\s|[؟?،,.:;!\)\]])';
    final found = <({String family, String code})>[];

    // 1. Vitamin family
    if (t.contains('فيتامين') || t.contains('vitamin') || t.contains('فوليك') || t.contains('folic')) {
      if (RegExp('(?:فيتامين|vitamin)\\s*(?:b\\s*-?\\s*12|ب\\s*-?\\s*12|12)$endB').hasMatch(t)) {
        found.add((family: 'vitamin', code: 'b12'));
      }
      if (RegExp('(?:فيتامين|vitamin)\\s*(?:b\\s*-?\\s*9|ب\\s*-?\\s*9)|فوليك|folic').hasMatch(t)) {
        found.add((family: 'vitamin', code: 'b9'));
      }
      if (RegExp('(?:فيتامين|vitamin)\\s*(?:b\\s*-?\\s*6|ب\\s*-?\\s*6)$endB').hasMatch(t)) {
        found.add((family: 'vitamin', code: 'b6'));
      }
      if (RegExp('(?:فيتامين|vitamin)\\s*(?:b\\s*-?\\s*1|ب\\s*-?\\s*1)$endB').hasMatch(t)) {
        found.add((family: 'vitamin', code: 'b1'));
      }
      if (RegExp('(?:فيتامين|vitamin)\\s*(?:b\\s*-?\\s*2|ب\\s*-?\\s*2)$endB').hasMatch(t)) {
        found.add((family: 'vitamin', code: 'b2'));
      }
      if (RegExp('(?:فيتامين|vitamin)\\s*(?:b\\s*-?\\s*3|ب\\s*-?\\s*3)$endB').hasMatch(t)) {
        found.add((family: 'vitamin', code: 'b3'));
      }
      if (RegExp('(?:فيتامين|vitamin)\\s*(?:a|ا)$endB').hasMatch(t)) {
        found.add((family: 'vitamin', code: 'a'));
      }
      if (RegExp('(?:فيتامين|vitamin)\\s*(?:c|ج|سي)$endB').hasMatch(t)) {
        found.add((family: 'vitamin', code: 'c'));
      }
      if (RegExp('(?:فيتامين|vitamin)\\s*(?:d\\s*3?|د\\s*3?|دي)$endB').hasMatch(t)) {
        found.add((family: 'vitamin', code: 'd'));
      }
      if (RegExp('(?:فيتامين|vitamin)\\s*(?:e|ه|اي)$endB').hasMatch(t)) {
        found.add((family: 'vitamin', code: 'e'));
      }
      if (RegExp('(?:فيتامين|vitamin)\\s*(?:k|ك|كي)$endB').hasMatch(t)) {
        found.add((family: 'vitamin', code: 'k'));
      }
    }
    // 2. Hepatitis family
    if (t.contains('كبد') || t.contains('hepatitis')) {
      if (RegExp('(?:الكبد|كبد|فيروسي|hepatitis)\\s*(?:a|ا)$endB').hasMatch(t)) {
        found.add((family: 'hepatitis', code: 'a'));
      }
      if (RegExp('(?:الكبد|كبد|فيروسي|hepatitis)\\s*(?:b|ب|بي)$endB').hasMatch(t)) {
        found.add((family: 'hepatitis', code: 'b'));
      }
      if (RegExp('(?:الكبد|كبد|فيروسي|hepatitis)\\s*(?:c|ج|سي)$endB').hasMatch(t)) {
        found.add((family: 'hepatitis', code: 'c'));
      }
    }
    // 3. Diabetes Type 1 vs Type 2
    if (t.contains('سكري') || t.contains('diabetes')) {
      if (RegExp(r'(النوع\s*الاول|النوع\s*1|نوع\s*1|type\s*1)').hasMatch(t)) {
        found.add((family: 'diabetes_type', code: '1'));
      }
      if (RegExp(r'(النوع\s*الثاني|النوع\s*2|نوع\s*2|type\s*2)').hasMatch(t)) {
        found.add((family: 'diabetes_type', code: '2'));
      }
    }
    // If query compares 2+ qualifiers (e.g. "الفرق بين السكري النوع 1 والنوع 2"), don't lock to 1!
    if (found.length == 1) return found.first;
    return null;
  }

  Future<HybridSearchResult> _executeSearchPass(
    String effectiveQuery, {
    required List<_CachedEmbedding> cached,
    required int topK,
    required bool isFollowUp,
    List<String> negatedTerms = const [],
  }) async {
    final normalized = ArabicNormalizer.normalizeForSearch(effectiveQuery);
    if (normalized.isEmpty) {
      return const HybridSearchResult(
        chunks: [],
        retrievalLatencyMs: 0,
        isHighConfidence: false,
      );
    }

    final queryStemTokens = _meaningfulTokens(effectiveQuery);
    final normArQuery = stripDiacritics(effectiveQuery).toLowerCase();
    final queryQualifier = _extractMedicalQualifier(effectiveQuery);
    final asksNormalRange = RegExp(r'(نسبه|معدل|طبيعي|قراءه|مستوي|حدود|كم|normal|range|level|chart)')
        .hasMatch(normArQuery);

    // Stage 1A: Lexical Search via Smart Stemmed SQLite FTS5
    final ftsRows = await MediqDatabase.instance.searchFts5(normalized, limit: 14);
    final ftsRankById = <String, int>{};
    for (int i = 0; i < ftsRows.length; i++) {
      final id = ftsRows[i]['id']?.toString() ?? '';
      if (id.isNotEmpty) ftsRankById[id] = i + 1;
    }

    // Stage 1B: Pre-normalized 384d Dense Semantic Vector Search (~1ms dot product)
    final queryUnitVec = _toUnitVector(SemanticEmbedderService.instance.embed(effectiveQuery));

    final scoredVec = <({_CachedEmbedding item, double sim})>[];
    final cachedById = <String, _CachedEmbedding>{};
    final flat = _flatVectors;
    final dim = _vecDim;
    final useFlat = flat != null && flat.length == cached.length * dim && queryUnitVec.length == dim;
    for (int idx = 0; idx < cached.length; idx++) {
      final item = cached[idx];
      cachedById[item.id] = item;
      double sim = 0.0;
      if (useFlat) {
        final offset = idx * dim;
        for (int k = 0; k < dim; k++) {
          sim += queryUnitVec[k] * flat[offset + k];
        }
      } else {
        sim = _fastDot(queryUnitVec, item.unitVec);
      }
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

    // Stage 2: Weighted RRF Fusion + Stage 3: Strict Title/Keyword Clinical Re-Ranker
    final candidateIds = <String>{
      ...ftsRankById.keys,
      ...scoredVec.take(12).map((e) => e.item.id),
    };
    // Critical Fix: when query specifies a 1-letter or exact medical qualifier (e.g. "فيتامين D", "التهاب الكبد ب"),
    // FTS5/Embedder drop 1-char tokens, so inject ALL cached records matching that exact qualifier directly!
    if (!isFollowUp && queryQualifier != null) {
      for (final item in cached) {
        final cq = _extractMedicalQualifier('${item.meta['title'] ?? ''} ${item.meta['english_term'] ?? ''}');
        if (cq != null && cq.family == queryQualifier.family && cq.code == queryQualifier.code) {
          candidateIds.add(item.id);
        }
      }
    }

    final fused = <RetrievedMedicalChunk>[];
    final titleHitById = <String, bool>{};

    for (final id in candidateIds) {
      final fRank = ftsRankById[id];
      final vRank = vecRankById[id];
      final vSim = vecSimById[id] ?? 0.0;
      final m = metaById[id]!;
      final cItem = cachedById[id];

      final titleStemmed = cItem?.stemmedTitleTokens ??
          '${m['title'] ?? ''} ${m['english_term'] ?? ''} ${m['keywords'] ?? ''}'
              .split(RegExp(r'[\s،,()\-/]+'))
              .map(lightStemArabic)
              .where((t) => t.length >= 2)
              .toSet();

      // Strict stemmed token match against title/english_term/keywords (no noisy 3-char substring matches!)
      int hitCount = 0;
      for (final tok in queryStemTokens) {
        final matched = titleStemmed.any((t) =>
            t == tok ||
            (tok.length >= 4 && (t.startsWith(tok) || tok.startsWith(t))));
        if (matched) hitCount++;
      }
      final coverage = queryStemTokens.isEmpty ? 0.0 : hitCount / queryStemTokens.length;
      final titleHit = hitCount > 0;
      titleHitById[id] = titleHit;

      // Strict Medical Qualifier Guard: when user specifies an exact vitamin/hepatitis/diabetes type
      // (e.g. "فيتامين D" or "فيتامين A"), ONLY records matching that exact family & code are allowed.
      bool exactQualifierMatch = false;
      if (!isFollowUp && queryQualifier != null) {
        final candQual = _extractMedicalQualifier('${m['title'] ?? ''} ${m['english_term'] ?? ''}');
        if (candQual == null ||
            candQual.family != queryQualifier.family ||
            candQual.code != queryQualifier.code) {
          continue;
        }
        exactQualifierMatch = true;
        titleHitById[id] = true;
      }

      final effectiveTitleHit = titleHit || exactQualifierMatch;

      // Broad-word false-match guard: prevent "قمل الرأس" from hijacking "إصابات الرأس" via single generic word
      const genericBodyWords = {
        'راس', 'بطن', 'صدر', 'دم', 'جلد', 'عين', 'اذن', 'ظهر', 'يد', 'قدم', 'ساق',
        'شعر', 'فم', 'طفل', 'اطفال', 'حامل', 'نقص', 'التهاب', 'الم', 'وجع', 'حرق', 'حروق',
      };
      if (!isFollowUp && !exactQualifierMatch && queryStemTokens.length >= 2 && hitCount == 1 && vSim < 0.45) {
        final matchedTokens = queryStemTokens.where((tok) =>
            titleStemmed.any((t) => t == tok || (tok.length >= 4 && (t.startsWith(tok) || tok.startsWith(t)))));
        if (matchedTokens.isNotEmpty && matchedTokens.every((t) => genericBodyWords.contains(t))) {
          continue;
        }
      }

      // Specialty Guard: never surface UTI or Kidney Stones unless user explicitly mentions urinary/renal cues!
      final qNormAll = SemanticEmbedderService.normalizeText(effectiveQuery);
      final hasUrinaryCue = RegExp(r'(بول|تبول|مثان|كلى|كلي|كلو|خاصر|جنب|حرقان\s*بول|حرقه\s*(?:في\s*)?(?:ال)?بول|تقطيع|uti|urin|bladder|kidney|flank)').hasMatch(qNormAll);
      if (!isFollowUp && (id == 'dis_uti' || id == 'dis_kidney_stones') && !hasUrinaryCue) {
        continue;
      }

      // General Negation Exclusion: exclude records whose core symptom was explicitly negated by the user
      if (!isFollowUp && negatedTerms.isNotEmpty) {
        final negJoined = negatedTerms.join(' ');
        final negAcid = RegExp(r'(حموض|ارتجاع|حرقان|reflux|acid|heartburn)').hasMatch(negJoined);
        final negUrine = RegExp(r'(بول|تبول|حرقه\s*بول|urin)').hasMatch(negJoined);
        if (negAcid && id == 'dis_gastritis_gerd') {
          continue;
        }
        if (negUrine && id == 'dis_uti') {
          continue;
        }
        final titleNorm = SemanticEmbedderService.normalizeText('${m['title'] ?? ''}');
        final directTitleNegated = negatedTerms.any((nt) => nt.length >= 4 && titleNorm.contains(nt));
        if (directTitleNegated) {
          continue;
        }
      }

      // Zero-Wrong-Topic Gate: reject records that don't match ANY core token in title/keywords
      // unless semantic vector similarity is very strong (>= 0.52)
      if (!isFollowUp && queryStemTokens.isNotEmpty && !effectiveTitleHit && vSim < 0.52) {
        continue;
      }

      double score = 0.0;
      if (fRank != null) score += _weightFts / (_rrfK + fRank);
      if (vRank != null && vSim > 0.08) score += _weightVec / (_rrfK + vRank);

      final category = m['category']?.toString() ?? '';
      final qLower = normArQuery;

      // Direct Title vs Keywords distinction: matching the actual title/english_term
      // always beats an incidental mention in another record's keywords!
      final pureTitleStems = cItem?.pureTitleStems ??
          '${m['title'] ?? ''} ${m['english_term'] ?? ''}'
              .split(RegExp(r'[\s،,()\-/]+'))
              .map(lightStemArabic)
              .where((t) => t.length >= 2)
              .toSet();
      int pureTitleHits = 0;
      for (final tok in queryStemTokens) {
        if (pureTitleStems.any((t) => t == tok || (tok.length >= 4 && (t.startsWith(tok) || tok.startsWith(t))))) {
          pureTitleHits++;
        }
      }
      final pureTitleCov = queryStemTokens.isEmpty ? 0.0 : pureTitleHits / queryStemTokens.length;

      // Smart Clinical Routing: general stomach/abdominal cramps or lower stomach pain WITHOUT acidity -> prefer Abdominal Pain / IBS over GERD
      final hasAcidityMention = RegExp(r'(حموض|ارتجاع|حرقان|طعم\s*حامض|reflux|gerd|heartburn)').hasMatch(qLower);
      final isGeneralBellyCramp = RegExp(r'(مغص|اسفل\s*(?:ال)?معد|اسفل\s*(?:ال)?بطن|الم\s*(?:في\s*)?(?:ال)?بطن|بطني|abdominal|cramp)').hasMatch(qLower);
      if (!isFollowUp && isGeneralBellyCramp && !hasAcidityMention) {
        if (id == 'sym_abdominal_pain') score += 0.028;
        if (id == 'dis_ibs') score += 0.014;
        if (id == 'dis_gastritis_gerd') score -= 0.018;
      }

      // Strong Title & Keyword Precision Boost
      if (titleHit) score += 0.022 + (0.026 * coverage);
      if (pureTitleHits > 0) score += 0.020 + (0.018 * pureTitleCov);
      if (vSim >= 0.45) score += 0.008;
      if (queryQualifier != null) {
        final candQual = _extractMedicalQualifier('${m['title'] ?? ''} ${m['english_term'] ?? ''}');
        if (candQual != null &&
            candQual.family == queryQualifier.family &&
            candQual.code == queryQualifier.code) {
          score += 0.045;
        }
      }

      // Normal-Range / Reference Chart Boost (e.g. "نسبة الضغط الطبيعي", "كم السكر الطبيعي", "النبض الطبيعي")
      if (asksNormalRange && titleHit && (id.startsWith('lab_') || id == 'term_vital_signs' || category == 'الفحوصات')) {
        score += 0.032;
      }
      if (id == 'lab_blood_pressure_chart' && asksNormalRange && (normArQuery.contains('ضغط') || normArQuery.contains('pressure'))) {
        score += 0.045;
      }

      // Mild symptom tie-breaker ONLY when title tokens genuinely cover the query (>= 50%)
      if (category == 'الأعراض' && titleHit && coverage >= 0.5) {
        score += 0.010;
      }
      // Profile-Aware Clinical Boost (mild, non-intrusive)
      final prof = HealthProfileService.instance.current;
      if (titleHit && prof.isPregnant && (id.contains('pregnan') || id.contains('gestational'))) {
        score += 0.008;
      }

      // Direct canonical anchors ONLY when user explicitly mentions that symptom
      if (id == 'sym_fever' && (qLower.contains('حمي') || qLower.contains('حراره') || qLower.contains('سخون') || qLower.contains('fever'))) {
        score += 0.035;
      }
      // General Headache Hub routing: "عندي صداع" -> sym_headache instead of jumping directly to dis_migraine
      final hasHeadacheWord = qLower.contains('صداع') || qLower.contains('headache');
      final hasMigraineCue = qLower.contains('نصفي') || qLower.contains('شقيقه') || qLower.contains('migraine') || qLower.contains('هاله') || qLower.contains('جانب واحد');
      if (!isFollowUp && hasHeadacheWord && !hasMigraineCue) {
        if (id == 'sym_headache') score += 0.042;
        if (id == 'dis_migraine') score -= 0.016;
      }
      // General Diarrhea Hub routing: "إسهال" without cholera cues -> sym_diarrhea_general instead of dis_cholera
      final hasDiarrheaWord = qLower.contains('اسهال') || qLower.contains('diarrhea');
      final hasCholeraCue = qLower.contains('كوليرا') || qLower.contains('cholera') || qLower.contains('ماء الارز');
      if (!isFollowUp && hasDiarrheaWord && !hasCholeraCue) {
        if (id == 'sym_diarrhea_general') score += 0.042;
        if (id == 'dis_cholera_diarrhea') score -= 0.022;
      }
      // General Back Pain routing: "وجع في ظهري" / "ألم الظهر"
      if (!isFollowUp && (qLower.contains('ظهر') || qLower.contains('back pain'))) {
        if (id == 'sym_back_pain_general') score += 0.036;
        if (id == 'dis_back_pain_disc') score += 0.018;
      }
      if ((id == 'sym_chest_pain' || id == 'sym_chest_pain_diff') &&
          (qLower.contains('صدر') || qLower.contains('chest'))) {
        score += 0.035;
      }
      if (id == 'dis_flu_covid' &&
          (qLower.contains('زكام') || qLower.contains('برد') || qLower.contains('انفلونزا') || qLower.contains('flu'))) {
        score += 0.035;
      }
      if (id == 'dis_diabetes_t2' &&
          (qLower.contains('سكري') || qLower.contains('diabetes')) &&
          !qLower.contains('حمل') && !qLower.contains('gestational') &&
          !qLower.contains('الاول') && !qLower.contains('type 1')) {
        score += 0.032;
      }
      if (id == 'dis_asthma' &&
          (qLower.contains('ربو') || qLower.contains('asthma')) &&
          !qLower.contains('بخاخ') && !qLower.contains('فنتولين') && !qLower.contains('inhaler')) {
        score += 0.030;
      }
      if (id == 'lab_cbc' && qLower.contains('cbc')) {
        score += 0.035;
      }

      // Prevent specific infectious/GI diseases from hijacking unrelated bare-symptom queries
      if (id == 'dis_typhoid' && !qLower.contains('تيفود') && !qLower.contains('تيفوييد') && !qLower.contains('typhoid') && !qLower.contains('سالمونيلا')) {
        score -= 0.028;
      }
      if (id == 'dis_dengue' && !qLower.contains('ضنك') && !qLower.contains('dengue') && !qLower.contains('مفاصل') && !qLower.contains('طفح')) {
        score -= 0.022;
      }
      if (id == 'dis_malaria' && !qLower.contains('ملاريا') && !qLower.contains('malaria') && !qLower.contains('قشعريره')) {
        score -= 0.022;
      }
      if ((id == 'dis_gastritis_gerd' || id == 'dis_peptic_ulcer') &&
          !qLower.contains('معده') && !qLower.contains('حرقان') &&
          !qLower.contains('ارتجاع') && !qLower.contains('حموضه') && !qLower.contains('قرحه') &&
          !qLower.contains('gerd') && !qLower.contains('ulcer')) {
        score -= 0.026;
      }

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
    final topHasTitleHit = topChunks.isNotEmpty && (titleHitById[topChunks.first.id] == true);
    final highConf = topChunks.isNotEmpty &&
        (topHasTitleHit || topChunks.first.vectorSimilarity >= 0.52);

    return HybridSearchResult(
      chunks: topChunks,
      retrievalLatencyMs: 0,
      isHighConfidence: highConf,
    );
  }

  /// اقتراح أقرب 2-3 مواضيع في قاعدة المعرفة عند فشل التطابق المباشر ("هل تقصد...؟")
  Future<List<RetrievedMedicalChunk>> suggestClosestTopics(String query, {int limit = 3}) async {
    await SemanticEmbedderService.instance.initialize();
    final cached = await _getEmbeddingsCache();
    if (cached.isEmpty) return const [];
    final eff = normalizeDialect(query.trim());
    final qVec = _toUnitVector(SemanticEmbedderService.instance.embed(eff));
    final scored = <({_CachedEmbedding item, double sim})>[];
    for (final item in cached) {
      final sim = _fastDot(qVec, item.unitVec);
      if (sim >= 0.14) scored.add((item: item, sim: sim));
    }
    scored.sort((a, b) => b.sim.compareTo(a.sim));
    return scored.take(limit).map((s) {
      final m = s.item.meta;
      return RetrievedMedicalChunk(
        id: s.item.id,
        category: m['category']?.toString() ?? 'طب عام',
        title: m['title']?.toString() ?? '',
        englishTerm: m['english_term']?.toString() ?? '',
        content: m['content']?.toString() ?? '',
        redFlags: m['red_flags']?.toString() ?? '',
        sourceName: m['source_name']?.toString() ?? 'المراجع الطبية المعتمدة',
        sourceDoc: m['source_doc']?.toString() ?? '',
        rrfScore: s.sim,
        vectorSimilarity: s.sim,
        matchedLexical: false,
      );
    }).toList();
  }

  /// توليد استعلامات متعددة المسارات (Multi-Query Retrieval — MEDIQ AI v2.2)
  /// يوسّع البحث بالمصطلح الأصلي + المرادفات + الاختصار + المصطلح الإنجليزي دون تغيير معنى السؤال.
  static List<String> generateMultiQueries(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final variants = <String>[trimmed];
    final seen = <String>{ArabicNormalizer.normalizeForSearch(trimmed)};

    void addVariant(String candidate) {
      final norm = ArabicNormalizer.normalizeForSearch(candidate);
      if (norm.isNotEmpty && seen.add(norm)) {
        variants.add(candidate.trim());
      }
    }

    final expandedAcronyms = ArabicNormalizer.expandMedicalAcronyms(trimmed);
    addVariant(expandedAcronyms);

    final dictEntries = MedicalDictionary.matchEntries(trimmed);
    for (final e in dictEntries.take(2)) {
      addVariant(e.canonicalAr);
      addVariant(e.canonicalEn);
      if (trimmed.contains('أسباب') || trimmed.contains('اسباب') || trimmed.toLowerCase().contains('cause')) {
        addVariant('أسباب ${e.canonicalAr}');
      }
    }
    return variants;
  }

  /// بحث متعدد الاستعلامات مع دمج النتائج وإزالة التكرار وإعادة الترتيب السريري
  Future<HybridSearchResult> searchMultiQuery(
    String query, {
    int topK = 5,
    String? conversationTopic,
  }) async {
    final sw = Stopwatch()..start();
    final queries = generateMultiQueries(query);
    if (queries.length <= 1) {
      return search(query, topK: topK, conversationTopic: conversationTopic);
    }

    final byId = <String, RetrievedMedicalChunk>{};
    for (final q in queries.take(4)) {
      final res = await search(q, topK: topK, conversationTopic: conversationTopic);
      for (final c in res.chunks) {
        final existing = byId[c.id];
        if (existing == null || c.rrfScore > existing.rrfScore) {
          byId[c.id] = c;
        }
      }
    }

    var merged = byId.values.toList()
      ..sort((a, b) => b.rrfScore.compareTo(a.rrfScore));
    if (enableReranker && merged.length > 1) {
      merged = rerankChunks(query, merged);
    }
    final top = merged.take(topK).toList();
    sw.stop();
    MediqPerformanceMonitor.instance.recordRetrieval(
      retrievalMs: sw.elapsedMilliseconds,
      rerankMs: lastRerankLatencyMs,
      cacheHit: false,
    );
    return HybridSearchResult(
      chunks: top,
      retrievalLatencyMs: sw.elapsedMilliseconds,
      isHighConfidence: top.isNotEmpty,
    );
  }

}
