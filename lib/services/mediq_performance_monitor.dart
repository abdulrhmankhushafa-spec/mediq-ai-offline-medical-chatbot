import 'dart:io';

/// نظام مراقبة الأداء والاستقرار الشامل (MediqPerformanceMonitor — MEDIQ AI v2.2)
/// يقيس بصورة مستمرة: زمن تحميل النموذج، TTFT، سرعة التوليد، زمن البحث، زمن Reranking،
/// معدل نجاح التخزين المؤقت (Cache Hit Rate)، عدد الجولات، والذاكرة التقديرية، والأخطاء.
class MediqPerformanceMonitor {
  MediqPerformanceMonitor._();
  static final MediqPerformanceMonitor instance = MediqPerformanceMonitor._();

  int appStartupTimeMs = 0;
  int lastModelLoadTimeMs = 0;
  double storageFootprintMb = 0.0;
  final List<int> _ocrSamplesMs = [];
  int sessionTurnCount = 0;
  int cacheHits = 0;
  int cacheMisses = 0;
  int errorCount = 0;
  double peakMemoryEstimateMb = 0.0;

  static const int _maxWindow = 100;
  final List<int> _ttftSamplesMs = [];
  final List<double> _tokPerSecSamples = [];
  final List<int> _retrievalSamplesMs = [];
  final List<int> _rerankSamplesMs = [];

  void reset() {
    lastModelLoadTimeMs = 0;
    sessionTurnCount = 0;
    cacheHits = 0;
    cacheMisses = 0;
    errorCount = 0;
    peakMemoryEstimateMb = 0.0;
    _ttftSamplesMs.clear();
    _tokPerSecSamples.clear();
    _retrievalSamplesMs.clear();
    _rerankSamplesMs.clear();
    _ocrSamplesMs.clear();
    appStartupTimeMs = 0;
    storageFootprintMb = 0.0;
  }

  void _pushBounded<T>(List<T> list, T val) {
    if (list.length >= _maxWindow) list.removeAt(0);
    list.add(val);
  }

  void recordModelLoad(int ms) {
    lastModelLoadTimeMs = ms;
    _sampleCurrentRss();
  }

  void recordRetrieval({required int retrievalMs, int rerankMs = 0, bool cacheHit = false}) {
    sessionTurnCount++;
    _pushBounded(_retrievalSamplesMs, retrievalMs);
    if (rerankMs > 0) _pushBounded(_rerankSamplesMs, rerankMs);
    if (cacheHit) {
      cacheHits++;
    } else {
      cacheMisses++;
    }
    _sampleCurrentRss();
  }

  void recordGeneration({required int ttftMs, required double tokensPerSecond}) {
    if (ttftMs > 0) _pushBounded(_ttftSamplesMs, ttftMs);
    if (tokensPerSecond > 0) _pushBounded(_tokPerSecSamples, tokensPerSecond);
    _sampleCurrentRss();
  }

  void recordAppStartup(int ms) {
    appStartupTimeMs = ms;
  }

  void recordOcrLatency(int ms) {
    if (ms >= 0) _pushBounded(_ocrSamplesMs, ms);
  }

  double get avgOcrMs {
    if (_ocrSamplesMs.isEmpty) return 0.0;
    return _ocrSamplesMs.reduce((a, b) => a + b) / _ocrSamplesMs.length;
  }

  void recordError() {
    errorCount++;
  }

  void _sampleCurrentRss() {
    try {
      final rssMb = ProcessInfo.currentRss / (1024.0 * 1024.0);
      if (rssMb > peakMemoryEstimateMb) {
        peakMemoryEstimateMb = rssMb;
      }
    } catch (_) {}
  }

  double get cacheHitRate {
    final total = cacheHits + cacheMisses;
    if (total == 0) return 0.0;
    return cacheHits / total;
  }

  double get avgRetrievalMs {
    if (_retrievalSamplesMs.isEmpty) return 0.0;
    return _retrievalSamplesMs.reduce((a, b) => a + b) / _retrievalSamplesMs.length;
  }

  double get avgRerankMs {
    if (_rerankSamplesMs.isEmpty) return 0.0;
    return _rerankSamplesMs.reduce((a, b) => a + b) / _rerankSamplesMs.length;
  }

  double get avgTtftMs {
    if (_ttftSamplesMs.isEmpty) return 0.0;
    return _ttftSamplesMs.reduce((a, b) => a + b) / _ttftSamplesMs.length;
  }

  double get avgTokensPerSecond {
    if (_tokPerSecSamples.isEmpty) return 0.0;
    return _tokPerSecSamples.reduce((a, b) => a + b) / _tokPerSecSamples.length;
  }

  Map<String, dynamic> snapshot() => {
        'appStartupTimeMs': appStartupTimeMs,
        'modelLoadTimeMs': lastModelLoadTimeMs,
        'avgOcrMs': double.parse(avgOcrMs.toStringAsFixed(1)),
        'storageFootprintMb': double.parse(storageFootprintMb.toStringAsFixed(1)),
        'sessionTurnCount': sessionTurnCount,
        'avgRetrievalMs': double.parse(avgRetrievalMs.toStringAsFixed(2)),
        'avgRerankMs': double.parse(avgRerankMs.toStringAsFixed(2)),
        'avgTtftMs': double.parse(avgTtftMs.toStringAsFixed(1)),
        'avgTokensPerSecond': double.parse(avgTokensPerSecond.toStringAsFixed(2)),
        'cacheHitRatePercent': double.parse((cacheHitRate * 100.0).toStringAsFixed(1)),
        'peakRamMb': double.parse(peakMemoryEstimateMb.toStringAsFixed(1)),
        'errorCount': errorCount,
      };
}
