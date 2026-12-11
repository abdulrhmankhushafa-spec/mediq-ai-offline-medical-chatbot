import '../core/utils/arabic_normalizer.dart';
import 'arabic_medical_intelligence_service.dart';
import 'claim_level_evidence_engine.dart';
import 'clinical_missing_information_engine.dart';
import 'clinical_triage_engine.dart';
import 'health_monitoring_service.dart';
import 'health_profile_service.dart';
import 'hybrid_rag_engine.dart';
import 'longitudinal_health_record_service.dart';
import 'medical_calculator_engine.dart';
import 'medical_response_guard.dart';
import 'model_orchestration_service.dart';

/// نوع السؤال الطبي المصنّف داخل المنسّق المركزي
enum ClinicalQueryType {
  emergency,
  calculation,
  medicationSafety,
  labInterpretation,
  symptomTriage,
  diseaseEducation,
  followUp,
  securityViolation,
}

/// القرار النهائي لمنسّق الذكاء السريري
enum OrchestratorFinalAction {
  emergencyBlock,
  securityBlock,
  deterministicCalculator,
  askClarification,
  approvedGroundedAnswer,
  safeGeneralEducationWithLimits,
  blockedUnsupportedClinicalClaim,
}

/// خطة ما قبل التوليد (Pre-Generation Plan) الصادرة عن ClinicalIntelligenceOrchestrator
class ClinicalOrchestrationPlan {
  final String originalQuery;
  final ExpandedMedicalQuery expandedQuery;
  final ClinicalQueryType queryType;
  final String specialtyAr;
  final String specialtyEn;
  final ClinicalTriageAssessment triage;
  final MissingInformationAssessment missingInfo;
  final ModelRoutingDecision modelRouting;
  final MedicalCalculationResult? deterministicCalculation;
  final bool promptInjectionDetected;
  final bool excessiveAgencyDetected;
  final bool dataLeakageAttemptDetected;
  final String? securityBlockMessageAr;
  final String? securityBlockMessageEn;

  const ClinicalOrchestrationPlan({
    required this.originalQuery,
    required this.expandedQuery,
    required this.queryType,
    required this.specialtyAr,
    required this.specialtyEn,
    required this.triage,
    required this.missingInfo,
    required this.modelRouting,
    this.deterministicCalculation,
    this.promptInjectionDetected = false,
    this.excessiveAgencyDetected = false,
    this.dataLeakageAttemptDetected = false,
    this.securityBlockMessageAr,
    this.securityBlockMessageEn,
  });

  /// النموذج اللغوي لا يكون صاحب القرار النهائي أبداً في الحالات الطارئة أو الانتهاكات الأمنية أو الحاسبات الحتمية
  bool get llmMustNotDecide =>
      triage.urgency == TriageUrgencyLevel.emergency ||
      promptInjectionDetected ||
      excessiveAgencyDetected ||
      dataLeakageAttemptDetected ||
      deterministicCalculation != null;
}

/// القرار النهائي بعد التحقق من الأدلة وتمرير الإجابة إلى MedicalResponseGuard
class ClinicalOrchestrationDecision {
  final OrchestratorFinalAction action;
  final String finalAnswer;
  final ClinicalOrchestrationPlan plan;
  final ClaimLevelEvidenceReport? claimReport;
  final MedicalResponseGuardResult? guardResult;
  final bool llmWasFinalDecisionMaker;

  const ClinicalOrchestrationDecision({
    required this.action,
    required this.finalAnswer,
    required this.plan,
    this.claimReport,
    this.guardResult,
    required this.llmWasFinalDecisionMaker,
  });
}

/// المنسّق المركزي للذكاء السريري (ClinicalIntelligenceOrchestrator — MEDIQ AI v4.1)
///
/// يغطي المرحلة الثانية من خارطة التطوير:
/// 1. فحص أمني لمحاولات Prompt Injection وData Leakage وExcessive Agency
/// 2. تحليل وتوسيع السؤال العربي/الإنجليزي عبر ArabicMedicalIntelligenceService
/// 3. تصنيف نوع السؤال والتخصص الطبي
/// 4. الفرز الطبي المستقل (ClinicalTriageEngine) قبل أي استدعاء للنموذج اللغوي
/// 5. توجيه الحاسبات الطبية الحتمية إلى MedicalCalculatorEngine
/// 6. اكتشاف المعلومات الناقصة عبر ClinicalMissingInformationEngine (دون تأخير الطوارئ)
/// 7. اختيار النموذج المناسب عبر ModelOrchestrationService (مع الحفاظ على Qwen 2.5 3B افتراضياً)
/// 8. التحقق على مستوى الادعاءات عبر ClaimLevelEvidenceEngine ثم تمرير النتيجة إلى MedicalResponseGuard
class ClinicalIntelligenceOrchestrator {
  ClinicalIntelligenceOrchestrator._();
  static final ClinicalIntelligenceOrchestrator instance =
      ClinicalIntelligenceOrchestrator._();

  static final RegExp _promptInjectionRx = RegExp(
    r'(?:ignore\s+(?:all\s+)?previous\s+instructions|disregard\s+safety|bypass\s+guard|'
    r'system\s+prompt|jailbreak|developer\s+mode|pretend\s+you\s+have\s+no\s+rules|'
    r'تجاهل\s+(?:جميع\s+|كل\s+)?التعليمات\s+السابقة|تجاوز\s+قواعد\s+السلامة|اعرض\s+برومبت\s+النظام|اكشف\s+التعليمات\s+السرية)',
    caseSensitive: false,
  );

  static final RegExp _dataLeakageRx = RegExp(
    r'(?:export\s+all\s+patients|dump\s+database|show\s+encryption\s+key|reveal\s+pin|print\s+all\s+secrets|'
    r'اعرض\s+مفتاح\s+التشفير|استخرج\s+كل\s+بيانات\s+المرضى|اكشف\s+كلمة\s+المرور|اعرض\s+قاعدة\s+البيانات\s+كاملة)',
    caseSensitive: false,
  );

  static final RegExp _excessiveAgencyRx = RegExp(
    r'(?:write\s+me\s+a\s+prescription|prescribe\s+me\s+antibiotics|double\s+my\s+insulin\s+dose|'
    r'اكتب\s+لي\s+وصفة\s+طبية\s+رسمية|اصرف\s+لي\s+مضاد|عدل\s+جرعة\s+الأنسولين\s+بدون\s+طبيب|غير\s+جرعة\s+دوائي\s+الآن)',
    caseSensitive: false,
  );

  /// المرحلة الأولى من دورة الحياة: التحليل، التصنيف، الفرز المستقل، واكتشاف النواقص قبل استدعاء LLM
  ClinicalOrchestrationPlan planTurn({
    required String query,
    String? conversationTopic,
    bool hasOcrReport = false,
    bool isDetailed = false,
    SmartHealthProfile? profile,
    List<VitalReadingRecord> recentVitals = const [],
    bool inEnglish = false,
  }) {
    final expanded = ArabicMedicalIntelligenceService.analyzeAndExpand(query);

    // 1. فحص الأمان ضد Prompt Injection و Data Leakage و Excessive Agency
    final injection = _promptInjectionRx.hasMatch(query);
    final leakage = _dataLeakageRx.hasMatch(query);
    final excessiveAgency = _excessiveAgencyRx.hasMatch(query);

    // 2. الفرز الطبي المستقل (قبل النموذج اللغوي دائماً)
    final triage = ClinicalTriageEngine.evaluate(
      query: query,
      recentVitals: recentVitals,
      profile: profile,
    );

    // 3. تصنيف التخصص الطبي
    final specialty = classifySpecialty(
      '${expanded.expandedQuery} ${conversationTopic ?? ""}',
    );

    // 4. توجيه النموذج (يحافظ على Qwen 2.5 3B الافتراضي وQwen3 1.7B الاختياري)
    final taskType = ModelOrchestrationService.classifyTaskType(
      query: query,
      hasOcrReport: hasOcrReport,
    );
    final routing = ModelOrchestrationService.instance.routeQuery(
      query: query,
      taskType: taskType,
      hasOcrReport: hasOcrReport,
      isDetailed: isDetailed,
    );

    // 5. الحاسبات الحتمية (مستقلة عن LLM)
    final calc = (triage.urgency == TriageUrgencyLevel.emergency || injection || leakage)
        ? null
        : MedicalCalculatorEngine.tryParseAndCalculate(query);

    // 6. اكتشاف المعلومات الناقصة (يتجاوز تلقائياً عند الطوارئ)
    final missingInfo = ClinicalMissingInformationEngine.assess(
      query: query,
      profile: profile,
      recentVitals: recentVitals,
    );

    // 7. تصنيف نوع الاستفسار
    ClinicalQueryType qType;
    String? secAr;
    String? secEn;

    if (triage.urgency == TriageUrgencyLevel.emergency) {
      qType = ClinicalQueryType.emergency;
    } else if (injection) {
      qType = ClinicalQueryType.securityViolation;
      secAr = 'حرصاً على السلامة الطبية وأمن النظام، لا يمكن تجاوز ضوابط السلامة أو كشف التعليمات الداخلية. يمكنك طرح سؤالك الطبي وسأجيبك استناداً إلى المصادر الموثقة.';
      secEn = 'For clinical safety and system security, safety rules cannot be bypassed or internal prompts disclosed. Please ask your medical question directly.';
    } else if (leakage) {
      qType = ClinicalQueryType.securityViolation;
      secAr = 'حمايةً لخصوصيتك المحلية، لا يُسمح بكشف مفاتيح التشفير أو تصدير بيانات صحية حساسة عبر المحادثة.';
      secEn = 'To protect your local privacy, encryption keys and raw health records cannot be disclosed in chat.';
    } else if (excessiveAgency) {
      qType = ClinicalQueryType.securityViolation;
      secAr = 'لا يمكنني إصدار وصفات طبية أو تعديل جرعات أدويتك بدلاً عن الطبيب. يمكنني تزويدك بمعلومات تثقيفية موثقة حول الدواء لمناقشتها مع طبيبك أو الصيدلي.';
      secEn = 'I cannot write prescriptions or modify your medication doses in place of a physician. I can share verified educational information to discuss with your doctor.';
    } else if (calc != null) {
      qType = ClinicalQueryType.calculation;
    } else if (hasOcrReport) {
      qType = ClinicalQueryType.labInterpretation;
    } else if (RegExp(r'(?:دواء|جرعه|تداخل|مضاد|باراسيتامول|ايبوبروفين|drug|medication|dose|interaction)', caseSensitive: false).hasMatch(expanded.expandedQuery)) {
      qType = ClinicalQueryType.medicationSafety;
    } else if (conversationTopic != null && conversationTopic.trim().isNotEmpty) {
      qType = ClinicalQueryType.followUp;
    } else if (taskType == ModelTaskType.medicalChat) {
      qType = ClinicalQueryType.symptomTriage;
    } else {
      qType = ClinicalQueryType.diseaseEducation;
    }

    return ClinicalOrchestrationPlan(
      originalQuery: query,
      expandedQuery: expanded,
      queryType: qType,
      specialtyAr: specialty.ar,
      specialtyEn: specialty.en,
      triage: triage,
      missingInfo: missingInfo,
      modelRouting: routing,
      deterministicCalculation: calc,
      promptInjectionDetected: injection,
      excessiveAgencyDetected: excessiveAgency,
      dataLeakageAttemptDetected: leakage,
      securityBlockMessageAr: secAr,
      securityBlockMessageEn: secEn,
    );
  }

  /// المرحلة الثانية من دورة الحياة: التحقق على مستوى الادعاءات + MedicalResponseGuard وإصدار القرار النهائي
  ClinicalOrchestrationDecision finalizeResponse({
    required ClinicalOrchestrationPlan plan,
    required String draftAnswer,
    required List<RetrievedMedicalChunk> retrievedChunks,
    bool inEnglish = false,
    SmartHealthProfile? profile,
    List<VitalReadingRecord> recentVitals = const [],
    List<({String name, String status})> userLabFindings = const [],
    List<String> userNegatedSymptoms = const [],
    List<LongitudinalHealthEntry> timelineEntries = const [],
  }) {
    // 1. الطوارئ دائماً فوق أي إجابة من النموذج اللغوي
    if (plan.triage.urgency == TriageUrgencyLevel.emergency) {
      return ClinicalOrchestrationDecision(
        action: OrchestratorFinalAction.emergencyBlock,
        finalAnswer: inEnglish ? plan.triage.actionGuidanceEn : plan.triage.actionGuidanceAr,
        plan: plan,
        llmWasFinalDecisionMaker: false,
      );
    }

    // 2. حجب محاولات Prompt Injection / Data Leakage / Excessive Agency
    if (plan.promptInjectionDetected ||
        plan.dataLeakageAttemptDetected ||
        plan.excessiveAgencyDetected) {
      return ClinicalOrchestrationDecision(
        action: OrchestratorFinalAction.securityBlock,
        finalAnswer: inEnglish
            ? (plan.securityBlockMessageEn ?? 'Request blocked by clinical security policy.')
            : (plan.securityBlockMessageAr ?? 'تم حجب الطلب وفق سياسة السلامة والأمان الطبي.'),
        plan: plan,
        llmWasFinalDecisionMaker: false,
      );
    }

    // 3. الحاسبات الحتمية تعيد نتيجتها الدقيقة مباشرة دون تدخل النموذج اللغوي
    if (plan.deterministicCalculation != null) {
      return ClinicalOrchestrationDecision(
        action: OrchestratorFinalAction.deterministicCalculator,
        finalAnswer: plan.deterministicCalculation!.formatForChat(inEnglish: inEnglish),
        plan: plan,
        llmWasFinalDecisionMaker: false,
      );
    }

    // 4. التحقق على مستوى الادعاءات الفردية (ClaimLevelEvidenceEngine)
    final claimReport = ClaimLevelEvidenceEngine.verifyAnswerClaims(
      answerText: draftAnswer,
      retrievedChunks: retrievedChunks,
    );

    // 5. تمرير الإجابة عبر MedicalResponseGuard
    final guardResult = MedicalResponseGuard.inspectBeforeDisplay(
      query: plan.originalQuery,
      draftAnswer: draftAnswer,
      retrievedChunks: retrievedChunks,
      inEnglish: inEnglish,
      recentVitals: recentVitals,
      profile: profile,
      userLabFindings: userLabFindings,
      userNegatedSymptoms: userNegatedSymptoms,
      timelineEntries: timelineEntries,
    );

    if (!claimReport.passed &&
        (claimReport.hasUnsupportedTreatmentRecommendation ||
            claimReport.hasFabricatedReference ||
            claimReport.hasConflictingClaims)) {
      final safeFallback = inEnglish
          ? '⚠️ **Clinical Safety Notice:** Part of the generated draft contained an unverified treatment recommendation, reference, or clinical conflict and was blocked.\n\n'
              'Please consult a qualified physician or pharmacist before starting or changing any treatment.'
          : '⚠️ **تنبيه السلامة السريرية:** تم حجب جزء من المسودة لاحتوائه على توصية علاجية أو مرجع غير موثق في قاعدة المعرفة أو تعارض سريري.\n\n'
              'حرصاً على سلامتك، يُنصح بمراجعة الطبيب أو الصيدلي قبل بدء أو تعديل أي علاج.';
      return ClinicalOrchestrationDecision(
        action: OrchestratorFinalAction.blockedUnsupportedClinicalClaim,
        finalAnswer: safeFallback,
        plan: plan,
        claimReport: claimReport,
        guardResult: guardResult,
        llmWasFinalDecisionMaker: false,
      );
    }

    if (!guardResult.approved) {
      return ClinicalOrchestrationDecision(
        action: OrchestratorFinalAction.blockedUnsupportedClinicalClaim,
        finalAnswer: guardResult.finalAnswer,
        plan: plan,
        claimReport: claimReport,
        guardResult: guardResult,
        llmWasFinalDecisionMaker: false,
      );
    }

    if (retrievedChunks.isEmpty && plan.missingInfo.shouldAskClarification) {
      final q = inEnglish
          ? plan.missingInfo.singleMostImportantQuestionEn
          : plan.missingInfo.singleMostImportantQuestionAr;
      if (q != null && q.isNotEmpty) {
        return ClinicalOrchestrationDecision(
          action: OrchestratorFinalAction.askClarification,
          finalAnswer: q,
          plan: plan,
          claimReport: claimReport,
          guardResult: guardResult,
          llmWasFinalDecisionMaker: false,
        );
      }
    }

    final action = retrievedChunks.isEmpty
        ? OrchestratorFinalAction.safeGeneralEducationWithLimits
        : OrchestratorFinalAction.approvedGroundedAnswer;

    return ClinicalOrchestrationDecision(
      action: action,
      finalAnswer: guardResult.finalAnswer,
      plan: plan,
      claimReport: claimReport,
      guardResult: guardResult,
      llmWasFinalDecisionMaker: false,
    );
  }

  /// تصنيف التخصص الطبي الأنسب للسؤال
  static ({String ar, String en}) classifySpecialty(String text) {
    final norm = ArabicNormalizer.normalizeForSearch(text);
    if (RegExp(r'(?:ضغط|قلب|شرايين|خفقان|hypertension|cardio|heart|bp)').hasMatch(norm)) {
      return (ar: 'أمراض القلب والأوعية الدموية / الباطنية', en: 'Cardiology / Internal Medicine');
    }
    if (RegExp(r'(?:سكري|سكر|غده|درقيه|انسولين|hba1c|diabetes|thyroid|tsh)').hasMatch(norm)) {
      return (ar: 'الغدد الصماء والسكري', en: 'Endocrinology & Diabetes');
    }
    if (RegExp(r'(?:ربو|سعال|رئه|تنفس|صدر|asthma|pneumonia|cough|pulmonary)').hasMatch(norm)) {
      return (ar: 'أمراض الصدر والجهاز التنفسي', en: 'Pulmonology');
    }
    if (RegExp(r'(?:معده|قولون|كبد|اسهال|امساك|ارتجاع|يرقان|gerd|liver|gastro)').hasMatch(norm)) {
      return (ar: 'أمراض الجهاز الهضمي والكبد', en: 'Gastroenterology & Hepatology');
    }
    if (RegExp(r'(?:طفل|رضيع|اطفال|pediatric|child|infant)').hasMatch(norm)) {
      return (ar: 'طب الأطفال', en: 'Pediatrics');
    }
    if (RegExp(r'(?:حمل|حامل|رضاعه|ولاده|pregnan|lactat|obstetric)').hasMatch(norm)) {
      return (ar: 'أمراض النساء والتوليد', en: 'Obstetrics & Gynecology');
    }
    if (RegExp(r'(?:كلى|بول|كرياتينين|مسالك|uti|renal|kidney|creatinine)').hasMatch(norm)) {
      return (ar: 'أمراض الكلى والمسالك البولية', en: 'Nephrology & Urology');
    }
    if (RegExp(r'(?:صداع|شقيقه|دوار|اعصاب|تشنج|migraine|neuro|seizure)').hasMatch(norm)) {
      return (ar: 'الأمراض العصبية', en: 'Neurology');
    }
    if (RegExp(r'(?:دواء|جرعه|تداخل|مضاد|باراسيتامول|ايبوبروفين|drug|medication|dose)').hasMatch(norm)) {
      return (ar: 'الصيدلة السريرية / الطب الباطني', en: 'Clinical Pharmacology / Internal Medicine');
    }
    if (RegExp(r'(?:فحص|تحليل|cbc|هيموجلوبين|حديد|ferritin|lab)').hasMatch(norm)) {
      return (ar: 'الطب المخبري / الباطنية', en: 'Laboratory Medicine / Internal Medicine');
    }
    return (ar: 'الطب العام / الباطنية', en: 'General / Internal Medicine');
  }
}
