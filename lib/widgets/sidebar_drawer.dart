import 'package:flutter/material.dart';
import '../controllers/app_controller.dart';
import '../core/l10n/app_strings.dart';
import 'emergency_medical_id_dialog.dart';
import 'mediq_logo.dart';

class SidebarDrawer extends StatelessWidget {
  final int selectedIndex;
  final VoidCallback onNewChat;
  final Function(int) onSelectNav;
  final Function(int)? onOpenToolsTab;
  final Function(Map<String, dynamic>) onSelectChat;

  const SidebarDrawer({
    super.key,
    required this.selectedIndex,
    required this.onNewChat,
    required this.onSelectNav,
    this.onOpenToolsTab,
    required this.onSelectChat,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF0B1120) : const Color(0xFFF8FAFC);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? Colors.white70 : const Color(0xFF475569);
    final textMuted = isDark ? Colors.white54 : const Color(0xFF64748B);
    final borderCol = isDark ? Colors.white12 : const Color(0xFFE2E8F0);
    final searchFill = isDark ? Colors.white.withOpacity(0.06) : Colors.white;

    return Container(
      color: bgColor,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: MediqLogo(
                      size: 40,
                      forceDark: isDark,
                      customSubtitle: AppStrings.appSubtitle,
                    ),
                  ),
                  IconButton(
                    tooltip: AppStrings.t('تبديل الوضع الداكن', 'Toggle Dark Mode'),
                    icon: Icon(
                      appController.isDarkMode ? Icons.wb_sunny_rounded : Icons.dark_mode_rounded,
                      color: isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
                      size: 20,
                    ),
                    onPressed: appController.toggleTheme,
                  ),
                ],
              ),
              const SizedBox(height: 16),

              InkWell(
                onTap: onNewChat,
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF0284C7), Color(0xFF0EA5E9)],
                    ),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 18),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          AppStrings.newChat,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                      const Icon(Icons.add_rounded, color: Colors.white, size: 20),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              Container(
                height: 40,
                decoration: BoxDecoration(
                  color: searchFill,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: borderCol),
                ),
                child: TextField(
                  onChanged: appController.setSearchQuery,
                  style: TextStyle(color: textPrimary, fontSize: 12.5),
                  decoration: InputDecoration(
                    hintText: AppStrings.t('البحث في المحادثات...', 'Search chats...'),
                    hintStyle: TextStyle(color: textMuted, fontSize: 12),
                    prefixIcon: Icon(Icons.search_rounded, color: textMuted, size: 18),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ),
              const SizedBox(height: 10),

              Expanded(
                child: ListView(
                  padding: EdgeInsets.zero,
                  children: [
                    _navItem(
                      icon: Icons.auto_awesome_rounded,
                      title: AppStrings.t('المحادثة الذكية', 'AI Chat'),
                      active: selectedIndex == 2,
                      onTap: () => onSelectNav(2),
                    ),
                    _navItem(
                      icon: Icons.history_rounded,
                      title: AppStrings.t('سجل المحادثات', 'Chat History'),
                      active: selectedIndex == 0 && !appController.showFavoritesOnly,
                      onTap: () {
                        appController.setShowFavoritesOnly(false);
                        onSelectNav(0);
                      },
                    ),
                    _navItem(
                      icon: Icons.explore_rounded,
                      title: AppStrings.t('استكشاف المعرفة الطبية', 'Explore Knowledge'),
                      active: selectedIndex == 1,
                      onTap: () => onSelectNav(1),
                    ),
                    _navItem(
                      icon: Icons.star_outline_rounded,
                      title: AppStrings.t('المفضلة', 'Favorites'),
                      active: selectedIndex == 0 && appController.showFavoritesOnly,
                      onTap: () {
                        appController.setShowFavoritesOnly(true);
                        onSelectNav(0);
                      },
                    ),
                    _navItem(
                      icon: Icons.timeline_rounded,
                      title: AppStrings.t('الملف الصحي والسجل الزمني', 'Health Record & Timeline'),
                      active: false,
                      onTap: () => onOpenToolsTab != null ? onOpenToolsTab!(6) : onSelectNav(3),
                    ),
                    _navItem(
                      icon: Icons.medication_rounded,
                      title: AppStrings.t('إدارة الأدوية والذكاء الدوائي', 'Medication & Drug Intelligence'),
                      active: false,
                      onTap: () => onOpenToolsTab != null ? onOpenToolsTab!(1) : onSelectNav(3),
                    ),
                    _navItem(
                      icon: Icons.biotech_rounded,
                      title: AppStrings.t('التحاليل والتقارير الذكية', 'Smart Labs & Reports'),
                      active: false,
                      onTap: () => onOpenToolsTab != null ? onOpenToolsTab!(7) : onSelectNav(3),
                    ),
                    _navItem(
                      icon: Icons.calculate_outlined,
                      title: AppStrings.t('الحاسبات وفحص الأعراض', 'Symptom Triage & Tools'),
                      active: selectedIndex == 3,
                      onTap: () => onOpenToolsTab != null ? onOpenToolsTab!(0) : onSelectNav(3),
                    ),
                    _navItem(
                      icon: Icons.school_outlined,
                      title: AppStrings.t('بوابة طالب الطب', 'Medical Student Hub'),
                      active: selectedIndex == 4,
                      onTap: () => onSelectNav(4),
                    ),
                    _navItem(
                      icon: Icons.medical_information_rounded,
                      title: AppStrings.t('الهوية الطبية للطوارئ', 'Emergency Medical ID'),
                      active: false,
                      onTap: () => showEmergencyMedicalIdDialog(context),
                    ),
                    _navItem(
                      icon: Icons.tune_rounded,
                      title: AppStrings.t('الإعدادات', 'Settings'),
                      active: selectedIndex == 5,
                      onTap: () => onSelectNav(5),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Divider(color: borderCol, height: 1),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6, right: 4, left: 4),
                      child: Text(
                        AppStrings.t('آخر المحادثات:', 'Recent Chats:'),
                        style: TextStyle(
                          color: textMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (!appController.localLockEnabled || appController.isAppUnlocked)
                      ...appController.filteredChats.take(5).map(
                          (c) => ListTile(
                            onTap: () => onSelectChat(c),
                            dense: true,
                            visualDensity: const VisualDensity(vertical: -3),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                            leading: Icon(
                              c['icon'] as IconData? ?? Icons.chat_bubble_outline,
                              color: const Color(0xFF38BDF8),
                              size: 16,
                            ),
                            title: Text(
                              c['title'].toString(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: textSecondary, fontSize: 12),
                            ),
                          ),
                        ),
                  ],
                ),
              ),

              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'MEDIQ AI v1.8.3',
                    style: TextStyle(
                      color: Color(0xFF38BDF8),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: appController.toggleLanguage,
                    icon: const Icon(Icons.translate_rounded, size: 15, color: Color(0xFF38BDF8)),
                    label: Text(
                      appController.isArabic ? 'English' : 'العربية',
                      style: TextStyle(color: textSecondary, fontSize: 11.5),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _navItem({
    required IconData icon,
    required String title,
    required bool active,
    required VoidCallback onTap,
  }) {
    final isDark = appController.isDarkMode;
    final activeBg = isDark
        ? const Color(0xFF0284C7).withOpacity(0.22)
        : const Color(0xFF0284C7).withOpacity(0.12);
    final activeColor = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);
    final idleColor = isDark ? Colors.white70 : const Color(0xFF475569);
    final activeText = isDark ? Colors.white : const Color(0xFF0284C7);

    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        color: active ? activeBg : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
      ),
      child: ListTile(
        onTap: onTap,
        dense: true,
        visualDensity: const VisualDensity(vertical: -2),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10),
        leading: Icon(
          icon,
          color: active ? activeColor : idleColor,
          size: 20,
        ),
        title: Text(
          title,
          style: TextStyle(
            color: active ? activeText : idleColor,
            fontSize: 13,
            fontWeight: active ? FontWeight.bold : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
