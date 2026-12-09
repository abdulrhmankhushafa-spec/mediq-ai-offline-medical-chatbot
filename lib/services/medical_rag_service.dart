import 'dart:io';
import 'package:flutter/material.dart';
import '../core/l10n/app_strings.dart';
import 'drug_interaction_service.dart';
import 'health_profile_service.dart';
import 'hybrid_rag_engine.dart';
import 'local_llm_service.dart';
import 'medical_ocr_analyzer.dart';
import 'medical_safety_layer.dart';

/// منسق الذكاء الطبي (MEDIQ AI Pipeline v1.3)
/// - يدعم 3 أوضاع سرعة:
///   1) 'instant'  → إجابة فورية من قاعدة المعرفة الموثقة (~5ms بدون تشغيل LLM)
///   2) 'fast'     → إجابة ذكية سريعة عبر Qwen2.5-3B (185 token)
///   3) 'detailed' → شرح طبي مفصل ومنظم عبر Qwen2.5-3B (400 token)
/// - يفهم نية السؤال (علاج / وقاية / أعراض / أسباب / متى أراجع الطبيب) لمنع تكرار نفس الفقرات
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

    // 2. تحليل صورة فحص مخبري أو دواء (إذا أُرسلت صورة)
    OcrMedicalAnalysis? ocrAnalysis;
    if (ocrRawText != null && ocrRawText.trim().isNotEmpty) {
      ocrAnalysis = MedicalOcrAnalyzer.analyze(ocrRawText);
    }

    // 3. فحص الملف الصحي الشخصي + التداخلات الدوائية التلقائية
    final profile = HealthProfileService.instance.current;
    final combinedForChecks = '$query ${ocrRawText ?? ''}';
    final personalWarnings = profile.checkPersonalWarnings(combinedForChecks, inEnglish: isEn);
    final interactions = DrugInteractionService.checkTextForMultipleDrugs(combinedForChecks);

    // 4. البحث الهجين السريع في قاعدة المعرفة المحلية (~2ms) مع تثبيت موضوع المتابعة
    final searchQuery = ocrAnalysis != null && ocrAnalysis.medications.isNotEmpty
        ? ocrAnalysis.medications.first.genericName
        : (ocrAnalysis != null && ocrAnalysis.labFindings.isNotEmpty
            ? ocrAnalysis.labFindings.first.nameEn
            : query);

    final searchRes = await HybridRagEngine.instance.search(
      searchQuery,
      topK: 2,
      conversationTopic: conversationTopic,
    );

    final hasGroundedMatch = searchRes.isHighConfidence && searchRes.chunks.isNotEmpty;
    final primary = hasGroundedMatch ? searchRes.chunks.first : null;

    // 5. التوليد المحلي عبر Qwen2.5-3B (يُتخطى في وضع 'instant' لسرعة 5ms)
    String? llmAnswer;
    String engineMode = isInstantOnly ? 'instant_kb_5ms' : 'hybrid_rag_grounded';
    final targetMaxTokens = isDetailed ? 400 : 185;

    if (!isInstantOnly && Platform.isAndroid && LocalLlmService.instance.isReady) {
      final lengthHint = isDetailed
          ? (isEn
              ? 'Provide a clear, thorough, well-structured clinical explanation with numbered steps.'
              : 'قدّم شرحاً طبياً مفصلاً ومنظماً مع خطوات مرقمة واضحة.')
          : (isEn
              ? 'Answer the exact question directly in 3–5 concise, clear bullet points. Do NOT repeat previous answers.'
              : 'أجب مباشرة على السؤال المحدد في 3 إلى 5 نقاط قصيرة وواضحة دون تكرار الإجابات السابقة.');

      final systemPrompt = isEn
          ? 'You are MEDIQ AI, a reliable medical assistant like Gemini. Answer directly, accurately, and logically in English using **bold** terms and clean bullet/numbered lists. $lengthHint'
          : 'أنت MEDIQ AI، مساعد طبي ذكي وموثوق بأسلوب Gemini. أجب بدقة ومنطقية مباشرة على سؤال المستخدم بالعربية الفصحى السلسة باستخدام **عريض** ونقاط منظمة. $lengthHint';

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
                  ? 'Explain these lab/medication image findings clearly:'
                  : 'اشرح نتائج هذا الفحص أو الدواء من الصورة بوضوح:'),
        );
      } else {
        if (primary != null) {
          final snippet = primary.content.length > 420
              ? '${primary.content.substring(0, 420)}...'
              : primary.content;
          userBuf.writeln(
            isEn
                ? 'Verified medical context (${primary.title}): $snippet'
                : 'سياق طبي موثق (${primary.title}): $snippet',
          );
        }
        if (conversationTopic != null &&
            conversationTopic.trim().isNotEmpty &&
            HybridRagEngine.isFollowUpQuery(query)) {
          userBuf.writeln(
            isEn
                ? 'Current topic: $conversationTopic\nUser follow-up question: $query'
                : 'الموضوع الحالي: $conversationTopic\nسؤال المتابعة: $query',
          );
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
          temperature: 0.3,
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

    // 6. تجميع النص النهائي النظيف (مع تنسيق ذكي حسب نية السؤال في حال الاعتماد على قاعدة المعرفة)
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
      final structured = ocrAnalysis.formatStructuredSummary(inEnglish: isEn);
      if (structured.isNotEmpty) outBuf.writeln(structured);
      if (llmAnswer != null) {
        outBuf.writeln();
        outBuf.writeln(llmAnswer);
      } else if (ocrAnalysis.labFindings.isNotEmpty) {
        outBuf.writeln();
        outBuf.writeln(
          isEn
              ? 'Review these results with your doctor for personalized clinical advice.'
              : 'يُنصح بمراجعة الطبيب لتقييم هذه النتائج وفق حالتك الصحية.',
        );
      }
      if (primary != null) verifiedSource = primary.sourceName;
    } else if (llmAnswer != null) {
      outBuf.writeln(llmAnswer);
      if (primary != null) verifiedSource = primary.sourceName;
    } else if (primary != null) {
      outBuf.writeln(_formatIntentAwareKbReply(
        chunk: primary,
        intent: intent,
        isDetailed: isDetailed,
        isEn: isEn,
      ));
      verifiedSource = primary.sourceName;
    } else if (ocrRawText != null && ocrRawText.trim().isNotEmpty) {
      final preview = ocrRawText.length > 240 ? '${ocrRawText.substring(0, 240)}...' : ocrRawText;
      outBuf.writeln(
        isEn
            ? 'Extracted text from image:\n\n"$preview"\n\nLoad `qwen2.5-3b-instruct-q4_k_m.gguf` in **Settings** for full AI explanation.'
            : 'النص المستخلص من الصورة:\n\n"$preview"\n\nلتفسير أي نص طبي بعمق، فعّل النموذج المحلي من **الإعدادات**.',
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

  /// تنسيق ذكي موجّه بنية السؤال (علاج / وقاية / أعراض / علامات خطر) لمنع تكرار نفس البطاقة حرفياً
  static String _formatIntentAwareKbReply({
    required RetrievedMedicalChunk chunk,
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

    sb.writeln('**${chunk.title}**');
    sb.writeln();
    for (final line in allLines.take(isDetailed ? 8 : 4)) {
      sb.writeln('- $line');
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
