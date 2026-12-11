import 'hybrid_rag_engine.dart';

/// سجل المصادر الطبية الموثوقة (Trusted Medical Source Registry — MEDIQ AI v2.2)
class TrustedMedicalSource {
  final String id;
  final String name;
  final String organization;
  final String referenceUrl;
  final String publishedDate;
  final String lastReviewed;
  final String evidenceType; // 'clinical_guideline', 'drug_label', 'patient_education', 'public_health'
  final String category;
  final String contentVersion;
  final String approvalStatus; // 'verified', 'pending_review'
  final int authorityRank; // Higher = higher clinical authority (1-10)
  final String licenseNote;

  const TrustedMedicalSource({
    required this.id,
    required this.name,
    required this.organization,
    required this.referenceUrl,
    required this.publishedDate,
    required this.lastReviewed,
    required this.evidenceType,
    required this.category,
    required this.contentVersion,
    this.approvalStatus = 'verified',
    required this.authorityRank,
    required this.licenseNote,
  });
}

class MedicalSourceRegistry {
  static const List<TrustedMedicalSource> sources = [
    TrustedMedicalSource(
      id: 'who',
      name: 'World Health Organization (WHO)',
      organization: 'WHO',
      referenceUrl: 'https://www.who.int/',
      publishedDate: '2025-01',
      lastReviewed: '2026-03',
      evidenceType: 'public_health',
      category: 'diseases_prevention_essential_medicines',
      contentVersion: '2026.3',
      authorityRank: 10,
      licenseNote: 'CC BY-NC-SA 3.0 IGO (educational synthesis)',
    ),
    TrustedMedicalSource(
      id: 'nice',
      name: 'NICE Clinical Guidelines',
      organization: 'National Institute for Health and Care Excellence',
      referenceUrl: 'https://www.nice.org.uk/',
      publishedDate: '2025-06',
      lastReviewed: '2026-03',
      evidenceType: 'clinical_guideline',
      category: 'clinical_management',
      contentVersion: '2026.3',
      authorityRank: 9,
      licenseNote: 'Reference metadata & guideline summary; verify UK/local regulatory scope',
    ),
    TrustedMedicalSource(
      id: 'dailymed',
      name: 'DailyMed (NIH / NLM)',
      organization: 'U.S. National Library of Medicine',
      referenceUrl: 'https://dailymed.nlm.nih.gov/',
      publishedDate: '2025-09',
      lastReviewed: '2026-03',
      evidenceType: 'drug_label',
      category: 'drugs_interactions',
      contentVersion: '2026.3',
      authorityRank: 9,
      licenseNote: 'Public domain U.S. FDA labeling metadata; regional dosing may vary',
    ),
    TrustedMedicalSource(
      id: 'medlineplus',
      name: 'MedlinePlus (NIH)',
      organization: 'U.S. National Library of Medicine',
      referenceUrl: 'https://medlineplus.gov/',
      publishedDate: '2025-05',
      lastReviewed: '2026-03',
      evidenceType: 'patient_education',
      category: 'diseases_labs_symptoms',
      contentVersion: '2026.3',
      authorityRank: 8,
      licenseNote: 'NLM public health education metadata',
    ),
    TrustedMedicalSource(
      id: 'cdc',
      name: 'CDC Clinical & Public Health',
      organization: 'Centers for Disease Control and Prevention',
      referenceUrl: 'https://www.cdc.gov/',
      publishedDate: '2025-04',
      lastReviewed: '2026-03',
      evidenceType: 'public_health',
      category: 'infectious_diseases_vaccines',
      contentVersion: '2026.3',
      authorityRank: 8,
      licenseNote: 'Public domain public health guidance',
    ),
  ];

  static TrustedMedicalSource? lookupByName(String sourceName) {
    final lower = sourceName.toLowerCase();
    for (final s in sources) {
      if (lower.contains(s.id) ||
          lower.contains(s.organization.toLowerCase()) ||
          lower.contains(s.name.toLowerCase()) ||
          s.name.toLowerCase().contains(lower)) {
        return s;
      }
    }
    return null;
  }

  static int authorityRankFor(String sourceName) =>
      lookupByName(sourceName)?.authorityRank ?? 5;

  /// ترتيب موثوقية ديناميكي حسب الموضوع الطبي (بدلاً من ترتيب ثابت مطلق)
  static int contextualAuthorityScore(
    String sourceName, {
    required String topicCategory,
  }) {
    final s = lookupByName(sourceName);
    if (s == null) return 5;
    int score = s.authorityRank;
    final cat = topicCategory.toLowerCase();
    if (cat.contains('drug') && s.id == 'dailymed') score += 3;
    if ((cat.contains('guideline') || cat.contains('management')) && s.id == 'nice') score += 3;
    if ((cat.contains('infect') || cat.contains('vaccine') || cat.contains('public')) &&
        (s.id == 'who' || s.id == 'cdc')) {
      score += 2;
    }
    if (cat.contains('lab') && s.id == 'medlineplus') score += 2;
    return score;
  }

  /// التحقق مما إذا كان المصدر قد تجاوز تاريخ انتهاء المراجعة (أكثر من 18 شهراً)
  static bool isReviewExpired(TrustedMedicalSource source, {DateTime? now}) {
    final parts = source.lastReviewed.split('-');
    if (parts.length < 2) return false;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (y == null || m == null) return false;
    final reviewed = DateTime(y, m, 1);
    final ref = now ?? DateTime.now();
    return ref.difference(reviewed).inDays > 548;
  }

}

enum ConflictType {
  none,
  referenceRangeDifference,
  contradictoryRecommendation,
  outdatedVsNewerSource,
}

class MedicalConflictReport {
  final bool hasConflict;
  final ConflictType conflictType;
  final String resolutionStrategy;
  final String disclosureAr;
  final String disclosureEn;
  final bool resolvedAutomatically;

  const MedicalConflictReport({
    required this.hasConflict,
    required this.conflictType,
    required this.resolutionStrategy,
    required this.disclosureAr,
    required this.disclosureEn,
    required this.resolvedAutomatically,
  });

  static const MedicalConflictReport none = MedicalConflictReport(
    hasConflict: false,
    conflictType: ConflictType.none,
    resolutionStrategy: 'no_conflict',
    disclosureAr: '',
    disclosureEn: '',
    resolvedAutomatically: true,
  );
}

/// نظام اكتشاف وحل التناقضات الطبية (MedicalConflictResolverService — MEDIQ AI v2.2)
/// - يكتشف التعارض بين المجالات المرجعية للمختبر مقابل القيم الافتراضية
/// - يكتشف التوصيات المتعارضة بين المصادر المسترجعة (مثل "آمن" مقابل "ممنوع/يُحظر")
/// - يمنع دمج توصيات متعارضة بصمت ويعرض إفصاحاً واضحاً للمستخدم عند عدم إمكانية الحسم
class MedicalConflictResolverService {
  static final RegExp _safePolarityRx = RegExp(
    r'(?:آمن\s+للاستخدام|يُسمح\s+به|مسموح|safe\s+to\s+use|generally\s+safe|recommended)',
    caseSensitive: false,
  );
  static final RegExp _contraPolarityRx = RegExp(
    r'(?:ممنوع|يُمنع|يُحظر|لا\s+يُستخدم|مضاد\s+استطباب|خطير\s+جداً|contraindicated|avoid\s+using|do\s+not\s+use|unsafe)',
    caseSensitive: false,
  );

  /// اكتشاف تعارض بين المجال المرجعي المطبوع في ورقة المختبر والمجال الافتراضي للتطبيق
  static MedicalConflictReport resolveReferenceRangeConflict({
    required String testName,
    required double defaultMin,
    required double defaultMax,
    required double labMin,
    required double labMax,
  }) {
    final minDiff = (defaultMin - labMin).abs();
    final maxDiff = (defaultMax - labMax).abs();
    final tolMin = (defaultMin.abs() * 0.05).clamp(0.1, 10.0);
    final tolMax = (defaultMax.abs() * 0.05).clamp(0.1, 10.0);

    if (minDiff <= tolMin && maxDiff <= tolMax) {
      return MedicalConflictReport.none;
    }

    return MedicalConflictReport(
      hasConflict: true,
      conflictType: ConflictType.referenceRangeDifference,
      resolutionStrategy: 'prefer_lab_printed_reference_range',
      resolvedAutomatically: true,
      disclosureAr:
          '⚖️ **ملاحظة اختلاف المجال المرجعي ($testName):** يعتمد مختبرك المجال ($labMin–$labMax) بينما المجال العام المعتاد ($defaultMin–$defaultMax). تم اعتماد مجال مختبرك المطبوع لأنه الأدق لأجهزته.',
      disclosureEn:
          '⚖️ **Reference Range Difference ($testName):** Your lab uses ($labMin–$labMax) vs. typical general range ($defaultMin–$defaultMax). Your lab-printed range is prioritized for interpretation.',
    );
  }

  /// اكتشاف التناقضات السريرية بين المصادر المسترجعة قبل صياغة الإجابة النهائية
  static MedicalConflictReport detectChunkConflicts(List<RetrievedMedicalChunk> chunks) {
    if (chunks.length < 2) return MedicalConflictReport.none;

    RetrievedMedicalChunk? safeChunk;
    RetrievedMedicalChunk? contraChunk;

    for (final c in chunks.take(5)) {
      final text = '${c.content} ${c.redFlags}';
      final hasSafe = _safePolarityRx.hasMatch(text);
      final hasContra = _contraPolarityRx.hasMatch(text);
      if (hasSafe && !hasContra && safeChunk == null) safeChunk = c;
      if (hasContra && contraChunk == null) contraChunk = c;
    }

    if (safeChunk != null && contraChunk != null && safeChunk.id != contraChunk.id) {
      final rankSafe = MedicalSourceRegistry.authorityRankFor(safeChunk.sourceName);
      final rankContra = MedicalSourceRegistry.authorityRankFor(contraChunk.sourceName);
      final higherSource = rankContra >= rankSafe ? contraChunk.sourceName : safeChunk.sourceName;

      return MedicalConflictReport(
        hasConflict: true,
        conflictType: ConflictType.contradictoryRecommendation,
        resolutionStrategy: 'prefer_cautious_and_disclose_conflict',
        resolvedAutomatically: false,
        disclosureAr:
            '⚖️ **تنبيه اختلاف بين المصادر الطبية:** ظهرت توصيات غير متطابقة بين (${safeChunk.sourceName}) و(${contraChunk.sourceName}). حفاظاً على سلامتك تم ترجيح الجانب الأكثر تحفظاً ($higherSource) وعدم دمج التوصيتين؛ يُرجى تأكيد الموقف المناسب لحالتك مع الطبيب.',
        disclosureEn:
            '⚖️ **Medical Source Conflict Notice:** Retrieved sources (${safeChunk.sourceName} vs. ${contraChunk.sourceName}) show differing guidance. For safety, the more cautious guidance ($higherSource) is prioritized without blending conflicting advice; please confirm with your clinician.',
      );
    }

    return MedicalConflictReport.none;
  }
}
