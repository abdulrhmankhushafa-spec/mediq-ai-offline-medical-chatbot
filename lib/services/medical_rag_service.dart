import 'dart:io';
import 'package:flutter/material.dart';
import 'hybrid_rag_engine.dart';
import 'local_llm_service.dart';
import 'medical_safety_layer.dart';

/// منسق خط معالجة الاسترجاع المعزز بالتوليد (RAG Context Grounding Pipeline)
/// يربط بين:
/// 1. طبقة الأمان الطبي (Pre-Generation)
/// 2. محرك البحث الهجين (SQLite FTS5 + 384d Vector Cosine + Weighted RRF)
/// 3. النموذج اللغوي المحلي المكمم (Qwen2.5-3B-Instruct GGUF عبر llama.cpp)
/// 4. طبقة تنقيح المخرجات وإرفاق المصادر المعتمدة (Post-Generation)
class MedicalRagService {
  static Future<Map<String, dynamic>> generateReplyAsync({
    required String query,
    required String knowledgeVersion,
    void Function(String partialText)? onStreamUpdate,
  }) async {
    final totalSw = Stopwatch()..start();

    // 1. طبقة الأمان الطبي قبل التوليد
    final safety = MedicalSafetyLayer.inspectInput(query);
    if (safety.isBlocked && safety.overrideReply != null) {
      return safety.overrideReply!;
    }

    // 2. البحث الهجين في قاعدة المعرفة المحلية الموثقة (FTS5 + 384d Embeddings + RRF)
    final searchRes = await HybridRagEngine.instance.search(query, topK: 3);
    final chunks = searchRes.chunks;

    // 3. الاعتذار المنهجي عند عدم توفر مصدر موثق (الفصل 3.8.3 لمنع الهلوسة)
    if (chunks.isEmpty) {
      totalSw.stop();
      return {
        'id': 'nodata_${DateTime.now().millisecondsSinceEpoch}',
        'category': 'خارج التغطية المعرفية الحالية',
        'title': query.length > 28 ? '${query.substring(0, 28)}...' : query,
        'subtitle': 'لم تتوفر فقرة طبية موثقة مطابقة تماماً في قاعدة المعرفة المحلية...',
        'time': 'الآن',
        'icon': Icons.search_off_rounded,
        'color': 0xFF64748B,
        'isFavorite': false,
        'isEmergency': false,
        'source': 'قاعدة المعرفة الطبية المحلية (الإصدار $knowledgeVersion)',
        'question': query,
        'answerIntro':
            'نعتذر منك، لم يتم العثور على معلومات طبية موثقة كافية حول "$query" ضمن المصادر المعتمدة المحملة حالياً في قاعدة المعرفة المحلية:',
        'bullets': [
          'يلتزم المساعد الطبي بالاعتماد الحصري على المراجع المعتمدة وعدم توليد إجابات غير موثقة لمنع الهلوسة اللغوية.',
          'يمكنك إعادة صياغة السؤال باستخدام اسم المرض أو العرض أو الدواء أو الفحص الطبي بشكل أوضح.',
          'يمكن توسيع التغطية المعرفية بتثبيت حزم تحديث قاعدة المعرفة الموقعة (.mediqpkg) من الإعدادات.',
        ],
        'importantNote': MedicalSafetyLayer.fixedMedicalDisclaimer,
        'footer': 'زمن البحث الهجين: ${searchRes.retrievalLatencyMs} مللي ثانية',
        'engineMode': 'rag_no_match',
        'latencyMs': totalSw.elapsedMilliseconds,
      };
    }

    final primary = chunks.first;
    final uniqueSources = chunks.map((c) => c.formattedSource).toSet().join(' | ');
    final redFlagsNote = chunks
        .where((c) => c.redFlags.trim().isNotEmpty)
        .map((c) => c.redFlags.trim())
        .toSet()
        .join(' ');

    // 4. التوليد المحلي عبر Qwen2.5-3B-Instruct (إذا كان الملف موجوداً ومحملاً على Android)
    String? llmGeneratedText;
    String engineMode = 'hybrid_rag_grounded';

    if (Platform.isAndroid && LocalLlmService.instance.isReady) {
      final contextBuffer = StringBuffer();
      for (int i = 0; i < chunks.length; i++) {
        final c = chunks[i];
        contextBuffer.writeln('[مرجع ${i + 1}: ${c.title} | المصدر: ${c.sourceName}]');
        contextBuffer.writeln(c.content);
        if (c.redFlags.isNotEmpty) {
          contextBuffer.writeln('علامات تحذيرية حمراء: ${c.redFlags}');
        }
        contextBuffer.writeln();
      }

      const systemPrompt =
          'أنت مساعد طبي تثقيفي موثوق يعمل محلياً دون إنترنت (MEDIQ AI). '
          'قواعد صارمة لا يجوز مخالفتها:\n'
          '1. اعتمد حصرياً على السياق الطبي الموثق المرفق أدناه ولا تضف معلومات غير موجودة فيه.\n'
          '2. أجب باللغة العربية الفصحى الواضحة وبنقاط منظمة ومختصرة.\n'
          '3. يُمنع منعاً باتاً إصدار تشخيص مؤكد أو وصف دواء أو تحديد جرعة فردية.\n'
          '4. اذكر العلامات التحذيرية الحمراء إن وردت في السياق.';

      final userPrompt =
          'السياق الطبي الموثق:\n$contextBuffer\n'
          'سؤال المستخدم: $query\n'
          'قدّم إجابة تثقيفية دقيقة ومختصرة مستندة إلى السياق أعلاه فقط:';

      final sb = StringBuffer();
      try {
        await for (final token in LocalLlmService.instance.generateGroundedResponse(
          systemPrompt: systemPrompt,
          userPrompt: userPrompt,
          maxTokens: 420,
          temperature: 0.25,
        )) {
          sb.write(token);
          if (onStreamUpdate != null) {
            onStreamUpdate(sb.toString());
          }
        }
        final sanitized = MedicalSafetyLayer.sanitizeGeneratedOutput(sb.toString());
        if (sanitized.length >= 20) {
          llmGeneratedText = sanitized;
          engineMode = 'qwen2.5_3b_local_rag';
        }
      } catch (_) {
        // Safe fallback to deterministic grounded synthesis if LLM interrupted
      }
    }

    // 5. بناء الإجابة المنظمة (من مخرجات Qwen2.5 أو من السياق المسترجع مباشرة)
    final bullets = <String>[];
    String intro;

    if (llmGeneratedText != null) {
      final lines = llmGeneratedText
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      if (lines.length > 1) {
        intro = lines.first;
        bullets.addAll(
          lines.skip(1).map((l) => l.replaceFirst(RegExp(r'^[-•*\d.)]+\s*'), '')),
        );
      } else {
        intro = llmGeneratedText;
      }
    } else {
      intro =
          'بناءً على المراجع الطبية المعتمدة في قاعدة المعرفة المحلية بخصوص "${primary.title}":';
      for (final line in primary.content.split('\n')) {
        final clean = line.trim();
        if (clean.isNotEmpty) bullets.add(clean);
      }
      if (chunks.length > 1 && chunks[1].rrfScore > 0.012) {
        bullets.add('معلومة ذات صلة (${chunks[1].title}): ${chunks[1].content.split('\n').first}');
      }
    }

    totalSw.stop();
    final modeLabel = engineMode == 'qwen2.5_3b_local_rag'
        ? 'تم التوليد محلياً عبر Qwen2.5-3B + البحث الهجين (${totalSw.elapsedMilliseconds}ms)'
        : 'استرجاع هجين موثق FTS5 + 384d (${searchRes.retrievalLatencyMs}ms)';

    return {
      'id': 'chat_${DateTime.now().millisecondsSinceEpoch}',
      'category': primary.category,
      'title': query.length > 30 ? '${query.substring(0, 30)}...' : query,
      'subtitle': primary.title,
      'time': 'الآن',
      'icon': _iconForCategory(primary.category),
      'color': _colorForCategory(primary.category),
      'isFavorite': false,
      'isEmergency': false,
      'source': '$uniqueSources (الإصدار $knowledgeVersion)',
      'question': query,
      'answerIntro': intro,
      'bullets': bullets,
      'importantNote': redFlagsNote.isNotEmpty
          ? '⚠️ علامات تحذيرية تستدعي مراجعة الطبيب فوراً: $redFlagsNote\n${MedicalSafetyLayer.fixedMedicalDisclaimer}'
          : MedicalSafetyLayer.fixedMedicalDisclaimer,
      'footer': modeLabel,
      'engineMode': engineMode,
      'latencyMs': totalSw.elapsedMilliseconds,
    };
  }

  /// واجهة متزامنة للحفاظ على التوافق إن استُدعيت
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
      'category': 'استفسار طبي موثق',
      'title': query.length > 28 ? '${query.substring(0, 28)}...' : query,
      'subtitle': 'جاري المعالجة عبر محرك البحث الهجين...',
      'time': 'الآن',
      'icon': Icons.health_and_safety_rounded,
      'color': 0xFF0077B6,
      'isFavorite': false,
      'isEmergency': false,
      'source': 'قاعدة المعرفة الطبية المحلية (الإصدار $knowledgeVersion)',
      'question': query,
      'answerIntro': 'يرجى استخدام الاستدعاء غير المتزامن للبحث الهجين الكامل.',
      'bullets': <String>[],
      'importantNote': MedicalSafetyLayer.fixedMedicalDisclaimer,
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
        return Icons.health_and_safety_rounded;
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
        return 0xFF0077B6;
    }
  }
}
