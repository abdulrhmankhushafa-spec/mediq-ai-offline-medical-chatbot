import 'package:flutter/material.dart';
import '../controllers/app_controller.dart';
import '../core/l10n/app_strings.dart';
import '../services/health_profile_service.dart';

/// نافذة تعديل الملف الصحي الشخصي الذكي (الحساسية، الأمراض المزمنة، الحمل، الأدوية الحالية)
Future<void> showSmartHealthProfileSheet(BuildContext context) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).cardColor,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (ctx) => const _SmartHealthProfileSheet(),
  );
}

class _SmartHealthProfileSheet extends StatefulWidget {
  const _SmartHealthProfileSheet();

  @override
  State<_SmartHealthProfileSheet> createState() => _SmartHealthProfileSheetState();
}

class _SmartHealthProfileSheetState extends State<_SmartHealthProfileSheet> {
  late TextEditingController _ageCtrl;
  late TextEditingController _medsCtrl;
  late String _gender;
  late bool _isPregnant;
  late Set<String> _selectedConditions;
  late Set<String> _selectedAllergies;

  static const List<Map<String, String>> _conditionOptions = [
    {'ar': 'السكري', 'en': 'Diabetes'},
    {'ar': 'ضغط الدم', 'en': 'Hypertension'},
    {'ar': 'الربو', 'en': 'Asthma'},
    {'ar': 'أمراض الكلى', 'en': 'Kidney Disease'},
    {'ar': 'أمراض القلب', 'en': 'Heart Disease'},
    {'ar': 'قرحة المعدة', 'en': 'Stomach Ulcer'},
    {'ar': 'خمول الغدة', 'en': 'Hypothyroidism'},
  ];

  static const List<Map<String, String>> _allergyOptions = [
    {'ar': 'البنسلين', 'en': 'Penicillin'},
    {'ar': 'مسكنات NSAIDs / أسبرين', 'en': 'NSAIDs / Aspirin'},
    {'ar': 'السلفا', 'en': 'Sulfa Drugs'},
    {'ar': 'السيفالوسبورين', 'en': 'Cephalosporins'},
  ];

  @override
  void initState() {
    super.initState();
    final p = appController.healthProfile;
    _ageCtrl = TextEditingController(text: p.age);
    _medsCtrl = TextEditingController(text: p.currentMeds);
    _gender = p.gender;
    _isPregnant = p.isPregnant;
    _selectedConditions = p.chronicConditions.toSet();
    _selectedAllergies = p.drugAllergies.toSet();
  }

  @override
  void dispose() {
    _ageCtrl.dispose();
    _medsCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final profile = SmartHealthProfile(
      age: _ageCtrl.text.trim(),
      gender: _gender,
      chronicConditions: _selectedConditions.toList(),
      drugAllergies: _selectedAllergies.toList(),
      currentMeds: _medsCtrl.text.trim(),
      isPregnant: _isPregnant,
    );
    await appController.saveHealthProfile(profile);
    if (mounted) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppStrings.t(
              'تم حفظ ملفك الصحي الذكي محلياً ✓ سيتم مراعاته في كل استشارة',
              'Smart Health Profile saved locally ✓ Applied to all consultations',
            ),
          ),
          backgroundColor: const Color(0xFF059669),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final isAr = AppStrings.isAr;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 14, 20, bottomInset + 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.withOpacity(0.35),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0284C7).withOpacity(0.12),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(Icons.health_and_safety_rounded, color: Color(0xFF0284C7)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppStrings.t('الملف الصحي الشخصي الذكي', 'Smart Health Profile'),
                        style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w900),
                      ),
                      Text(
                        AppStrings.t(
                          'يُحفظ على جهازك فقط لتحذيرك تلقائياً من تعارض الأدوية',
                          'Stored offline on your device to flag drug/allergy risks automatically',
                        ),
                        style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _ageCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: AppStrings.t('العمر (سنة)', 'Age (years)'),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _gender.isEmpty ? null : _gender,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: AppStrings.t('الجنس', 'Gender'),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      isDense: true,
                    ),
                    items: [
                      DropdownMenuItem(
                        value: 'male',
                        child: Text(AppStrings.t('ذكر', 'Male'), maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                      DropdownMenuItem(
                        value: 'female',
                        child: Text(AppStrings.t('أنثى', 'Female'), maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ],
                    onChanged: (v) => setState(() {
                      _gender = v ?? '';
                      if (_gender != 'female') _isPregnant = false;
                    }),
                  ),
                ),
              ],
            ),

            if (_gender == 'female') ...[
              const SizedBox(height: 8),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  AppStrings.t('حامل حالياً (لتفعيل تنبيهات أمان الأدوية)', 'Currently Pregnant (enables safety alerts)'),
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
                value: _isPregnant,
                onChanged: (v) => setState(() => _isPregnant = v),
              ),
            ],

            const SizedBox(height: 14),
            Text(
              AppStrings.t('الأمراض المزمنة:', 'Chronic Conditions:'),
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: _conditionOptions.map((opt) {
                final val = opt['ar']!;
                final label = isAr ? opt['ar']! : opt['en']!;
                final selected = _selectedConditions.contains(val);
                return FilterChip(
                  label: Text(label, style: const TextStyle(fontSize: 12)),
                  selected: selected,
                  selectedColor: const Color(0xFF0284C7).withOpacity(0.18),
                  onSelected: (v) => setState(() {
                    if (v) {
                      _selectedConditions.add(val);
                    } else {
                      _selectedConditions.remove(val);
                    }
                  }),
                );
              }).toList(),
            ),

            const SizedBox(height: 14),
            Text(
              AppStrings.t('الحساسية الدوائية:', 'Drug Allergies:'),
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: _allergyOptions.map((opt) {
                final val = opt['ar']!;
                final label = isAr ? opt['ar']! : opt['en']!;
                final selected = _selectedAllergies.contains(val);
                return FilterChip(
                  label: Text(label, style: const TextStyle(fontSize: 12)),
                  selected: selected,
                  selectedColor: const Color(0xFFDC2626).withOpacity(0.16),
                  onSelected: (v) => setState(() {
                    if (v) {
                      _selectedAllergies.add(val);
                    } else {
                      _selectedAllergies.remove(val);
                    }
                  }),
                );
              }).toList(),
            ),

            const SizedBox(height: 14),
            TextField(
              controller: _medsCtrl,
              decoration: InputDecoration(
                labelText: AppStrings.t('أدوية تتناولها حالياً (اختياري)', 'Current Medications (optional)'),
                hintText: AppStrings.t('مثال: ميتفورمين، كونكور...', 'e.g., Metformin, Concor...'),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                isDense: true,
              ),
            ),

            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _save,
                icon: const Icon(Icons.check_circle_outline_rounded),
                label: Text(
                  AppStrings.t('حفظ الملف الصحي', 'Save Health Profile'),
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                ),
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
    );
  }
}
