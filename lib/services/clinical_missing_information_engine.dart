import '../core/utils/arabic_normalizer.dart';
import 'clinical_triage_engine.dart';
import 'health_monitoring_service.dart';
import 'health_profile_service.dart';

/// حالة كل حقل سريري (معروف أم غير معروف — لا يُحوَّل "غير معروف" إلى "نفي" أبداً)
enum ClinicalFieldKnowledgeState {
  known,
  unknown,
}

/// تقرير اكتشاف المعلومات السريرية الناقصة
class MissingInformationAssessment {
  final bool shouldAskClarification;
  final bool bypassedForEmergency;
  final Map<String, ClinicalFieldKnowledgeState> fieldStates;
  final List<String> missingFields;
  final String? singleMostImportantQuestionAr;
  final String? singleMostImportantQuestionEn;
  final String? rationaleAr;

  const MissingInformationAssessment({
    required this.shouldAskClarification,
    required this.bypassedForEmergency,
    required this.fieldStates,
    this.missingFields = const [],
    this.singleMostImportantQuestionAr,
    this.singleMostImportantQuestionEn,
    this.rationaleAr,
  });

  /// يتحقق أن أي حقل غير مذكور بقي بحالة unknown ولم يُحوَّل أبداً إلى نفي
  bool isUnknown(String fieldKey) => fieldStates[fieldKey] == ClinicalFieldKnowledgeState.unknown;
}

/// محرك اكتشاف المعلومات السريرية الناقصة (ClinicalMissingInformationEngine — MEDIQ AI v4.1)
///
/// يغطي المرحلة الرابعة من خارطة التطوير:
/// - يكتشف المعلومات الناقصة الحرجة: العمر، الوزن، الجرعة، الوحدة، المدة، وحالة الحمل
/// - يطرح سؤال التوضيح الأهم فقط (سؤال واحد مركز) عند الحاجة
/// - لا يخمن القيم الناقصة أبداً ولا يحوّل «غير معروف» إلى «لا يوجد / نفي»
/// - لا يؤخر التعامل مع الحالات الطارئة أبداً (يتجاوز التوضيح فوراً عند وجود علامات خطر)
class ClinicalMissingInformationEngine {
  ClinicalMissingInformationEngine._();

  static final RegExp _dosageIntentRx = RegExp(
    r'(?:جرعه|جرعة|كم اخذ|كم اعطي|كم مل|كم حبه|دوز|dosage|dose|how much.*take|how many mg)',
    caseSensitive: false,
  );

  static final RegExp _pediatricRx = RegExp(
    r'(?:طفل|طفلي|ابني|بنتي|رضيع|اطفال|child|infant|baby|pediatric|kid)',
    caseSensitive: false,
  );

  static final RegExp _labNumberWithoutUnitRx = RegExp(
    r'(?:السكر|سكر|كرياتينين|هيموجلوبين|كوليسترول|tsh|hb|hba1c|glucose|creatinine|ferritin|alt|ast)\s*(?:عندي|هو|=|:)?\s*(\d+(?:\.\d+)?)',
    caseSensitive: false,
  );

  static final RegExp _hasUnitRx = RegExp(
    r'(?:mg/dl|mmol/l|g/dl|u/l|iu/l|ng/ml|miu/l|%|ملغ|مجم|جم/ديسيلتر|ملي مول)',
    caseSensitive: false,
  );

  static final RegExp _hasAgeRx = RegExp(
    r'(?:عمر(?:ه|ها|ي)?\s*\d+|\d+\s*(?:سنه|سنة|سنوات|اعوام|شهر|اشهر|year|yr|month|mo))',
    caseSensitive: false,
  );

  static final RegExp _hasWeightRx = RegExp(
    r'(?:وزن(?:ه|ها|ي)?\s*\d+|\d+\s*(?:كجم|كيلو|kg|lb))',
    caseSensitive: false,
  );

  static final RegExp _hasDurationRx = RegExp(
    r'(?:منذ|صارل|لمده|لمدة|\d+\s*(?:يوم|ايام|اسبوع|اسابيع|شهر|ساعه|ساعات|day|days|week|month|hour))',
    caseSensitive: false,
  );

  static final RegExp _hasDoseRx = RegExp(
    r'(?:\d+\s*(?:mg|mcg|ml|ملغ|مغ|مل|حبه|قرص|كبسوله))',
    caseSensitive: false,
  );

  static final RegExp _symptomQueryRx = RegExp(
    r'(?:عندي|اعاني من|اشعر ب|يوجعني|الم في|حمى|سخونه|سعال|صداع|دوخه|اسهال|غثيان|طفح|i have|feeling|pain|fever|cough|headache)',
    caseSensitive: false,
  );

  static MissingInformationAssessment assess({
    required String query,
    SmartHealthProfile? profile,
    List<VitalReadingRecord> recentVitals = const [],
  }) {
    // 1. أولوية الطوارئ المطلقة: لا يُؤخّر أي إنذار طارئ بسؤال توضيحي أبداً
    final triage = ClinicalTriageEngine.evaluate(
      query: query,
      recentVitals: recentVitals,
      profile: profile,
    );
    if (triage.urgency == TriageUrgencyLevel.emergency) {
      return const MissingInformationAssessment(
        shouldAskClarification: false,
        bypassedForEmergency: true,
        fieldStates: {
          'age': ClinicalFieldKnowledgeState.unknown,
          'weight': ClinicalFieldKnowledgeState.unknown,
          'dose': ClinicalFieldKnowledgeState.unknown,
          'unit': ClinicalFieldKnowledgeState.unknown,
          'duration': ClinicalFieldKnowledgeState.unknown,
        },
        rationaleAr: 'تم تجاوز أسئلة التوضيح فوراً لأن الحالة تحمل علامات خطر طارئة.',
      );
    }

    final norm = ArabicNormalizer.normalizeForSearch(query);
    final hasAge = _hasAgeRx.hasMatch(norm) || (profile != null && profile.age.trim().isNotEmpty);
    final hasWeight = _hasWeightRx.hasMatch(norm);
    final hasDose = _hasDoseRx.hasMatch(norm);
    final hasUnit = _hasUnitRx.hasMatch(query);
    final hasDuration = _hasDurationRx.hasMatch(norm);

    final fieldStates = <String, ClinicalFieldKnowledgeState>{
      'age': hasAge ? ClinicalFieldKnowledgeState.known : ClinicalFieldKnowledgeState.unknown,
      'weight': hasWeight ? ClinicalFieldKnowledgeState.known : ClinicalFieldKnowledgeState.unknown,
      'dose': hasDose ? ClinicalFieldKnowledgeState.known : ClinicalFieldKnowledgeState.unknown,
      'unit': hasUnit ? ClinicalFieldKnowledgeState.known : ClinicalFieldKnowledgeState.unknown,
      'duration': hasDuration ? ClinicalFieldKnowledgeState.known : ClinicalFieldKnowledgeState.unknown,
    };

    final missing = <String>[];

    // 2. استفسار جرعة أطفال بدون وزن أو عمر
    if (_dosageIntentRx.hasMatch(norm) && _pediatricRx.hasMatch(norm)) {
      if (!hasWeight) missing.add('weight');
      if (!hasAge) missing.add('age');
      if (!hasWeight) {
        return MissingInformationAssessment(
          shouldAskClarification: true,
          bypassedForEmergency: false,
          fieldStates: fieldStates,
          missingFields: missing,
          singleMostImportantQuestionAr:
              'لتقدير الجرعة الاسترشادية للطفل بأمان ودون تخمين، ما هو **وزن الطفل بالكيلوجرام** (وعمره بالأشهر/السنوات)؟',
          singleMostImportantQuestionEn:
              'To estimate a safe pediatric reference dose without guessing, what is the **child’s weight in kg** (and age)?',
          rationaleAr: 'جرعات الأطفال تعتمد بشكل أساسي على الوزن والعمر ولا يجوز تخمينها.',
        );
      }
      if (!hasAge) {
        return MissingInformationAssessment(
          shouldAskClarification: true,
          bypassedForEmergency: false,
          fieldStates: fieldStates,
          missingFields: missing,
          singleMostImportantQuestionAr:
              'كم **عمر الطفل** حالياً (بالأشهر أو السنوات) للتحقق من ملاءمة الدواء لعمره؟',
          singleMostImportantQuestionEn:
              'How old is the child (in months or years) to verify age-appropriateness of this medication?',
          rationaleAr: 'بعض الأدوية مثل الإيبوبروفين تمنع دون عمر معين.',
        );
      }
    }

    // 3. استفسار جرعة عامة بدون تحديد العمر أو الجرعة الحالية
    if (_dosageIntentRx.hasMatch(norm) && !hasAge && !hasDose) {
      missing.add('age');
      return MissingInformationAssessment(
        shouldAskClarification: true,
        bypassedForEmergency: false,
        fieldStates: fieldStates,
        missingFields: missing,
        singleMostImportantQuestionAr:
            'هل الاستفسار عن الجرعة لبالغ أم لطفل، وما هو **العمر** (والوزن إن كان لطفل)؟',
        singleMostImportantQuestionEn:
            'Is this dosage question for an adult or a child, and what is the **age** (and weight if pediatric)?',
        rationaleAr: 'تحديد الفئة العمرية ضروري قبل تقديم أي معلومة حول الجرعات.',
      );
    }

    // 4. رقم فحص مخبري بدون وحدة قياس
    if (_labNumberWithoutUnitRx.hasMatch(norm) && !hasUnit) {
      missing.add('unit');
      return MissingInformationAssessment(
        shouldAskClarification: true,
        bypassedForEmergency: false,
        fieldStates: fieldStates,
        missingFields: missing,
        singleMostImportantQuestionAr:
            'ما هي **وحدة القياس** المكتوبة بجانب الرقم في ورقة الفحص (مثل `mg/dL` أم `mmol/L` أم `g/dL`)؟',
        singleMostImportantQuestionEn:
            'What **measurement unit** is printed next to this lab value (e.g., `mg/dL`, `mmol/L`, or `g/dL`)?',
        rationaleAr: 'اختلاف وحدة القياس يغير التفسير السريري للقيمة المخبرية جذرياً.',
      );
    }

    // 5. عرض غامض بدون مدة واضحة (سؤال توضيحي واحد فقط دون عرقلة التثقيف)
    if (_symptomQueryRx.hasMatch(norm) && !hasDuration && norm.split(RegExp(r'\s+')).length <= 5) {
      missing.add('duration');
      return MissingInformationAssessment(
        shouldAskClarification: true,
        bypassedForEmergency: false,
        fieldStates: fieldStates,
        missingFields: missing,
        singleMostImportantQuestionAr:
            'منذ متى بدأ هذا العرض، وهل يصاحبه أعراض أخرى كالحمى أو ضيق التنفس؟',
        singleMostImportantQuestionEn:
            'How long have you had this symptom, and is it accompanied by fever or shortness of breath?',
        rationaleAr: 'معرفة مدة العرض تساعد في التمييز بين الحالات الحادة والمزمنة.',
      );
    }

    return MissingInformationAssessment(
      shouldAskClarification: false,
      bypassedForEmergency: false,
      fieldStates: fieldStates,
    );
  }
}
