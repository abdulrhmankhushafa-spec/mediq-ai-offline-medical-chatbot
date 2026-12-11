import 'package:flutter/material.dart';
import '../../controllers/app_controller.dart';
import '../../core/l10n/app_strings.dart';
import '../../widgets/mediq_common_widgets.dart';
import '../../widgets/mediq_logo.dart';
import '../../services/pdf_export_service.dart';
import '../../services/personal_health_profile_service.dart';
import '../../widgets/health_profile_sheet.dart';

class HomeScreen extends StatelessWidget {
  final Function(Map<String, dynamic>) onOpenChat;
  final VoidCallback onNewChat;
  final VoidCallback onOpenDrawer;

  const HomeScreen({
    super.key,
    required this.onOpenChat,
    required this.onNewChat,
    required this.onOpenDrawer,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appController,
      builder: (context, _) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final chats = appController.filteredChats;
        final isLocked = appController.localLockEnabled && !appController.isAppUnlocked;

        return SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    InkWell(
                      onTap: onOpenDrawer,
                      borderRadius: BorderRadius.circular(12),
                      child: MediqCard(
                        padding: const EdgeInsets.all(9),
                        child: Icon(
                          Icons.menu_rounded,
                          color: isDark ? Colors.white : const Color(0xFF0A192F),
                          size: 22,
                        ),
                      ),
                    ),
                    const Spacer(),
                    const MediqLogo(size: 36),
                    const Spacer(),
                    IconButton(
                      onPressed: appController.toggleTheme,
                      style: IconButton.styleFrom(
                        backgroundColor: Theme.of(context).cardColor,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: Icon(
                        isDark ? Icons.wb_sunny_rounded : Icons.dark_mode_rounded,
                        color: isDark ? const Color(0xFFFFB703) : const Color(0xFF0284C7),
                        size: 20,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  children: [
                    const OfflineStatusBanner(),
                    const SizedBox(height: 12),
                    _buildHealthOverviewCard(context, isDark),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: onNewChat,
                        icon: const Icon(Icons.add_comment_rounded, size: 20),
                        label: Text(
                          AppStrings.t('بدء استفسار طبي جديد', 'Start New Medical Chat'),
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0284C7),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          elevation: 0,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (isLocked)
                      PinLockGateCard(onDirectEmergencyChat: onNewChat)
                    else ...[
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              onChanged: appController.setSearchQuery,
                              decoration: InputDecoration(
                                hintText: AppStrings.t(
                                  'ابحث في سجل محادثاتك الطبية...',
                                  'Search your medical chat history...',
                                ),
                                hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
                                prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF0284C7)),
                                filled: true,
                                fillColor: Theme.of(context).cardColor,
                                contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: BorderSide(
                                    color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  borderSide: BorderSide(
                                    color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilterChip(
                            label: Text(AppStrings.t('المفضلة', 'Favorites'), style: const TextStyle(fontSize: 12)),
                            selected: appController.showFavoritesOnly,
                            onSelected: appController.setShowFavoritesOnly,
                            selectedColor: const Color(0xFF0284C7).withOpacity(0.18),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            AppStrings.t(
                              'سجل المحادثات المحلية (${chats.length})',
                              'Local Chat History (${chats.length})',
                            ),
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 14.5,
                              color: isDark ? Colors.white : const Color(0xFF0A192F),
                            ),
                          ),
                          if (chats.isNotEmpty)
                            TextButton(
                              onPressed: () async {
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
                                      AppStrings.t('تم مسح سجل المحادثات المحلية ✓', 'Chat history cleared ✓'),
                                    ),
                                  ),
                                );
                              },
                              child: Text(
                                AppStrings.t('مسح الكل', 'Clear All'),
                                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (chats.isEmpty)
                        MediqCard(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            children: [
                              const Icon(Icons.forum_outlined, size: 40, color: Color(0xFF94A3B8)),
                              const SizedBox(height: 8),
                              Text(
                                AppStrings.t('لا توجد محادثات محفوظة حالياً', 'No saved chats yet'),
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                AppStrings.t(
                                  'ابدأ استفساراً جديداً وستُحفظ إجاباتك الموثقة محلياً على جهازك.',
                                  'Start a new question and your medical guidance will be saved privately on-device.',
                                ),
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                              ),
                            ],
                          ),
                        )
                      else
                        ListView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: chats.length,
                          itemBuilder: (context, index) {
                            final chat = chats[index];
                          final accent = Color((chat['color'] as int?) ?? 0xFF0284C7);
                          final isFav = chat['isFavorite'] == true;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: InkWell(
                              onTap: () => onOpenChat(chat),
                              borderRadius: BorderRadius.circular(16),
                              child: MediqCard(
                                padding: const EdgeInsets.all(13),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: accent.withOpacity(0.12),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Icon(
                                        chat['icon'] as IconData? ?? Icons.medical_services_rounded,
                                        color: accent,
                                        size: 22,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            chat['title']?.toString() ?? AppStrings.t('استفسار طبي', 'Medical Query'),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                              fontSize: 13.5,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            chat['subtitle']?.toString() ?? '',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              color: Color(0xFF64748B),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      icon: Icon(
                                        isFav ? Icons.star_rounded : Icons.star_border_rounded,
                                        color: isFav ? const Color(0xFFF59E0B) : const Color(0xFF94A3B8),
                                        size: 20,
                                      ),
                                      onPressed: () => appController.toggleFavorite(chat['id'].toString()),
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        color: Color(0xFF94A3B8),
                                        size: 20,
                                      ),
                                      onPressed: () => appController.deleteChat(chat['id'].toString()),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                          },
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHealthOverviewCard(BuildContext context, bool isDark) {
    final isHealthMode = appController.operatingMode == MediqOperatingMode.healthProfile;
    final latestVital = appController.vitalsLog.isNotEmpty ? appController.vitalsLog.first : null;
    final medsCount = appController.medsList.length;
    final interactions = appController.checkMedsListInteractions();

    return MediqCard(
      padding: const EdgeInsets.all(14),
      borderColor: isHealthMode
          ? const Color(0xFF059669).withOpacity(0.45)
          : const Color(0xFF0284C7).withOpacity(0.25),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isHealthMode ? Icons.health_and_safety_rounded : Icons.menu_book_rounded,
                size: 18,
                color: isHealthMode ? const Color(0xFF059669) : const Color(0xFF0284C7),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  AppStrings.t('لوحة الحالة الصحية ووضع التشغيل', 'Health Status & Operating Mode'),
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: ChoiceChip(
                  label: Text(
                    AppStrings.t('تثقيفي عام', 'Educational'),
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                  selected: !isHealthMode,
                  onSelected: (_) => appController.setOperatingMode(MediqOperatingMode.educational),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ChoiceChip(
                  label: Text(
                    AppStrings.t('ملف صحي شخصي', 'Health Profile'),
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                  selected: isHealthMode,
                  selectedColor: const Color(0xFF059669).withOpacity(0.2),
                  onSelected: (_) => appController.setOperatingMode(MediqOperatingMode.healthProfile),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (latestVital != null)
                Chip(
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.monitor_heart_outlined, size: 15, color: Color(0xFF0284C7)),
                  label: Text(
                    '${latestVital['type']}: ${latestVital['val']}',
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              Chip(
                visualDensity: VisualDensity.compact,
                avatar: Icon(
                  interactions.isNotEmpty ? Icons.warning_amber_rounded : Icons.medication_outlined,
                  size: 15,
                  color: interactions.isNotEmpty ? const Color(0xFFDC2626) : const Color(0xFF059669),
                ),
                label: Text(
                  AppStrings.t(
                    'الأدوية: $medsCount${interactions.isNotEmpty ? " (تنبيه تداخل)" : ""}',
                    'Meds: $medsCount${interactions.isNotEmpty ? " (Alert)" : ""}',
                  ),
                  style: const TextStyle(fontSize: 11),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => showSmartHealthProfileSheet(context),
                  icon: const Icon(Icons.person_outline_rounded, size: 16),
                  label: Text(
                    AppStrings.t('الملف الصحي', 'Health Profile'),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    try {
                      final path = await PdfExportService.exportDoctorVisitHealthSummaryPdf(
                        isArabic: appController.isArabic,
                        vitalsLog: appController.vitalsLog,
                        medsList: appController.medsList,
                      );
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              AppStrings.t('تم حفظ ملخص زيارة الطبيب PDF ✓', 'Doctor Visit PDF saved ✓'),
                            ),
                            action: SnackBarAction(
                              label: AppStrings.t('مشاركة', 'Share'),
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
                          SnackBar(content: Text('PDF error: $e')),
                        );
                      }
                    }
                  },
                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                  label: Text(
                    AppStrings.t('ملخص للطبيب', 'Doctor PDF'),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
