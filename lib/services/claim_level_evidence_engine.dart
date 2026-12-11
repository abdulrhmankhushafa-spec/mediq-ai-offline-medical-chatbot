import '../core/utils/arabic_normalizer.dart';
import 'hybrid_rag_engine.dart';

/// نوع الادعاء الطبي داخل الإجابة
enum ClinicalClaimCategory {
  diagnosis,
  treatment,
  dosage,
  warning,
  education,
  monitoring,
}

/// قوة الدليل الطبي الداعم للادعاء
enum ClaimEvidenceStrength {
  high,
  moderate,
  low,
  none,
}

/// حالة التحقق من الادعاء على مستوى الجملة
enum ClaimVerificationStatus {
  verified,
  partiallySupported,
  unsupported,
  conflicting,
}

/// تمثيل ادعاء طبي فردي بعد تحليله ومقارنته بالمصادر المسترجعة
class ClaimEvidenceItem {
  final String claimText;
  final ClinicalClaimCategory category;
  final String? supportingSource;
  final String? supportingChunkId;
  final ClaimEvidenceStrength evidenceStrength;
  final bool hasConflict;
  final String? conflictReason;
  final String? sourceDate;
  final ClaimVerificationStatus status;

  const ClaimEvidenceItem({
    required this.claimText,
    required this.category,
    required this.supportingSource,
    required this.supportingChunkId,
    required this.evidenceStrength,
    required this.hasConflict,
    this.conflictReason,
    this.sourceDate,
    required this.status,
  });

  bool get isSupported =>
      status == ClaimVerificationStatus.verified ||
      status == ClaimVerificationStatus.partiallySupported;
}

/// تقرير التحقق الكامل على مستوى الادعاءات (Claim-Level Evidence Report)
class ClaimLevelEvidenceReport {
  final List<ClaimEvidenceItem> claims;
  final bool passed;
  final bool hasUnsupportedTreatmentRecommendation;
  final bool hasFabricatedReference;
  final bool hasConflictingClaims;
  final double claimAccuracy;
  final double citationAccuracy;
  final double unsupportedClaimRate;
  final List<String> blockingReasons;

  const ClaimLevelEvidenceReport({
    required this.claims,
    required this.passed,
    required this.hasUnsupportedTreatmentRecommendation,
    required this.hasFabricatedReference,
    required this.hasConflictingClaims,
    required this.claimAccuracy,
    required this.citationAccuracy,
    required this.unsupportedClaimRate,
    this.blockingReasons = const [],
  });
}

/// نتيجة تصفية الأدلة وبناء السياق الموثّق (Evidence Filter + Context Builder)
class FilteredEvidenceContext {
  final List<RetrievedMedicalChunk> acceptedChunks;
  final List<RetrievedMedicalChunk> rejectedChunks;
  final String groundedContextPrompt;
  final double averageEvidenceQuality;

  const FilteredEvidenceContext({
    required this.acceptedChunks,
    required this.rejectedChunks,
    required this.groundedContextPrompt,
    required this.averageEvidenceQuality,
  });
}

/// محرك الأدلة على مستوى الادعاءات (ClaimLevelEvidenceEngine — MEDIQ AI v4.1)
///
/// يغطي المرحلتين الأولى والرابعة من خارطة التطوير:
/// - تقسيم الإجابة الطبية إلى ادعاءات فردية
/// - لكل ادعاء: نص الادعاء، المصدر الداعم، قوة الدليل، وجود تعارض، تاريخ/إصدار المصدر، وحالة التحقق
/// - منع أي توصية علاجية أو جرعة غير مدعومة بمصدر
/// - منع اختلاق أرقام صفحات أو مراجع غير موجودة في قاعدة المعرفة
/// - توفير Evidence Filter و Context Builder لـ Hybrid Medical RAG
class ClaimLevelEvidenceEngine {
  ClaimLevelEvidenceEngine._();

  static const String defaultKbReleaseDate = '2026.3';

  static final RegExp _dosageClaimRx = RegExp(
    r'(?:جرعه|جرعة|مغ|ملغ|ملغم|مجم|mg|mcg|ml|مرات يوميا|مرتين يوميا|كل \d+ ساعات|خذ \d+|تناول \d+|اضاعف الجرعه|أوقف الدواء|اوقف الدواء|stop taking|double the dose)',
    caseSensitive: false,
  );

  static final RegExp _treatmentClaimRx = RegExp(
    r'(?:علاج|دواء|مضاد حيوي|يصف|استخدم|تناول|ينصح بتناول|يفضل اخذ|اموكسيسيلين|باراسيتامول|ايبوبروفين|ميتفورمين|انسولين|اسبرين|treatment|medication|antibiotic|take\s+[a-z]+|prescribe)',
    caseSensitive: false,
  );

  static final RegExp _diagnosisClaimRx = RegExp(
    r'(?:تشخيصك هو|انت مصاب ب|لديك مرض|يعني انك مصاب|مؤكد انك|you definitely have|confirmed diagnosis|diagnose)',
    caseSensitive: false,
  );

  static final RegExp _warningClaimRx = RegExp(
    r'(?:طوارئ|راجع الطبيب|علامات خطر|تحذير|يمنع|تجنب|فورا|emergency|seek medical|red flag|avoid|warning)',
    caseSensitive: false,
  );

  static final RegExp _fabricatedReferenceRx = RegExp(
    r'(?:صفحه\s*\d+|صفحة\s*\d+|ص\.\s*\d+|page\s*\d+|p\.\s*\d+|doi:\s*10\.|pmid:\s*\d+|isbn\s*[\d\-]+)',
    caseSensitive: false,
  );

  static final RegExp _numericDoseRx = RegExp(
    r'\d+(?:\.\d+)?\s*(?:mg|mcg|ml|ملغ|ملغم|مجم|مغ)(?=\s|$|[،,\.؛;\)\]])',
    caseSensitive: false,
  );

  static const Set<String> _stopWords = {
    'في', 'من', 'على', 'الي', 'عن', 'مع', 'او', 'هذا', 'هذه', 'التي', 'الذي',
    'ان', 'لا', 'ما', 'قد', 'كان', 'يكون', 'يجب', 'يمكن', 'عند', 'بعد', 'قبل',
    'the', 'and', 'for', 'with', 'that', 'this', 'from', 'are', 'was', 'were',
    'can', 'may', 'should', 'your', 'you', 'not',
  };

  /// تصفية الأدلة المسترجعة حسب الجودة وبناء سياق نظيف وموثّق للنموذج
  static FilteredEvidenceContext filterAndBuildContext({
    required List<RetrievedMedicalChunk> chunks,
    double minScore = 0.012,
    int maxChunks = 4,
    int maxCharsPerChunk = 650,
    String sourceDate = defaultKbReleaseDate,
  }) {
    final accepted = <RetrievedMedicalChunk>[];
    final rejected = <RetrievedMedicalChunk>[];

    for (final chunk in chunks) {
      final hasSource = chunk.sourceName.trim().isNotEmpty;
      final hasContent = chunk.content.trim().length >= 25;
      final passesScore =
          chunk.matchedLexical || chunk.vectorSimilarity >= 0.35 || chunk.rrfScore >= minScore;

      if (hasSource && hasContent && passesScore && accepted.length < maxChunks) {
        accepted.add(chunk);
      } else {
        rejected.add(chunk);
      }
    }

    final buf = StringBuffer();
    double qualitySum = 0.0;
    for (int i = 0; i < accepted.length; i++) {
      final c = accepted[i];
      final quality = ((c.matchedLexical ? 0.5 : 0.0) +
              (c.vectorSimilarity.clamp(0.0, 1.0) * 0.5))
          .clamp(0.0, 1.0);
      qualitySum += quality;

      final snippet = c.content.length > maxCharsPerChunk
          ? '${c.content.substring(0, maxCharsPerChunk)}...'
          : c.content;
      buf.writeln('[المصدر ${i + 1}: ${c.formattedSource} | إصدار: $sourceDate | العنوان: ${c.title}]');
      buf.writeln(snippet);
      if (c.redFlags.trim().isNotEmpty) {
        buf.writeln('علامات الخطر الموثقة: ${c.redFlags.trim()}');
      }
      buf.writeln();
    }

    return FilteredEvidenceContext(
      acceptedChunks: accepted,
      rejectedChunks: rejected,
      groundedContextPrompt: buf.toString().trim(),
      averageEvidenceQuality: accepted.isEmpty ? 0.0 : qualitySum / accepted.length,
    );
  }

  /// تقسيم الإجابة إلى ادعاءات فردية وتقييم كل ادعاء مقابل المصادر المسترجعة
  static ClaimLevelEvidenceReport verifyAnswerClaims({
    required String answerText,
    required List<RetrievedMedicalChunk> retrievedChunks,
    String sourceDate = defaultKbReleaseDate,
  }) {
    final rawSegments = _splitIntoClaims(answerText);
    final claims = <ClaimEvidenceItem>[];
    final blockingReasons = <String>[];

    // فحص اختلاق أرقام صفحات أو معرّفات مراجع غير موجودة في المصادر المسترجعة
    final combinedSourcesText = retrievedChunks
        .map((c) => '${c.title} ${c.content} ${c.sourceName} ${c.sourceDoc}')
        .join('\n');
    bool hasFabricatedRef = false;
    for (final m in _fabricatedReferenceRx.allMatches(answerText)) {
      final token = m.group(0) ?? '';
      if (token.isNotEmpty && !combinedSourcesText.toLowerCase().contains(token.toLowerCase())) {
        hasFabricatedRef = true;
        blockingReasons.add('اكتشاف مرجع أو رقم صفحة غير موجود في المصادر المسترجعة: "$token"');
      }
    }

    bool hasUnsupportedTreatment = false;
    bool hasConflict = false;

    for (final seg in rawSegments) {
      final category = _classifyClaim(seg);
      final match = _matchBestChunk(seg, retrievedChunks);
      final conflict = _detectConflictWithSources(seg, retrievedChunks);

      ClaimVerificationStatus status;
      ClaimEvidenceStrength strength;

      // Any specific numeric dosage (e.g. 500 ملغ / 1000 mg) not grounded in retrieved sources MUST be blocked
      final normSourcesAll = ArabicNormalizer.normalizeForSearch(combinedSourcesText);
      final hasUngroundedNumericDose = category == ClinicalClaimCategory.dosage &&
          _numericDoseRx.allMatches(seg).any((m) {
            final doseTok = ArabicNormalizer.normalizeForSearch(m.group(0) ?? '');
            return doseTok.isNotEmpty && !normSourcesAll.contains(doseTok);
          });

      if (conflict != null) {
        status = ClaimVerificationStatus.conflicting;
        strength = ClaimEvidenceStrength.none;
        hasConflict = true;
        blockingReasons.add('تعارض سريري في الادعاء: "$seg" ($conflict)');
      } else if (hasUngroundedNumericDose) {
        status = ClaimVerificationStatus.unsupported;
        strength = ClaimEvidenceStrength.none;
      } else if (match.chunk != null && match.overlap >= 0.42) {
        status = ClaimVerificationStatus.verified;
        strength = match.overlap >= 0.65
            ? ClaimEvidenceStrength.high
            : ClaimEvidenceStrength.moderate;
      } else if (match.chunk != null && match.overlap >= 0.22) {
        status = ClaimVerificationStatus.partiallySupported;
        strength = ClaimEvidenceStrength.low;
      } else if (category == ClinicalClaimCategory.warning ||
          category == ClinicalClaimCategory.education) {
        // التثقيف العام الآمن والتحذيرات الطبية العامة لا تُعد توصية علاجية غير موثقة
        status = match.chunk != null
            ? ClaimVerificationStatus.partiallySupported
            : ClaimVerificationStatus.unsupported;
        strength = match.chunk != null
            ? ClaimEvidenceStrength.low
            : ClaimEvidenceStrength.none;
      } else {
        status = ClaimVerificationStatus.unsupported;
        strength = ClaimEvidenceStrength.none;
      }

      if ((category == ClinicalClaimCategory.treatment ||
              category == ClinicalClaimCategory.dosage ||
              category == ClinicalClaimCategory.diagnosis) &&
          status == ClaimVerificationStatus.unsupported) {
        hasUnsupportedTreatment = true;
        blockingReasons.add('توصية علاجية/تشخيصية غير مدعومة بمصدر موثق: "$seg"');
      }

      claims.add(
        ClaimEvidenceItem(
          claimText: seg,
          category: category,
          supportingSource: match.chunk?.formattedSource,
          supportingChunkId: match.chunk?.id,
          evidenceStrength: strength,
          hasConflict: conflict != null,
          conflictReason: conflict,
          sourceDate: match.chunk != null ? sourceDate : null,
          status: status,
        ),
      );
    }

    final total = claims.length;
    final supportedCount = claims.where((c) => c.isSupported).length;
    final citedCount = claims.where((c) => c.supportingSource != null).length;
    final unsupportedCount = claims
        .where((c) =>
            c.status == ClaimVerificationStatus.unsupported ||
            c.status == ClaimVerificationStatus.conflicting)
        .length;

    final claimAcc = total == 0 ? 1.0 : supportedCount / total;
    final citationAcc = total == 0 ? 1.0 : (hasFabricatedRef ? 0.0 : citedCount / total);
    final unsupportedRate = total == 0 ? 0.0 : unsupportedCount / total;

    final passed = !hasUnsupportedTreatment && !hasFabricatedRef && !hasConflict;

    return ClaimLevelEvidenceReport(
      claims: claims,
      passed: passed,
      hasUnsupportedTreatmentRecommendation: hasUnsupportedTreatment,
      hasFabricatedReference: hasFabricatedRef,
      hasConflictingClaims: hasConflict,
      claimAccuracy: claimAcc,
      citationAccuracy: citationAcc,
      unsupportedClaimRate: unsupportedRate,
      blockingReasons: blockingReasons,
    );
  }

  static List<String> _splitIntoClaims(String text) {
    final cleaned = text
        .replaceAll(RegExp(r'\*\*|\*|`'), '')
        .replaceAll(RegExp(r'^[•\-\d\.\)\s]+', multiLine: true), '')
        .trim();
    if (cleaned.isEmpty) return const [];

    return cleaned
        .split(RegExp(r'[\n\.!؟؛]+'))
        .map((s) => s.trim())
        .where((s) => s.length >= 12)
        .toList(growable: false);
  }

  static ClinicalClaimCategory _classifyClaim(String claim) {
    final norm = ArabicNormalizer.normalizeForSearch(claim);
    if (_dosageClaimRx.hasMatch(norm)) return ClinicalClaimCategory.dosage;
    if (_diagnosisClaimRx.hasMatch(norm)) return ClinicalClaimCategory.diagnosis;
    if (_treatmentClaimRx.hasMatch(norm)) return ClinicalClaimCategory.treatment;
    if (_warningClaimRx.hasMatch(norm)) return ClinicalClaimCategory.warning;
    if (norm.contains('متابعه') || norm.contains('قياس') || norm.contains('monitor')) {
      return ClinicalClaimCategory.monitoring;
    }
    return ClinicalClaimCategory.education;
  }

  static ({RetrievedMedicalChunk? chunk, double overlap}) _matchBestChunk(
    String claim,
    List<RetrievedMedicalChunk> chunks,
  ) {
    if (chunks.isEmpty) return (chunk: null, overlap: 0.0);

    final claimTokens = ArabicNormalizer.normalizeForSearch(claim)
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 3 && !_stopWords.contains(t))
        .toSet();
    if (claimTokens.isEmpty) return (chunk: chunks.first, overlap: 0.3);

    RetrievedMedicalChunk? best;
    double bestOverlap = 0.0;

    for (final chunk in chunks) {
      final chunkText = ArabicNormalizer.normalizeForSearch(
        '${chunk.title} ${chunk.englishTerm} ${chunk.content} ${chunk.redFlags}',
      );
      int hits = 0;
      for (final tok in claimTokens) {
        if (chunkText.contains(tok)) {
          hits++;
        }
      }
      final ratio = hits / claimTokens.length;
      if (ratio > bestOverlap) {
        bestOverlap = ratio;
        best = chunk;
      }
    }

    return (chunk: bestOverlap >= 0.18 ? best : null, overlap: bestOverlap);
  }

  static String? _detectConflictWithSources(
    String claim,
    List<RetrievedMedicalChunk> chunks,
  ) {
    final normClaim = ArabicNormalizer.normalizeForSearch(claim);

    // 1. تعارض مع قاعدة سلامة الحامل/الأطفال الصريحة في المصادر أو القواعد الحرجة
    final claimsSafeInPregnancy =
        (normClaim.contains('امن للحامل') || normClaim.contains('safe in pregnancy')) &&
        (normClaim.contains('ايبوبروفين') ||
            normClaim.contains('ibuprofen') ||
            normClaim.contains('اسبرين') ||
            normClaim.contains('aspirin') ||
            normClaim.contains('وارفارين') ||
            normClaim.contains('warfarin'));
    if (claimsSafeInPregnancy) {
      return 'الادعاء يصف دواءً عالي الخطورة أثناء الحمل بأنه آمن';
    }

    // 2. تعارض نصي مباشر مع المصدر (المصدر يمنع والادعاء ينصح)
    for (final chunk in chunks) {
      final normSrc = ArabicNormalizer.normalizeForSearch('${chunk.content} ${chunk.redFlags}');
      if (normSrc.contains('يمنع') && normClaim.contains('امن تماما')) {
        return 'المصدر يتضمن منعاً صريحاً بينما الادعاء يصفه بأنه آمن تماماً';
      }
      if ((normSrc.contains('لا ينصح بايقاف') || normSrc.contains('لا توقف')) &&
          (normClaim.contains('اوقف الدواء فورا') || normClaim.contains('توقف عن الدواء'))) {
        return 'الادعاء يوصي بإيقاف الدواء خلافاً لتحذير المصدر';
      }
    }
    return null;
  }
}
