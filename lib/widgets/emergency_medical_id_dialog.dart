import 'package:flutter/material.dart';
import '../controllers/app_controller.dart';
import '../core/l10n/app_strings.dart';
import 'health_profile_sheet.dart';

/// بطاقة «الهوية الطبية للطوارئ» (Emergency Medical ID)
/// تعرض فصيلة الدم والحساسية والأمراض المزمنة والأدوية بوضوح عالٍ للمسعف أو الطبيب
Future<void> showEmergencyMedicalIdDialog(BuildContext context) async {
  final p = appController.healthProfile;
  final bloodType = appController.medicalId['blood'] ?? '';
  final isDark = Theme.of(context).brightness == Brightness.dark;

  final genderLabel = p.gender == 'male'
      ? AppStrings.t('ذكر', 'Male')
      : p.gender == 'female'
          ? AppStrings.t('أنثى', 'Female')
          : '--';

  await showDialog(
    context: context,
    builder: (ctx) => Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: isDark ? const Color(0xFF111C30) : Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFDC2626), Color(0xFFB91C1C)],
                ),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  const Icon(Icons.medical_information_rounded, color: Colors.white, size: 24),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          AppStrings.t('الهوية الطبية للطوارئ', 'Emergency Medical ID'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                            fontSize: 15,
                          ),
                        ),
                        Text(
                          AppStrings.t('للعرض السريع على الطبيب أو المسعف', 'Quick reference for doctors & EMS'),
                          style: const TextStyle(color: Colors.white70, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  if (bloodType.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        bloodType,
                        style: const TextStyle(
                          color: Color(0xFFDC2626),
                          fontWeight: FontWeight.w900,
                          fontSize: 15,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _idRow(
              Icons.person_outline_rounded,
              AppStrings.t('العمر / الجنس', 'Age / Gender'),
              '${p.age.isNotEmpty ? p.age : "--"} • $genderLabel${p.isPregnant ? AppStrings.t(" • حامل", " • Pregnant") : ""}',
              isDark,
            ),
            _idRow(
              Icons.warning_amber_rounded,
              AppStrings.t('الحساسية الدوائية', 'Drug Allergies'),
              p.drugAllergies.isNotEmpty
                  ? p.drugAllergies.join('، ')
                  : AppStrings.t('غير مسجل', 'None recorded'),
              isDark,
              highlight: p.drugAllergies.isNotEmpty,
            ),
            _idRow(
              Icons.monitor_heart_outlined,
              AppStrings.t('الأمراض المزمنة', 'Chronic Conditions'),
              p.chronicConditions.isNotEmpty
                  ? p.chronicConditions.join('، ')
                  : AppStrings.t('غير مسجل', 'None recorded'),
              isDark,
            ),
            _idRow(
              Icons.medication_outlined,
              AppStrings.t('الأدوية الحالية', 'Current Medications'),
              p.currentMeds.trim().isNotEmpty
                  ? p.currentMeds.trim()
                  : AppStrings.t('غير مسجل', 'None recorded'),
              isDark,
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      showSmartHealthProfileSheet(context);
                    },
                    icon: const Icon(Icons.edit_outlined, size: 17),
                    label: Text(AppStrings.t('تعديل البيانات', 'Edit Profile')),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0284C7),
                    foregroundColor: Colors.white,
                  ),
                  child: Text(AppStrings.t('إغلاق', 'Close')),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

Widget _idRow(IconData icon, String label, String value, bool isDark, {bool highlight = false}) {
  return Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
    decoration: BoxDecoration(
      color: highlight
          ? const Color(0xFFDC2626).withOpacity(isDark ? 0.18 : 0.08)
          : (isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC)),
      borderRadius: BorderRadius.circular(11),
      border: Border.all(
        color: highlight
            ? const Color(0xFFDC2626).withOpacity(0.45)
            : (isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
      ),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: highlight ? const Color(0xFFDC2626) : const Color(0xFF0284C7)),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: highlight ? const Color(0xFFDC2626) : null,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
