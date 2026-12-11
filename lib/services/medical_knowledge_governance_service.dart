import 'medical_conflict_resolver_service.dart';
import 'medical_intent_classifier.dart';

class TopicCoverageEntry {
  final MedicalTopicDomain domain;
  final String labelAr;
  final int recordCount;
  final bool isWeakCoverage;

  const TopicCoverageEntry({
    required this.domain,
    required this.labelAr,
    required this.recordCount,
    required this.isWeakCoverage,
  });
}

class SourceCoverageReport {
  final int totalRecordsAudited;
  final List<TopicCoverageEntry> topicBreakdown;
  final List<String> expiredSources;
  final int activeVerifiedSourcesCount;

  const SourceCoverageReport({
    required this.totalRecordsAudited,
    required this.topicBreakdown,
    required this.expiredSources,
    required this.activeVerifiedSourcesCount,
  });

  List<TopicCoverageEntry> get weakTopics =>
      topicBreakdown.where((t) => t.isWeakCoverage).toList();
}

class KnowledgeUpdateAuditEntry {
  final String packageVersion;
  final bool signatureVerified;
  final int recordsCount;
  final DateTime timestamp;
  final String note;

  const KnowledgeUpdateAuditEntry({
    required this.packageVersion,
    required this.signatureVerified,
    required this.recordsCount,
    required this.timestamp,
    required this.note,
  });
}

/// نظام حوكمة وإدارة المصادر والمعرفة الطبية (MedicalKnowledgeGovernanceService — MEDIQ AI v2.5.0)
/// يراقب صلاحية مراجعة المصادر، يولّد تقرير تغطية المواضيع (Source Coverage Report)
/// لكشف المواضيع الضعيفة أو الناقصة في قاعدة المعرفة، ويسجل تحديثات الحزم الموقعة.
class MedicalKnowledgeGovernanceService {
  MedicalKnowledgeGovernanceService._();
  static final MedicalKnowledgeGovernanceService instance =
      MedicalKnowledgeGovernanceService._();

  final List<KnowledgeUpdateAuditEntry> _updateAuditLog = [];

  List<KnowledgeUpdateAuditEntry> get updateAuditLog =>
      List.unmodifiable(_updateAuditLog);

  void recordKnowledgeUpdate({
    required String packageVersion,
    required bool signatureVerified,
    required int recordsCount,
    String note = '',
  }) {
    _updateAuditLog.add(KnowledgeUpdateAuditEntry(
      packageVersion: packageVersion,
      signatureVerified: signatureVerified,
      recordsCount: recordsCount,
      timestamp: DateTime.now(),
      note: note,
    ));
  }

  /// توليد تقرير تغطية قاعدة المعرفة عبر التخصصات والمواضيع الأساسية + كشف المصادر المنتهية مراجعتها
  static SourceCoverageReport generateSourceCoverageReport({
    required List<({String title, String englishTerm, String content})> kbRecords,
    DateTime? asOf,
    int weakThreshold = 2,
  }) {
    final counts = <MedicalTopicDomain, int>{
      MedicalTopicDomain.hypertension: 0,
      MedicalTopicDomain.diabetes: 0,
      MedicalTopicDomain.diarrhea: 0,
      MedicalTopicDomain.headache: 0,
      MedicalTopicDomain.anemia: 0,
      MedicalTopicDomain.kidney: 0,
      MedicalTopicDomain.fever: 0,
      MedicalTopicDomain.hairLoss: 0,
      MedicalTopicDomain.gastritis: 0,
      MedicalTopicDomain.allergyAsthma: 0,
      MedicalTopicDomain.cardiology: 0,
      MedicalTopicDomain.respiratory: 0,
      MedicalTopicDomain.neurology: 0,
      MedicalTopicDomain.dermatology: 0,
      MedicalTopicDomain.firstAid: 0,
    };

    const labelsAr = <MedicalTopicDomain, String>{
      MedicalTopicDomain.hypertension: 'ارتفاع ضغط الدم',
      MedicalTopicDomain.diabetes: 'داء السكري',
      MedicalTopicDomain.diarrhea: 'الإسهال والجفاف',
      MedicalTopicDomain.headache: 'الصداع',
      MedicalTopicDomain.anemia: 'فقر الدم',
      MedicalTopicDomain.kidney: 'الكلى والمسالك',
      MedicalTopicDomain.fever: 'ارتفاع الحرارة',
      MedicalTopicDomain.hairLoss: 'تساقط الشعر',
      MedicalTopicDomain.gastritis: 'التهاب المعدة',
      MedicalTopicDomain.allergyAsthma: 'الحساسية والربو',
      MedicalTopicDomain.cardiology: 'القلب والأوعية',
      MedicalTopicDomain.respiratory: 'الجهاز التنفسي',
      MedicalTopicDomain.neurology: 'الأعصاب',
      MedicalTopicDomain.dermatology: 'الأمراض الجلدية',
      MedicalTopicDomain.firstAid: 'الإسعافات الأولية',
    };

    for (final rec in kbRecords) {
      final domains = MedicalIntentClassifier.inferChunkDomains(
        title: rec.title,
        englishTerm: rec.englishTerm,
        content: rec.content,
      );
      for (final d in domains) {
        if (counts.containsKey(d)) {
          counts[d] = (counts[d] ?? 0) + 1;
        }
      }
    }

    final breakdown = counts.entries
        .map(
          (e) => TopicCoverageEntry(
            domain: e.key,
            labelAr: labelsAr[e.key] ?? e.key.name,
            recordCount: e.value,
            isWeakCoverage: e.value < weakThreshold,
          ),
        )
        .toList()
      ..sort((a, b) => a.recordCount.compareTo(b.recordCount));

    final now = asOf ?? DateTime.now();
    final expired = <String>[];
    for (final src in MedicalSourceRegistry.sources) {
      if (MedicalSourceRegistry.isReviewExpired(src, now: now)) {
        expired.add(src.name);
      }
    }

    return SourceCoverageReport(
      totalRecordsAudited: kbRecords.length,
      topicBreakdown: breakdown,
      expiredSources: expired,
      activeVerifiedSourcesCount: MedicalSourceRegistry.sources.length,
    );
  }
}
