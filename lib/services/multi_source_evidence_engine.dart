import 'evidence_verifier_service.dart';
import 'hybrid_rag_engine.dart';
import 'medical_conflict_resolver_service.dart';

class MultiSourceEvidenceReport {
  final List<RetrievedMedicalChunk> deduplicatedChunks;
  final List<String> independentSources;
  final int independentSourceCount;
  final EvidenceSufficiency sufficiency;
  final bool hasSourceConflict;
  final String? conflictDisclosureAr;
  final String? conflictDisclosureEn;

  const MultiSourceEvidenceReport({
    required this.deduplicatedChunks,
    required this.independentSources,
    required this.independentSourceCount,
    required this.sufficiency,
    required this.hasSourceConflict,
    this.conflictDisclosureAr,
    this.conflictDisclosureEn,
  });
}

/// محرك التحقق متعدد المصادر المستقلة (MultiSourceEvidenceEngine — MEDIQ AI v3.4.0 / v4.0.0)
/// يزيل التكرار من نفس المصدر، يحسب عدد المصادر المستقلة الحقيقية،
/// يكشف التعارض بين المصادر عبر MedicalConflictResolverService، ويقيّم كفاية الأدلة بدقة.
class MultiSourceEvidenceEngine {
  MultiSourceEvidenceEngine._();

  static MultiSourceEvidenceReport synthesize(
    List<RetrievedMedicalChunk> retrievedChunks,
  ) {
    if (retrievedChunks.isEmpty) {
      return const MultiSourceEvidenceReport(
        deduplicatedChunks: [],
        independentSources: [],
        independentSourceCount: 0,
        sufficiency: EvidenceSufficiency.insufficient,
        hasSourceConflict: false,
      );
    }

    // Deduplicate near-identical content from the same source
    final seenFingerprints = <String>{};
    final deduped = <RetrievedMedicalChunk>[];
    final independentSources = <String>{};

    for (final chunk in retrievedChunks) {
      final srcKey = (chunk.sourceName.isNotEmpty
              ? chunk.sourceName
              : chunk.formattedSource)
          .trim()
          .toLowerCase();
      final contentPrefix = chunk.content.trim().length > 80
          ? chunk.content.trim().substring(0, 80).toLowerCase()
          : chunk.content.trim().toLowerCase();
      final fp = '$srcKey::$contentPrefix';
      if (seenFingerprints.add(fp)) {
        deduped.add(chunk);
        if (srcKey.isNotEmpty) {
          independentSources.add(chunk.sourceName.isNotEmpty
              ? chunk.sourceName
              : chunk.formattedSource);
        }
      }
    }

    final assessment = EvidenceVerifierService.assessEvidence(deduped);
    final conflict = MedicalConflictResolverService.detectChunkConflicts(deduped);

    return MultiSourceEvidenceReport(
      deduplicatedChunks: deduped,
      independentSources: independentSources.toList(),
      independentSourceCount: independentSources.length,
      sufficiency: assessment.sufficiency,
      hasSourceConflict: conflict.hasConflict,
      conflictDisclosureAr: conflict.hasConflict ? conflict.disclosureAr : null,
      conflictDisclosureEn: conflict.hasConflict ? conflict.disclosureEn : null,
    );
  }
}
