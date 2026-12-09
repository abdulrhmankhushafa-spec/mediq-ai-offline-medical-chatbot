import 'package:flutter/material.dart';
import '../../controllers/app_controller.dart';
import '../../core/l10n/app_strings.dart';
import '../../data/database/mediq_database.dart';
import '../../widgets/mediq_common_widgets.dart';

class MedicalStudentHubScreen extends StatefulWidget {
  final bool embedded;
  final VoidCallback? onOpenDrawer;

  const MedicalStudentHubScreen({
    super.key,
    this.embedded = false,
    this.onOpenDrawer,
  });

  @override
  State<MedicalStudentHubScreen> createState() => _MedicalStudentHubScreenState();
}

class _MedicalStudentHubScreenState extends State<MedicalStudentHubScreen> {
  int _tab = 0;
  int _gcsE = 4;
  int _gcsV = 5;
  int _gcsM = 6;
  String _search = '';
  List<Map<String, dynamic>> _glossary = [];
  List<Map<String, dynamic>> _labs = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadDbData();
  }

  Future<void> _loadDbData() async {
    setState(() => _loading = true);
    final terms = await MediqDatabase.instance.getAllKnowledgeWithSources(
      category: 'المصطلحات الطبية',
      search: _search,
    );
    final labRows = await MediqDatabase.instance.getAllKnowledgeWithSources(
      category: 'الفحوصات',
      search: _search,
    );
    if (mounted) {
      setState(() {
        _glossary = terms;
        _labs = labRows;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appController,
      builder: (context, _) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final totalGcs = _gcsE + _gcsV + _gcsM;

        return Scaffold(
          appBar: MediqAppBar(
            title: AppStrings.t('بوابة طالب الطب (OSCE)', 'Medical Student Hub (OSCE)'),
            onOpenDrawer: widget.onOpenDrawer,
          ),
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: Row(
                  children: [
                    _tabChip(0, AppStrings.t('القاموس (${_glossary.length})', 'Glossary (${_glossary.length})'), isDark),
                    const SizedBox(width: 8),
                    _tabChip(1, AppStrings.t('الفحوصات (${_labs.length})', 'Labs (${_labs.length})'), isDark),
                    const SizedBox(width: 8),
                    _tabChip(2, AppStrings.t('مقياس GCS', 'GCS Scale'), isDark),
                  ],
                ),
              ),
              if (_tab == 0 || _tab == 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: TextField(
                    onChanged: (v) {
                      _search = v;
                      _loadDbData();
                    },
                    decoration: InputDecoration(
                      hintText: _tab == 0
                          ? AppStrings.t(
                              'ابحث عن مصطلح عربي أو إنجليزي (مثل Tachycardia)...',
                              'Search medical term (e.g., Tachycardia)...',
                            )
                          : AppStrings.t(
                              'ابحث عن فحص مخبري (مثل CBC أو HbA1c)...',
                              'Search lab test (e.g., CBC or HbA1c)...',
                            ),
                      hintStyle: const TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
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
              Expanded(
                child: _tab == 2
                    ? _buildGcsCalculator(totalGcs)
                    : _loading
                        ? const Center(child: CircularProgressIndicator(color: Color(0xFF0284C7)))
                        : _buildDbList(_tab == 0 ? _glossary : _labs),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _tabChip(int idx, String label, bool isDark) {
    final selected = _tab == idx;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _tab = idx),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? const Color(0xFF0284C7) : Theme.of(context).cardColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? const Color(0xFF0284C7)
                  : (isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              color: selected ? Colors.white : (isDark ? Colors.white70 : const Color(0xFF0A192F)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDbList(List<Map<String, dynamic>> rows) {
    if (rows.isEmpty) {
      return Center(
        child: Text(
          AppStrings.t('لا توجد سجلات مطابقة', 'No matching records found'),
          style: const TextStyle(color: Color(0xFF64748B)),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      itemCount: rows.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, i) {
        final r = rows[i];
        return MediqCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.menu_book_rounded, color: Color(0xFF0284C7), size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      r['title']?.toString() ?? '',
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                r['content']?.toString() ?? '',
                style: const TextStyle(fontSize: 12.8, height: 1.6),
              ),
              const SizedBox(height: 8),
              Text(
                '${AppStrings.t('المصدر:', 'Source:')} ${r['source_name'] ?? AppStrings.t('المراجع المعتمدة', 'Verified Sources')}',
                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildGcsCalculator(int totalGcs) {
    final Color statusColor = totalGcs <= 8
        ? const Color(0xFFDC2626)
        : totalGcs <= 12
            ? const Color(0xFFF59E0B)
            : const Color(0xFF10B981);
    final String statusLabel = totalGcs <= 8
        ? AppStrings.t(
            'إصابة شديدة / غيبوبة (≤ 8) — تتطلب تأمين مجرى الهواء فوراً',
            'Severe injury / Coma (≤ 8) — Immediate airway protection required',
          )
        : totalGcs <= 12
            ? AppStrings.t(
                'إصابة متوسطة (9 – 12) — تتطلب مراقبة سريرية لصيقة',
                'Moderate injury (9 – 12) — Close clinical monitoring needed',
              )
            : AppStrings.t(
                'وعي طبيعي أو إصابة طفيفة (13 – 15)',
                'Normal consciousness or mild injury (13 – 15)',
              );

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        MediqCard(
          borderColor: statusColor.withOpacity(0.4),
          child: Column(
            children: [
              Text(
                AppStrings.t('مجموع مقياس غلاسكو (GCS): $totalGcs / 15', 'Glasgow Coma Scale (GCS): $totalGcs / 15'),
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: statusColor),
              ),
              const SizedBox(height: 6),
              Text(
                statusLabel,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _gcsDropdown(AppStrings.t('فتح العين (Eye - E)', 'Eye Opening (E)'), _gcsE, const {
          4: '4 — Spontaneous / تلقائي',
          3: '3 — To Speech / للصوت',
          2: '2 — To Pain / للألم',
          1: '1 — None / لا استجابة',
        }, (v) => setState(() => _gcsE = v)),
        const SizedBox(height: 10),
        _gcsDropdown(AppStrings.t('الاستجابة اللفظية (Verbal - V)', 'Verbal Response (V)'), _gcsV, const {
          5: '5 — Oriented / واعٍ ومُدرك',
          4: '4 — Confused / مشوش',
          3: '3 — Inappropriate / غير مترابط',
          2: '2 — Incomprehensible / غير مفهوم',
          1: '1 — None / لا استجابة',
        }, (v) => setState(() => _gcsV = v)),
        const SizedBox(height: 10),
        _gcsDropdown(AppStrings.t('الاستجابة الحركية (Motor - M)', 'Motor Response (M)'), _gcsM, const {
          6: '6 — Obeys Commands / ينفذ الأوامر',
          5: '5 — Localizes Pain / يحدد الألم',
          4: '4 — Normal Flexion / سحب الطرف',
          3: '3 — Decorticate / ثني غير طبيعي',
          2: '2 — Decerebrate / بسط غير طبيعي',
          1: '1 — None / لا استجابة',
        }, (v) => setState(() => _gcsM = v)),
      ],
    );
  }

  Widget _gcsDropdown(
    String label,
    int value,
    Map<int, String> items,
    ValueChanged<int> onChanged,
  ) {
    return MediqCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
          const SizedBox(height: 6),
          DropdownButtonFormField<int>(
            value: value,
            isExpanded: true,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            items: items.entries
                .map((e) => DropdownMenuItem<int>(
                      value: e.key,
                      child: Text(e.value, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ))
                .toList(),
            onChanged: (v) {
              if (v != null) onChanged(v);
            },
          ),
        ],
      ),
    );
  }
}
