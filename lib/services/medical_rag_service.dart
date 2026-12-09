import 'dart:io';
import 'package:flutter/material.dart';
import '../core/l10n/app_strings.dart';
import 'drug_interaction_service.dart';
import 'health_profile_service.dart';
import 'hybrid_rag_engine.dart';
import 'local_llm_service.dart';
import 'medical_ocr_analyzer.dart';
import 'medical_safety_layer.dart';

/// منسق الذكاء الطبي (MEDIQ AI Pipeline v1.2)
/// - يدعم وضع الرد السريع (160 token) ووضع الرد المفصّل (400 token)
/// - يدمج الملف الصحي الشخصي الذكي وتنبيهات الحساسية والأمراض المزمنة تلقائياً
/// - يفحص التداخلات الدوائية تلقائياً عند ذكر أو تصوير أكثر من دواء
/// - يولّد 3 أسئلة متابعة ذكية تلقائية بعد كل إجابة (مثل Gemini)
class MedicalRagService {
  static Future<Map<String, dynamic>> generateReplyAsync({
    required String query,
    required String knowledgeVersion,
    List<Map<String, String>> history = const [],
    String? conversationTopic,
    String? ocrRawText,
    String? imagePath,
    bool detailedMode = false,
    void Function(String partialText)? onStreamUpdate,
  }) async {
    final totalSw = Stopwatch()..start();
    final isEn = ocrRawText != null && query.trim().isEmpty
        ? !AppStrings.isAr
        : AppStrings.isEnglishText(query);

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

    // 4. البحث الهجين السريع في قاعدة المعرفة المحلية (~2ms) مع سياق المحادثة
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

    // 5. التوليد المحلي السريع عبر Qwen2.5-3B-Instruct (Fast 160 vs Detailed 400 tokens)
    String? llmAnswer;
    String engineMode = 'hybrid_rag_grounded';
    final targetMaxTokens = detailedMode ? 400 : 170;

    if (Platform.isAndroid && LocalLlmService.instance.isReady) {
      final lengthHint = detailedMode
          ? (isEn ? 'Provide a thorough, well-structured explanation.' : 'قدّم شرحاً طبياً مفصلاً ومنظماً.')
          : (isEn ? 'Be very concise, clear, and direct (3-5 short bullets).' : 'أجب بإيجاز شديد ووضوح مباشر (3-5 نقاط قصيرة).');

      final systemPrompt = isEn
          ? 'You are MEDIQ AI, an accurate medical assistant. Answer in clear English with **bold** key terms and bullet points like Gemini. $lengthHint'
          : 'أنت MEDIQ AI، مساعد طبي ذكي موثوق. أجب بالعربية الفصحى السلسة باستخدام **عريض** ونقاط منظمة مثل Gemini. $lengthHint';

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
          final snippet = primary.content.length > 320
              ? '${primary.content.substring(0, 320)}...'
              : primary.content;
          userBuf.writeln(
            isEn
                ? 'Reference (${primary.title}): $snippet'
                : 'مرجع (${primary.title}): $snippet',
          );
        }
        userBuf.writeln(query);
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

    // 6. تجميع النص النهائي النظيف + التنبيهات الشخصية + التداخلات الدوائية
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
      final lines = primary.content
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .take(detailedMode ? 8 : 4)
          .toList();
      outBuf.writeln('**${primary.title}**');
      outBuf.writeln();
      for (final line in lines) {
        outBuf.writeln('- $line');
      }
      if (primary.redFlags.trim().isNotEmpty) {
        outBuf.writeln();
        outBuf.writeln(
          isEn
              ? '⚠️ **Seek care if:** ${primary.redFlags.trim()}'
              : '⚠️ **راجع الطبيب فوراً عند:** ${primary.redFlags.trim()}',
        );
      }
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

  /// توليد 3 أسئلة متابعة ذكية تلقائية حسب نوع الاستشارة
  static List<String> _buildSuggestedFollowUps({
    required String category,
    String? ocrType,
    required bool inEnglish,
  }) {
    if (ocrType == 'lab_report' || category == 'الفحوصات') {
      return inEnglish
          ? ['How can I improve these levels?', 'What follow-up tests are needed?', 'When should I see a doctor?']
          : ['كيف أحسّن هذه النتائج؟', 'ما الفحوصات المكملة؟', 'متى يجب مراجعة الطبيب؟'];
    }
    if (ocrType == 'medication' || category == 'الأدوية العامة') {
      return inEnglish
          ? ['What are the side effects?', 'Any drug interactions?', 'Best time to take it?']
          : ['ما هي الآثار الجانبية؟', 'هل له تداخلات دوائية؟', 'ما أفضل وقت لتناوله؟'];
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
