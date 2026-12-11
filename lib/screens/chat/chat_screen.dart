import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/app_keys.dart';
import '../../core/l10n/app_strings.dart';
import '../../controllers/app_controller.dart';
import '../../services/local_llm_service.dart';
import '../../services/ocr_service.dart';
import '../../services/pdf_export_service.dart';
import '../../widgets/mediq_logo.dart';

class ChatScreen extends StatefulWidget {
  final Map<String, dynamic> chatData;
  final bool embedded;
  final VoidCallback? onOpenDrawer;
  final VoidCallback? onOpenSettings;
  final Function(Map<String, dynamic>)? onSelectChatFromHistory;
  final VoidCallback? onStartNewChat;

  const ChatScreen({
    super.key,
    required this.chatData,
    this.embedded = false,
    this.onOpenDrawer,
    this.onOpenSettings,
    this.onSelectChatFromHistory,
    this.onStartNewChat,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _ctrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final List<Map<String, dynamic>> _exchanges = [];

  bool _loading = false;
  bool _scanningOcr = false;
  String _pendingQuestion = '';
  String? _pendingImagePath;
  final ValueNotifier<String> _streamingPreviewNotifier = ValueNotifier<String>('');
  String? _activeTopic;
  final List<String> _sessionNegatedTerms = [];
  final Map<String, int> _feedbackByMsgId = {};
  String? _conversationId;

  // Attached photo staged BEFORE sending (editable OCR text + custom question)
  String? _stagedImagePath;
  String? _stagedOcrText;

  @override
  void initState() {
    super.initState();
    final initialQ = widget.chatData['question']?.toString() ?? '';
    final idStr = widget.chatData['id']?.toString() ?? 'new';
    final isNewSession = widget.chatData['isNewSession'] == true || idStr.startsWith('new');

    if (!isNewSession) {
      _conversationId = idStr;
      final savedExchanges = (widget.chatData['exchanges'] as List?)?.cast<Map<String, dynamic>>();
      if (savedExchanges != null && savedExchanges.isNotEmpty) {
        _exchanges.addAll(savedExchanges);
      } else if (initialQ.isNotEmpty) {
        _exchanges.add(Map<String, dynamic>.from(widget.chatData));
      }
      _activeTopic = widget.chatData['topic']?.toString() ??
          widget.chatData['subtitle']?.toString() ??
          initialQ;
    }

    if (isNewSession && initialQ.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _send(initialQ));
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _scrollCtrl.dispose();
    _streamingPreviewNotifier.dispose();
    super.dispose();
  }

  void _scrollToBottomDuringStream() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollCtrl.hasClients) return;
      final pos = _scrollCtrl.position;
      // Only auto-follow if the user is already near the bottom; use jumpTo to avoid overlapping animation jank
      if (pos.maxScrollExtent - pos.pixels <= 220) {
        _scrollCtrl.jumpTo(pos.maxScrollExtent);
      }
    });
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent + 140,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  List<Map<String, String>> _buildHistory() {
    final hist = <Map<String, String>>[];
    for (final ex in _exchanges) {
      final q = ex['question']?.toString() ?? '';
      final a = _extractFullAnswerText(ex);
      if (q.isNotEmpty) hist.add({'role': 'user', 'content': q});
      if (a.isNotEmpty) hist.add({'role': 'assistant', 'content': a});
    }
    return hist;
  }

  String _extractFullAnswerText(Map<String, dynamic> data) {
    final direct = data['answerText']?.toString().trim() ?? '';
    if (direct.isNotEmpty) return direct;

    final sb = StringBuffer();
    final intro = data['answerIntro']?.toString().trim() ?? '';
    if (intro.isNotEmpty) sb.writeln(intro);

    final sections = data['sections'] as List?;
    if (sections != null && sections.isNotEmpty) {
      for (final sec in sections) {
        final m = sec as Map<String, dynamic>;
        sb.writeln('\n**${m['heading']}**');
        for (final itm in (m['items'] as List)) {
          sb.writeln('- $itm');
        }
      }
    } else {
      final bullets = (data['bullets'] as List?)?.cast<String>() ?? [];
      for (final b in bullets) {
        sb.writeln('- $b');
      }
    }
    return sb.toString().trim();
  }

  List<Map<String, dynamic>> _collectRecentLabCards() {
    for (int i = _exchanges.length - 1; i >= 0; i--) {
      final cards = (_exchanges[i]['labCards'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
      if (cards.isNotEmpty) return cards;
    }
    return const [];
  }

  String _cleanDisplayTopic(String raw) {
    var t = raw.trim();
    t = t.replaceAll(RegExp(r'\s*-\s*(معلومات وتحذيرات السلامة|معلومات دوائية عامة|إرشادات السلامة)'), '');
    if (appController.isArabic) {
      final stripped = t.replaceAll(RegExp(r'\s*\([A-Za-z0-9\s/\-.,+]+\)'), '').trim();
      if (stripped.isNotEmpty) t = stripped;
    }
    if (t.length > 30) t = '${t.substring(0, 30)}…';
    return t;
  }

  Future<void> _send([String? preset, bool bypassCache = false, String? responseModeOverride]) async {
    if (_loading) return;
    final typed = (preset ?? _ctrl.text).trim();
    final hasStagedImage = preset == null && _stagedImagePath != null;

    if (typed.isEmpty && !hasStagedImage) return;
    if (_loading) return;

    final queryText = typed.isNotEmpty
        ? typed
        : AppStrings.t(
            'حلّل هذه الصورة الطبية واشرح نتائجها بوضوح',
            'Analyze this medical image and explain the results clearly',
          );

    final imgPath = hasStagedImage ? _stagedImagePath : null;
    final ocrText = hasStagedImage ? _stagedOcrText : null;

    if (preset == null) {
      _ctrl.clear();
      _stagedImagePath = null;
      _stagedOcrText = null;
    }

    final history = _buildHistory();
    final currentTopic = _activeTopic;

    _streamingPreviewNotifier.value = '';
    setState(() {
      _loading = true;
      _pendingQuestion = queryText;
      _pendingImagePath = imgPath;
    });
    _scrollToBottom();

    try {
      final reply = await appController.generateReplyAsync(
        queryText,
        conversationId: _conversationId,
        history: history,
        conversationTopic: currentTopic,
        ocrRawText: ocrText,
        imagePath: imgPath,
        bypassCache: bypassCache,
        recentLabCards: _collectRecentLabCards(),
        sessionNegatedTerms: List<String>.from(_sessionNegatedTerms),
        responseModeOverride: responseModeOverride,
        onStreamUpdate: (partial) {
          if (!mounted) return;
          _streamingPreviewNotifier.value = partial;
          _scrollToBottomDuringStream();
        },
      );

      // LabTrendService enrichment now runs inside AppController.generateReplyAsync before SQLite persistence.

      if (mounted) {
        setState(() {
          _conversationId ??= reply['conversationId']?.toString() ?? reply['id']?.toString();
          _exchanges.add(reply);
          final newTopic = reply['topic']?.toString().trim() ?? '';
          if (newTopic.isNotEmpty) _activeTopic = newTopic;
          final newNeg = (reply['negatedTerms'] as List?)?.map((e) => e.toString()).toList() ?? const [];
          for (final n in newNeg) {
            if (n.isNotEmpty && !_sessionNegatedTerms.contains(n)) {
              _sessionNegatedTerms.add(n);
            }
          }
        });
        _scrollToBottom();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppStrings.t('حدث خطأ مؤقت أثناء المعالجة. حاول مرة أخرى.', 'Temporary processing error. Please try again.'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        _streamingPreviewNotifier.value = '';
        setState(() {
          _loading = false;
          _pendingQuestion = '';
          _pendingImagePath = null;
        });
      }
    }
  }

  void _openScanSheet() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? const Color(0xFF111C30) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.withOpacity(0.35),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0284C7).withOpacity(0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      Icons.document_scanner_rounded,
                      color: Color(0xFF0284C7),
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          AppStrings.scanTitle,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          AppStrings.scanSub,
                          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          AppStrings.t(
                            'لأعلى دقة: صوّر الجهة الإنجليزية لتقرير التحليل أو علبة الدواء بإضاءة جيدة.',
                            'Best accuracy: photograph the English side of lab reports or medicine boxes in good light.',
                          ),
                          style: const TextStyle(fontSize: 11, color: Color(0xFF0284C7), fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                tileColor: isDark ? Colors.white.withOpacity(0.04) : const Color(0xFFF1F5F9),
                leading: const Icon(Icons.camera_alt_rounded, color: Color(0xFF0284C7)),
                title: Text(
                  AppStrings.takePhoto,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _stagePhotoWithOcr(fromCamera: true);
                },
              ),
              const SizedBox(height: 10),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                tileColor: isDark ? Colors.white.withOpacity(0.04) : const Color(0xFFF1F5F9),
                leading: const Icon(Icons.photo_library_rounded, color: Color(0xFF0EA5E9)),
                title: Text(
                  AppStrings.pickGallery,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _stagePhotoWithOcr(fromCamera: false);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _stagePhotoWithOcr({required bool fromCamera}) async {
    setState(() => _scanningOcr = true);
    final res = await OcrService.instance.extractFromImage(
      fromCamera: fromCamera,
      conversationId: _conversationId ?? widget.chatData['id']?.toString(),
    );
    if (!mounted) return;
    setState(() => _scanningOcr = false);

    if (res.success) {
      setState(() {
        _stagedImagePath = res.filePath;
        _stagedOcrText = res.text;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppStrings.t(
              'تمت قراءة الصورة ✓ يمكنك تعديل النص أو كتابة سؤالك ثم إرسال',
              'Image scanned ✓ Edit OCR text or add your question and tap Send',
            ),
          ),
          duration: const Duration(seconds: 3),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res.error ??
                AppStrings.t(
                  'لم يتم العثور على نص واضح في الصورة. جرب إضاءة أوضح.',
                  'No clear text found in image. Try better lighting.',
                ),
          ),
        ),
      );
    }
  }

  Future<void> _editStagedOcrDialog() async {
    final editCtrl = TextEditingController(text: _stagedOcrText ?? '');
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(AppStrings.t('مراجعة وتعديل نص الصورة (OCR)', 'Review & Edit OCR Text')),
        content: TextField(
          controller: editCtrl,
          maxLines: 8,
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            hintText: AppStrings.t('صحّح أي رقم أو اسم فحص...', 'Correct any value or lab name...'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(AppStrings.t('إلغاء', 'Cancel')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, editCtrl.text.trim()),
            child: Text(AppStrings.t('حفظ التعديل', 'Save')),
          ),
        ],
      ),
    );
    editCtrl.dispose();
    if (saved != null && mounted) {
      setState(() => _stagedOcrText = saved);
    }
  }

  Future<void> _exportPdf(Map<String, dynamic> data) async {
    try {
      final path = await PdfExportService.exportConsultationPdf(
        question: data['question']?.toString() ?? '',
        answerText: _extractFullAnswerText(data),
        isArabic: appController.isArabic,
        source: data['source']?.toString() ?? '',
        labCards: (data['labCards'] as List?)?.cast<Map<String, dynamic>>() ?? const [],
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppStrings.t('تم حفظ التقرير PDF بنجاح ✓\n$path', 'PDF Report saved ✓\n$path'),
          ),
          backgroundColor: const Color(0xFF059669),
          duration: const Duration(seconds: 5),
          action: SnackBarAction(
            label: AppStrings.t('مشاركة', 'Share'),
            textColor: Colors.white,
            onPressed: () => PdfExportService.sharePdfFile(
              path,
              isArabic: appController.isArabic,
            ),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('PDF Error: $e')));
    }
  }

  Future<void> _exportDoctorVisitSummary() async {
    if (_exchanges.isEmpty) return;
    try {
      final path = await PdfExportService.exportThreadSummaryPdf(
        exchanges: _exchanges,
        isArabic: appController.isArabic,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppStrings.t(
              'تم حفظ ملخص زيارة الطبيب (PDF) بنجاح ✓\n$path',
              'Doctor Visit Summary PDF saved ✓\n$path',
            ),
          ),
          backgroundColor: const Color(0xFF059669),
          duration: const Duration(seconds: 5),
          action: SnackBarAction(
            label: AppStrings.t('مشاركة', 'Share'),
            textColor: Colors.white,
            onPressed: () => PdfExportService.sharePdfFile(
              path,
              isArabic: appController.isArabic,
            ),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('PDF Error: $e')));
    }
  }

  void _openModeSelectorSheet() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final current = appController.responseMode;
    final modes = [
      (
        id: 'instant',
        title: AppStrings.t('فوري (Instant)', 'Instant'),
        sub: AppStrings.t('إجابة فورية خلال < 5 مللي ثانية من قاعدة المعرفة الموثّقة بدون استهلاك RAM', 'Sub-5ms verified offline KB answers with zero RAM overhead'),
        icon: Icons.flash_on_rounded,
        color: const Color(0xFF10B981),
      ),
      (
        id: 'fast',
        title: AppStrings.t('سريع (Fast — مُوصى به)', 'Fast (Recommended)'),
        sub: AppStrings.t('إجابة سريرية موثّقة فورية مع استدعاء الذكاء المحلي للأسئلة الحرة فقط', 'Instant clinical KB answers + local AI only for open-ended queries'),
        icon: Icons.bolt_rounded,
        color: const Color(0xFF0284C7),
      ),
      (
        id: 'detailed',
        title: AppStrings.t('مفصّل (Detailed AI)', 'Detailed AI'),
        sub: AppStrings.t('يضيف توضيحاً مخصصاً من النموذج المحلي (Qwen2.5) أسفل الإجابة الموثّقة', 'Adds tailored local AI (Qwen2.5) insight beneath verified references'),
        icon: Icons.menu_book_rounded,
        color: const Color(0xFF7C3AED),
      ),
    ];

    showModalBottomSheet(
      context: context,
      backgroundColor: isDark ? const Color(0xFF111C30) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.withOpacity(0.35),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                AppStrings.t('اختر وضع الإجابة الذكية', 'Select AI Response Mode'),
                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 10),
              ...modes.map((m) {
                final selected = current == m.id;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(
                        color: selected ? m.color : (isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
                        width: selected ? 1.5 : 1,
                      ),
                    ),
                    tileColor: selected
                        ? m.color.withOpacity(0.10)
                        : (isDark ? Colors.white.withOpacity(0.03) : const Color(0xFFF8FAFC)),
                    leading: Icon(m.icon, color: m.color),
                    title: Text(m.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                    subtitle: Text(m.sub, style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B))),
                    trailing: selected ? Icon(Icons.check_circle_rounded, color: m.color) : null,
                    onTap: () {
                      appController.setResponseMode(m.id);
                      Navigator.pop(ctx);
                      if (m.id == 'detailed') {
                        final llm = LocalLlmService.instance;
                        if (!llm.isReady && llm.state != LlmLoadState.loading) {
                          if (llm.detectedModelPath != null) {
                            llm.autoDetectAndLoad(requestPermission: true);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  AppStrings.t(
                                    'تم تفعيل الوضع المفصّل — جاري تحميل النموذج الذكي المحلي تلقائياً...',
                                    'Detailed mode enabled — loading local AI model automatically...',
                                  ),
                                ),
                              ),
                            );
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  AppStrings.t(
                                    'تم تفعيل الوضع المفصّل (عرض موسّع). لتحليل أعمق بالذكاء المحلي، حمّل نموذج Qwen2.5 من الإعدادات.',
                                    'Detailed mode active (expanded view). Load Qwen2.5 in Settings for deeper AI insights.',
                                  ),
                                ),
                                action: SnackBarAction(
                                  label: AppStrings.t('فحص التنزيلات', 'Scan'),
                                  onPressed: () => llm.autoDetectAndLoad(requestPermission: true),
                                ),
                              ),
                            );
                          }
                        }
                      }
                    },
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // ListenableBuilder ensures instant UI rebuilds on language, speed mode, theme, and LLM changes!
    return ListenableBuilder(
      listenable: appController,
      builder: (context, _) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final llm = LocalLlmService.instance;
        final showWelcome = _exchanges.isEmpty && !_loading;

        final mode = appController.responseMode;
        final Color modeColor = mode == 'instant'
            ? const Color(0xFF10B981)
            : mode == 'detailed'
                ? const Color(0xFF7C3AED)
                : const Color(0xFF0284C7);
        final IconData modeIcon = mode == 'instant'
            ? Icons.flash_on_rounded
            : mode == 'detailed'
                ? Icons.menu_book_rounded
                : Icons.bolt_rounded;
        final String modeLabel = mode == 'instant'
            ? AppStrings.t('فوري', 'Instant')
            : mode == 'detailed'
                ? AppStrings.t('مفصّل', 'Detailed')
                : AppStrings.t('سريع', 'Fast');

        return Scaffold(
          appBar: AppBar(
            elevation: 0,
            scrolledUnderElevation: 0.5,
            backgroundColor: Theme.of(context).scaffoldBackgroundColor,
            leading: IconButton(
              icon: const Icon(Icons.menu_rounded),
              onPressed: () {
                if (widget.onOpenDrawer != null) {
                  widget.onOpenDrawer!();
                } else {
                  mainScaffoldKey.currentState?.openDrawer();
                }
              },
            ),
            titleSpacing: 2,
            title: GestureDetector(
              onTap: () {
                if (!llm.isReady && llm.state != LlmLoadState.loading) {
                  llm.autoDetectAndLoad(requestPermission: true);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(llm.statusMessage)),
                  );
                }
              },
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'MEDIQ ',
                    style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
                  ),
                  const Text(
                    'AI',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 17,
                      color: Color(0xFF0EA5E9),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: llm.isReady
                          ? const Color(0xFF10B981)
                          : llm.state == LlmLoadState.loading
                              ? const Color(0xFFF59E0B)
                              : const Color(0xFF0284C7),
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ),
              ),
            ),
            actions: [
              // Response Mode Selector Pill (opens clear explanation BottomSheet)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: InkWell(
                  onTap: _openModeSelectorSheet,
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: modeColor.withOpacity(0.14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(modeIcon, size: 13, color: modeColor),
                        const SizedBox(width: 4),
                        Text(
                          modeLabel,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: modeColor,
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: modeColor),
                      ],
                    ),
                  ),
                ),
              ),
              if (!showWelcome)
                IconButton(
                  tooltip: AppStrings.newChat,
                  onPressed: () {
                    setState(() {
                      _exchanges.clear();
                      _conversationId = null;
                      _activeTopic = null;
                      _sessionNegatedTerms.clear();
                      _stagedImagePath = null;
                      _stagedOcrText = null;
                    });
                    if (widget.onStartNewChat != null) widget.onStartNewChat!();
                  },
                  icon: const Icon(Icons.edit_square, size: 20),
                ),
              PopupMenuButton<String>(
                tooltip: AppStrings.t('المزيد', 'More'),
                icon: const Icon(Icons.more_vert_rounded, size: 20),
                onSelected: (val) {
                  if (val == 'lang') {
                    appController.toggleLanguage();
                  } else if (val == 'pdf') {
                    _exportDoctorVisitSummary();
                  }
                },
                itemBuilder: (ctx) => [
                  PopupMenuItem<String>(
                    value: 'lang',
                    child: Row(
                      children: [
                        const Icon(Icons.translate_rounded, size: 18, color: Color(0xFF0284C7)),
                        const SizedBox(width: 10),
                        Text(appController.isArabic ? 'Switch to English' : 'التبديل للعربية'),
                      ],
                    ),
                  ),
                  if (_exchanges.isNotEmpty)
                    PopupMenuItem<String>(
                      value: 'pdf',
                      child: Row(
                        children: [
                          const Icon(Icons.picture_as_pdf_rounded, size: 18, color: Color(0xFF0284C7)),
                          const SizedBox(width: 10),
                          Text(AppStrings.t('تصدير ملخص للطبيب (PDF)', 'Export Doctor Summary (PDF)')),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 2),
            ],
            bottom: llm.state == LlmLoadState.loading
                ? const PreferredSize(
                    preferredSize: Size.fromHeight(2.5),
                    child: LinearProgressIndicator(
                      minHeight: 2.5,
                      color: Color(0xFF0EA5E9),
                      backgroundColor: Colors.transparent,
                    ),
                  )
                : null,
          ),
          body: Column(
            children: [
              Expanded(
                child: showWelcome
                    ? _buildWelcomeView(isDark)
                    : ListView(
                        controller: _scrollCtrl,
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                        children: [
                          ..._exchanges.asMap().entries.map((entry) {
                            final idx = entry.key;
                            final ex = entry.value;
                            final isLast = idx == _exchanges.length - 1 && !_loading;
                            return Padding(
                              padding: EdgeInsets.only(top: idx == 0 ? 4 : 20),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _userBubble(
                                    ex['question'].toString(),
                                    ex['imagePath']?.toString(),
                                    isDark,
                                  ),
                                  const SizedBox(height: 14),
                                  _aiGeminiResponse(ex, isDark, showFollowUps: isLast),
                                ],
                              ),
                            );
                          }),
                          if (_loading) ...[
                            const SizedBox(height: 20),
                            _userBubble(_pendingQuestion, _pendingImagePath, isDark),
                            const SizedBox(height: 14),
                            _streamingAiBubble(isDark),
                          ],
                        ],
                      ),
              ),
              _composerBar(isDark),
            ],
          ),
        );
      },
    );
  }

  Widget _buildWelcomeView(bool isDark) {
    final suggestions = AppStrings.isAr
        ? [
            {
              'q': 'ما هي أعراض فقر الدم وعلاجه؟',
              'icon': Icons.bloodtype_rounded,
              'color': 0xFFE11D48,
              'isScan': false,
            },
            {
              'q': 'كيف أتعامل مع ارتفاع ضغط الدم؟',
              'icon': Icons.favorite_rounded,
              'color': 0xFF0284C7,
              'isScan': false,
            },
            {
              'q': 'ما فائدة فيتامين D وأعراض نقصه؟',
              'icon': Icons.wb_sunny_rounded,
              'color': 0xFFF59E0B,
              'isScan': false,
            },
            {
              'q': 'تحليل صورة فحص مخبري أو دواء',
              'icon': Icons.document_scanner_rounded,
              'color': 0xFF10B981,
              'isScan': true,
            },
          ]
        : [
            {
              'q': 'What are anemia symptoms and treatments?',
              'icon': Icons.bloodtype_rounded,
              'color': 0xFFE11D48,
              'isScan': false,
            },
            {
              'q': 'How can I manage high blood pressure?',
              'icon': Icons.favorite_rounded,
              'color': 0xFF0284C7,
              'isScan': false,
            },
            {
              'q': 'Benefits and deficiency signs of Vitamin D',
              'icon': Icons.wb_sunny_rounded,
              'color': 0xFFF59E0B,
              'isScan': false,
            },
            {
              'q': 'Scan a lab report or medication photo',
              'icon': Icons.document_scanner_rounded,
              'color': 0xFF10B981,
              'isScan': true,
            },
          ];

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: [
                    const Color(0xFF0284C7).withOpacity(0.16),
                    const Color(0xFF14B8A6).withOpacity(0.08),
                  ],
                ),
              ),
              child: const MediqLogo(size: 54, showText: false),
            ),
            const SizedBox(height: 16),
            ShaderMask(
              shaderCallback: (bounds) => const LinearGradient(
                colors: [Color(0xFF0284C7), Color(0xFF0EA5E9), Color(0xFF14B8A6)],
              ).createShader(bounds),
              child: Text(
                AppStrings.welcomeHeading,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              AppStrings.welcomeSub,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: isDark ? Colors.white60 : const Color(0xFF64748B),
              ),
            ),
            if (appController.healthProfile.isConfigured) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withOpacity(0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.verified_user_rounded, size: 13, color: Color(0xFF10B981)),
                    const SizedBox(width: 5),
                    Text(
                      AppStrings.t('ملفك الصحي الذكي مُفعّل ✓', 'Smart Health Profile Active ✓'),
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF10B981),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 22),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 1.55,
              children: suggestions.map((item) {
                final c = Color(item['color'] as int);
                final isScan = item['isScan'] == true;
                return InkWell(
                  onTap: () => isScan ? _openScanSheet() : _send(item['q'] as String),
                  borderRadius: BorderRadius.circular(18),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF111C30) : Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: isDark ? Colors.white.withOpacity(0.07) : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(7),
                          decoration: BoxDecoration(
                            color: c.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(item['icon'] as IconData, color: c, size: 18),
                        ),
                        Text(
                          item['q'] as String,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            height: 1.3,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _userBubble(String text, String? imagePath, bool isDark) {
    final hasImage = imagePath != null && imagePath.isNotEmpty && File(imagePath).existsSync();
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.80),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF0284C7), Color(0xFF0369A1)],
            ),
            borderRadius: const BorderRadiusDirectional.only(
              topStart: Radius.circular(20),
              topEnd: Radius.circular(6),
              bottomStart: Radius.circular(20),
              bottomEnd: Radius.circular(20),
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF0284C7).withOpacity(0.18),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (hasImage) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.file(
                    File(imagePath),
                    height: 140,
                    width: double.infinity,
                    fit: BoxFit.cover,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              Text(
                text,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _streamingAiBubble(bool isDark) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _aiAvatar(),
        const SizedBox(width: 10),
        Expanded(
          child: ValueListenableBuilder<String>(
            valueListenable: _streamingPreviewNotifier,
            builder: (context, preview, _) {
              if (preview.isEmpty) {
                return Row(
                  children: [
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Color(0xFF0EA5E9),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      AppStrings.thinking,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white70 : const Color(0xFF475569),
                      ),
                    ),
                  ],
                );
              }
              return _RichMedicalText(text: preview, isDark: isDark);
            },
          ),
        ),
      ],
    );
  }

  Widget _aiGeminiResponse(
    Map<String, dynamic> data,
    bool isDark, {
    bool showFollowUps = false,
  }) {
    final fullText = _extractFullAnswerText(data);
    final isEmergency = data['isEmergency'] == true;
    final source = data['source']?.toString().trim() ?? '';
    final labCards = (data['labCards'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
    final followUps = (data['suggestedFollowUps'] as List?)?.cast<String>() ?? const [];

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _aiAvatar(isEmergency: isEmergency),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (labCards.isNotEmpty) ...[
                ...labCards.map((c) => _VisualLabCard(card: c, isDark: isDark)),
                const SizedBox(height: 8),
              ],
              if ((data['triageLabel']?.toString() ?? '').isNotEmpty && !isEmergency) ...[
                Builder(builder: (_) {
                  final level = data['triageLevel']?.toString() ?? 'self_care';
                  final color = level == 'urgent'
                      ? const Color(0xFFDC2626)
                      : (level == 'consult' ? const Color(0xFFD97706) : const Color(0xFF059669));
                  final icon = level == 'urgent'
                      ? Icons.emergency_rounded
                      : (level == 'consult' ? Icons.medical_information_rounded : Icons.check_circle_outline_rounded);
                  return Container(
                    margin: const EdgeInsets.only(bottom: 7),
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: color.withOpacity(isDark ? 0.18 : 0.10),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: color.withOpacity(0.35)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 13, color: color),
                        const SizedBox(width: 5),
                        Text(
                          data['triageLabel'].toString(),
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color),
                        ),
                      ],
                    ),
                  );
                }),
              ],
              Container(
                padding: isEmergency ? const EdgeInsets.all(14) : EdgeInsets.zero,
                decoration: isEmergency
                    ? BoxDecoration(
                        color: Colors.red.withOpacity(isDark ? 0.16 : 0.08),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.redAccent.withOpacity(0.5)),
                      )
                    : null,
                child: _RichMedicalText(text: fullText, isDark: isDark),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (source.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white.withOpacity(0.06) : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.verified_rounded, size: 12, color: Color(0xFF0284C7)),
                          const SizedBox(width: 4),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 145),
                            child: Text(
                              source,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.white70 : const Color(0xFF475569),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  _miniAction(
                    icon: Icons.copy_rounded,
                    label: AppStrings.copy,
                    isDark: isDark,
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: fullText.replaceAll('**', '').replaceAll('*', '')));
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(AppStrings.copied),
                          duration: const Duration(seconds: 1),
                        ),
                      );
                    },
                  ),
                  _miniAction(
                    icon: Icons.picture_as_pdf_outlined,
                    label: 'PDF',
                    isDark: isDark,
                    onTap: () => _exportPdf(data),
                  ),
                  _miniAction(
                    icon: Icons.refresh_rounded,
                    label: AppStrings.regenerate,
                    isDark: isDark,
                    onTap: () => _send(data['question'].toString(), true),
                  ),
                  if ((data['engineMode']?.toString() ?? '') != 'qwen2.5_3b_local' &&
                      LocalLlmService.instance.isReady &&
                      !isEmergency)
                    _miniAction(
                      icon: Icons.psychology_rounded,
                      label: AppStrings.t('تفصيل أكثر', 'Deeper AI'),
                      isDark: isDark,
                      onTap: () => _send(data['question'].toString(), true, 'detailed'),
                    ),
                  if (data['latencyMs'] != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white.withOpacity(0.05) : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        '${(data['engineMode']?.toString() == 'qwen2.5_3b_local' || data['engineMode']?.toString() == 'local_llm_active') ? '🧠' : '⚡'} ${(((data['latencyMs'] as num?) ?? 0) / 1000.0).toStringAsFixed(2)}s',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white54 : const Color(0xFF64748B),
                        ),
                      ),
                    ),
                  InkWell(
                    onTap: () {
                      final msgId = data['id'].toString();
                      setState(() => _feedbackByMsgId[msgId] = 1);
                      appController.submitAnswerFeedback(
                        messageId: msgId,
                        query: data['question']?.toString() ?? '',
                        topic: data['topic']?.toString() ?? '',
                        isPositive: true,
                      );
                    },
                    borderRadius: BorderRadius.circular(14),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.thumb_up_alt_outlined,
                        size: 14,
                        color: _feedbackByMsgId[data['id'].toString()] == 1
                            ? const Color(0xFF059669)
                            : (isDark ? Colors.white38 : const Color(0xFF94A3B8)),
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: () {
                      final msgId = data['id'].toString();
                      setState(() => _feedbackByMsgId[msgId] = -1);
                      appController.submitAnswerFeedback(
                        messageId: msgId,
                        query: data['question']?.toString() ?? '',
                        topic: data['topic']?.toString() ?? '',
                        isPositive: false,
                      );
                    },
                    borderRadius: BorderRadius.circular(14),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.thumb_down_alt_outlined,
                        size: 14,
                        color: _feedbackByMsgId[data['id'].toString()] == -1
                            ? const Color(0xFFDC2626)
                            : (isDark ? Colors.white38 : const Color(0xFF94A3B8)),
                      ),
                    ),
                  ),
                ],
              ),
              if (showFollowUps && followUps.isNotEmpty && !isEmergency) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: followUps.map((f) {
                    return InkWell(
                      onTap: () => _send(f),
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF111C30) : Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: const Color(0xFF0284C7).withOpacity(0.32),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.subdirectory_arrow_left_rounded,
                              size: 13,
                              color: Color(0xFF0284C7),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              f,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.white : const Color(0xFF0F172A),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _aiAvatar({bool isEmergency = false}) {
    return Container(
      width: 30,
      height: 30,
      margin: const EdgeInsets.only(top: 2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: isEmergency
              ? [const Color(0xFFDC2626), const Color(0xFFEF4444)]
              : [const Color(0xFF0284C7), const Color(0xFF14B8A6)],
        ),
      ),
      child: Icon(
        isEmergency ? Icons.warning_amber_rounded : Icons.auto_awesome_rounded,
        color: Colors.white,
        size: 16,
      ),
    );
  }

  Widget _miniAction({
    required IconData icon,
    required String label,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: isDark ? Colors.white54 : const Color(0xFF64748B)),
            const SizedBox(width: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                color: isDark ? Colors.white54 : const Color(0xFF64748B),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _composerBar(bool isDark) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_scanningOcr)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    AppStrings.analyzingImage,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            )
          else if (_stagedImagePath != null && File(_stagedImagePath!).existsSync())
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF111C30) : Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFF0284C7).withOpacity(0.35)),
              ),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.file(
                      File(_stagedImagePath!),
                      width: 46,
                      height: 46,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          AppStrings.t('صورة فحص / دواء جاهزة ✓', 'Medical photo ready ✓'),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF10B981),
                          ),
                        ),
                        Text(
                          AppStrings.t(
                            'اضغط القلم لتعديل النص أو أرسل مباشرة',
                            'Tap pencil to edit OCR text or send now',
                          ),
                          style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: AppStrings.t('تعديل نص OCR', 'Edit OCR Text'),
                    icon: const Icon(Icons.edit_outlined, size: 18, color: Color(0xFF0284C7)),
                    onPressed: _editStagedOcrDialog,
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () => setState(() {
                      _stagedImagePath = null;
                      _stagedOcrText = null;
                    }),
                  ),
                ],
              ),
            ),

          if (_activeTopic != null && _activeTopic!.trim().isNotEmpty && _exchanges.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF0284C7).withOpacity(0.18)
                          : const Color(0xFFE0F2FE),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: const Color(0xFF0284C7).withOpacity(0.35),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.link_rounded, size: 13, color: Color(0xFF0284C7)),
                        const SizedBox(width: 5),
                        Text(
                          '${AppStrings.t("الموضوع النشط", "Active topic")}: ${_cleanDisplayTopic(_activeTopic!)}',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: isDark ? const Color(0xFF7DD3FC) : const Color(0xFF0369A1),
                          ),
                        ),
                        const SizedBox(width: 6),
                        InkWell(
                          onTap: () => setState(() => _activeTopic = null),
                          child: Icon(
                            Icons.close_rounded,
                            size: 14,
                            color: isDark ? const Color(0xFF7DD3FC) : const Color(0xFF0369A1),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF111C30) : Colors.white,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(
                color: isDark ? Colors.white.withOpacity(0.08) : const Color(0xFFE2E8F0),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(isDark ? 0.20 : 0.05),
                  blurRadius: 12,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                IconButton(
                  tooltip: AppStrings.scanTitle,
                  onPressed: _loading ? null : _openScanSheet,
                  icon: const Icon(
                    Icons.add_a_photo_outlined,
                    color: Color(0xFF0284C7),
                    size: 22,
                  ),
                ),
                Expanded(
                  child: TextField(
                    controller: _ctrl,
                    maxLines: 4,
                    minLines: 1,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    style: TextStyle(
                      fontSize: 14.5,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                    decoration: InputDecoration(
                      hintText: _stagedImagePath != null
                          ? AppStrings.t(
                              'أضف سؤالك عن الصورة (اختياري)...',
                              'Ask about this photo (optional)...',
                            )
                          : AppStrings.inputHint,
                      hintStyle: TextStyle(
                        fontSize: 13.5,
                        color: isDark ? Colors.white38 : const Color(0xFF94A3B8),
                      ),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: _loading
                      ? IconButton(
                          tooltip: AppStrings.stop,
                          onPressed: () => LocalLlmService.instance.stopGeneration(),
                          style: IconButton.styleFrom(
                            backgroundColor: const Color(0xFFDC2626),
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.stop_rounded, size: 20),
                        )
                      : IconButton(
                          onPressed: () => _send(),
                          style: IconButton.styleFrom(
                            backgroundColor: const Color(0xFF0284C7),
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.arrow_upward_rounded, size: 20),
                        ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 5),
          Text(
            AppStrings.medicalNoticeShort,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 10.5,
              color: isDark ? Colors.white38 : const Color(0xFF94A3B8),
            ),
          ),
        ],
      ),
    );
  }
}

class _VisualLabCard extends StatelessWidget {
  final Map<String, dynamic> card;
  final bool isDark;

  const _VisualLabCard({required this.card, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final isAr = AppStrings.isAr;
    final status = card['status']?.toString() ?? 'normal';
    final statusColor = status == 'normal'
        ? const Color(0xFF10B981)
        : status == 'high'
            ? const Color(0xFFEA580C)
            : const Color(0xFFDC2626);
    final statusLabel = status == 'normal'
        ? (isAr ? 'طبيعي ✓' : 'Normal ✓')
        : status == 'high'
            ? (isAr ? 'مرتفع ↑' : 'High ↑')
            : (isAr ? 'منخفض ↓' : 'Low ↓');

    final ratio = (card['ratio'] as num?)?.toDouble() ?? 0.5;
    final name = isAr ? '${card['nameAr']} (${card['nameEn']})' : '${card['nameEn']}';
    final meaning = isAr ? card['meaningAr']?.toString() ?? '' : card['meaningEn']?.toString() ?? '';
    final prevVal = card['prevValue'];
    final delta = (card['delta'] as num?)?.toDouble();

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF111C30) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: statusColor.withOpacity(0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: statusColor.withOpacity(0.14),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${card['value']} ${card['unit']}',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                  color: statusColor,
                ),
              ),
              Text(
                '${isAr ? 'الطبيعي' : 'Ref'}: ${card['refRange']}',
                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 6,
              backgroundColor: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
              valueColor: AlwaysStoppedAnimation<Color>(statusColor),
            ),
          ),
          if (prevVal != null && delta != null) ...[
            const SizedBox(height: 6),
            Text(
              isAr
                  ? 'المقارنة بالفحص السابق ($prevVal): ${delta >= 0 ? '+${delta.toStringAsFixed(1)}' : delta.toStringAsFixed(1)}'
                  : 'Compared to previous ($prevVal): ${delta >= 0 ? '+${delta.toStringAsFixed(1)}' : delta.toStringAsFixed(1)}',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Color(0xFF0284C7),
              ),
            ),
          ],
          if (meaning.isNotEmpty && status != 'normal') ...[
            const SizedBox(height: 4),
            Text(
              meaning,
              style: TextStyle(
                fontSize: 11.5,
                color: isDark ? Colors.white70 : const Color(0xFF475569),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// منسق النصوص الطبية الغني (يدعم النقاط، القوائم المرقمة 1. 2.، العناوين العريضة، وصناديق التنبيه الملوّنة ⚠️/🚨)
class _RichMedicalText extends StatelessWidget {
  final String text;
  final bool isDark;

  const _RichMedicalText({required this.text, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final baseColor = isDark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B);
    final lines = text.split('\n');
    final widgets = <Widget>[];
    final numberedRx = RegExp(r'^(\d+)[\.\)]\s+(.+)$');

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        widgets.add(const SizedBox(height: 6));
        continue;
      }

      // Color-coded alert callout boxes for ⚠️ and 🚨
      if (line.startsWith('🚨') || line.startsWith('⚠️')) {
        final isUrgent = line.startsWith('🚨');
        final accent = isUrgent ? const Color(0xFFDC2626) : const Color(0xFFD97706);
        widgets.add(
          Container(
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: accent.withOpacity(isDark ? 0.16 : 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: accent.withOpacity(0.35)),
            ),
            child: _parseInlineSpans(line, isDark ? Colors.white : const Color(0xFF0F172A)),
          ),
        );
        continue;
      }

      final numMatch = numberedRx.firstMatch(line);
      if (numMatch != null) {
        final numStr = numMatch.group(1)!;
        final body = numMatch.group(2)!.trim();
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 20,
                  height: 20,
                  margin: const EdgeInsets.only(top: 2),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0284C7).withOpacity(0.14),
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    numStr,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0284C7),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(child: _parseInlineSpans(body, baseColor)),
              ],
            ),
          ),
        );
        continue;
      }

      final isBullet = line.startsWith('- ') || line.startsWith('• ') || line.startsWith('* ');
      final cleanLine = isBullet ? line.substring(2).trim() : line;

      if (isBullet) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 7),
                  child: Icon(Icons.circle, size: 6, color: Color(0xFF0EA5E9)),
                ),
                const SizedBox(width: 9),
                Expanded(child: _parseInlineSpans(cleanLine, baseColor)),
              ],
            ),
          ),
        );
      } else {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: _parseInlineSpans(
              cleanLine.replaceFirst(RegExp(r'^#+\s*'), ''),
              baseColor,
              isHeading: line.startsWith('#'),
            ),
          ),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: widgets,
    );
  }

  Widget _parseInlineSpans(String input, Color baseColor, {bool isHeading = false}) {
    final spans = <TextSpan>[];
    final rx = RegExp(r'\*\*(.+?)\*\*|\*(.+?)\*');
    int lastEnd = 0;

    for (final m in rx.allMatches(input)) {
      if (m.start > lastEnd) {
        spans.add(TextSpan(text: input.substring(lastEnd, m.start)));
      }
      if (m.group(1) != null) {
        spans.add(
          TextSpan(
            text: m.group(1),
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
            ),
          ),
        );
      } else if (m.group(2) != null) {
        spans.add(
          TextSpan(
            text: m.group(2),
            style: TextStyle(
              fontStyle: FontStyle.italic,
              color: isDark ? Colors.white70 : const Color(0xFF475569),
            ),
          ),
        );
      }
      lastEnd = m.end;
    }
    if (lastEnd < input.length) {
      spans.add(TextSpan(text: input.substring(lastEnd)));
    }

    return RichText(
      text: TextSpan(
        style: TextStyle(
          fontSize: isHeading ? 15.5 : 14.5,
          height: 1.48,
          fontWeight: isHeading ? FontWeight.w800 : FontWeight.w400,
          color: baseColor,
        ),
        children: spans,
      ),
    );
  }
}
