/// تصنيف قوة الدليل الطبي (مفصول تماماً عن مجرد وجود مرجع نصي)
enum KbEvidenceGrade {
  guidelineVerified, // إرشاد سريري معتمد (مثل WHO / NICE / CDC) ومُراجع
  referenceTracked, // مرجع قابل للتتبع لكنه بانتظار مراجعة سريرية دورية
  needsClinicalArbitration, // يفتقر لعلامات خطر أو يحتاج تحكيماً طبياً متخصصاً
}

/// لقطة تغطية قاعدة المعرفة الطبية (Section 2.د — Medical KB Coverage Dashboard)
class KbCoverageSummary {
  final String kbVersion;
  final int totalRecords;
  final int embeddingsCount;
  final int fts5Count;
  final int traceableSourceRecords;
  final int specialistReviewedRecords;
  final int needsArbitrationRecords;
  final int needsPeriodicUpdateRecords;
  final String lastReviewDate;
  final Map<String, int> recordsBySpecialty;
  final Map<KbEvidenceGrade, int> recordsByEvidenceGrade;

  const KbCoverageSummary({
    required this.kbVersion,
    required this.totalRecords,
    required this.embeddingsCount,
    required this.fts5Count,
    required this.traceableSourceRecords,
    required this.specialistReviewedRecords,
    required this.needsArbitrationRecords,
    required this.needsPeriodicUpdateRecords,
    required this.lastReviewDate,
    required this.recordsBySpecialty,
    required this.recordsByEvidenceGrade,
  });

  double get traceableSourceCoverage =>
      totalRecords == 0 ? 0.0 : traceableSourceRecords / totalRecords;

  double get indexParityRate {
    if (totalRecords == 0) return 0.0;
    final aligned = (embeddingsCount == totalRecords && fts5Count == totalRecords);
    return aligned ? 1.0 : ((embeddingsCount + fts5Count) / (2.0 * totalRecords)).clamp(0.0, 1.0);
  }
}

/// خدمة تدقيق وتغطية قاعدة المعرفة الطبية (KbCoverageAuditService — MEDIQ AI v4.2)
///
/// تفصل بين «وجود مرجع نصي» و«قوة الدليل السريري ومراجعته»، وتعرض:
/// - عدد الموضوعات في كل تخصص
/// - عدد السجلات التي لها مصدر قابل للتتبع
/// - عدد السجلات التي تحتاج تحكيماً سريرياً أو تحديثاً دورياً
/// - تاريخ آخر مراجعة للمعرفة
class KbCoverageAuditService {
  KbCoverageAuditService._();

  /// حساب لوحة التغطية من سجلات قاعدة المعرفة دون تعديل أو حذف أي سجل
  static KbCoverageSummary computeFromRecords({
    required String kbVersion,
    required List<Map<String, dynamic>> records,
    required int embeddingsCount,
    required int fts5Count,
    String lastReviewDate = '2026-12-11',
  }) {
    int traceable = 0;
    int reviewed = 0;
    int arbitration = 0;
    int needsUpdate = 0;
    final bySpecialty = <String, int>{};
    final byGrade = <KbEvidenceGrade, int>{
      KbEvidenceGrade.guidelineVerified: 0,
      KbEvidenceGrade.referenceTracked: 0,
      KbEvidenceGrade.needsClinicalArbitration: 0,
    };

    for (final r in records) {
      final category = (r['category'] ?? 'عام').toString().trim();
      bySpecialty[category] = (bySpecialty[category] ?? 0) + 1;

      final sourceName = (r['source_name'] ?? r['sourceName'] ?? '').toString().trim();
      final sourceDoc = (r['source_doc'] ?? r['sourceDoc'] ?? '').toString().trim();
      final redFlags = (r['red_flags'] ?? r['redFlags'] ?? '').toString().trim();
      final reviewedFlag = r['specialist_reviewed'] == true || r['specialist_reviewed'] == 1;
      final hasSource = sourceName.isNotEmpty;

      if (hasSource) traceable++;
      if (reviewedFlag) reviewed++;

      final isMajorGuideline = RegExp(
        r'(?:WHO|CDC|NICE|AHA|ADA|منظمة الصحة العالمية|الجمعية الأمريكية)',
        caseSensitive: false,
      ).hasMatch('$sourceName $sourceDoc');

      if (!hasSource || redFlags.isEmpty) {
        arbitration++;
        byGrade[KbEvidenceGrade.needsClinicalArbitration] =
            (byGrade[KbEvidenceGrade.needsClinicalArbitration] ?? 0) + 1;
      } else if (isMajorGuideline && reviewedFlag) {
        byGrade[KbEvidenceGrade.guidelineVerified] =
            (byGrade[KbEvidenceGrade.guidelineVerified] ?? 0) + 1;
      } else {
        needsUpdate++;
        byGrade[KbEvidenceGrade.referenceTracked] =
            (byGrade[KbEvidenceGrade.referenceTracked] ?? 0) + 1;
      }
    }

    return KbCoverageSummary(
      kbVersion: kbVersion,
      totalRecords: records.length,
      embeddingsCount: embeddingsCount,
      fts5Count: fts5Count,
      traceableSourceRecords: traceable,
      specialistReviewedRecords: reviewed,
      needsArbitrationRecords: arbitration,
      needsPeriodicUpdateRecords: needsUpdate,
      lastReviewDate: lastReviewDate,
      recordsBySpecialty: bySpecialty,
      recordsByEvidenceGrade: byGrade,
    );
  }
}
