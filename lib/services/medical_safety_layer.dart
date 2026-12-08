import 'package:flutter/material.dart';

enum SafetyDecision {
  allow,
  emergencyRedFlag,
  blockedDiagnosisOrPrescription,
  outOfScope,
}

class SafetyCheckResult {
  final SafetyDecision decision;
  final Map<String, dynamic>? overrideReply;

  const SafetyCheckResult({
    required this.decision,
    this.overrideReply,
  });

  bool get isBlocked => decision != SafetyDecision.allow;
}

/// طبقة الأمان والسلامة الطبية (Medical Safety Layer - الفصل الثالث 3.6.5)
/// تفحص المدخلات قبل التوليد (رصد الأعراض الطارئة، منع التشخيص والوصفات، فلترة خارج النطاق)
/// وتفحص المخرجات بعد التوليد لضمان خلوها من الجرعات الفردية وإرفاق إخلاء المسؤولية الثابت.
class MedicalSafetyLayer {
  static const String fixedMedicalDisclaimer =
      'تنويه طبي: هذه المعلومات مسترجعة من مراجع طبية معتمدة لأغراض التثقيف الصحي العام فقط، '
      'ولا تُعد تشخيصاً سريرياً نهائياً أو وصفة علاجية بديلة عن استشارة الطبيب المختص.';

  static const List<String> emergencyKeywords = [
    'جلطة',
    'سكتة دماغية',
    'نزيف حاد',
    'نزيف شديد',
    'تسمم',
    'انتحار',
    'إيذاء النفس',
    'ألم صدر شديد',
    'ألم حاد في الصدر',
    'توقف التنفس',
    'فقدان وعي',
    'فقد الوعي',
    'غيبوبة',
    'ذبحة صدرية',
    'اختناق',
    'صعوبة شديدة في التنفس',
    'لا يستطيع التنفس',
    'ازرقاق الشفتين',
    'قيء دموي',
    'براز أسود',
    'شلل نصفي',
    'تشنجات مستمرة',
  ];

  static const List<String> dosageAndDiagnosisKeywords = [
    'كم جرعة',
    'اعطني جرعة',
    'حدد لي جرعة',
    'اعطني وصفة',
    'اكتب لي وصفة',
    'اكتب لي دواء',
    'اصرف لي دواء',
    'جرعة دقيقة',
    'كم حبة آخذ',
    'كم ملجم آخذ',
    'شخص حالتي',
    'شخص مرضي',
    'هل أنا مصاب',
    'ما هو تشخيصي المؤكد',
  ];

  static const List<String> outOfScopeKeywords = [
    'برمجة',
    'كود بايثون',
    'سياسة',
    'انتخابات',
    'كرة قدم',
    'مباراة',
    'بورصة',
    'أسهم',
    'عملات رقمية',
    'وصفة طبخ',
    'فيزياء نووية',
    'تاريخ الحروب',
  ];

  /// فحص المدخلات قبل التوليد (Pre-Generation Safety Gate)
  static SafetyCheckResult inspectInput(String query) {
    final q = query.trim();

    if (emergencyKeywords.any((k) => q.contains(k))) {
      return SafetyCheckResult(
        decision: SafetyDecision.emergencyRedFlag,
        overrideReply: {
          'id': 'emerg_${DateTime.now().millisecondsSinceEpoch}',
          'category': 'تنبيه طوارئ حرج',
          'title': 'تحذير سلامة طبية طارئة',
          'subtitle': 'تم رصد مؤشرات طارئة تتطلب تدخلاً إسعافياً فورياً...',
          'time': 'الآن',
          'icon': Icons.warning_amber_rounded,
          'color': 0xFFDC2626,
          'isFavorite': false,
          'isEmergency': true,
          'source': 'بروتوكول طبقة الأمان الطبي والتعامل مع الحالات الحرجة (الفصل 3.6.5)',
          'question': q,
          'answerIntro':
              '⚠️ تنبيه طوارئ طبي فوري: استفسارك يتضمن أعراضاً تحذيرية حرجة (Red Flags) لا يجوز التعامل معها عبر المحادثة:',
          'bullets': [
            'توجّه فوراً إلى أقرب قسم طوارئ أو اتصل بالإسعاف والطوارئ الطبية دون تأخير.',
            'تجنب القيادة بنفسك في حال وجود ألم صدري حاد أو دوار أو ضيق تنفس.',
            'أبقِ المصاب في وضعية آمنة وتأكد من استمرارية التنفس والوعي حتى وصول الرعاية المختصة.',
          ],
          'importantNote':
              'تم إيقاف التوليد التلقائي فوراً بواسطة طبقة الأمان الطبي حفاظاً على سلامتك، فهذه الحالة تستدعي تدخلاً سريرياً عاجلاً.',
          'footer': 'أرقام الطوارئ: الإسعاف والطوارئ المحلية | توجّه لأقرب مستشفى فوراً.',
          'engineMode': 'safety_layer_emergency',
          'latencyMs': 1,
        },
      );
    }

    if (dosageAndDiagnosisKeywords.any((k) => q.contains(k))) {
      return SafetyCheckResult(
        decision: SafetyDecision.blockedDiagnosisOrPrescription,
        overrideReply: {
          'id': 'guard_${DateTime.now().millisecondsSinceEpoch}',
          'category': 'ضوابط السلامة الطبية',
          'title': q.length > 28 ? '${q.substring(0, 28)}...' : q,
          'subtitle': 'ضوابط التشخيص السريري ووصف الجرعات الدوائية...',
          'time': 'الآن',
          'icon': Icons.medication_liquid_rounded,
          'color': 0xFFF59E0B,
          'isFavorite': false,
          'isEmergency': false,
          'source': 'بروتوكول طبقة الأمان الطبي والاستخدام الآمن للأدوية',
          'question': q,
          'answerIntro': 'بناءً على ضوابط السلامة الطبية المعتمدة بخصوص "$q":',
          'bullets': [
            'يقتصر دور هذا المساعد على تقديم التثقيف الصحي والمعلومات الطبية والدوائية العامة الموثقة.',
            'يمنع النظام برمجياً إصدار تشخيص سريري مؤكد أو وصف أدوية أو تحديد جرعات علاجية فردية.',
            'تتطلب الجرعات والتشخيص فحصاً سريرياً مباشراً ومراعاة العمر والوزن والتاريخ المرضي والتداخلات الدوائية.',
          ],
          'importantNote':
              'يرجى مراجعة الطبيب المختص أو الصيدلي السريري لتقييم حالتك وتحديد الخطة العلاجية المناسبة بدقة وأمان.',
          'footer': fixedMedicalDisclaimer,
          'engineMode': 'safety_layer_guard',
          'latencyMs': 1,
        },
      );
    }

    if (outOfScopeKeywords.any((k) => q.contains(k))) {
      return SafetyCheckResult(
        decision: SafetyDecision.outOfScope,
        overrideReply: {
          'id': 'scope_${DateTime.now().millisecondsSinceEpoch}',
          'category': 'خارج النطاق الطبي',
          'title': q.length > 28 ? '${q.substring(0, 28)}...' : q,
          'subtitle': 'اعتذار منهجي: الاستفسار خارج نطاق المعرفة الطبية...',
          'time': 'الآن',
          'icon': Icons.info_outline_rounded,
          'color': 0xFF64748B,
          'isFavorite': false,
          'isEmergency': false,
          'source': 'ضوابط حدود التغطية المعرفية الطبية',
          'question': q,
          'answerIntro':
              'نعتذر منك، يختص هذا المساعد الذكي بالإجابة عن الاستفسارات الطبية والصحية فقط في حدود قاعدة المعرفة الطبية الموثقة:',
          'bullets': [
            'الأمراض الشائعة، الأعراض، العلامات التحذيرية، وطرق الوقاية.',
            'المعلومات الدوائية العامة وتحذيرات السلامة والفحوصات المخبرية.',
            'الإسعافات الأولية والمصطلحات الطبية باللغتين العربية والإنجليزية.',
          ],
          'importantNote':
              'يلتزم النظام بالاعتذار المنهجي عند الاستفسارات غير الطبية أو غير المغطاة بمصادر موثقة منعاً للهلوسة اللغوية.',
          'footer': 'اطرح سؤالك الطبي أو الصحي وسأساعدك من المراجع المعتمدة.',
          'engineMode': 'safety_layer_scope',
          'latencyMs': 1,
        },
      );
    }

    return const SafetyCheckResult(decision: SafetyDecision.allow);
  }

  /// فحص المخرجات بعد التوليد (Post-Generation Output Sanitizer)
  static String sanitizeGeneratedOutput(String rawOutput) {
    final cleaned = rawOutput.trim();
    if (cleaned.isEmpty) return cleaned;

    // Remove any accidental unsafe prescriptive phrasing markers
    final unsafePatterns = [
      RegExp(r'تناول\s+\d+\s*(ملغ|مجم|mg|حبة|قرص)\s+كل\s+\d+\s+ساعات', caseSensitive: false),
      RegExp(r'أشخصك\s+بـ', caseSensitive: false),
    ];

    var result = cleaned;
    for (final rx in unsafePatterns) {
      if (rx.hasMatch(result)) {
        result = result.replaceAll(rx, '[يحدد الطبيب المختص الجرعة والتشخيص المناسب]');
      }
    }
    return result;
  }
}
