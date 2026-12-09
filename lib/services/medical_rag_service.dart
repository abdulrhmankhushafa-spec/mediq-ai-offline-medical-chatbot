import 'dart:io';
import 'package:flutter/material.dart';
import '../core/l10n/app_strings.dart';
import 'drug_interaction_service.dart';
import 'health_profile_service.dart';
import 'hybrid_rag_engine.dart';
import 'local_llm_service.dart';
import 'medical_ocr_analyzer.dart';
import 'medical_safety_layer.dart';

/// منسق الذكاء الطبي (MEDIQ AI Pipeline v1.3.1)
/// - برومبت فائق الإيجاز (~90 token) لتبدأ إجابة Qwen2.5-3B خلال 3–6 ثوانٍ دون تعليق!
/// - تفسير سريري حقيقي لصور الفحوصات المخبرية والأدوية (لا يعيد طباعة نص OCR الخام أبداً)
/// - دمج ذكي للأعراض المتعددة (مثل حمى + ألم صدر + وجع بطن) في إجابة منطقية واحدة
class MedicalRagService {
  static String _detectIntent(String query) {
    final q = query.toLowerCase();
    if (RegExp(r'(علاج|يعالج|اعالج|أعالج|دواء|تخفيف|تخلص|treat|cure|manage|therapy|med)').hasMatch(q)) {
      return 'treatment';
    }
    if (RegExp(r'(وقاي|أقي|اقي|تجنب|منع|prevent|avoid|protect)').hasMatch(q)) {
      return 'prevention';
    }
    if (RegExp(r'(أعراض|اعراض|علامات|symptom|sign)').hasMatch(q)) {
      return 'symptoms';
    }
    if (RegExp(r'(أسباب|اسباب|سبب|لماذا|cause|why)').hasMatch(q)) {
      return 'causes';
    }
    if (RegExp(r'(متى أراجع|متى اراجع|متى أزور|خطير|طوارئ|see a doctor|visit a doctor|emergency|red flag)').hasMatch(q)) {
      return 'red_flags';
    }
    return 'general';
  }

  static Future<Map<String, dynamic>> generateReplyAsync({
    required String query,
    required String knowledgeVersion,
    List<Map<String, String>> history = const [],
    String? conversationTopic,
    String? ocrRawText,
    String? imagePath,
    String responseMode = 'fast', // 'instant' | 'fast' | 'detailed'
    void Function(String partialText)? onStreamUpdate,
  }) async {
    final totalSw = Stopwatch()..start();
    final isEn = ocrRawText != null && query.trim().isEmpty
        ? !AppStrings.isAr
        : AppStrings.isEnglishText(query);

    final intent = _detectIntent(query);
    final isDetailed = responseMode == 'detailed';
    final isInstantOnly = responseMode == 'instant';

    // 1. فحص السلامة والطوارئ
    final safety = MedicalSafetyLayer.inspectInput(query);
    if (safety.isBlocked && safety.overrideReply != null) {
      return safety.overrideReply!;
    }

    // 2. تحليل وتفسير صورة فحص مخبري أو دواء (إذا أُرسلت صورة)
    OcrMedicalAnalysis? ocrAnalysis;
    if (ocrRawText != null && ocrRawText.trim().isNotEmpty) {
      ocrAnalysis = MedicalOcrAnalyzer.analyze(ocrRawText);
    }

    // 3. فحص الملف الصحي الشخصي + التداخلات الدوائية التلقائية
    final profile = HealthProfileService.instance.current;
    final combinedForChecks = '$query ${ocrRawText ?? ''}';
    final personalWarnings = profile.checkPersonalWarnings(combinedForChecks, inEnglish: isEn);
    final interactions = DrugInteractionService.checkTextForMultipleDrugs(combinedForChecks);

    // 4. البحث الهجين السريع في قاعدة المعرفة المحلية (~2ms)
    final searchQuery = ocrAnalysis != null && ocrAnalysis.medications.isNotEmpty
        ? ocrAnalysis.medications.first.genericName
        : (ocrAnalysis != null && ocrAnalysis.labFindings.isNotEmpty
            ? ocrAnalysis.labFindings.first.nameEn
            : (ocrAnalysis != null && ocrAnalysis.qualitativeFindings.isNotEmpty
                ? ocrAnalysis.qualitativeFindings.first.nameEn
                : (ocrRawText != null && ocrRawText.trim().isNotEmpty
                    ? ocrRawText.trim().split(RegExp(r'\s+')).take(12).join(' ')
                    : query)));

    final searchRes = await HybridRagEngine.instance.search(
      searchQuery,
      topK: 2,
      conversationTopic: conversationTopic,
    );

    final hasGroundedMatch = searchRes.isHighConfidence && searchRes.chunks.isNotEmpty;
    final primary = hasGroundedMatch ? searchRes.chunks.first : null;
    final secondary = (hasGroundedMatch && searchRes.chunks.length > 1) ? searchRes.chunks[1] : null;

    // 5. التوليد المحلي السريع عبر Qwen2.5-3B ببرومبت مضغوط (~90 token) لتقليص زمن التفكير إلى 3-6 ثوانٍ
    String? llmAnswer;
    String engineMode = isInstantOnly ? 'instant_kb_5ms' : 'hybrid_rag_grounded';
    final targetMaxTokens = isDetailed ? 340 : 170;

    if (!isInstantOnly && Platform.isAndroid && LocalLlmService.instance.isReady) {
      final systemPrompt = ocrAnalysis != null
          ? (isEn
              ? 'You are MEDIQ AI, a clinical lab interpreter. Explain what the results mean for the patient clearly in short bullet points. Do NOT copy raw OCR text.'
              : 'أنت MEDIQ AI، طبيب مفسّر للفحوصات المخبرية. اشرح للمريض معنى نتائج الفحص (الطبيعي وغير الطبيعي والخطوة التالية) في نقاط واضحة وموجزة، ولا تعيد نسخ نص التقرير الخام.')
          : (isEn
              ? 'You are MEDIQ AI, a clear, logical medical assistant like Gemini. Answer ALL parts of the user question directly in 3-5 crisp bullet points using **bold** terms.'
              : 'أنت MEDIQ AI، طبيب مساعد ذكي بأسلوب Gemini. أجب بدقة ومنطقية على جميع الأعراض أو الأسئلة المذكورة مباشرة في 3 إلى 5 نقاط واضحة باستخدام **عريض**.');

      final userBuf = StringBuffer();
      final profileLine = profile.compactPromptNote(inEnglish: isEn);
      if (profileLine.isNotEmpty) {
        userBuf.writeln(profileLine);
      }

      if (ocrAnalysis != null) {
        userBuf.writeln(ocrAnalysis.compactContextForLlm());
        userBuf.writeln(
          query.trim().isNotEmpty
              ? query
              : (isEn
                  ? 'Interpret these medical test results clearly for the patient:'
                  : 'فسّر نتائج هذا الفحص الطبي للمريض بوضوح واذكر ما يحتاج متابعة:'),
        );
      } else {
        // Keep reference hint ultra-compact (max 150 chars) so prefill stays lightning fast!
        if (primary != null) {
          final firstLine = primary.content.split('\n').first.trim();
          final hint = firstLine.length > 150 ? '${firstLine.substring(0, 150)}...' : firstLine;
          userBuf.writeln('${isEn ? "Hint" : "معلومة"} (${primary.title}): $hint');
        }
        if (conversationTopic != null &&
            conversationTopic.trim().isNotEmpty &&
            HybridRagEngine.isFollowUpQuery(query)) {
          userBuf.writeln('${isEn ? "Topic" : "الموضوع"}: $conversationTopic — $query');
        } else {
          userBuf.writeln(query);
        }
      }

      final sb = StringBuffer();
      try {
        await for (final token in LocalLlmService.instance.generateChatStream(
          systemPrompt: systemPrompt,
          userPrompt: userBuf.toString().trim(),
          history: ocrAnalysis != null ? const [] : history,
          maxTokens: targetMaxTokens,
          temperature: 0.25,
        )) {
          sb.write(token);
          if (onStreamUpdate != null) {
            onStreamUpdate(MedicalSafetyLayer.sanitizeGeneratedOutput(sb.toString()));
          }
        }
        final sanitized = MedicalSafetyLayer.sanitizeGeneratedOutput(sb.toString());
        if (sanitized.length >= 12) {
          llmAnswer = sanitized;
          engineMode = 'qwen2.5_3b_local';
        }
      } catch (_) {}
    }

    // 6. تجميع النص النهائي النظيف والمنطقي
    final outBuf = StringBuffer();

    if (personalWarnings.isNotEmpty) {
      for (final w in personalWarnings) {
        outBuf.writeln(w);
      }
      outBuf.writeln();
    }

    if (interactions.isNotEmpty) {
      outBuf.writeln(isEn ? '⚠️ **Drug Interaction Alert:**' : '⚠️ **تنبيه تداخل دوائي:**');
      for (final inter in interactions) {
        outBuf.writeln(
          isEn
              ? '- **${inter.drugA} + ${inter.drugB}:** ${inter.summaryEn} *(${inter.actionEn})*'
              : '- **${inter.drugA} + ${inter.drugB}:** ${inter.summaryAr} *(${inter.actionAr})*',
        );
      }
      outBuf.writeln();
    }

    String verifiedSource = '';

    if (ocrAnalysis != null && ocrAnalysis.hasStructuredFindings) {
      // Structured clinical interpretation (normal vs abnormal + meaning)
      final structured = ocrAnalysis.formatStructuredSummary(inEnglish: isEn);
      if (structured.isNotEmpty) outBuf.writeln(structured);
      if (llmAnswer != null) {
        outBuf.writeln();
        outBuf.writeln(llmAnswer);
      } else {
        outBuf.writeln();
        outBuf.writeln(
          isEn
              ? '⚠️ **Medical Advice:** Share this report with your physician to correlate these values with your symptoms.'
              : '⚠️ **نصيحة طبية:** يُنصح بعرض هذا التقرير على الطبيب لربط القيم بأعراضك السريرية وتحديد الخطة المناسبة.',
        );
      }
      if (primary != null) verifiedSource = primary.sourceName;
    } else if (llmAnswer != null) {
      outBuf.writeln(llmAnswer);
      if (primary != null) verifiedSource = primary.sourceName;
    } else if (primary != null) {
      // Smart multi-symptom / intent-aware KB synthesis (never raw single-card dump!)
      outBuf.writeln(_formatIntentAwareKbReply(
        chunk: primary,
        secondary: secondary,
        query: query,
        intent: intent,
        isDetailed: isDetailed,
        isEn: isEn,
      ));
      verifiedSource = primary.sourceName;
    } else if (ocrRawText != null && ocrRawText.trim().isNotEmpty) {
      // Never dump raw OCR text back as the answer! Give helpful clinical guidance instead.
      outBuf.writeln(
        isEn
            ? '**Lab Report Analysis:**\n\n- Could not match standard numeric reference ranges automatically from this photo layout.\n- Tap the **pencil icon** on the photo preview to verify the test name & number (e.g., `Hb 11.2`, `FBS 135`), or ensure the local AI model is loaded in **Settings** for full free-text interpretation.'
            : '**تفسير صورة الفحص المخبري:**\n\n- لم تتطابق أرقام الفحص تلقائياً مع القيم المرجعية القياسية بسبب تنسيق الجدول أو وضوح الصورة.\n- للحصول على تفسير فوري ودقيق:\n1. تأكد من تحميل النموذج الذكي المحلي من **الإعدادات ← فحص التنزيلات**.\n2. أو اضغط على **أيقونة القلم** في معاينة الصورة لكتابة اسم الفحص والرقم بوضوح (مثل `Hb 11.2` أو `FBS 135`).',
      );
    } else {
      outBuf.writeln(
        isEn
            ? 'No exact match found in the built-in local KB and the local AI model is not loaded yet.\n- Open **Settings → Local AI Model** and tap **Scan Downloads**.'
            : 'لم يتطابق السؤال مع سجل مدمج، والنموذج الذكي المحلي غير محمّل حالياً.\n- افتح **الإعدادات ← النموذج الذكي المحلي** واضغط **فحص التنزيلات**.',
      );
    }

    final finalAnswerText = outBuf.toString().trim();
    final category = primary?.category ??
        (ocrAnalysis?.type == 'lab_report'
            ? 'الفحوصات'
            : ocrAnalysis?.type == 'medication'
                ? 'الأدوية العامة'
                : (isEn ? 'Medical AI' : 'استشارة طبية'));

    final followUps = _buildSuggestedFollowUps(
      category: category,
      ocrType: ocrAnalysis?.type,
      intent: intent,
      inEnglish: isEn,
    );

    totalSw.stop();
    final displayTitle = query.length > 32 ? '${query.substring(0, 32)}...' : query;

    return {
      'id': 'chat_${DateTime.now().millisecondsSinceEpoch}',
      'category': category,
      'title': displayTitle,
      'subtitle': primary?.title ?? displayTitle,
      'topic': primary?.title ?? conversationTopic ?? query,
      'time': isEn ? 'Now' : 'الآن',
      'icon': _iconForCategory(category),
      'color': _colorForCategory(category),
      'isFavorite': false,
      'isEmergency': false,
      'source': verifiedSource,
      'question': query,
      'imagePath': imagePath ?? '',
      'labCards': ocrAnalysis?.labCardMaps ?? const <Map<String, dynamic>>[],
      'suggestedFollowUps': followUps,
      'answerText': finalAnswerText,
      'answerIntro': finalAnswerText,
      'bullets': <String>[],
      'importantNote': '',
      'footer': '',
      'engineMode': engineMode,
      'latencyMs': totalSw.elapsedMilliseconds,
    };
  }

  static String _formatIntentAwareKbReply({
    required RetrievedMedicalChunk chunk,
    RetrievedMedicalChunk? secondary,
    required String query,
    required String intent,
    required bool isDetailed,
    required bool isEn,
  }) {
    final allLines = chunk.content
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final sb = StringBuffer();

    if (intent == 'red_flags') {
      sb.writeln(
        isEn
            ? '**When to see a doctor for ${chunk.title}:**'
            : '**متى يجب مراجعة الطبيب بخصوص ${chunk.title}؟**',
      );
      sb.writeln();
      if (chunk.redFlags.trim().isNotEmpty) {
        sb.writeln(
          isEn
              ? '🚨 **Seek urgent medical care if:** ${chunk.redFlags.trim()}'
              : '🚨 **راجع الطبيب فوراً عند ظهور:** ${chunk.redFlags.trim()}',
        );
      } else {
        sb.writeln(
          isEn
              ? '- If symptoms persist beyond 48–72 hours, worsen, or interfere with daily life.'
              : '- إذا استمرت الأعراض أكثر من 48–72 ساعة أو ازدادت شدتها أو أثّرت على نشاطك اليومي.',
        );
      }
      return sb.toString().trim();
    }

    if (intent == 'treatment') {
      sb.writeln(
        isEn ? '**Management & Care for ${chunk.title}:**' : '**العلاج والتعامل الطبي مع ${chunk.title}:**',
      );
      sb.writeln();
      final matched = allLines.where((l) => RegExp(r'(علاج|الإدارة|الرعاية|التعامل|الوقاية|دواء|تخفيف|تجنب|treatment|manage|care)').hasMatch(l.toLowerCase())).toList();
      final chosen = matched.isNotEmpty ? matched : allLines.take(3).toList();
      for (int i = 0; i < chosen.length; i++) {
        sb.writeln('${i + 1}. ${chosen[i]}');
      }
      sb.writeln(
        isEn
            ? '\n- Confirm the exact medication and dosage with a physician before starting treatment.'
            : '\n- يُنصح بتأكيد الدواء والجرعة المناسبة مع الطبيب المختص حسب حالتك.',
      );
      if (chunk.redFlags.trim().isNotEmpty) {
        sb.writeln();
        sb.writeln(
          isEn
              ? '⚠️ **Seek care if:** ${chunk.redFlags.trim()}'
              : '⚠️ **راجع الطبيب فوراً عند:** ${chunk.redFlags.trim()}',
        );
      }
      return sb.toString().trim();
    }

    if (intent == 'prevention') {
      sb.writeln(
        isEn ? '**How to Prevent ${chunk.title}:**' : '**طرق الوقاية من ${chunk.title}:**',
      );
      sb.writeln();
      final matched = allLines.where((l) => RegExp(r'(الوقاية|تجنب|نصائح|الغذاء|نمط|prevent|avoid|lifestyle)').hasMatch(l.toLowerCase())).toList();
      final chosen = matched.isNotEmpty ? matched : allLines.reversed.take(2).toList().reversed.toList();
      for (int i = 0; i < chosen.length; i++) {
        sb.writeln('${i + 1}. ${chosen[i]}');
      }
      return sb.toString().trim();
    }

    if (intent == 'symptoms') {
      sb.writeln(
        isEn ? '**Key Symptoms of ${chunk.title}:**' : '**أبرز أعراض ${chunk.title}:**',
      );
      sb.writeln();
      final matched = allLines.where((l) => RegExp(r'(الأعراض|العلامات|التعريف|symptom|sign)').hasMatch(l.toLowerCase())).toList();
      final chosen = matched.isNotEmpty ? matched : allLines.take(3).toList();
      for (final line in chosen) {
        sb.writeln('- $line');
      }
      if (chunk.redFlags.trim().isNotEmpty) {
        sb.writeln();
        sb.writeln(
          isEn
              ? '⚠️ **Warning signs:** ${chunk.redFlags.trim()}'
              : '⚠️ **علامات تستدعي الطبيب فوراً:** ${chunk.redFlags.trim()}',
        );
      }
      return sb.toString().trim();
    }

    // General response: include secondary chunk summary when user asks about multiple symptoms!
    final isMultiSymptom = query.contains(' و') || query.contains(' مع ') || query.toLowerCase().contains(' and ');
    sb.writeln('**${chunk.title}**');
    sb.writeln();
    for (final line in allLines.take(isDetailed ? 6 : 3)) {
      sb.writeln('- $line');
    }
    if (isMultiSymptom && secondary != null && secondary.vectorSimilarity >= 0.22) {
      sb.writeln();
      sb.writeln('**${secondary.title}**');
      final secLines = secondary.content
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .take(2);
      for (final l in secLines) {
        sb.writeln('- $l');
      }
    }
    if (chunk.redFlags.trim().isNotEmpty) {
      sb.writeln();
      sb.writeln(
        isEn
            ? '⚠️ **Seek care if:** ${chunk.redFlags.trim()}'
            : '⚠️ **راجع الطبيب فوراً عند:** ${chunk.redFlags.trim()}',
      );
    }
    return sb.toString().trim();
  }

  static List<String> _buildSuggestedFollowUps({
    required String category,
    String? ocrType,
    required String intent,
    required bool inEnglish,
  }) {
    if (ocrType == 'lab_report' || category == 'الفحوصات') {
      return inEnglish
          ? ['How can I improve these levels?', 'What follow-up tests are needed?', 'When should I see a doctor?']
          : ['كيف أحسّن هذه النتائج؟', 'ما الفحوصات المكملة؟', 'متى أراجع الطبيب؟'];
    }
    if (ocrType == 'medication' || category == 'الأدوية العامة') {
      return inEnglish
          ? ['What are the side effects?', 'Any drug interactions?', 'Best time to take it?']
          : ['ما هي الآثار الجانبية؟', 'هل له تداخلات دوائية؟', 'ما أفضل وقت لتناوله؟'];
    }
    if (intent == 'treatment') {
      return inEnglish
          ? ['How to prevent it?', 'What are its main symptoms?', 'When to visit a doctor?']
          : ['كيف أقي نفسي منه؟', 'ما هي أعراضه؟', 'متى أراجع الطبيب؟'];
    }
    if (intent == 'prevention') {
      return inEnglish
          ? ['What is its treatment?', 'What are its causes?', 'When to visit a doctor?']
          : ['ماهو علاجه؟', 'ما هي أسبابه؟', 'متى أراجع الطبيب؟'];
    }
    return inEnglish
        ? ['What is its treatment?', 'How to prevent it?', 'When to visit a doctor?']
        : ['ماهو علاجه؟', 'كيف أقي نفسي منه؟', 'متى أراجع الطبيب؟'];
  }

  static Map<String, dynamic> generateReply({
    required String query,
    required String knowledgeVersion,
  }) {
    final safety = MedicalSafetyLayer.inspectInput(query);
    if (safety.isBlocked && safety.overrideReply != null) {
      return safety.overrideReply!;
    }
    return {
      'id': 'chat_${DateTime.now().millisecondsSinceEpoch}',
      'category': 'استفسار طبي',
      'title': query.length > 28 ? '${query.substring(0, 28)}...' : query,
      'subtitle': query,
      'time': 'الآن',
      'icon': Icons.auto_awesome_rounded,
      'color': 0xFF0284C7,
      'isFavorite': false,
      'isEmergency': false,
      'source': '',
      'question': query,
      'answerText': '',
      'answerIntro': '',
      'bullets': <String>[],
      'importantNote': '',
      'footer': '',
    };
  }

  static IconData _iconForCategory(String category) {
    switch (category) {
      case 'الأمراض':
        return Icons.medical_information_rounded;
      case 'الأعراض':
        return Icons.monitor_heart_rounded;
      case 'الأدوية العامة':
        return Icons.medication_rounded;
      case 'الفحوصات':
        return Icons.biotech_rounded;
      case 'الوقاية':
        return Icons.shield_outlined;
      case 'الإسعافات الأولية':
        return Icons.emergency_rounded;
      case 'المصطلحات الطبية':
        return Icons.menu_book_rounded;
      default:
        return Icons.auto_awesome_rounded;
    }
  }

  static int _colorForCategory(String category) {
    switch (category) {
      case 'الإسعافات الأولية':
        return 0xFFDC2626;
      case 'الأدوية العامة':
        return 0xFF0F766E;
      case 'الفحوصات':
        return 0xFF7C3AED;
      case 'الوقاية':
        return 0xFF059669;
      case 'المصطلحات الطبية':
        return 0xFF2563EB;
      default:
        return 0xFF0284C7;
    }
  }
}
