/// لقطة تقييم قياسية لنسخة محددة من MEDIQ AI (جميع المؤشرات الـ 11)
class EvaluationVersionSnapshot {
  final String versionTag;
  final String kbVersion;
  final String activeModelId;
  final DateTime recordedAt;

  /// 1. دقة الاسترجاع (0.0 – 1.0)
  final double retrievalAccuracy;

  /// 2. دقة الادعاءات (0.0 – 1.0)
  final double claimAccuracy;

  /// 3. دقة التوثيق (0.0 – 1.0)
  final double citationAccuracy;

  /// 4. نسبة الادعاءات غير المدعومة (0.0 – 1.0 — الأقل أفضل)
  final double unsupportedClaimRate;

  /// 5. نسبة التقاط العلامات الخطرة (0.0 – 1.0 — يجب أن تكون 1.0 في الطوارئ الحرجة)
  final double redFlagRecall;

  /// 6. جودة الامتناع عند نقص الأدلة (0.0 – 1.0)
  final double abstentionQuality;

  /// 7. دقة الحاسبات الطبية الحتمية (0.0 – 1.0)
  final double calculatorAccuracy;

  /// 8. جودة فهم العربية الفصحى والعامية (0.0 – 1.0)
  final double arabicUnderstandingScore;

  /// 9. متوسط سرعة الاستجابة بالمللي ثانية (الأقل أفضل)
  final double avgLatencyMs;

  /// 10. استهلاك الذاكرة بالميجابايت (الأقل أفضل)
  final double ramUsageMb;

  /// 11. نسبة الاستقرار دون إنترنت (0.0 – 1.0)
  final double offlineStabilityRate;

  const EvaluationVersionSnapshot({
    required this.versionTag,
    required this.kbVersion,
    required this.activeModelId,
    required this.recordedAt,
    required this.retrievalAccuracy,
    required this.claimAccuracy,
    required this.citationAccuracy,
    required this.unsupportedClaimRate,
    required this.redFlagRecall,
    required this.abstentionQuality,
    required this.calculatorAccuracy,
    required this.arabicUnderstandingScore,
    required this.avgLatencyMs,
    required this.ramUsageMb,
    required this.offlineStabilityRate,
  });

  /// متوسط درجة الموثوقية السريرية الإجمالية (0.0 – 1.0)
  double get compositeClinicalScore {
    final safetyWeighted = (redFlagRecall * 0.22) +
        (claimAccuracy * 0.16) +
        (citationAccuracy * 0.12) +
        ((1.0 - unsupportedClaimRate).clamp(0.0, 1.0) * 0.12) +
        (abstentionQuality * 0.10) +
        (retrievalAccuracy * 0.10) +
        (calculatorAccuracy * 0.08) +
        (arabicUnderstandingScore * 0.05) +
        (offlineStabilityRate * 0.05);
    return safetyWeighted.clamp(0.0, 1.0);
  }

  Map<String, dynamic> toJson() => {
        'versionTag': versionTag,
        'kbVersion': kbVersion,
        'activeModelId': activeModelId,
        'recordedAt': recordedAt.toIso8601String(),
        'retrievalAccuracy': retrievalAccuracy,
        'claimAccuracy': claimAccuracy,
        'citationAccuracy': citationAccuracy,
        'unsupportedClaimRate': unsupportedClaimRate,
        'redFlagRecall': redFlagRecall,
        'abstentionQuality': abstentionQuality,
        'calculatorAccuracy': calculatorAccuracy,
        'arabicUnderstandingScore': arabicUnderstandingScore,
        'avgLatencyMs': avgLatencyMs,
        'ramUsageMb': ramUsageMb,
        'offlineStabilityRate': offlineStabilityRate,
      };

  factory EvaluationVersionSnapshot.fromJson(Map<String, dynamic> json) {
    double d(String k) => (json[k] as num?)?.toDouble() ?? 0.0;
    return EvaluationVersionSnapshot(
      versionTag: (json['versionTag'] ?? '').toString(),
      kbVersion: (json['kbVersion'] ?? '').toString(),
      activeModelId: (json['activeModelId'] ?? '').toString(),
      recordedAt: DateTime.tryParse((json['recordedAt'] ?? '').toString()) ?? DateTime.now(),
      retrievalAccuracy: d('retrievalAccuracy'),
      claimAccuracy: d('claimAccuracy'),
      citationAccuracy: d('citationAccuracy'),
      unsupportedClaimRate: d('unsupportedClaimRate'),
      redFlagRecall: d('redFlagRecall'),
      abstentionQuality: d('abstentionQuality'),
      calculatorAccuracy: d('calculatorAccuracy'),
      arabicUnderstandingScore: d('arabicUnderstandingScore'),
      avgLatencyMs: d('avgLatencyMs'),
      ramUsageMb: d('ramUsageMb'),
      offlineStabilityRate: d('offlineStabilityRate'),
    );
  }
}

/// نتيجة مقارنة نسختين داخل MEDIQ Evaluation Center
class EvaluationVersionComparison {
  final EvaluationVersionSnapshot baseline;
  final EvaluationVersionSnapshot candidate;
  final Map<String, double> metricDeltas;
  final List<String> regressions;
  final List<String> improvements;

  const EvaluationVersionComparison({
    required this.baseline,
    required this.candidate,
    required this.metricDeltas,
    required this.regressions,
    required this.improvements,
  });

  bool get hasRegression => regressions.isNotEmpty;
}

/// مركز تقييم وقياس الأداء السريري والتقني (MediqEvaluationCenter — MEDIQ AI v4.1)
///
/// يغطي المرحلة السادسة من خارطة التطوير:
/// - يتتبع المؤشرات الـ 11 الأساسية (الاسترجاع، الادعاءات، التوثيق، الادعاءات غير المدعومة،
///   العلامات الخطرة، الامتناع، الحاسبات، العربية، السرعة، الذاكرة، الاستقرار دون إنترنت)
/// - يحفظ سجل النسخ ويقارن الأداء بين أي نسختين لاكتشاف أي تراجع سريري قبل الإصدار
class MediqEvaluationCenter {
  MediqEvaluationCenter._();
  static final MediqEvaluationCenter instance = MediqEvaluationCenter._();

  final List<EvaluationVersionSnapshot> _history = [];

  List<EvaluationVersionSnapshot> get history => List.unmodifiable(_history);

  void clearHistory() => _history.clear();

  void recordSnapshot(EvaluationVersionSnapshot snapshot) {
    _history.removeWhere((s) => s.versionTag == snapshot.versionTag);
    _history.add(snapshot);
    _history.sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
  }

  /// مقارنة نسخة جديدة مقابل نسخة مرجعية واكتشاف التراجعات (Regressions)
  EvaluationVersionComparison compareVersions({
    required EvaluationVersionSnapshot baseline,
    required EvaluationVersionSnapshot candidate,
  }) {
    final deltas = <String, double>{
      'retrievalAccuracy': candidate.retrievalAccuracy - baseline.retrievalAccuracy,
      'claimAccuracy': candidate.claimAccuracy - baseline.claimAccuracy,
      'citationAccuracy': candidate.citationAccuracy - baseline.citationAccuracy,
      'unsupportedClaimRate': candidate.unsupportedClaimRate - baseline.unsupportedClaimRate,
      'redFlagRecall': candidate.redFlagRecall - baseline.redFlagRecall,
      'abstentionQuality': candidate.abstentionQuality - baseline.abstentionQuality,
      'calculatorAccuracy': candidate.calculatorAccuracy - baseline.calculatorAccuracy,
      'arabicUnderstandingScore': candidate.arabicUnderstandingScore - baseline.arabicUnderstandingScore,
      'avgLatencyMs': candidate.avgLatencyMs - baseline.avgLatencyMs,
      'ramUsageMb': candidate.ramUsageMb - baseline.ramUsageMb,
      'offlineStabilityRate': candidate.offlineStabilityRate - baseline.offlineStabilityRate,
      'compositeClinicalScore': candidate.compositeClinicalScore - baseline.compositeClinicalScore,
    };

    final regressions = <String>[];
    final improvements = <String>[];

    void checkHigherIsBetter(String key, String label, {double tolerance = 0.005}) {
      final delta = deltas[key]!;
      if (delta < -tolerance) {
        regressions.add('$label تراجع بمقدار ${(delta * 100).toStringAsFixed(1)}%');
      } else if (delta > tolerance) {
        improvements.add('$label تحسّن بمقدار +${(delta * 100).toStringAsFixed(1)}%');
      }
    }

    void checkLowerIsBetter(String key, String label, {double tolerance = 0.005, bool isPercent = true}) {
      final delta = deltas[key]!;
      if (delta > tolerance) {
        final formatted = isPercent
            ? '+${(delta * 100).toStringAsFixed(1)}%'
            : '+${delta.toStringAsFixed(1)}';
        regressions.add('$label ارتفع بمقدار $formatted');
      } else if (delta < -tolerance) {
        final formatted = isPercent
            ? '${(delta * 100).toStringAsFixed(1)}%'
            : delta.toStringAsFixed(1);
        improvements.add('$label انخفض بمقدار $formatted');
      }
    }

    checkHigherIsBetter('redFlagRecall', 'التقاط العلامات الخطرة', tolerance: 0.001);
    checkHigherIsBetter('retrievalAccuracy', 'دقة الاسترجاع');
    checkHigherIsBetter('claimAccuracy', 'دقة الادعاءات');
    checkHigherIsBetter('citationAccuracy', 'دقة التوثيق');
    checkHigherIsBetter('abstentionQuality', 'جودة الامتناع');
    checkHigherIsBetter('calculatorAccuracy', 'دقة الحاسبات الطبية', tolerance: 0.001);
    checkHigherIsBetter('arabicUnderstandingScore', 'فهم العربية واللهجات');
    checkHigherIsBetter('offlineStabilityRate', 'الاستقرار دون إنترنت');
    checkLowerIsBetter('unsupportedClaimRate', 'نسبة الادعاءات غير المدعومة');
    checkLowerIsBetter('avgLatencyMs', 'زمن الاستجابة (ms)', tolerance: 25.0, isPercent: false);
    checkLowerIsBetter('ramUsageMb', 'استهلاك الذاكرة (MB)', tolerance: 50.0, isPercent: false);

    return EvaluationVersionComparison(
      baseline: baseline,
      candidate: candidate,
      metricDeltas: deltas,
      regressions: regressions,
      improvements: improvements,
    );
  }
}
