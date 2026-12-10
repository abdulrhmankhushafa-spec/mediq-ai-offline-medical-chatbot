import 'dart:async';
import 'package:flutter/material.dart';
import '../../controllers/app_controller.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/utils/arabic_normalizer.dart';
import '../../data/database/mediq_database.dart';
import '../../widgets/mediq_common_widgets.dart';

class ExploreScreen extends StatefulWidget {
  final Function(String) onAskQuestion;
  final VoidCallback onOpenDrawer;

  const ExploreScreen({
    super.key,
    required this.onAskQuestion,
    required this.onOpenDrawer,
  });

  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends State<ExploreScreen> {
  static const List<Map<String, String>> _categories = [
    {'key': 'الكل', 'en': 'All'},
    {'key': 'الأمراض', 'en': 'Diseases'},
    {'key': 'الأعراض', 'en': 'Symptoms'},
    {'key': 'الأدوية العامة', 'en': 'Medications'},
    {'key': 'الفحوصات', 'en': 'Lab Tests'},
    {'key': 'الوقاية', 'en': 'Prevention'},
    {'key': 'الإسعافات الأولية', 'en': 'First Aid'},
    {'key': 'المصطلحات الطبية', 'en': 'Glossary'},
  ];

  String _selectedCategory = 'الكل';
  String _search = '';
  List<Map<String, dynamic>> _allRecords = [];
  List<Map<String, dynamic>> _records = [];
  bool _loading = true;
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _loadRecords();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    super.dispose();
  }

  Future<void> _loadRecords({bool forceReload = false}) async {
    if (_allRecords.isEmpty || forceReload) {
      setState(() => _loading = true);
      final rows = await MediqDatabase.instance.getAllKnowledgeWithSources(
        category: 'الكل',
        search: '',
      );
      if (!mounted) return;
      _allRecords = rows;
    }
    _applyFilter();
  }

  void _applyFilter() {
    final normQuery = ArabicNormalizer.normalizeForSearch(_search.trim());
    final filtered = _allRecords.where((rec) {
      final cat = rec['category']?.toString() ?? '';
      if (_selectedCategory != 'الكل' && cat != _selectedCategory) return false;
      if (normQuery.isEmpty) return true;
      final title = ArabicNormalizer.normalizeForSearch(rec['title']?.toString() ?? '');
      final keywords = ArabicNormalizer.normalizeForSearch(rec['keywords']?.toString() ?? '');
      final content = ArabicNormalizer.normalizeForSearch(rec['content']?.toString() ?? '');
      return title.contains(normQuery) || keywords.contains(normQuery) || content.contains(normQuery);
    }).toList();
    if (mounted) {
      setState(() {
        _records = filtered;
        _loading = false;
      });
    }
  }

  Color _catColor(String cat) {
    switch (cat) {
      case 'الأمراض':
        return const Color(0xFF0284C7);
      case 'الأعراض':
        return const Color(0xFFE11D48);
      case 'الأدوية العامة':
        return const Color(0xFF0F766E);
      case 'الفحوصات':
        return const Color(0xFF7C3AED);
      case 'الوقاية':
        return const Color(0xFF059669);
      case 'الإسعافات الأولية':
        return const Color(0xFFDC2626);
      case 'المصطلحات الطبية':
        return const Color(0xFF2563EB);
      default:
        return const Color(0xFF0284C7);
    }
  }

  IconData _catIcon(String cat) {
    switch (cat) {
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

  void _openRecordDetail(Map<String, dynamic> rec) {
    final title = rec['title']?.toString() ?? '';
    final cat = rec['category']?.toString() ?? '';
    final content = rec['content']?.toString() ?? '';
    final redFlags = rec['red_flags']?.toString() ?? '';
    final source = rec['source_name']?.toString() ?? AppStrings.t('المراجع الطبية المعتمدة', 'Verified Medical Sources');
    final color = _catColor(cat);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        maxChildSize: 0.92,
        minChildSize: 0.45,
        builder: (_, scrollCtrl) => ListView(
          controller: scrollCtrl,
          padding: const EdgeInsets.all(20),
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: color.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    cat,
                    style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12),
                  ),
                ),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, height: 1.4),
            ),
            const SizedBox(height: 12),
            Text(
              content,
              style: const TextStyle(fontSize: 13.5, height: 1.7),
            ),
            if (redFlags.trim().isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFDC2626).withOpacity(0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFDC2626).withOpacity(0.3)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.warning_amber_rounded, color: Color(0xFFDC2626), size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${AppStrings.t('علامات تحذيرية حمراء:', 'Red Flags:')} $redFlags',
                        style: const TextStyle(
                          fontSize: 12.5,
                          height: 1.5,
                          color: Color(0xFFDC2626),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                const Icon(Icons.verified_outlined, size: 16, color: Color(0xFF0284C7)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${AppStrings.t('المصدر المعتمد:', 'Verified Source:')} $source',
                    style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  widget.onAskQuestion(
                    AppStrings.t('اشرح لي بالتفصيل عن: $title', 'Explain in detail: $title'),
                  );
                },
                icon: const Icon(Icons.chat_rounded, size: 18),
                label: Text(AppStrings.t('اسأل المساعد الطبي حول هذا الموضوع', 'Ask MEDIQ AI About This')),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0284C7),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appController,
      builder: (context, _) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return Scaffold(
          appBar: MediqAppBar(
            title: AppStrings.t(
              'المكتبة الطبية الموثقة (${_records.length})',
              'Medical Library (${_records.length})',
            ),
            onOpenDrawer: widget.onOpenDrawer,
          ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: TextField(
                  onChanged: (v) {
                    _search = v;
                    _searchDebounce?.cancel();
                    _searchDebounce = Timer(const Duration(milliseconds: 200), _applyFilter);
                  },
                  decoration: InputDecoration(
                    hintText: AppStrings.t(
                      'ابحث في قاعدة المعرفة (مرض، دواء، فحص، مصطلح)...',
                      'Search knowledge base (disease, drug, lab, term)...',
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
              SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: _categories.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, idx) {
                    final cat = _categories[idx];
                    final key = cat['key']!;
                    final label = AppStrings.t(key, cat['en']!);
                    final selected = key == _selectedCategory;
                    return ChoiceChip(
                      label: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      selected: selected,
                      selectedColor: const Color(0xFF0284C7),
                      labelStyle: TextStyle(
                        color: selected ? Colors.white : (isDark ? Colors.white70 : const Color(0xFF0A192F)),
                      ),
                      onSelected: (_) {
                        setState(() => _selectedCategory = key);
                        _applyFilter();
                      },
                    );
                  },
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator(color: Color(0xFF0284C7)))
                    : _records.isEmpty
                        ? Center(
                            child: Text(
                              AppStrings.t(
                                'لا توجد نتائج مطابقة في قاعدة المعرفة المحلية',
                                'No matching records found in local knowledge base',
                              ),
                              style: const TextStyle(color: Color(0xFF64748B)),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                            itemCount: _records.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 10),
                            itemBuilder: (_, i) {
                              final rec = _records[i];
                              final cat = rec['category']?.toString() ?? '';
                              final color = _catColor(cat);
                              return InkWell(
                                onTap: () => _openRecordDetail(rec),
                                borderRadius: BorderRadius.circular(16),
                                child: MediqCard(
                                  padding: const EdgeInsets.all(13),
                                  child: Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(10),
                                        decoration: BoxDecoration(
                                          color: color.withOpacity(0.12),
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                        child: Icon(_catIcon(cat), color: color, size: 22),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              rec['title']?.toString() ?? '',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w800,
                                                fontSize: 13.5,
                                              ),
                                            ),
                                            const SizedBox(height: 3),
                                            Text(
                                              '$cat • ${rec['source_name'] ?? ''}',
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
                                      const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8)),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
              ),
            ],
          ),
        );
      },
    );
  }
}
