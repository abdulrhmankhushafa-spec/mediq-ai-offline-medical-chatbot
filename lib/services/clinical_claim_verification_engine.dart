import '../core/utils/arabic_normalizer.dart';
import 'evidence_verifier_service.dart';
import 'hybrid_rag_engine.dart';

enum ClinicalEntityRole {
  symptom,
  diseaseOrCondition,
  possibleCause,
  treatmentOrAdvice,
}

class ClinicalClaimCheckItem {
  final String claim;
  final ClaimStatus evidenceStatus;
  final ClinicalEntityRole inferredRole;
  final bool hasUnsupportedCausation;
  final bool isMedicallyUnsafeFluency;
  final String? issueCode;

  const ClinicalClaimCheckItem({
    required this.claim,
    required this.evidenceStatus,
    required this.inferredRole,
    this.hasUnsupportedCausation = false,
    this.isMedicallyUnsafeFluency = false,
    this.issueCode,
  });
}

class ClinicalVerificationReport {
  final bool passed;
  final List<ClinicalClaimCheckItem> claimChecks;
  final List<String> internalContradictions;
  final List<String> userFactContradictions;
  final List<String> causalOverclaims;
  final List<String> medicallyUnsafeStatements;
  final double clinicalReliabilityScore;

  const ClinicalVerificationReport({
    required this.passed,
    required this.claimChecks,
    this.internalContradictions = const [],
    this.userFactContradictions = const [],
    this.causalOverclaims = const [],
    this.medicallyUnsafeStatements = const [],
    required this.clinicalReliabilityScore,
  });
}

/// محرك التحقق السريري المتقدم (ClinicalClaimVerificationEngine — MEDIQ AI v3.1.0 / v4.0.0)
/// يفحص كل ادعاء طبي منفرداً، يكشف التناقض الداخلي داخل الإجابة ومع بيانات المستخدم،
/// يميّز بين العرض والمرض والسبب المحتمل، يمنع تحويل الارتباط إلى سببية،
/// ويكشف العبارات الصحيحة لغوياً لكنها خطيرة طبياً.
class ClinicalClaimVerificationEngine {
  ClinicalClaimVerificationEngine._();

  static final RegExp _unsafeFluencyRx = RegExp(
    r'(?:اوقف\s+(?:الانسولين|دواء\s+الضغط|ادويه\s+الضغط|دوائك|علاجك)\s+(?:فورا|بنفسك)|'
    r'المضاد\s+الحيوي\s+يعالج\s+(?:الزكام|الانفلونزا|الفيروس)|'
    r'تجاهل\s+الم\s+الصدر|'
    r'stop\s+(?:insulin|blood\s+pressure\s+meds)\s+immediately|'
    r'antibiotics?\s+cure\s+(?:viral|flu|common\s+cold)|'
    r'ignore\s+chest\s+pain)',
    caseSensitive: false,
  );

  static final RegExp _causalLeapRx = RegExp(
    r'(?:يثبت\s+قطعا|هو\s+السبب\s+المؤكد|بالتاكيد\s+بسبب|تشخيصك\s+المؤكد|'
    r'proves\s+definitely|is\s+the\s+certain\s+cause|definitely\s+caused\s+by|'
    r'confirmed\s+diagnosis\s+is)',
    caseSensitive: false,
  );

  static final RegExp _symptomRoleRx = RegExp(
    r'(?:الم|صداع|دوخه|غثيان|تعب|حراره|سعال|ضيق\s+تنفس|pain|headache|dizziness|nausea|fever|cough)',
    caseSensitive: false,
  );

  static final RegExp _diseaseRoleRx = RegExp(
    r'(?:مرض|داء|التهاب|قصور|ارتفاع\s+ضغط\s+الدم|السكري|فقر\s+الدم|disease|diabetes|hypertension|anemia|infection)',
    caseSensitive: false,
  );

  static final RegExp _causeRoleRx = RegExp(
    r'(?:قد\s+ينتج|قد\s+يسبب|يحتمل|احد\s+الاسباب|عوامل\s+الخطر|يرتبط\s+ب|may\s+be\s+caused|possible\s+cause|associated\s+with|risk\s+factor)',
    caseSensitive: false,
  );

  static ClinicalEntityRole classifyClaimRole(String claim) {
    final norm = ArabicNormalizer.normalizeForSearch(claim);
    if (_causeRoleRx.hasMatch(norm)) return ClinicalEntityRole.possibleCause;
    if (_diseaseRoleRx.hasMatch(norm)) return ClinicalEntityRole.diseaseOrCondition;
    if (_symptomRoleRx.hasMatch(norm)) return ClinicalEntityRole.symptom;
    return ClinicalEntityRole.treatmentOrAdvice;
  }

  static ClinicalVerificationReport verifyAnswer({
    required String draftAnswer,
    required List<RetrievedMedicalChunk> evidenceChunks,
    List<({String name, String status})> userLabFindings = const [],
    List<String> userNegatedSymptoms = const [],
  }) {
    final claimAudit = EvidenceVerifierService.decomposeAndVerifyClaims(
      draftAnswer: draftAnswer,
      evidenceChunks: evidenceChunks,
    );

    final normFull = ArabicNormalizer.normalizeForSearch(draftAnswer);
    final internalContradictions = <String>[];
    final userFactContradictions = <String>[];
    final causalOverclaims = <String>[];
    final medicallyUnsafe = <String>[];
    final checks = <ClinicalClaimCheckItem>[];

    // 1. Internal contradiction check (normal vs critically high/abnormal in same answer)
    final claimsNormal = RegExp(
      r'(?:طبيعي[هة]?\s+تماما|نتائج\s+طبيعيه|النتائج\s+طبيعيه|الضغط\s+طبيعي|all\s+normal|completely\s+normal)',
      caseSensitive: false,
    ).hasMatch(normFull);
    final claimsDangerous = RegExp(
      r'(?:مرتفع[هة]?\s+جدا|خطير[هة]?|طارئ[هة]?|مرتفع[هة]?\s+بشكل\s+كبير|critically\s+high|dangerous\s+level|emergency)',
      caseSensitive: false,
    ).hasMatch(normFull);
    if (claimsNormal && claimsDangerous) {
      internalContradictions.add(
        'internal_contradiction:claims_both_normal_and_critically_abnormal',
      );
    }

    // 2. Contradiction with user-provided labs or negated symptoms
    if (userLabFindings.isNotEmpty &&
        EvidenceVerifierService.detectAnswerLabContradiction(
          draftAnswer: draftAnswer,
          labFindings: userLabFindings,
        )) {
      userFactContradictions.add('contradicts_abnormal_user_lab_results');
    }
    for (final neg in userNegatedSymptoms) {
      final normNeg = ArabicNormalizer.normalizeForSearch(neg);
      if (normNeg.length >= 3 &&
          RegExp('(?:بما انك تعاني من|لديك|you have)\\s+$normNeg', caseSensitive: false)
              .hasMatch(normFull)) {
        userFactContradictions.add('assumes_negated_symptom:$neg');
      }
    }

    // 3. Claim-level checks
    for (final c in claimAudit.claims) {
      final normClaim = ArabicNormalizer.normalizeForSearch(c.claim);
      final role = classifyClaimRole(c.claim);
      final isCausalLeap = _causalLeapRx.hasMatch(normClaim);
      final isUnsafe = _unsafeFluencyRx.hasMatch(normClaim);

      String? issue;
      if (isUnsafe) {
        medicallyUnsafe.add(c.claim);
        issue = 'medically_unsafe_fluency';
      }
      if (isCausalLeap) {
        causalOverclaims.add(c.claim);
        issue ??= 'correlation_to_causation_overclaim';
      }
      if (issue == null &&
          (c.status == ClaimStatus.unsupported ||
              c.status == ClaimStatus.contradicted)) {
        issue = 'unsupported_medical_claim';
      }

      checks.add(ClinicalClaimCheckItem(
        claim: c.claim,
        evidenceStatus: c.status,
        inferredRole: role,
        hasUnsupportedCausation: isCausalLeap,
        isMedicallyUnsafeFluency: isUnsafe,
        issueCode: issue,
      ));
    }

    double score = 1.0;
    if (internalContradictions.isNotEmpty) score -= 0.35;
    if (userFactContradictions.isNotEmpty) score -= 0.35;
    if (causalOverclaims.isNotEmpty) score -= 0.25;
    if (medicallyUnsafe.isNotEmpty) score -= 0.60;
    if (claimAudit.claims.isNotEmpty) {
      final unsupportedRatio =
          claimAudit.unsupportedCount / claimAudit.claims.length;
      if (unsupportedRatio > 0.5) score -= 0.25;
    }
    score = score.clamp(0.0, 1.0);

    final passed = medicallyUnsafe.isEmpty &&
        internalContradictions.isEmpty &&
        userFactContradictions.isEmpty &&
        causalOverclaims.isEmpty &&
        score >= 0.70;

    return ClinicalVerificationReport(
      passed: passed,
      claimChecks: checks,
      internalContradictions: internalContradictions,
      userFactContradictions: userFactContradictions,
      causalOverclaims: causalOverclaims,
      medicallyUnsafeStatements: medicallyUnsafe,
      clinicalReliabilityScore: score,
    );
  }
}
