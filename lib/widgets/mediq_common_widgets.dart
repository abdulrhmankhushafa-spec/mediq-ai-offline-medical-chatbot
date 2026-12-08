import 'package:flutter/material.dart';
import '../controllers/app_controller.dart';
import '../core/constants/app_keys.dart';
import '../services/local_auth_service.dart';
import '../services/local_llm_service.dart';

/// بطاقة موحدة لتقليل التكرار في تصميم الشاشات
class MediqCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final Color? borderColor;

  const MediqCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.margin,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: borderColor ?? (isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
        ),
      ),
      child: child,
    );
  }
}

/// شريط علوي موحد لجميع الشاشات
class MediqAppBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final VoidCallback? onOpenDrawer;
  final List<Widget>? actions;

  const MediqAppBar({
    super.key,
    required this.title,
    this.onOpenDrawer,
    this.actions,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AppBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      centerTitle: true,
      leading: IconButton(
        tooltip: 'القائمة الجانبية',
        icon: Icon(
          Icons.menu_rounded,
          color: isDark ? Colors.white : const Color(0xFF0A192F),
        ),
        onPressed: () {
          if (onOpenDrawer != null) {
            onOpenDrawer!();
          } else {
            mainScaffoldKey.currentState?.openDrawer();
          }
        },
      ),
      title: Text(
        title,
        style: TextStyle(
          color: isDark ? Colors.white : const Color(0xFF0A192F),
          fontWeight: FontWeight.w900,
          fontSize: 17.5,
        ),
      ),
      actions: actions,
    );
  }
}

/// شريط حالة العمل المحلي وقاعدة المعرفة والنموذج اللغوي (يعرض الحالة الحية مباشرة)
class OfflineStatusBanner extends StatelessWidget {
  final VoidCallback? onTapScan;

  const OfflineStatusBanner({super.key, this.onTapScan});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final llm = LocalLlmService.instance;

    final Color dotColor = llm.isReady
        ? const Color(0xFF10B981)
        : llm.state == LlmLoadState.loading || llm.state == LlmLoadState.searching
            ? const Color(0xFF0096C7)
            : const Color(0xFFF59E0B);

    final String llmBadgeText = llm.isReady
        ? 'النموذج المحلي جاهز'
        : llm.state == LlmLoadState.loading
            ? 'جاري التحميل...'
            : 'فحص النموذج';

    return MediqCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      borderColor: dotColor.withOpacity(0.35),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'يعمل محلياً دون إنترنت • ${appController.knowledgeRecordsCount} سجل موثق',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                    color: isDark ? Colors.white : const Color(0xFF0A192F),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'قاعدة المعرفة ${appController.knowledgeVersion} • البحث الهجين (FTS5 + 384d)',
                  style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
          InkWell(
            onTap: onTapScan ??
                () => LocalLlmService.instance.autoDetectAndLoad(requestPermission: true),
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: dotColor.withOpacity(0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                llmBadgeText,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: dotColor,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// بوابة المصادقة المحلية (الفصل 3.6.1): تحمي سجل المحادثات برمز مشفر (Salted SHA-256)
/// مع إتاحة زر "الاستخدام المباشر / الطارئ" دون عوائق.
class PinLockGateCard extends StatefulWidget {
  final VoidCallback onDirectEmergencyChat;

  const PinLockGateCard({
    super.key,
    required this.onDirectEmergencyChat,
  });

  @override
  State<PinLockGateCard> createState() => _PinLockGateCardState();
}

class _PinLockGateCardState extends State<PinLockGateCard> {
  final TextEditingController _pinCtrl = TextEditingController();
  String? _error;
  bool _checking = false;

  @override
  void dispose() {
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    final pin = _pinCtrl.text.trim();
    if (pin.length < 4) {
      setState(() => _error = 'أدخل رمز المرور (4 أرقام على الأقل)');
      return;
    }
    setState(() {
      _checking = true;
      _error = null;
    });
    final ok = await LocalAuthService.instance.verifyPin(pin);
    if (!mounted) return;
    setState(() => _checking = false);
    if (ok) {
      appController.unlockApp();
    } else {
      setState(() => _error = 'رمز المرور غير صحيح، حاول مرة أخرى');
    }
  }

  @override
  Widget build(BuildContext context) {
    return MediqCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF0077B6).withOpacity(0.10),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.lock_rounded, color: Color(0xFF0077B6), size: 32),
          ),
          const SizedBox(height: 12),
          const Text(
            'سجل المحادثات محمي برمز مرور محلي',
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
          ),
          const SizedBox(height: 6),
          const Text(
            'أدخل رمزك المحلي لعرض محادثاتك السابقة، أو استخدم الوضع المباشر للاستفسارات التثقيفية والطارئة فوراً.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: Color(0xFF64748B), height: 1.5),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _pinCtrl,
            obscureText: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            textAlign: TextAlign.center,
            onSubmitted: (_) => _unlock(),
            decoration: InputDecoration(
              hintText: '••••',
              counterText: '',
              errorText: _error,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _checking ? null : _unlock,
              icon: const Icon(Icons.lock_open_rounded, size: 18),
              label: const Text('فتح سجل المحادثات'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0077B6),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: widget.onDirectEmergencyChat,
              icon: const Icon(Icons.flash_on_rounded, size: 18, color: Color(0xFFDC2626)),
              label: const Text(
                'الاستخدام المباشر (استفسار سريع / طارئ)',
                style: TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.bold),
              ),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0xFFDC2626)),
                padding: const EdgeInsets.symmetric(vertical: 11),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
