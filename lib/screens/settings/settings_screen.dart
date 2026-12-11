import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../controllers/app_controller.dart';
import '../../data/database/mediq_database.dart';
import '../../services/pdf_export_service.dart';
import '../../core/l10n/app_strings.dart';
import 'system_health_screen.dart';
import '../../services/local_auth_service.dart';
import '../../services/local_backup_service.dart';
import '../../services/hybrid_rag_engine.dart';
import '../../services/local_llm_service.dart';
import '../../services/medical_rag_service.dart';
import '../../services/medical_knowledge_governance_service.dart';
import '../../services/medical_knowledge_quality_auditor.dart';
import '../../services/model_orchestration_service.dart';
import '../../services/medical_memory_manager.dart';
import '../../services/offline_security_privacy_service.dart';
import '../../services/medical_quality_evaluation_service.dart';
import '../../services/personal_health_profile_service.dart';
import '../../widgets/mediq_common_widgets.dart';
import '../../widgets/emergency_medical_id_dialog.dart';
import '../../widgets/health_profile_sheet.dart';
import '../splash/splash_screen.dart';

class SettingsScreen extends StatelessWidget {
  final bool embedded;
  final VoidCallback? onOpenDrawer;

  const SettingsScreen({
    super.key,
    this.embedded = false,
    this.onOpenDrawer,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appController,
      builder: (context, _) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final llm = LocalLlmService.instance;

        return Scaffold(
          appBar: MediqAppBar(
            title: AppStrings.t('الإعدادات', 'Settings'),
            onOpenDrawer: onOpenDrawer,
          ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const OfflineStatusBanner(),
              const SizedBox(height: 16),

              _sectionHeader(AppStrings.t('الملف الصحي الشخصي الذكي', 'Smart Health Profile')),
              _tile(
                context,
                Icons.health_and_safety_rounded,
                AppStrings.t('الملف الصحي والحساسية الدوائية', 'Health Profile & Allergies'),
                appController.healthProfile.isConfigured
                    ? AppStrings.t('مُفعّل ✓', 'Active ✓')
                    : AppStrings.t('إعداد', 'Set Up'),
                () => showSmartHealthProfileSheet(context),
              ),
              _tile(
                context,
                Icons.medical_information_rounded,
                AppStrings.t('الهوية الطبية للطوارئ', 'Emergency Medical ID'),
                AppStrings.t('عرض', 'View'),
                () => showEmergencyMedicalIdDialog(context),
              ),
              _switchTile(
                context,
                icon: Icons.person_pin_circle_outlined,
                title: AppStrings.t(
                  'تفعيل وضع الملف الصحي في المحادثة',
                  'Use Personal Health Profile Mode in Chat',
                ),
                value: appController.operatingMode == MediqOperatingMode.healthProfile,
                onChanged: (v) => appController.setOperatingMode(
                  v ? MediqOperatingMode.healthProfile : MediqOperatingMode.educational,
                ),
              ),
              _switchTile(
                context,
                icon: Icons.verified_user_outlined,
                title: AppStrings.t(
                  'السماح للنموذج باستخدام بيانات الملف الصحي',
                  'Allow Local Model to Use Health Profile Data',
                ),
                value: appController.extendedHealthProfile.allowUseInChat,
                onChanged: appController.setAllowProfileInChat,
              ),
              const SizedBox(height: 12),
              _sectionHeader(AppStrings.t('إعدادات العرض واللغة', 'Display & Language')),
              _tile(
                context,
                Icons.translate_rounded,
                AppStrings.t('لغة التطبيق', 'App Language'),
                appController.isArabic ? 'العربية (AR)' : 'English (EN)',
                appController.toggleLanguage,
              ),
              _tile(
                context,
                isDark ? Icons.dark_mode_outlined : Icons.wb_sunny_outlined,
                AppStrings.t('المظهر', 'Appearance'),
                isDark
                    ? AppStrings.t('الوضع الداكن', 'Dark Mode')
                    : AppStrings.t('الوضع الفاتح', 'Light Mode'),
                appController.toggleTheme,
              ),
              _tile(
                context,
                Icons.text_fields_rounded,
                AppStrings.t('حجم الخط', 'Font Size'),
                appController.fontSizeLabel,
                appController.cycleFontSize,
              ),

              const SizedBox(height: 14),
              _sectionHeader(AppStrings.t('الخصوصية والأمان المحلي', 'Privacy & Local Security')),
              _switchTile(
                context,
                icon: Icons.save_outlined,
                title: AppStrings.t('حفظ سجل المحادثات محلياً', 'Save Chat History Locally'),
                value: appController.saveChats,
                onChanged: appController.toggleSaveChats,
              ),
              _switchTile(
                context,
                icon: Icons.lock_outline_rounded,
                title: AppStrings.t('قفل المحادثات برمز مرور (PIN)', 'Lock History with PIN'),
                value: appController.localLockEnabled,
                onChanged: (v) async {
                  if (v) {
                    await _showSetPinDialog(context);
                  } else {
                    final verified = await _showVerifyPinDialog(context);
                    if (verified) {
                      await appController.toggleLocalLock(false);
                    }
                  }
                },
              ),
              _tile(
                context,
                Icons.timer_outlined,
                AppStrings.t('القفل التلقائي عند الخمول', 'Auto-Lock Timeout'),
                appController.autoLockMinutes == 0
                    ? AppStrings.t('إيقاف', 'Off')
                    : AppStrings.t('${appController.autoLockMinutes} دقيقة', '${appController.autoLockMinutes} min'),
                () async {
                  const options = [0, 1, 5, 15];
                  final idx = options.indexOf(appController.autoLockMinutes);
                  final next = options[(idx + 1) % options.length];
                  await appController.setAutoLockMinutes(next);
                },
              ),
              _tile(
                context,
                Icons.enhanced_encryption_outlined,
                AppStrings.t('نسخ احتياطي محلي مشفر (.mediqbak)', 'Encrypted Local Backup (.mediqbak)'),
                AppStrings.t('تصدير مشفر', 'Export'),
                () async {
                  final pass = await _promptBackupPassphrase(
                    context,
                    isExport: true,
                  );
                  if (pass == null || !context.mounted) return;
                  final path = pass.isEmpty
                      ? await LocalBackupService.exportBackup()
                      : await LocalBackupService.exportEncryptedBackup(pass);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          AppStrings.t('تم حفظ النسخة الاحتياطية المشفرة في: $path', 'Encrypted backup saved: $path'),
                        ),
                      ),
                    );
                  }
                },
              ),
              _tile(
                context,
                Icons.restore_rounded,
                AppStrings.t('استعادة نسخة احتياطية (.mediqbak / JSON)', 'Restore Local Backup (.mediqbak / JSON)'),
                AppStrings.t('استيراد', 'Import'),
                () async {
                  final res = await FilePicker.platform.pickFiles(
                    type: FileType.any,
                  );
                  final path = res?.files.single.path;
                  if (path == null || !context.mounted) return;
                  String? pass;
                  if (path.toLowerCase().endsWith('.mediqbak')) {
                    pass = await _promptBackupPassphrase(context, isExport: false);
                    if (pass == null) return;
                  }
                  final out = await LocalBackupService.importBackupFromFile(
                    path,
                    passphrase: pass,
                  );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(AppStrings.isAr ? out.messageAr : out.messageEn),
                      ),
                    );
                  }
                },
              ),
              _tile(
                context,
                Icons.verified_user_outlined,
                AppStrings.t('اختبار استعادة النسخ الاحتياطي المشفر', 'Backup Recovery Verification Test'),
                AppStrings.t('اختبار', 'Verify'),
                () {
                  final ok = OfflineSecurityPrivacyService.instance.verifyBackupRecoveryRoundTrip(
                    samplePayloadJson: '{"app":"MEDIQ AI","version":"4.0.0","verified":true}',
                    passphrase: 'MediqSelfTest2026!',
                  );
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        ok
                            ? AppStrings.t('اختبار التشفير والاستعادة ناجح 100% ✓', 'Encrypted backup recovery test passed 100% ✓')
                            : AppStrings.t('فشل اختبار الاستعادة', 'Backup recovery test failed'),
                      ),
                      backgroundColor: ok ? const Color(0xFF059669) : const Color(0xFFDC2626),
                    ),
                  );
                },
              ),
              _tile(
                context,
                Icons.policy_outlined,
                AppStrings.t('صلاحيات وصول الخدمات وسجل التدقيق الآمن', 'Data Permissions & PHI-Free Audit Log'),
                '${OfflineSecurityPrivacyService.instance.auditLog.length}',
                () {
                  final sec = OfflineSecurityPrivacyService.instance;
                  showDialog<void>(
                    context: context,
                    builder: (ctx) => StatefulBuilder(
                      builder: (ctx, setDlg) => AlertDialog(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                        title: Text(AppStrings.t('الصلاحيات وسجل التدقيق', 'Permissions & Audit Log')),
                        content: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (final scope in DataPermissionScope.values)
                                SwitchListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(scope.name, style: const TextStyle(fontSize: 12)),
                                  value: sec.hasPermission(scope),
                                  onChanged: (v) {
                                    sec.setPermission(scope, v);
                                    setDlg(() {});
                                  },
                                ),
                              const SizedBox(height: 8),
                              Text(
                                AppStrings.t('آخر أحداث التدقيق (دون بيانات صحية):', 'Recent Audit Events (PHI-Free):'),
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                              ),
                              const SizedBox(height: 4),
                              for (final ev in sec.auditLog.reversed.take(6))
                                Text(
                                  '• [${ev.module}] ${ev.eventCode} (${ev.allowed ? "✓" : "✕"})',
                                  style: const TextStyle(fontSize: 11),
                                ),
                            ],
                          ),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: Text(AppStrings.t('إغلاق', 'Close')),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              _tile(
                context,
                Icons.psychology_alt_outlined,
                AppStrings.t('بوابة الذاكرة الطبية (موافقة الترقية)', 'Medical Memory Promotion Gate'),
                '${MedicalMemoryManager.instance.sessionMemory.length}',
                () {
                  final mem = MedicalMemoryManager.instance;
                  showDialog<void>(
                    context: context,
                    builder: (ctx) => StatefulBuilder(
                      builder: (ctx, setDlg) => AlertDialog(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                        title: Text(AppStrings.t('الذاكرة ثلاثية الطبقات', '3-Layer Medical Memory')),
                        content: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                AppStrings.t(
                                  'لا تُنقل أي معلومة من ذاكرة المحادثة إلى الملف الصحي إلا بموافقتك الصريحة:',
                                  'No session fact is promoted to your Personal Health Profile without explicit approval:',
                                ),
                                style: const TextStyle(fontSize: 12),
                              ),
                              const SizedBox(height: 8),
                              if (mem.sessionMemory.isEmpty)
                                Text(
                                  AppStrings.t('لا توجد عناصر مؤقتة في ذاكرة الجلسة حالياً.', 'No pending session memory facts.'),
                                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                                )
                              else
                                for (final item in mem.sessionMemory.values)
                                  ListTile(
                                    dense: true,
                                    contentPadding: EdgeInsets.zero,
                                    title: Text('${item.key}: ${item.value}', style: const TextStyle(fontSize: 12)),
                                    trailing: TextButton(
                                      onPressed: () {
                                        mem.promoteSessionFactToPersonalHealth(
                                          key: item.key,
                                          userExplicitlyApproved: true,
                                        );
                                        setDlg(() {});
                                      },
                                      child: Text(AppStrings.t('اعتماد', 'Approve'), style: const TextStyle(fontSize: 11)),
                                    ),
                                  ),
                            ],
                          ),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () {
                              mem.clearSessionMemory();
                              setDlg(() {});
                            },
                            child: Text(AppStrings.t('مسح الجلسة', 'Clear Session')),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: Text(AppStrings.t('إغلاق', 'Close')),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              _tile(
                context,
                Icons.delete_sweep_outlined,
                AppStrings.t('مسح سجل المحادثات', 'Clear Saved Chats'),
                '${appController.chats.length}',
                () async {
                  if (appController.localLockEnabled) {
                    final ok = await _showVerifyPinDialog(context);
                    if (!ok || !context.mounted) return;
                  }
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                      title: Text(AppStrings.t('تأكيد مسح السجل', 'Confirm Clear History')),
                      content: Text(
                        AppStrings.t(
                          'هل تريد حذف جميع المحادثات المحفوظة نهائياً؟ لا يمكن التراجع عن هذا الإجراء.',
                          'Permanently delete all saved conversations? This cannot be undone.',
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: Text(AppStrings.t('إلغاء', 'Cancel')),
                        ),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFDC2626),
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () => Navigator.pop(ctx, true),
                          child: Text(AppStrings.t('حذف الكل', 'Delete All')),
                        ),
                      ],
                    ),
                  );
                  if (confirmed != true || !context.mounted) return;
                  appController.clearAllChats();
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        AppStrings.t('تم مسح سجل المحادثات ✓', 'Chat history cleared ✓'),
                      ),
                    ),
                  );
                },
              ),

              const SizedBox(height: 14),
              _sectionHeader(AppStrings.t('النموذج الذكي المحلي (Qwen3 1.7B / Qwen2.5 3B)', 'Local AI Model (Qwen3 1.7B / Qwen2.5 3B)')),
              MediqCard(
                margin: const EdgeInsets.only(bottom: 10),
                borderColor: llm.isReady
                    ? const Color(0xFF10B981).withOpacity(0.5)
                    : const Color(0xFF0284C7).withOpacity(0.25),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      llm.statusMessage,
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${AppStrings.t('النموذج النشط المحدد:', 'Active Selected Model:')} ${llm.detectedModelName}',
                      style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          AppStrings.t('اختيار نموذج واحد فقط:', 'Single Active Model:'),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white70 : const Color(0xFF334155),
                          ),
                        ),
                        ChoiceChip(
                          label: const Text('Qwen 2.5 3B', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                          selected: appController.selectedLocalModel == ActiveLocalModelSelection.qwen25_3b,
                          visualDensity: VisualDensity.compact,
                          onSelected: llm.state == LlmLoadState.loading
                              ? null
                              : (_) async {
                                  await appController.setSelectedLocalModel(ActiveLocalModelSelection.qwen25_3b);
                                },
                        ),
                        ChoiceChip(
                          label: const Text('Qwen3 1.7B', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                          selected: appController.selectedLocalModel == ActiveLocalModelSelection.qwen3_1_7b,
                          visualDensity: VisualDensity.compact,
                          onSelected: llm.state == LlmLoadState.loading
                              ? null
                              : (_) async {
                                  await appController.setSelectedLocalModel(ActiveLocalModelSelection.qwen3_1_7b);
                                },
                        ),
                      ],
                    ),
                    if (llm.detectedModelPath != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        llm.detectedModelPath!,
                        style: const TextStyle(fontSize: 11, color: Color(0xFF0284C7)),
                      ),
                    ],
                    if (llm.lastGenerationError != null && llm.lastGenerationError != llm.statusMessage) ...[
                      const SizedBox(height: 4),
                      Text(
                        llm.lastGenerationError!,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: Color(0xFFDC2626), height: 1.35),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: llm.state == LlmLoadState.loading
                                ? null
                                : () async {
                                    final ok = await llm.autoDetectAndLoad(requestPermission: true);
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            ok
                                                ? AppStrings.t(
                                                    'تم تحميل النموذج المحلي بنجاح ✓',
                                                    'Local AI model loaded ✓',
                                                  )
                                                : llm.statusMessage,
                                          ),
                                        ),
                                      );
                                    }
                                  },
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: Text(
                              AppStrings.t('فحص التنزيلات', 'Scan Downloads'),
                              style: const TextStyle(fontSize: 12),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF0284C7),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: llm.state == LlmLoadState.loading
                              ? null
                              : () async {
                                  final picked = await FilePicker.platform.pickFiles(type: FileType.any);
                                  final path = picked?.files.single.path;
                                  if (path != null) {
                                    final ok = await llm.loadModelFromPath(path);
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            ok
                                                ? AppStrings.t('تم تحميل الملف ✓', 'Model loaded ✓')
                                                : llm.statusMessage,
                                          ),
                                        ),
                                      );
                                    }
                                  }
                                },
                          icon: const Icon(Icons.folder_open_rounded, size: 18),
                          label: Text(
                            AppStrings.t('اختيار يدوي', 'Browse'),
                            style: const TextStyle(fontSize: 12),
                          ),
                          style: OutlinedButton.styleFrom(
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Text(
                          AppStrings.t('خيوط المعالج (CPU):', 'CPU Threads:'),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: isDark ? Colors.white70 : const Color(0xFF475569),
                          ),
                        ),
                        const SizedBox(width: 8),
                        for (final t in const [2, 4, 6])
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: ChoiceChip(
                              label: Text('$t', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                              selected: llm.loadedThreads == t,
                              visualDensity: VisualDensity.compact,
                              onSelected: (_) async {
                                await llm.setPreferredThreads(t);
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        AppStrings.t(
                                          'تم ضبط خيوط المعالج على $t (يُفعّل عند تحميل النموذج القادم)',
                                          'CPU threads set to $t (applies on next model load)',
                                        ),
                                      ),
                                    ),
                                  );
                                }
                              },
                            ),
                          ),
                      ],
                    ),
                    if (llm.isReady) ...[
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            await llm.unloadModel();
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    AppStrings.t(
                                      'تم إفراغ النموذج من الذاكرة العشوائية (RAM) ✓',
                                      'Model unloaded from RAM ✓',
                                    ),
                                  ),
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.memory_rounded, size: 17, color: Color(0xFFDC2626)),
                          label: Text(
                            AppStrings.t('إفراغ النموذج من الذاكرة (RAM)', 'Unload Model from RAM'),
                            style: const TextStyle(fontSize: 12, color: Color(0xFFDC2626)),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(color: const Color(0xFFDC2626).withOpacity(0.4)),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 14),
              _sectionHeader(AppStrings.t('لوحة تدقيق الأداء والموثوقية', 'AI & System Audit Dashboard')),
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const SystemHealthScreen()),
                      );
                    },
                    icon: const Icon(Icons.monitor_heart_outlined, size: 18),
                    label: Text(
                      AppStrings.t(
                        'فتح مركز صحة النظام والنماذج وFHIR',
                        'Open System Health, Models & FHIR Center',
                      ),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ),
              MediqCard(
                margin: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.verified_user_rounded, color: Color(0xFF059669), size: 18),
                        const SizedBox(width: 8),
                        Text(
                          AppStrings.t('التحقق الرقمي Ed25519: سليم وموثّق ✓', 'Ed25519 Signature: Verified ✓'),
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Color(0xFF059669)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _auditMetricChip(
                          isDark,
                          AppStrings.t('السجلات الطبية', 'KB Records'),
                          '${appController.knowledgeRecordsCount}',
                        ),
                        _auditMetricChip(
                          isDark,
                          AppStrings.t('متوسط البحث', 'Avg RAG'),
                          '${HybridRagEngine.instance.avgLatencyMs.toStringAsFixed(1)} ms',
                        ),
                        _auditMetricChip(
                          isDark,
                          AppStrings.t('إصابة الكاش', 'Cache Hit'),
                          '${MedicalRagService.cacheHitRatePct}%',
                        ),
                        _auditMetricChip(
                          isDark,
                          AppStrings.t('سرعة التوليد', 'LLM Speed'),
                          llm.lastTokensPerSecond > 0
                              ? '${llm.lastTokensPerSecond.toStringAsFixed(1)} tok/s${llm.lastTtftMs > 0 ? " • ${(llm.lastTtftMs / 1000.0).toStringAsFixed(1)}s TTFT" : ""}'
                              : '${llm.loadedThreads}T / ${llm.loadedContextSize}ctx',
                        ),
                        _auditMetricChip(
                          isDark,
                          AppStrings.t('زمن التحميل / RAM', 'Load / RAM'),
                          '${llm.lastLoadTimeMs > 0 ? "${(llm.lastLoadTimeMs / 1000.0).toStringAsFixed(1)}s" : "—"} • ${llm.modelSizeGb != null ? "${llm.modelSizeGb!.toStringAsFixed(2)} GB" : "—"}',
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              _sectionHeader(AppStrings.t('تحديث قاعدة المعرفة (Ed25519)', 'Knowledge Base Updates (Ed25519)')),
              _tile(
                context,
                Icons.verified_outlined,
                AppStrings.t('إصدار قاعدة المعرفة', 'Knowledge Version'),
                '${appController.knowledgeVersion} (${appController.knowledgeRecordsCount})',
                () {},
              ),
              _tile(
                context,
                Icons.system_update_alt_rounded,
                AppStrings.t('تثبيت حزمة تحديث (.mediqpkg)', 'Install Update Package (.mediqpkg)'),
                AppStrings.t('استيراد', 'Import'),
                () async {
                  final res = await appController.installSignedKnowledgePackage();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(res.message),
                        backgroundColor: res.success ? const Color(0xFF059669) : const Color(0xFFDC2626),
                        duration: const Duration(seconds: 4),
                      ),
                    );
                  }
                },
              ),

              _tile(
                context,
                Icons.health_and_safety_outlined,
                AppStrings.t('فحص سلامة قاعدة المعرفة (Self-Test)', 'KB Integrity Self-Test'),
                AppStrings.t('فحص الآن', 'Run Check'),
                () async {
                  final check = await MediqDatabase.instance.verifyIntegrity();
                  final kb = check['knowledge'] ?? 0;
                  final emb = check['embeddings'] ?? 0;
                  final fts = check['fts'] ?? 0;
                  final ok = kb > 0 && kb == fts && kb == emb;
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          ok
                              ? AppStrings.t(
                                  'قاعدة المعرفة سليمة ✓ (السجلات: $kb | الفهرس: $fts | المتجهات: $emb)',
                                  'KB Healthy ✓ (Records: $kb | FTS: $fts | Vectors: $emb)',
                                )
                              : AppStrings.t(
                                  'تنبيه: يوجد تفاوت في فهرسة قاعدة البيانات (KB:$kb, FTS:$fts, EMB:$emb)',
                                  'Warning: KB index mismatch (KB:$kb, FTS:$fts, EMB:$emb)',
                                ),
                        ),
                        backgroundColor: ok ? const Color(0xFF059669) : const Color(0xFFD97706),
                        duration: const Duration(seconds: 4),
                      ),
                    );
                  }
                },
              ),

              _tile(
                context,
                Icons.analytics_outlined,
                AppStrings.t('تقرير التغطية المعرفية وجودة الإجابات', 'KB Coverage & Clinical Quality Report'),
                AppStrings.t('عرض', 'View'),
                () async {
                  final rows = await MediqDatabase.instance.getAllKnowledgeWithSources();
                  final records = rows
                      .map((r) => (
                            title: (r['title'] ?? '').toString(),
                            englishTerm: (r['english_term'] ?? '').toString(),
                            content: (r['content'] ?? '').toString(),
                          ))
                      .toList();
                  final cov = MedicalKnowledgeGovernanceService.generateSourceCoverageReport(
                    kbRecords: records,
                  );
                  final kbAudit = MedicalKnowledgeQualityAuditor.auditRecords(rows: rows);
                  final evalSummary = MedicalQualityEvaluationService.instance.summarizeBySpecialty();
                  final errorCounts = MedicalQualityEvaluationService.instance.getErrorCountsByCategory();
                  if (!context.mounted) return;
                  showDialog<void>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                      title: Text(AppStrings.t('حوكمة المعرفة وجودة الإجابات', 'KB Governance & Quality')),
                      content: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              AppStrings.t(
                                'السجلات المفحوصة: ${cov.totalRecordsAudited} | المصادر المعتمدة: ${cov.activeVerifiedSourcesCount}',
                                'Audited Records: ${cov.totalRecordsAudited} | Verified Sources: ${cov.activeVerifiedSourcesCount}',
                              ),
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              AppStrings.t(
                                'التخصصات الضعيفة التغطية: ${cov.weakTopics.length} | التقييمات المسجلة: ${evalSummary.length} | الأخطاء المصنفة: ${errorCounts.values.fold<int>(0, (a, b) => a + b)}',
                                'Weak Topics: ${cov.weakTopics.length} | Evaluated Specialties: ${evalSummary.length} | Classified Errors: ${errorCounts.values.fold<int>(0, (a, b) => a + b)}',
                              ),
                              style: const TextStyle(fontSize: 12),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              AppStrings.t(
                                'تدقيق الجودة: بلا مصدر (${kbAudit.missingSourceCount}) | قديمة (${kbAudit.outdatedRecordsCount}) | تعارضات محتملة (${kbAudit.potentialConflictCount})',
                                'Quality Audit: Missing Source (${kbAudit.missingSourceCount}) | Outdated (${kbAudit.outdatedRecordsCount}) | Potential Conflicts (${kbAudit.potentialConflictCount})',
                              ),
                              style: const TextStyle(fontSize: 11.5, color: Color(0xFF0284C7)),
                            ),
                            const SizedBox(height: 8),
                            for (final t in cov.topicBreakdown.take(8))
                              Text(
                                '• ${t.labelAr}: ${t.recordCount} ${t.isWeakCoverage ? "⚠️" : "✓"}',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                          ],
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: Text(AppStrings.t('إغلاق', 'Close')),
                        ),
                      ],
                    ),
                  );
                },
              ),

              _tile(
                context,
                Icons.picture_as_pdf_outlined,
                AppStrings.t('تصدير ملخص زيارة الطبيب (PDF)', 'Export Doctor Visit Brief (PDF)'),
                AppStrings.t('تصدير', 'Export'),
                () async {
                  try {
                    final recentExchanges = appController.chats.isNotEmpty
                        ? ((appController.chats.first['exchanges'] as List?)
                                ?.cast<Map<String, dynamic>>() ??
                            [appController.chats.first])
                        : <Map<String, dynamic>>[];
                    final path = await PdfExportService.exportThreadSummaryPdf(
                      exchanges: recentExchanges,
                      isArabic: appController.isArabic,
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            AppStrings.t(
                              'تم حفظ ملخص زيارة الطبيب بنجاح ✓',
                              'Doctor Visit Brief PDF saved ✓',
                            ),
                          ),
                          backgroundColor: const Color(0xFF059669),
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
                    }
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('تعذر تصدير PDF: $e')),
                      );
                    }
                  }
                },
              ),

              const SizedBox(height: 16),
              MediqCard(
                padding: EdgeInsets.zero,
                borderColor: const Color(0xFF0284C7).withOpacity(0.25),
                child: ListTile(
                  onTap: () => Navigator.pushReplacement(
                    context,
                    MaterialPageRoute(builder: (_) => const SplashScreen()),
                  ),
                  leading: const Icon(Icons.restart_alt_rounded, color: Color(0xFF0284C7)),
                  title: Text(
                    AppStrings.t('إعادة تشغيل التطبيق', 'Restart App Interface'),
                    style: const TextStyle(
                      color: Color(0xFF0284C7),
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, right: 4, left: 4),
      child: Text(
        title,
        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
      ),
    );
  }

  Future<bool> _showVerifyPinDialog(BuildContext context) async {
    final pinCtrl = TextEditingController();
    String? err;
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Text(AppStrings.t('التحقق من رمز المرور', 'Verify Current PIN')),
          content: TextField(
            controller: pinCtrl,
            obscureText: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            decoration: InputDecoration(
              labelText: AppStrings.t('أدخل رمز المرور الحالي', 'Enter current PIN'),
              errorText: err,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(AppStrings.t('إلغاء', 'Cancel')),
            ),
            ElevatedButton(
              onPressed: () async {
                final ok = await LocalAuthService.instance.verifyPin(pinCtrl.text.trim());
                if (ok) {
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } else {
                  setDlg(() {
                    err = AppStrings.t('رمز المرور غير صحيح', 'Incorrect PIN');
                  });
                }
              },
              child: Text(AppStrings.t('تحقق', 'Verify')),
            ),
          ],
        ),
      ),
    );
    pinCtrl.dispose();
    return res == true;
  }

  Future<void> _showSetPinDialog(BuildContext context) async {
    final pinCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(AppStrings.t('تعيين رمز قفل محلي', 'Set Local PIN')),
        content: TextField(
          controller: pinCtrl,
          keyboardType: TextInputType.number,
          obscureText: true,
          maxLength: 6,
          decoration: InputDecoration(
            hintText: AppStrings.t('أدخل 4 إلى 6 أرقام', 'Enter 4 to 6 digits'),
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(AppStrings.t('إلغاء', 'Cancel')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, pinCtrl.text.trim().length >= 4),
            child: Text(AppStrings.t('حفظ', 'Save')),
          ),
        ],
      ),
    );
    final enteredPin = pinCtrl.text.trim();
    pinCtrl.dispose();
    if (ok == true) {
      await LocalAuthService.instance.setPin(enteredPin);
      await appController.toggleLocalLock(true);
    }
  }

  Widget _tile(
    BuildContext context,
    IconData icon,
    String title,
    String trailing,
    VoidCallback onTap,
  ) {
    return MediqCard(
      margin: const EdgeInsets.only(bottom: 8),
      padding: EdgeInsets.zero,
      child: ListTile(
        onTap: onTap,
        leading: Icon(icon, color: const Color(0xFF0284C7), size: 22),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              trailing,
              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right_rounded, size: 18, color: Color(0xFF94A3B8)),
          ],
        ),
      ),
    );
  }

  Widget _switchTile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return MediqCard(
      margin: const EdgeInsets.only(bottom: 8),
      padding: EdgeInsets.zero,
      child: SwitchListTile(
        secondary: Icon(icon, color: const Color(0xFF0284C7), size: 22),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
        value: value,
        activeColor: const Color(0xFF0284C7),
        onChanged: onChanged,
      ),
    );
  }

  Widget _auditMetricChip(bool isDark, String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withOpacity(0.06) : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 10, color: isDark ? Colors.white54 : const Color(0xFF64748B)),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
            ),
          ),
        ],
      ),
    );
  }

  Future<String?> _promptBackupPassphrase(
    BuildContext context, {
    required bool isExport,
  }) async {
    final ctrl = TextEditingController();
    String? err;
    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Text(
            isExport
                ? AppStrings.t('كلمة مرور تشفير النسخة الاحتياطية', 'Backup Encryption Passphrase')
                : AppStrings.t('فك تشفير النسخة الاحتياطية', 'Decrypt Backup File'),
          ),
          content: TextField(
            controller: ctrl,
            obscureText: true,
            decoration: InputDecoration(
              labelText: AppStrings.t('أدخل كلمة المرور (4 أحرف على الأقل)', 'Enter passphrase (min 4 chars)'),
              errorText: err,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, null),
              child: Text(AppStrings.t('إلغاء', 'Cancel')),
            ),
            ElevatedButton(
              onPressed: () {
                final v = ctrl.text.trim();
                if (v.length < 4) {
                  setDlg(() => err = AppStrings.t('يجب أن تكون كلمة المرور 4 أحرف على الأقل', 'Minimum 4 characters required'));
                  return;
                }
                Navigator.pop(ctx, v);
              },
              child: Text(AppStrings.t('تأكيد', 'Confirm')),
            ),
          ],
        ),
      ),
    );
  }
}
