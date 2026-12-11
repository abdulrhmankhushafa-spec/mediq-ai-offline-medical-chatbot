import 'medical_intent_classifier.dart';
import 'medical_quality_evaluation_service.dart';

class KbQualityAuditIssue {
  final String recordId;
  final String title;
  final String issueType; // 'missing_source' | 'outdated_guideline' | 'potential_conflict' | 'missing_red_flags' | 'needs_expert_review'
  final String detail;

  const KbQualityAuditIssue({
    required this.recordId,
    required this.title,
    required this.issueType,
    required this.detail,
  });
}

class MedicalKnowledgeQualityReport {
  final int totalRecords;
  final int missingSourceCount;
  final int outdatedRecordsCount;
  final int potentialConflictCount;
  final int missingRedFlagsCount;
  final int needsExpertReviewCount;
  final List<String> weakSpecialties;
  final List<String> highErrorSpecialties;
  final List<KbQualityAuditIssue> issues;

  const MedicalKnowledgeQualityReport({
    required this.totalRecords,
    required this.missingSourceCount,
    required this.outdatedRecordsCount,
    required this.potentialConflictCount,
    this.missingRedFlagsCount = 0,
    this.needsExpertReviewCount = 0,
    this.weakSpecialties = const [],
    this.highErrorSpecialties = const [],
    this.issues = const [],
  });

  bool get isHealthy => missingSourceCount == 0 && totalRecords >= 659;
}

/// مدقق جودة قاعدة المعرفة الطبية (MedicalKnowledgeQualityAuditor — MEDIQ AI v3.1.0 / v4.0.0)
/// يراقب:
/// - السجلات دون مصدر (missing_source)
/// - الإرشادات القديمة (outdated_guideline)
/// - السجلات المتعارضة (potential_conflict)
/// - السجلات عالية الخطورة التي تفتقر إلى علامات الخطر (missing_red_flags)
/// - السجلات التي تكتفي باسم مؤسسة فقط دون مرجع/إصدار/قسم محدد وتحتاج مراجعة مختص (needs_expert_review)
class MedicalKnowledgeQualityAuditor {
  MedicalKnowledgeQualityAuditor._();

  static const Set<MedicalTopicDomain> _highRiskRedFlagDomains = {
    MedicalTopicDomain.cardiology,
    MedicalTopicDomain.respiratory,
    MedicalTopicDomain.hypertension,
    MedicalTopicDomain.diabetes,
    MedicalTopicDomain.kidney,
    MedicalTopicDomain.fever,
    MedicalTopicDomain.allergyAsthma,
  };

  static final RegExp _hasDetailedReferenceRx = RegExp(
    r'(?:https?://|\b(?:20\d{2}|v\d|ch\.|sec\.|section|chapter|guideline|manual|edition|bnf|page|p\.\s*\d+|إصدار|طبعة|قسم|دليل))',
    caseSensitive: false,
  );

  static MedicalKnowledgeQualityReport auditRecords({
    required List<Map<String, dynamic>> rows,
    DateTime? asOf,
    int maxGuidelineAgeYears = 4,
    int weakSpecialtyThreshold = 3,
  }) {
    final now = asOf ?? DateTime.now();
    final issues = <KbQualityAuditIssue>[];
    int missingSource = 0;
    int outdated = 0;
    int conflicts = 0;
    int missingRedFlags = 0;
    int needsExpertReview = 0;

    final byNormalizedTitle = <String, List<Map<String, dynamic>>>{};
    final domainCounts = <MedicalTopicDomain, int>{
      MedicalTopicDomain.hypertension: 0,
      MedicalTopicDomain.diabetes: 0,
      MedicalTopicDomain.diarrhea: 0,
      MedicalTopicDomain.headache: 0,
      MedicalTopicDomain.anemia: 0,
      MedicalTopicDomain.kidney: 0,
      MedicalTopicDomain.fever: 0,
      MedicalTopicDomain.gastritis: 0,
      MedicalTopicDomain.allergyAsthma: 0,
      MedicalTopicDomain.cardiology: 0,
      MedicalTopicDomain.respiratory: 0,
    };

    for (final row in rows) {
      final id = (row['id'] ?? '').toString();
      final title = (row['title'] ?? '').toString();
      final englishTerm = (row['english_term'] ?? '').toString();
      final content = (row['content'] ?? '').toString();
      final redFlags = (row['red_flags'] ?? '').toString().trim();
      final sourceId = (row['source_id'] ?? '').toString().trim();
      final sourceDoc = (row['source_doc'] ?? row['source_url'] ?? '').toString().trim();
      final updatedAtRaw = (row['updated_at'] ?? '').toString().trim();

      if (sourceId.isEmpty) {
        missingSource++;
        issues.add(KbQualityAuditIssue(
          recordId: id,
          title: title,
          issueType: 'missing_source',
          detail: 'Record lacks verified source_id attribution.',
        ));
      } else if (sourceDoc.isEmpty || !_hasDetailedReferenceRx.hasMatch(sourceDoc)) {
        // Institution name alone is not sufficient proof of clinical accuracy without document/version/section/URL
        needsExpertReview++;
        issues.add(KbQualityAuditIssue(
          recordId: id,
          title: title,
          issueType: 'needs_expert_review',
          detail: 'Source attribution lacks specific guideline edition, section, or reference URL.',
        ));
      }

      if (updatedAtRaw.isNotEmpty) {
        final dt = DateTime.tryParse(updatedAtRaw);
        if (dt != null && now.difference(dt).inDays > maxGuidelineAgeYears * 365) {
          outdated++;
          issues.add(KbQualityAuditIssue(
            recordId: id,
            title: title,
            issueType: 'outdated_guideline',
            detail: 'Last reviewed at $updatedAtRaw (> $maxGuidelineAgeYears years ago).',
          ));
        }
      }

      final titleKey = title.trim().toLowerCase();
      if (titleKey.isNotEmpty) {
        byNormalizedTitle.putIfAbsent(titleKey, () => []).add(row);
      }

      final domains = MedicalIntentClassifier.inferChunkDomains(
        title: title,
        englishTerm: englishTerm,
        content: content,
      );
      for (final d in domains) {
        if (domainCounts.containsKey(d)) {
          domainCounts[d] = (domainCounts[d] ?? 0) + 1;
        }
      }

      final requiresRedFlags = domains.any(_highRiskRedFlagDomains.contains);
      if (requiresRedFlags && redFlags.isEmpty) {
        missingRedFlags++;
        issues.add(KbQualityAuditIssue(
          recordId: id,
          title: title,
          issueType: 'missing_red_flags',
          detail: 'High-risk clinical domain record lacks documented red_flags.',
        ));
      }
    }

    // Detect duplicate/potentially conflicting titles with different content
    for (final entry in byNormalizedTitle.entries) {
      if (entry.value.length >= 2) {
        final contents = entry.value.map((r) => (r['content'] ?? '').toString().trim()).toSet();
        if (contents.length >= 2) {
          conflicts++;
          issues.add(KbQualityAuditIssue(
            recordId: entry.value.first['id']?.toString() ?? '',
            title: entry.key,
            issueType: 'potential_conflict',
            detail: 'Multiple records share the same title with differing clinical content.',
          ));
        }
      }
    }

    final weakSpecialties = domainCounts.entries
        .where((e) => e.value < weakSpecialtyThreshold)
        .map((e) => e.key.name)
        .toList();

    final highErrorSpecialties = <String>[];
    final errorSummary = MedicalQualityEvaluationService.instance.classifiedErrors;
    final errBySpec = <MedicalTopicDomain, int>{};
    for (final e in errorSummary) {
      errBySpec[e.specialty] = (errBySpec[e.specialty] ?? 0) + 1;
    }
    for (final entry in errBySpec.entries) {
      if (entry.value >= 2) {
        highErrorSpecialties.add('${entry.key.name} (${entry.value})');
      }
    }

    return MedicalKnowledgeQualityReport(
      totalRecords: rows.length,
      missingSourceCount: missingSource,
      outdatedRecordsCount: outdated,
      potentialConflictCount: conflicts,
      missingRedFlagsCount: missingRedFlags,
      needsExpertReviewCount: needsExpertReview,
      weakSpecialties: weakSpecialties,
      highErrorSpecialties: highErrorSpecialties,
      issues: issues,
    );
  }
}
