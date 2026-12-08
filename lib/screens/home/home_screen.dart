import 'package:flutter/material.dart';
import '../../controllers/app_controller.dart';
import '../../widgets/mediq_common_widgets.dart';
import '../../widgets/mediq_logo.dart';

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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final chats = appController.filteredChats;
    final isLocked = appController.localLockEnabled && !appController.isAppUnlocked;

    return SafeArea(
      child: Column(
        children: [
          // الشريط العلوي النظيف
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
                    color: isDark ? const Color(0xFFFFB703) : const Color(0xFF023E8A),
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
                // شريط الحالة الحي (SQLite KB + Qwen2.5-3B)
                const OfflineStatusBanner(),
                const SizedBox(height: 12),

                // زر بدء استفسار طبي جديد مباشر
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: onNewChat,
                    icon: const Icon(Icons.add_comment_rounded, size: 20),
                    label: const Text(
                      'بدء استفسار طبي جديد',
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0077B6),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      elevation: 0,
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                // بوابة القفل المحلي عند تفعيل حماية الخصوصية
                if (isLocked)
                  PinLockGateCard(onDirectEmergencyChat: onNewChat)
                else ...[
                  // شريط البحث والفلترة في سجل المحادثات
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          onChanged: appController.setSearchQuery,
                          decoration: InputDecoration(
                            hintText: 'ابحث في سجل محادثاتك الطبية...',
                            hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
                            prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF0077B6)),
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
                        label: const Text('المفضلة', style: TextStyle(fontSize: 12)),
                        selected: appController.showFavoritesOnly,
                        onSelected: appController.setShowFavoritesOnly,
                        selectedColor: const Color(0xFF0077B6).withOpacity(0.18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'سجل المحادثات المحلية (${chats.length})',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 14.5,
                          color: isDark ? Colors.white : const Color(0xFF0A192F),
                        ),
                      ),
                      if (chats.isNotEmpty)
                        TextButton(
                          onPressed: () {
                            appController.clearAllChats();
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('تم مسح سجل المحادثات المحلية ✓')),
                            );
                          },
                          child: const Text(
                            'مسح الكل',
                            style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),

                  if (chats.isEmpty)
                    MediqCard(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        children: const [
                          Icon(Icons.forum_outlined, size: 40, color: Color(0xFF94A3B8)),
                          SizedBox(height: 8),
                          Text(
                            'لا توجد محادثات محفوظة حالياً',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'ابدأ استفساراً جديداً وستُحفظ إجاباتك الموثقة محلياً على جهازك.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    )
                  else
                    ...chats.map((chat) {
                      final accent = Color((chat['color'] as int?) ?? 0xFF0077B6);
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
                                        chat['title']?.toString() ?? 'استفسار طبي',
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
                    }),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
