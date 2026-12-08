import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../controllers/app_controller.dart';
import '../../services/local_auth_service.dart';
import '../../services/local_llm_service.dart';
import '../../widgets/mediq_common_widgets.dart';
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final llm = LocalLlmService.instance;

    return Scaffold(
      appBar: MediqAppBar(
        title: 'الإعدادات',
        onOpenDrawer: onOpenDrawer,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const OfflineStatusBanner(),
          const SizedBox(height: 16),

          _sectionHeader('إعدادات العرض والتطبيق'),
          _tile(
            context,
            isDark ? Icons.dark_mode_outlined : Icons.wb_sunny_outlined,
            'المظهر',
            isDark ? 'الوضع الداكن' : 'الوضع الفاتح',
            appController.toggleTheme,
          ),
          _tile(
            context,
            Icons.text_fields_rounded,
            'حجم الخط',
            appController.fontSizeLabel,
            appController.cycleFontSize,
          ),

          const SizedBox(height: 14),
          _sectionHeader('الخصوصية والمصادقة المحلية'),
          _switchTile(
            context,
            icon: Icons.save_outlined,
            title: 'حفظ سجل المحادثات محلياً على الجهاز',
            value: appController.saveChats,
            onChanged: appController.toggleSaveChats,
          ),
          _switchTile(
            context,
            icon: Icons.lock_outline_rounded,
            title: 'قفل سجل المحادثات برمز مرور (Salted SHA-256)',
            value: appController.localLockEnabled,
            onChanged: (v) async {
              if (v) {
                await _showSetPinDialog(context);
              } else {
                await appController.toggleLocalLock(false);
              }
            },
          ),
          _tile(
            context,
            Icons.delete_sweep_outlined,
            'مسح سجل المحادثات المحفوظة',
            '${appController.chats.length} محادثة',
            () {
              appController.clearAllChats();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('تم مسح سجل المحادثات المحلية بنجاح ✓')),
              );
            },
          ),

          const SizedBox(height: 14),
          _sectionHeader('النموذج اللغوي المحلي (التعرف التلقائي من التنزيلات)'),
          MediqCard(
            margin: const EdgeInsets.only(bottom: 10),
            borderColor: llm.isReady
                ? const Color(0xFF10B981).withOpacity(0.5)
                : const Color(0xFF0077B6).withOpacity(0.25),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  llm.statusMessage,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                ),
                const SizedBox(height: 6),
                Text(
                  'الملف المستهدف: ${LocalLlmService.targetModelFilename}',
                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                ),
                if (llm.detectedModelPath != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'المسار: ${llm.detectedModelPath}',
                    style: const TextStyle(fontSize: 11, color: Color(0xFF0077B6)),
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
                                        ok ? 'تم تحميل النموذج المحلي بنجاح ✓' : llm.statusMessage,
                                      ),
                                    ),
                                  );
                                }
                              },
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('فحص التنزيلات', style: TextStyle(fontSize: 12)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0077B6),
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
                                      content: Text(ok ? 'تم تحميل الملف بنجاح ✓' : llm.statusMessage),
                                    ),
                                  );
                                }
                              }
                            },
                      icon: const Icon(Icons.folder_open_rounded, size: 18),
                      label: const Text('اختيار يدوي', style: TextStyle(fontSize: 12)),
                      style: OutlinedButton.styleFrom(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),
          _sectionHeader('تحديث قاعدة المعرفة الموقّع رقمياً (Ed25519)'),
          _tile(
            context,
            Icons.verified_outlined,
            'إصدار قاعدة المعرفة المعتمدة',
            '${appController.knowledgeVersion} (${appController.knowledgeRecordsCount} سجل)',
            () {},
          ),
          _tile(
            context,
            Icons.system_update_alt_rounded,
            'تثبيت حزمة تحديث موقعة (.mediqpkg)',
            'استيراد وتحقق',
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

          const SizedBox(height: 16),
          MediqCard(
            padding: EdgeInsets.zero,
            borderColor: const Color(0xFF0077B6).withOpacity(0.25),
            child: ListTile(
              onTap: () => Navigator.pushReplacement(
                context,
                MaterialPageRoute(builder: (_) => const SplashScreen()),
              ),
              leading: const Icon(Icons.restart_alt_rounded, color: Color(0xFF0077B6)),
              title: const Text(
                'إعادة تشغيل واجهة المساعد الطبي',
                style: TextStyle(
                  color: Color(0xFF0077B6),
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, right: 4),
      child: Text(
        title,
        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5),
      ),
    );
  }

  Future<void> _showSetPinDialog(BuildContext context) async {
    final pinCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تعيين رمز قفل محلي'),
        content: TextField(
          controller: pinCtrl,
          keyboardType: TextInputType.number,
          obscureText: true,
          maxLength: 6,
          decoration: const InputDecoration(
            hintText: 'أدخل رمزاً من 4 إلى 6 أرقام',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, pinCtrl.text.trim().length >= 4),
            child: const Text('حفظ مشفراً'),
          ),
        ],
      ),
    );
    if (ok == true && pinCtrl.text.trim().length >= 4) {
      await LocalAuthService.instance.setPin(pinCtrl.text.trim());
      await appController.toggleLocalLock(true);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم تفعيل القفل المحلي وحفظ الرمز بتجزئة SHA-256 ✓')),
        );
      }
    }
  }

  Widget _switchTile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return MediqCard(
      padding: EdgeInsets.zero,
      margin: const EdgeInsets.only(bottom: 10),
      child: SwitchListTile.adaptive(
        value: value,
        onChanged: onChanged,
        activeColor: const Color(0xFF0096C7),
        secondary: Icon(icon, color: const Color(0xFF0077B6), size: 22),
        title: Text(
          title,
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  Widget _tile(
    BuildContext context,
    IconData icon,
    String title,
    String trailing,
    VoidCallback onTap,
  ) {
    return MediqCard(
      padding: EdgeInsets.zero,
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        onTap: onTap,
        leading: Icon(icon, color: const Color(0xFF0077B6), size: 22),
        title: Text(
          title,
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              trailing,
              style: const TextStyle(
                fontSize: 12,
                color: Color(0xFF0077B6),
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right_rounded, size: 18, color: Color(0xFF94A3B8)),
          ],
        ),
      ),
    );
  }
}
