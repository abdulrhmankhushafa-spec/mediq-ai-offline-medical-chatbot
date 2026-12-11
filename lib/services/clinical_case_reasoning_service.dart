import '../core/utils/medical_dictionary.dart';
import 'conversation_context_service.dart';
import 'medical_safety_layer.dart';

/// مصدر كل معلومة داخل الحالة الطبية المركبة (MEDIQ AI v2.2)
enum FactProvenance {
  userStated,
  extractedFromReport,
  systemInferred,
}

class ProvenancedClinicalFact {
  final String label;
  final String value;
  final FactProvenance provenance;

  const ProvenancedClinicalFact({
    required this.label,
    required this.value,
    required this.provenance,
  });
}

class ClinicalCaseSummary {
  final int? patientAge;
  final List<ProvenancedClinicalFact> facts;
  final List<String> missingInformationAr;
  final List<String> missingInformationEn;
  final ClinicalRiskAssessment riskAssessment;
  final bool isComplexCase;
  final bool polypharmacyDetected;

  const ClinicalCaseSummary({
    required this.patientAge,
    required this.facts,
    required this.missingInformationAr,
    required this.missingInformationEn,
    required this.riskAssessment,
    required this.isComplexCase,
    required this.polypharmacyDetected,
  });

  String formatStructuredCaseNote({required bool inEnglish}) {
    final sb = StringBuffer();
    if (inEnglish) {
      sb.writeln('**Structured Clinical Case Overview (Educational — Not a Diagnosis):**');
      if (patientAge != null) sb.writeln('- **Age (User-stated):** $patientAge years');
      for (final f in facts) {
        final src = f.provenance == FactProvenance.userStated
            ? 'User-stated'
            : (f.provenance == FactProvenance.extractedFromReport ? 'Lab/Report' : 'Inferred');
        sb.writeln('- **${f.label}** [$src]: ${f.value}');
      }
      if (polypharmacyDetected) {
        sb.writeln('- **Medication Complexity:** Multiple medications reported — interaction & side-effect review with a physician/pharmacist is advised.');
      }
      if (missingInformationEn.isNotEmpty) {
        sb.writeln('- **Helpful Details Still Missing:** ${missingInformationEn.join('; ')}');
      }
    } else {
      sb.writeln('**ملخص الحالة الطبية المركبة (تنظيمي للتثقيف — ليس تشخيصاً):**');
      if (patientAge != null) sb.writeln('- **العمر (ذكره المستخدم):** $patientAge سنة');
      for (final f in facts) {
        final src = f.provenance == FactProvenance.userStated
            ? 'ذكره المستخدم'
            : (f.provenance == FactProvenance.extractedFromReport ? 'من التقرير' : 'استنتاج مساعد');
        sb.writeln('- **${f.label}** [$src]: ${f.value}');
      }
      if (polypharmacyDetected) {
        sb.writeln('- **تعدد الأدوية:** تم ذكر استخدام أكثر من دواء — يُنصح بمراجعة التداخلات والآثار الجانبية مع الطبيب أو الصيدلي.');
      }
      if (missingInformationAr.isNotEmpty) {
        sb.writeln('- **معلومات ناقصة تساعد على التوضيح:** ${missingInformationAr.join('؛ ')}');
      }
    }
    return sb.toString().trim();
  }
}

/// خدمة تحليل وتنظيم الحالات الطبية المركبة (ClinicalCaseReasoningService — MEDIQ AI v2.2)
/// تجمع العمر والأمراض المزمنة والأعراض والأدوية والقراءات مع حفظ مصدر كل معلومة
/// وتحدد المعلومات الناقصة ودرجة الاستعجال دون افتراض تشخيص أو علاقة سببية.
class ClinicalCaseReasoningService {
  static final RegExp _ageRx = RegExp(
    r'(?:عمري|العمر|سنه|سنة|عاماً|عاما|age|years?\s*old)\s*[:\-]?\s*(\d{1,3})|(\d{1,3})\s*(?:سنة|سنه|عاماً|عاما|years?\s*old|yo\b)',
    caseSensitive: false,
  );
  static final RegExp _bpReadingRx = RegExp(r'\b(\d{2,3})\s*/\s*(\d{2,3})\b');
  static final RegExp _multiMedRx = RegExp(
    r'(?:أكثر\s+من\s+دواء|اكثر\s+من\s+دواء|عدة\s+أدوية|عده\s+ادويه|أدوية\s+الضغط\s+والسكر|ادوية\s+الضغط\s+والسكر|multiple\s+medications|several\s+meds)',
    caseSensitive: false,
  );

  static ClinicalCaseSummary analyzeCase({
    required String currentQuery,
    String sessionId = 'default_session',
    List<String> reportFindings = const [],
  }) {
    final ctx = ConversationContextService.instance.getContext(sessionId);
    final facts = <ProvenancedClinicalFact>[];

    // Extract age if stated
    int? age;
    final ageMatch = _ageRx.firstMatch(currentQuery);
    if (ageMatch != null) {
      age = int.tryParse(ageMatch.group(1) ?? ageMatch.group(2) ?? '');
      if (age != null && (age < 1 || age > 120)) age = null;
    }

    // Collect conditions, symptoms, and meds from current query + structured context (all userStated)
    final matched = MedicalDictionary.matchEntries(currentQuery);
    final conditions = <String>{...ctx.knownConditions};
    final symptoms = <String>{...ctx.currentSymptoms};
    final meds = <String>{...ctx.mentionedMedications};

    for (final e in matched) {
      final tag = '${e.canonicalAr} (${e.canonicalEn})';
      if (e.category == 'condition') conditions.add(tag);
      if (e.category == 'symptom') symptoms.add(tag);
      if (e.category == 'drug') meds.add(tag);
    }

    if (conditions.isNotEmpty) {
      facts.add(ProvenancedClinicalFact(
        label: 'الأمراض المزمنة / الحالات',
        value: conditions.join('، '),
        provenance: FactProvenance.userStated,
      ));
    }
    if (symptoms.isNotEmpty) {
      facts.add(ProvenancedClinicalFact(
        label: 'الأعراض الحالية',
        value: symptoms.join('، '),
        provenance: FactProvenance.userStated,
      ));
    }
    if (meds.isNotEmpty) {
      facts.add(ProvenancedClinicalFact(
        label: 'الأدوية المذكورة',
        value: meds.join('، '),
        provenance: FactProvenance.userStated,
      ));
    }

    final bpMatch = _bpReadingRx.firstMatch(currentQuery);
    if (bpMatch != null) {
      facts.add(ProvenancedClinicalFact(
        label: 'قراءة ضغط الدم',
        value: '${bpMatch.group(1)}/${bpMatch.group(2)} mmHg',
        provenance: FactProvenance.userStated,
      ));
    }

    for (final rf in reportFindings) {
      if (rf.trim().isNotEmpty) {
        facts.add(ProvenancedClinicalFact(
          label: 'نتيجة تقرير مخبري',
          value: rf.trim(),
          provenance: FactProvenance.extractedFromReport,
        ));
      }
    }

    final polypharmacy = meds.length >= 2 || _multiMedRx.hasMatch(currentQuery);
    final missingAr = <String>[];
    final missingEn = <String>[];

    if (symptoms.isNotEmpty && ctx.reportedDuration == null && !currentQuery.contains('منذ')) {
      missingAr.add('مدة الأعراض وتوقيت بدئها');
      missingEn.add('Symptom duration and onset');
    }
    if (polypharmacy && meds.isEmpty) {
      missingAr.add('الأسماء الدقيقة للأدوية المستخدمة حالياً');
      missingEn.add('Exact names of current medications');
    }
    if (conditions.any((c) => c.contains('السكري')) &&
        symptoms.any((s) => s.contains('الدوخة')) &&
        !RegExp(r'\b\d{2,3}\s*(?:mg|ملجم)?').hasMatch(currentQuery)) {
      missingAr.add('قراءة سكر الدم الحالية أثناء الدوخة');
      missingEn.add('Current blood glucose reading during dizziness');
    }

    final risk = MedicalSafetyLayer.evaluateClinicalRisk(currentQuery);
    final complexityScore = conditions.length + symptoms.length + (polypharmacy ? 1 : 0) + (age != null && age >= 50 ? 1 : 0);

    return ClinicalCaseSummary(
      patientAge: age,
      facts: facts,
      missingInformationAr: missingAr,
      missingInformationEn: missingEn,
      riskAssessment: risk,
      isComplexCase: complexityScore >= 3,
      polypharmacyDetected: polypharmacy,
    );
  }
}
