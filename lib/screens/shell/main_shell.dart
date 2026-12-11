import 'package:flutter/material.dart';
import '../../core/constants/app_keys.dart';
import '../../core/l10n/app_strings.dart';
import '../../controllers/app_controller.dart';
import '../../services/local_auth_service.dart';
import '../../widgets/sidebar_drawer.dart';
import '../../widgets/info_panel.dart';
import '../home/home_screen.dart';
import '../explore/explore_screen.dart';
import '../chat/chat_screen.dart';
import '../tools/medical_tools_screen.dart';
import '../student/medical_student_hub_screen.dart';
import '../settings/settings_screen.dart';

class MainShell extends StatefulWidget {
  final int initialIndex;
  const MainShell({super.key, this.initialIndex = 2});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> with WidgetsBindingObserver {
  late int _navIndex;
  Map<String, dynamic>? _activeChatData;
  DateTime? _backgroundedAt;
  int _toolsInitialTab = 0;

  static const List<int> _bottomTabToPage = [2, 1, 3, 4, 5];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _navIndex = widget.initialIndex;
    _activeChatData = {
      'id': 'new',
      'isNewSession': true,
      'title': 'MEDIQ AI',
      'question': '',
      'answerIntro': '',
      'bullets': <String>[],
      'footer': '',
    };
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _backgroundedAt = DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final mins = appController.autoLockMinutes;
      if (appController.localLockEnabled && mins > 0 && _backgroundedAt != null) {
        if (DateTime.now().difference(_backgroundedAt!).inMinutes >= mins) {
          appController.lockApp();
        }
      }
      _backgroundedAt = null;
    }
  }

  void _openSpecificChat(Map<String, dynamic> chat) {
    setState(() {
      _activeChatData = Map<String, dynamic>.from(chat);
      _navIndex = 2;
    });
  }

  void _startNewChat([String? initialQuestion]) {
    setState(() {
      _activeChatData = {
        'id': 'new_${DateTime.now().millisecondsSinceEpoch}',
        'isNewSession': true,
        'title': 'MEDIQ AI',
        'question': initialQuestion ?? '',
        'answerIntro': '',
        'bullets': <String>[],
        'footer': '',
      };
      _navIndex = 2;
    });
  }

  void _openDrawer() {
    mainScaffoldKey.currentState?.openDrawer();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appController,
      builder: (context, _) {
        if (appController.localLockEnabled && !appController.isAppUnlocked) {
          return const _AppPinLockGate();
        }

        final media = MediaQuery.of(context);
        final isDesktop = media.size.width >= 960;
        final keyboardOpen = media.viewInsets.bottom > 80;
        final isDark = Theme.of(context).brightness == Brightness.dark;

        final currentChat = _activeChatData ??
            {
              'id': 'new',
              'isNewSession': true,
              'title': 'MEDIQ AI',
              'question': '',
              'answerIntro': '',
              'bullets': <String>[],
              'footer': '',
            };

        final pages = [
          HomeScreen(
            onOpenChat: _openSpecificChat,
            onNewChat: () => _startNewChat(),
            onOpenDrawer: _openDrawer,
          ),
          ExploreScreen(
            onAskQuestion: (q) => _startNewChat(q),
            onOpenDrawer: _openDrawer,
          ),
          ChatScreen(
            key: ValueKey(currentChat['id']),
            chatData: currentChat,
            embedded: true,
            onOpenDrawer: _openDrawer,
            onOpenSettings: () => setState(() => _navIndex = 5),
            onSelectChatFromHistory: _openSpecificChat,
            onStartNewChat: () => _startNewChat(),
          ),
          MedicalToolsScreen(
            embedded: true,
            initialTab: _toolsInitialTab,
            onOpenDrawer: _openDrawer,
            onAskAi: (q) => _startNewChat(q),
          ),
          MedicalStudentHubScreen(
            embedded: true,
            onOpenDrawer: _openDrawer,
          ),
          SettingsScreen(
            embedded: true,
            onOpenDrawer: _openDrawer,
          ),
        ];

        if (isDesktop) {
          return Scaffold(
            key: mainScaffoldKey,
            body: Row(
              children: [
                SizedBox(
                  width: 280,
                  child: SidebarDrawer(
                    selectedIndex: _navIndex,
                    onNewChat: () => _startNewChat(),
                    onSelectNav: (idx) => setState(() => _navIndex = idx),
                    onOpenToolsTab: (tabIdx) => setState(() {
                      _toolsInitialTab = tabIdx;
                      _navIndex = 3;
                    }),
                    onSelectChat: _openSpecificChat,
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: pages[_navIndex],
                ),
                Container(
                  width: 310,
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF091524) : Colors.white,
                    border: Border(
                      right: BorderSide(
                        color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
                      ),
                    ),
                  ),
                  child: const InfoPanel(),
                ),
              ],
            ),
          );
        }

        final selectedBottomIdx = _bottomTabToPage.indexOf(_navIndex);
        final safeBottomIdx = selectedBottomIdx == -1 ? 0 : selectedBottomIdx;

        return Scaffold(
          key: mainScaffoldKey,
          drawer: Drawer(
            width: 295,
            backgroundColor: const Color(0xFF0B1120),
            child: SidebarDrawer(
              selectedIndex: _navIndex,
              onNewChat: () {
                Navigator.pop(context);
                _startNewChat();
              },
              onSelectNav: (idx) {
                Navigator.pop(context);
                setState(() => _navIndex = idx);
              },
              onOpenToolsTab: (tabIdx) {
                Navigator.pop(context);
                setState(() {
                  _toolsInitialTab = tabIdx;
                  _navIndex = 3;
                });
              },
              onSelectChat: (chat) {
                Navigator.pop(context);
                _openSpecificChat(chat);
              },
            ),
          ),
          body: IndexedStack(
            index: _navIndex,
            children: pages,
          ),
          bottomNavigationBar: keyboardOpen
              ? null
              : Container(
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF0D1526) : Colors.white,
                    border: Border(
                      top: BorderSide(
                        color: isDark ? Colors.white.withOpacity(0.06) : const Color(0xFFE2E8F0),
                      ),
                    ),
                  ),
                  child: NavigationBar(
                    selectedIndex: safeBottomIdx,
                    onDestinationSelected: (i) => setState(() => _navIndex = _bottomTabToPage[i]),
                    backgroundColor: Colors.transparent,
                    elevation: 0,
                    height: 60,
                    labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                    indicatorColor: const Color(0xFF0284C7).withOpacity(isDark ? 0.25 : 0.12),
                    destinations: [
                      NavigationDestination(
                        icon: const Icon(Icons.auto_awesome_outlined, size: 22),
                        selectedIcon: const Icon(Icons.auto_awesome_rounded, color: Color(0xFF0284C7), size: 22),
                        label: AppStrings.navChat,
                      ),
                      NavigationDestination(
                        icon: const Icon(Icons.explore_outlined, size: 22),
                        selectedIcon: const Icon(Icons.explore_rounded, color: Color(0xFF0284C7), size: 22),
                        label: AppStrings.navExplore,
                      ),
                      NavigationDestination(
                        icon: const Icon(Icons.calculate_outlined, size: 22),
                        selectedIcon: const Icon(Icons.calculate_rounded, color: Color(0xFF0284C7), size: 22),
                        label: AppStrings.navTools,
                      ),
                      NavigationDestination(
                        icon: const Icon(Icons.school_outlined, size: 22),
                        selectedIcon: const Icon(Icons.school_rounded, color: Color(0xFF0284C7), size: 22),
                        label: AppStrings.navStudents,
                      ),
                      NavigationDestination(
                        icon: const Icon(Icons.tune_rounded, size: 22),
                        selectedIcon: const Icon(Icons.tune_rounded, color: Color(0xFF0284C7), size: 22),
                        label: AppStrings.navSettings,
                      ),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

class _AppPinLockGate extends StatefulWidget {
  const _AppPinLockGate();

  @override
  State<_AppPinLockGate> createState() => _AppPinLockGateState();
}

class _AppPinLockGateState extends State<_AppPinLockGate> {
  final TextEditingController _pinCtrl = TextEditingController();
  String? _errorMsg;
  bool _verifying = false;

  @override
  void dispose() {
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    if (_verifying) return;
    if (LocalAuthService.instance.isLockedOut) {
      final secs = LocalAuthService.instance.remainingLockoutSeconds;
      setState(() {
        _errorMsg = AppStrings.t(
          'تم تجاوز المحاولات المسموحة. انتظر $secs ثانية.',
          'Too many attempts. Wait $secs seconds.',
        );
      });
      return;
    }
    setState(() {
      _verifying = true;
      _errorMsg = null;
    });
    final ok = await LocalAuthService.instance.verifyPin(_pinCtrl.text.trim());
    if (!mounted) return;
    if (ok) {
      appController.unlockApp();
    } else {
      setState(() {
        _verifying = false;
        _pinCtrl.clear();
        if (LocalAuthService.instance.isLockedOut) {
          final secs = LocalAuthService.instance.remainingLockoutSeconds;
          _errorMsg = AppStrings.t(
            'رمز خاطئ. تم القفل المؤقت لمدة $secs ثانية.',
            'Wrong PIN. Temporarily locked for $secs seconds.',
          );
        } else {
          _errorMsg = AppStrings.t('رمز المرور غير صحيح', 'Incorrect PIN');
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0284C7).withOpacity(0.12),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.lock_rounded, size: 42, color: Color(0xFF0284C7)),
                ),
                const SizedBox(height: 16),
                Text(
                  AppStrings.t('MEDIQ AI محمي برمز مرور', 'MEDIQ AI is PIN Locked'),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                Text(
                  AppStrings.t(
                    'أدخل رمز المرور المحلي لفتح محادثاتك وملفك الصحي.',
                    'Enter your local PIN to unlock your chats and health profile.',
                  ),
                  style: TextStyle(
                    fontSize: 12.5,
                    color: isDark ? Colors.white60 : const Color(0xFF64748B),
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 18),
                TextField(
                  controller: _pinCtrl,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  onSubmitted: (_) => _unlock(),
                  decoration: InputDecoration(
                    labelText: AppStrings.t('رمز المرور (PIN)', 'PIN Code'),
                    errorText: _errorMsg,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: _verifying ? null : _unlock,
                    icon: const Icon(Icons.lock_open_rounded),
                    label: Text(AppStrings.t('فتح التطبيق', 'Unlock')),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0284C7),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
