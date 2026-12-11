import 'package:flutter/services.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../core/constants/app_keys.dart';
import '../../core/l10n/app_strings.dart';
import '../../controllers/app_controller.dart';
import '../../services/drug_interaction_service.dart';
import '../../services/lab_trend_service.dart';
import '../../services/advanced_lab_interpretation_service.dart';
import '../../services/drug_safety_intelligence_service.dart';
import '../../services/longitudinal_health_record_service.dart';
import '../../services/symptom_assessment_service.dart';
import '../../services/medical_report_intelligence_service.dart';

/// المركز السريري المتكامل (MEDIQ Clinical Hub):
/// 0: فحص الأعراض الذكي (Symptom Triage)
/// 1: فاحص التداخلات الدوائية (Drug Interactions)
/// 2: دليل الإسعافات الأولية السريع (Quick First-Aid)
/// 3: حاسبة جرعات الأطفال حسب الوزن (Pediatric Dose Ref)
/// 4: متتبع الأدوية اليومي (Daily Meds Checklist)
/// 5: سجل الفحوصات و BMI (Lab Trends & BMI)
class MedicalToolsScreen extends StatefulWidget {
  final bool embedded;
  final VoidCallback? onOpenDrawer;
  final Function(String)? onAskAi;
  final int initialTab;

  const MedicalToolsScreen({
    super.key,
    this.embedded = false,
    this.onOpenDrawer,
    this.onAskAi,
    this.initialTab = 0,
  });

  @override
  State<MedicalToolsScreen> createState() => _MedicalToolsScreenState();
}

class _MedicalToolsScreenState extends State<MedicalToolsScreen> {
  int _tab = 0;

  // 0. Symptom Triage state (language-independent keys)
  final TextEditingController _symptomCtrl = TextEditingController();
  String _durationKey = '1_3_days';
  final Set<String> _redFlagsChecked = {};

  // 1. Drug Interaction state
  final TextEditingController _drug1Ctrl = TextEditingController();
  final TextEditingController _drug2Ctrl = TextEditingController();
  List<DrugInteractionMatch>? _interactionResults;

  // 3. Pediatric Dose state
  final TextEditingController _childWeightCtrl = TextEditingController(text: '15');
  String _pedsDrug = 'paracetamol';
  bool _childUnder6Months = false;

  // 4. Daily Meds Checklist
  final TextEditingController _newMedCtrl = TextEditingController();
  String _newMedTimingKey = 'after_meal';

  // 5. BMI state
  final TextEditingController _weightCtrl = TextEditingController(text: '70');
  final TextEditingController _heightCtrl = TextEditingController(text: '175');
  String _bmiResult = '';
  String? _selectedLabChartTest;

  // v4.0.0: Structured Symptom severity, Drug Safety Intel, Timeline & Smart Labs
  int _symptomSeverity = 5;
  DrugSafetyIntelligenceReport? _drugIntelReport;
  final TextEditingController _timelineTitleCtrl = TextEditingController();
  final TextEditingController _timelineDetailsCtrl = TextEditingController();
  HealthRecordEntryType _timelineType = HealthRecordEntryType.diagnosis;
  final TextEditingController _smartLabCtrl = TextEditingController();
  AdvancedLabAnalysisResult? _smartLabResult;
  final TextEditingController _symptomLocationCtrl = TextEditingController();
  final TextEditingController _symptomFactorsCtrl = TextEditingController();
  HealthRecordEntryType? _timelineFilterType;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab.clamp(0, 7);
    LabTrendService.instance.load().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didUpdateWidget(covariant MedicalToolsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      setState(() => _tab = widget.initialTab.clamp(0, 7));
    }
  }

  @override
  void dispose() {
    _symptomCtrl.dispose();
    _drug1Ctrl.dispose();
    _drug2Ctrl.dispose();
    _childWeightCtrl.dispose();
    _newMedCtrl.dispose();
    _weightCtrl.dispose();
    _heightCtrl.dispose();
    _timelineTitleCtrl.dispose();
    _timelineDetailsCtrl.dispose();
    _smartLabCtrl.dispose();
    _symptomLocationCtrl.dispose();
    _symptomFactorsCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tabs = [
      (Icons.medical_services_rounded, AppStrings.t('فحص الأعراض', 'Symptom Triage')),
      (Icons.compare_arrows_rounded, AppStrings.t('التداخلات', 'Interactions')),
      (Icons.emergency_rounded, AppStrings.t('الإسعافات', 'First Aid')),
      (Icons.child_care_rounded, AppStrings.t('جرعة الأطفال', 'Pediatric')),
      (Icons.medication_rounded, AppStrings.t('أدويتي', 'My Meds')),
      (Icons.show_chart_rounded, AppStrings.t('الفحوصات و BMI', 'Trends & BMI')),
      (Icons.timeline_rounded, AppStrings.t('السجل الزمني', 'Timeline')),
      (Icons.biotech_rounded, AppStrings.t('التحاليل الذكية', 'Smart Labs')),
    ];

    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        leading: IconButton(
          icon: const Icon(Icons.menu_rounded),
          onPressed: () {
            if (widget.onOpenDrawer != null) {
              widget.onOpenDrawer!();
            } else {
              mainScaffoldKey.currentState?.openDrawer();
            }
          },
        ),
        title: Text(
          AppStrings.t('الأدوات السريرية الذكية', 'Smart Clinical Tools'),
          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17.5),
        ),
      ),
      body: Column(
        children: [
          SizedBox(
            height: 46,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              itemCount: tabs.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final selected = _tab == i;
                return ChoiceChip(
                  avatar: Icon(
                    tabs[i].$1,
                    size: 16,
                    color: selected ? Colors.white : const Color(0xFF0284C7),
                  ),
                  label: Text(
                    tabs[i].$2,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: selected
                          ? Colors.white
                          : (isDark ? Colors.white70 : const Color(0xFF0F172A)),
                    ),
                  ),
                  selected: selected,
                  selectedColor: const Color(0xFF0284C7),
                  backgroundColor: isDark ? const Color(0xFF111C30) : Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                  onSelected: (_) => setState(() => _tab = i),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              child: switch (_tab) {
                0 => _buildSymptomTriage(isDark),
                1 => _buildDrugInteractions(isDark),
                2 => _buildFirstAidCards(isDark),
                3 => _buildPediatricCalc(isDark),
                4 => _buildDailyMeds(isDark),
                5 => _buildTrendsAndBmi(isDark),
                6 => _buildLongitudinalTimeline(isDark),
                _ => _buildSmartLabAnalyzer(isDark),
              },
            ),
          ),
        ],
      ),
    );
  }

  // ==================== 0. Interactive Symptom Triage ====================
  Widget _buildSymptomTriage(bool isDark) {
    final redFlagEntries = [
      ('chest_pain', AppStrings.t('ألم أو ضغط في الصدر', 'Chest pain or pressure')),
      ('dyspnea', AppStrings.t('ضيق شديد في التنفس', 'Severe shortness of breath')),
      ('high_fever', AppStrings.t('حمى مرتفعة ≥39°م لا تنخفض', 'High persistent fever ≥39°C')),
      ('syncope', AppStrings.t('دوخة شديدة أو إغماء', 'Severe dizziness or fainting')),
      ('bleeding', AppStrings.t('نزيف غير طبيعي أو قيء دموي', 'Abnormal bleeding or vomiting blood')),
    ];
    final durationEntries = [
      ('today', AppStrings.t('اليوم', 'Today')),
      ('1_3_days', AppStrings.t('1-3 أيام', '1-3 Days')),
      ('over_week', AppStrings.t('أكثر من أسبوع', 'Over a Week')),
    ];
    final selectedDurationLabel = durationEntries
        .firstWhere((e) => e.$1 == _durationKey, orElse: () => durationEntries[1])
        .$2;

    final hasEmergency = _redFlagsChecked.isNotEmpty;
    final urgencyColor = hasEmergency
        ? const Color(0xFFDC2626)
        : _durationKey == 'over_week'
            ? const Color(0xFFD97706)
            : const Color(0xFF10B981);

    final urgencyTitle = hasEmergency
        ? AppStrings.t('🔴 طوارئ فورية — توجّه لأقرب مستشفى', '🔴 Emergency — Go to ER Immediately')
        : _durationKey == 'over_week'
            ? AppStrings.t('🟡 يُنصح بزيارة الطبيب قريباً', '🟡 Doctor Visit Recommended')
            : AppStrings.t('🟢 متابعة منزلية واستشارة تثقيفية', '🟢 Home Care & Medical Guidance');

    return _card(
      isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppStrings.t('فحص الأعراض الذكي (Triage)', 'Interactive Symptom Triage'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _symptomCtrl,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: AppStrings.t('ما هو العرض الرئيسي؟', 'Main Symptom'),
              hintText: AppStrings.t('مثال: صداع، سعال، ألم بطن...', 'e.g., headache, cough, abdominal pain...'),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _symptomLocationCtrl,
            decoration: InputDecoration(
              labelText: AppStrings.t('موضع العرض (اختياري)', 'Location (Optional)'),
              hintText: AppStrings.t('مثال: أعلى البطن، الجبهة، الجانب الأيمن...', 'e.g., upper abdomen, forehead...'),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _symptomFactorsCtrl,
            decoration: InputDecoration(
              labelText: AppStrings.t('ما الذي يزيد العرض أو يخففه؟ (اختياري)', 'Aggravating / Relieving Factors (Optional)'),
              hintText: AppStrings.t('مثال: يزداد بعد الأكل ويخف بالراحة', 'e.g., worse after meals, better with rest'),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            AppStrings.t('مدة الأعراض:', 'Duration:'),
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: durationEntries
                .map((d) => ChoiceChip(
                      label: Text(d.$2, style: const TextStyle(fontSize: 12)),
                      selected: _durationKey == d.$1,
                      onSelected: (_) => setState(() => _durationKey = d.$1),
                    ))
                .toList(),
          ),
          const SizedBox(height: 12),
          Text(
            AppStrings.t('هل يوجد أي من هذه العلامات التحذيرية؟', 'Any of these warning signs?'),
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
          const SizedBox(height: 6),
          ...redFlagEntries.map((rf) {
            final checked = _redFlagsChecked.contains(rf.$1);
            return CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(rf.$2, style: const TextStyle(fontSize: 13)),
              value: checked,
              activeColor: const Color(0xFFDC2626),
              onChanged: (v) => setState(() {
                if (v == true) {
                  _redFlagsChecked.add(rf.$1);
                } else {
                  _redFlagsChecked.remove(rf.$1);
                }
              }),
            );
          }),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: urgencyColor.withOpacity(0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: urgencyColor.withOpacity(0.45)),
            ),
            child: Text(
              urgencyTitle,
              style: TextStyle(fontWeight: FontWeight.w800, color: urgencyColor, fontSize: 13.5),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text(
                AppStrings.t('شدة العرض (1–10): $_symptomSeverity', 'Severity (1–10): $_symptomSeverity'),
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
              ),
              Expanded(
                child: Slider(
                  value: _symptomSeverity.toDouble(),
                  min: 1,
                  max: 10,
                  divisions: 9,
                  label: '$_symptomSeverity',
                  onChanged: (v) => setState(() => _symptomSeverity = v.round()),
                ),
              ),
            ],
          ),
          if (_symptomCtrl.text.trim().isNotEmpty) ...[
            Builder(builder: (_) {
              final outcome = SymptomAssessmentService.assess(
                SymptomIntakeRecord(
                  primarySymptom: _symptomCtrl.text.trim(),
                  location: _symptomLocationCtrl.text.trim().isEmpty ? null : _symptomLocationCtrl.text.trim(),
                  duration: selectedDurationLabel,
                  severity1To10: _symptomSeverity,
                  aggravatingFactors: _symptomFactorsCtrl.text.trim().isEmpty
                      ? const []
                      : [_symptomFactorsCtrl.text.trim()],
                  relevantHistory: LongitudinalHealthRecordService.instance.buildAuthorizedChatContext(
                    userConsented: true,
                    inEnglish: !AppStrings.isAr,
                    maxItems: 3,
                  ),
                  associatedSymptoms: redFlagEntries
                      .where((rf) => _redFlagsChecked.contains(rf.$1))
                      .map((rf) => rf.$2)
                      .toList(),
                ),
                profile: appController.healthProfile,
              );
              final qs = AppStrings.isAr ? outcome.clarifyingQuestionsAr : outcome.clarifyingQuestionsEn;
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF0284C7).withOpacity(0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppStrings.isAr ? outcome.triage.actionGuidanceAr : outcome.triage.actionGuidanceEn,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                    ),
                    if (qs.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      for (final q in qs)
                        Text('• $q', style: const TextStyle(fontSize: 11.5)),
                    ],
                  ],
                ),
              );
            }),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () {
                final sym = _symptomCtrl.text.trim();
                if (sym.isEmpty) return;
                final checkedLabels = redFlagEntries
                    .where((rf) => _redFlagsChecked.contains(rf.$1))
                    .map((rf) => rf.$2)
                    .toList();
                final prompt = AppStrings.isAr
                    ? 'أعاني من $sym منذ $selectedDurationLabel${hasEmergency ? ' مع وجود: ${checkedLabels.join("، ")}' : ''}. ما الأسباب المحتملة وماذا أفعل؟'
                    : 'I have $sym for $selectedDurationLabel${hasEmergency ? ' with warning signs: ${checkedLabels.join(", ")}' : ''}. What are possible causes and next steps?';
                widget.onAskAi?.call(prompt);
              },
              icon: const Icon(Icons.auto_awesome_rounded),
              label: Text(AppStrings.t('اسأل MEDIQ AI عن حالتي', 'Ask MEDIQ AI About This')),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0284C7),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==================== 1. Drug Interaction Checker ====================
  Widget _buildDrugInteractions(bool isDark) {
    return _card(
      isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppStrings.t('فاحص التداخلات الدوائية المحلي', 'Offline Drug Interaction Checker'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 4),
          Text(
            AppStrings.t(
              'أدخل اسم دواءين بالعربية أو الإنجليزية لفحص التداخلات السريرية فوراً.',
              'Enter two medications (generic or brand) to check clinical interactions offline.',
            ),
            style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _drug1Ctrl,
            decoration: InputDecoration(
              labelText: AppStrings.t('الدواء الأول', 'First Medication'),
              hintText: AppStrings.t('مثال: Aspirin / أسبرين / Plavix', 'e.g., Aspirin, Plavix, Cipro'),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _drug2Ctrl,
            decoration: InputDecoration(
              labelText: AppStrings.t('الدواء الثاني', 'Second Medication'),
              hintText: AppStrings.t('مثال: Ibuprofen / بروفين / Omeprazole', 'e.g., Ibuprofen, Omeprazole, Iron'),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () {
                setState(() {
                  _interactionResults = DrugInteractionService.checkPair(
                    _drug1Ctrl.text,
                    _drug2Ctrl.text,
                  );
                  _drugIntelReport = DrugSafetyIntelligenceService.evaluateRegimen(
                    drugNames: [
                      if (_drug1Ctrl.text.trim().isNotEmpty) _drug1Ctrl.text.trim(),
                      if (_drug2Ctrl.text.trim().isNotEmpty) _drug2Ctrl.text.trim(),
                    ],
                    profile: appController.healthProfile,
                    inEnglish: !AppStrings.isAr,
                  );
                });
              },
              icon: const Icon(Icons.search_rounded),
              label: Text(AppStrings.t('فحص التداخل الآن', 'Check Interaction')),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0284C7),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
          ),
          if (_interactionResults != null) ...[
            const SizedBox(height: 14),
            if (_interactionResults!.isEmpty)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  AppStrings.t(
                    '✅ لم يتم رصد تداخل خطير مسجل بين هذين الدواءين في القاعدة المحلية (تأكد دائماً من الصيدلي أو الطبيب).',
                    '✅ No major recorded interaction found locally between these two drugs (always confirm with a pharmacist).',
                  ),
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF059669)),
                ),
              )
            else
              ..._interactionResults!.map((m) {
                final isHigh = m.severity == 'high';
                final col = isHigh ? const Color(0xFFDC2626) : const Color(0xFFD97706);
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: col.withOpacity(0.10),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: col.withOpacity(0.45)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${isHigh ? '🚨' : '⚠️'} ${m.drugA} + ${m.drugB}',
                        style: TextStyle(fontWeight: FontWeight.w900, color: col, fontSize: 14),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        AppStrings.isAr ? m.summaryAr : m.summaryEn,
                        style: const TextStyle(fontSize: 13, height: 1.45),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${AppStrings.t('الإجراء الموصى به:', 'Recommended Action:')} ${AppStrings.isAr ? m.actionAr : m.actionEn}',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: col),
                      ),
                    ],
                  ),
                );
              }),
          ],
          if (_drugIntelReport != null) ...[
            const SizedBox(height: 12),
            for (final dup in [
              ..._drugIntelReport!.activeIngredientDuplicates,
              ..._drugIntelReport!.therapeuticClassDuplicates,
              ..._drugIntelReport!.patientSpecificCautions,
            ])
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFDC2626).withOpacity(0.10),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFDC2626).withOpacity(0.4)),
                ),
                child: Text('⚠️ $dup', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            for (final mono in _drugIntelReport!.matchedDrugs)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF0284C7).withOpacity(0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '💊 ${mono.activeIngredient} (${mono.therapeuticClass})',
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${AppStrings.t('التركيز والشكل:', 'Strength & Form:')} ${mono.strength} • ${mono.dosageForm} (${mono.routeOfAdministration})',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    Text(
                      '${AppStrings.t('الاستخدام والجرعة المعتمدة:', 'Approved Usage & Dosing:')} ${mono.approvedUsageAndDosingAr}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    Text(
                      '${AppStrings.t('موانع الاستعمال:', 'Contraindications:')} ${mono.contraindicationsAr}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    Text(
                      '${AppStrings.t('الحمل والرضاعة:', 'Pregnancy/Lactation:')} ${mono.pregnancyLactationCautionAr}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    Text(
                      '${AppStrings.t('الكلى والكبد:', 'Renal/Hepatic:')} ${mono.renalHepaticCautionAr}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    Text(
                      '${AppStrings.t('المصدر:', 'Source:')} ${mono.sourceName} (${mono.reviewedAt})',
                      style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  // ==================== 2. Quick First-Aid Emergency Cards ====================
  Widget _buildFirstAidCards(bool isDark) {
    final guides = [
      (
        Icons.air_rounded,
        const Color(0xFFDC2626),
        AppStrings.t('الاختناق / الغصة', 'Choking (Heimlich)'),
        AppStrings.isAr
            ? ['1. شجّع المصاب على السعال إذا كان قادراً.', '2. أعطِ 5 ضربات حازمة بين لوحي الكتف.', '3. نفّذ 5 ضغطات بطنية فوق السرة للداخل والأعلى.', '4. إذا فقد الوعي ابدأ الإنعاش القلبي الرئوي (CPR) فوراً.']
            : ['1. Encourage coughing if conscious.', '2. Give 5 firm back blows between shoulder blades.', '3. Give 5 inward-upward abdominal thrusts.', '4. If unconscious, start CPR immediately.'],
      ),
      (
        Icons.local_fire_department_rounded,
        const Color(0xFFEA580C),
        AppStrings.t('الحروق', 'Burns First Aid'),
        AppStrings.isAr
            ? ['1. برّد الحرق تحت ماء جارٍ فاتر لمدة 20 دقيقة.', '2. انزع الخواتم والساعات برفق قبل التورم.', '3. غطِّ الحرق بشاش معقم غير لاصق.', '4. ممنوع وضع معجون أسنان أو ثلج أو زيت أو فتح الفقاعات.']
            : ['1. Cool under running lukewarm water for 20 minutes.', '2. Gently remove rings/watches before swelling.', '3. Cover loosely with sterile non-stick gauze.', '4. Never apply toothpaste, ice, oil, or pop blisters.'],
      ),
      (
        Icons.water_drop_rounded,
        const Color(0xFFE11D48),
        AppStrings.t('النزيف والجروح', 'Severe Bleeding'),
        AppStrings.isAr
            ? ['1. اضغط مباشرة بقوة وثبات بشاش نظيف لمدة 10–15 دقيقة.', '2. إذا تشبع الشاش أضف طبقة فوقه دون نزعه.', '3. لا تسحب أي جسم مغروز داخل الجرح.', '4. اطلب الطوارئ فوراً إذا لم يتوقف النزيف.']
            : ['1. Apply firm direct pressure with clean gauze for 10–15 min.', '2. Add layers on top if soaked; do not lift.', '3. Never pull out embedded objects.', '4. Seek emergency care immediately.'],
      ),
      (
        Icons.bloodtype_rounded,
        const Color(0xFF0284C7),
        AppStrings.t('هبوط السكر (<70)', 'Low Blood Sugar'),
        AppStrings.isAr
            ? ['1. إذا كان واعياً: أعطِه 15غ سكر سريع (نصف كوب عصير أو 3 تمرات).', '2. انتظر 15 دقيقة ثم أعد قياس السكر.', '3. إذا كان فاقداً للوعي: لا تضع شيئاً بفمه واطلب الإسعاف فوراً.']
            : ['1. If awake: give 15g fast sugar (half cup juice or 3 dates).', '2. Wait 15 minutes and recheck blood sugar.', '3. If unconscious: give nothing by mouth and call ER.'],
      ),
      (
        Icons.accessibility_new_rounded,
        const Color(0xFF7C3AED),
        AppStrings.t('الإغماء والتشنجات', 'Fainting & Seizures'),
        AppStrings.isAr
            ? ['1. للإغماء: مدّد المصاب وارفع ساقيه 30 سم وفك الملابس الضيقة.', '2. للتشنجات: أبعد الأجسام الحادة، ضعه على جانبه، ولا تضع شيئاً في فمه.', '3. اطلب الطوارئ إذا استمرت النوبة أكثر من 5 دقائق.']
            : ['1. Fainting: lay flat, elevate legs 30cm, loosen collar.', '2. Seizure: clear area, roll onto side, never put anything in mouth.', '3. Call ER if seizure lasts >5 minutes.'],
      ),
    ];

    return Column(
      children: guides.map((g) {
        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF111C30) : Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: g.$2.withOpacity(0.32)),
          ),
          child: ExpansionTile(
            shape: const Border(),
            leading: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: g.$2.withOpacity(0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(g.$1, color: g.$2, size: 20),
            ),
            title: Text(g.$3, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5)),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            children: g.$4
                .map(
                  (step) => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(step, style: const TextStyle(fontSize: 13, height: 1.45)),
                    ),
                  ),
                )
                .toList(),
          ),
        );
      }).toList(),
    );
  }

  // ==================== 3. Pediatric Weight-Based Reference ====================
  Widget _buildPediatricCalc(bool isDark) {
    final weight = double.tryParse(
          _childWeightCtrl.text.trim().replaceAll(',', '.').replaceAll('،', '.'),
        ) ??
        0;
    final isPara = _pedsDrug == 'paracetamol';
    // Paracetamol: 10-15 mg/kg/dose q4-6h (cap at 1000 mg/dose; syrup 120mg/5ml => 24mg/ml)
    // Ibuprofen (>=6 months ONLY): 5-10 mg/kg/dose q6-8h (cap at 400 mg/dose; syrup 100mg/5ml => 20mg/ml)
    final double maxSingleCap = isPara ? 1000.0 : 400.0;
    final double minMg = (isPara ? weight * 10 : weight * 5).clamp(0.0, maxSingleCap);
    final double maxMg = (isPara ? weight * 15 : weight * 10).clamp(0.0, maxSingleCap);
    final double minMl = isPara ? minMg / 24 : minMg / 20;
    final double maxMl = isPara ? maxMg / 24 : maxMg / 20;

    return _card(
      isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppStrings.t('حاسبة جرعات خافض الحرارة للأطفال (مرجعية)', 'Pediatric Fever Dose Reference'),
            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: Text(AppStrings.t('باراسيتامول (120mg/5ml)', 'Paracetamol (120mg/5ml)')),
                selected: isPara,
                onSelected: (_) => setState(() => _pedsDrug = 'paracetamol'),
              ),
              ChoiceChip(
                label: Text(AppStrings.t('إيبوبروفين (>6 أشهر)', 'Ibuprofen (>6 mo)')),
                selected: !isPara,
                onSelected: (_) => setState(() => _pedsDrug = 'ibuprofen'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SwitchListTile.adaptive(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(
              AppStrings.t('عمر الطفل أقل من 6 أشهر', 'Child is under 6 months old'),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            value: _childUnder6Months,
            onChanged: (v) => setState(() => _childUnder6Months = v),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _childWeightCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: AppStrings.t('وزن الطفل بالكيلوجرام (kg)', 'Child Weight (kg)'),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 14),
          if (!isPara && _childUnder6Months)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFDC2626).withOpacity(0.12),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFDC2626).withOpacity(0.45)),
              ),
              child: Text(
                AppStrings.t(
                  '🚨 يُمنع إعطاء الإيبوبروفين للرضّع أقل من 6 أشهر. يُرجى استشارة طبيب الأطفال فوراً.',
                  '🚨 Ibuprofen is contraindicated in infants under 6 months. Consult a pediatrician immediately.',
                ),
                style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFFDC2626), fontSize: 13),
              ),
            )
          else if (weight <= 2 || weight > 60)
            Text(
              AppStrings.t(
                'أدخل وزناً صالحاً بين 2.1 و 60 كجم.',
                'Enter a valid child weight between 2.1 and 60 kg.',
              ),
              style: const TextStyle(fontSize: 12.5, color: Color(0xFFD97706), fontWeight: FontWeight.w600),
            )
          else
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF0284C7).withOpacity(0.10),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppStrings.t(
                      'النطاق المرجعي للجرعة الواحدة: ${minMg.toStringAsFixed(0)} – ${maxMg.toStringAsFixed(0)} ملغ',
                      'Reference Single Dose: ${minMg.toStringAsFixed(0)} – ${maxMg.toStringAsFixed(0)} mg',
                    ),
                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: Color(0xFF0284C7)),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    AppStrings.t(
                      'ما يعادل تقريباً: ${minMl.toStringAsFixed(1)} – ${maxMl.toStringAsFixed(1)} مل من الشراب القياسي ${isPara ? 'كل 6 ساعات (بحد أقصى 4 جرعات/يوم)' : 'كل 6–8 ساعات بعد الأكل'}.',
                      'Approx. ${minMl.toStringAsFixed(1)} – ${maxMl.toStringAsFixed(1)} mL of standard syrup ${isPara ? 'every 6h (max 4/day)' : 'every 6–8h with food'}.',
                    ),
                    style: const TextStyle(fontSize: 13, height: 1.45),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    AppStrings.t(
                      '⚠️ أداة تثقيفية مرجعية: تحقق دائماً من تركيز الشراب على العبوة واستشر طبيب الأطفال أو الصيدلي.',
                      '⚠️ Educational reference only: always verify bottle concentration and confirm with a pediatrician.',
                    ),
                    style: const TextStyle(fontSize: 11.5, color: Color(0xFFD97706), fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // ==================== 4. Daily Meds Checklist ====================
  Widget _buildDailyMeds(bool isDark) {
    final timingEntries = [
      ('before_meal', AppStrings.t('قبل الأكل', 'Before meal')),
      ('after_meal', AppStrings.t('بعد الأكل', 'After meal')),
      ('bedtime', AppStrings.t('قبل النوم', 'Bedtime')),
    ];
    final activeTimingLabel = timingEntries
        .firstWhere((e) => e.$1 == _newMedTimingKey, orElse: () => timingEntries[1])
        .$2;
    return _card(
      isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppStrings.t('متتبع الالتزام بالأدوية اليومية', 'Daily Medication Checklist'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _newMedCtrl,
                  decoration: InputDecoration(
                    hintText: AppStrings.t('أضف دواءً يومياً...', 'Add daily medication...'),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: () {
                  final name = _newMedCtrl.text.trim();
                  if (name.isEmpty) return;
                  setState(() {
                    appController.addMed(name, activeTimingLabel);
                    _newMedCtrl.clear();
                  });
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0284C7),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: Text(AppStrings.t('إضافة', 'Add')),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            children: timingEntries
                .map((tm) => ChoiceChip(
                      label: Text(tm.$2, style: const TextStyle(fontSize: 11.5)),
                      selected: _newMedTimingKey == tm.$1,
                      onSelected: (_) => setState(() => _newMedTimingKey = tm.$1),
                    ))
                .toList(),
          ),
          const SizedBox(height: 12),
          ...appController.medsList.asMap().entries.map((e) {
            final idx = e.key;
            final m = e.value;
            final done = m['status'] == true;
            return CheckboxListTile(
              value: done,
              activeColor: const Color(0xFF10B981),
              contentPadding: EdgeInsets.zero,
              title: Text(
                m['name'].toString(),
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  decoration: done ? TextDecoration.lineThrough : null,
                ),
              ),
              subtitle: Text(m['time'].toString(), style: const TextStyle(fontSize: 12)),
              onChanged: (_) => setState(() => appController.toggleMed(idx)),
            );
          }),
        ],
      ),
    );
  }

  Future<void> _showAddManualLabDialog() async {
    final presets = [
      ('Hemoglobin (Hb)', 'الهيموجلوبين', 'g/dL', 12.0, 17.5),
      ('Fasting Blood Sugar', 'السكر الصائم', 'mg/dL', 70.0, 100.0),
      ('HbA1c', 'السكر التراكمي', '%', 4.0, 5.6),
      ('Systolic BP', 'الضغط الانقباضي', 'mmHg', 90.0, 129.0),
      ('Total Cholesterol', 'الكوليسترول الكلي', 'mg/dL', 100.0, 200.0),
      ('Creatinine', 'الكرياتينين', 'mg/dL', 0.6, 1.3),
      ('TSH', 'هرمون الغدة الدرقية', 'mIU/L', 0.4, 4.5),
    ];
    int selectedIdx = 0;
    final valCtrl = TextEditingController();

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Text(
            AppStrings.t('إدخال قراءة فحص يدوياً', 'Add Lab Reading Manually'),
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<int>(
                value: selectedIdx,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: AppStrings.t('نوع الفحص', 'Test Type'),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  isDense: true,
                ),
                items: List.generate(presets.length, (i) {
                  final pr = presets[i];
                  return DropdownMenuItem(
                    value: i,
                    child: Text(
                      AppStrings.isAr ? '${pr.$2} (${pr.$1})' : pr.$1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                }),
                onChanged: (v) {
                  if (v != null) setDlg(() => selectedIdx = v);
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: valCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: '${AppStrings.t("القيمة", "Value")} (${presets[selectedIdx].$3})',
                  hintText: '${presets[selectedIdx].$4} - ${presets[selectedIdx].$5}',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  isDense: true,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(AppStrings.t('إلغاء', 'Cancel')),
            ),
            ElevatedButton(
              onPressed: () async {
                final v = double.tryParse(valCtrl.text.trim().replaceAll(',', '.'));
                if (v == null || v <= 0) return;
                final pr = presets[selectedIdx];
                await LabTrendService.instance.addManualEntry(
                  nameEn: pr.$1,
                  nameAr: pr.$2,
                  value: v,
                  unit: pr.$3,
                  minNormal: pr.$4,
                  maxNormal: pr.$5,
                );
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  setState(() => _selectedLabChartTest = pr.$1);
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0284C7),
                foregroundColor: Colors.white,
              ),
              child: Text(AppStrings.t('حفظ القراءة', 'Save')),
            ),
          ],
        ),
      ),
    );
    valCtrl.dispose();
  }

  // ==================== 5. Lab Trends History, Chart & BMI ====================
  Widget _buildTrendsAndBmi(bool isDark) {
    final labHist = LabTrendService.instance.history;
    final distinctTests = LabTrendService.instance.distinctTestNames;
    final activeTest = (_selectedLabChartTest != null && distinctTests.contains(_selectedLabChartTest))
        ? _selectedLabChartTest
        : (distinctTests.isNotEmpty ? distinctTests.first : null);
    final chartSeries = activeTest != null
        ? LabTrendService.instance.seriesForTest(activeTest)
        : const <LabTrendEntry>[];

    return Column(
      children: [
        _card(
          isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      AppStrings.t('سجل ومتابعة الفحوصات المخبرية', 'Lab Results & Trend Chart'),
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _showAddManualLabDialog,
                    icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                    label: Text(AppStrings.t('إدخال يدوي', 'Add Manual')),
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFF0284C7),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (distinctTests.isNotEmpty) ...[
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: distinctTests.map((t) {
                      final sel = t == activeTest;
                      return Padding(
                        padding: const EdgeInsets.only(left: 6, right: 6, bottom: 8),
                        child: ChoiceChip(
                          label: Text(t, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                          selected: sel,
                          onSelected: (_) => setState(() => _selectedLabChartTest = t),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                if (chartSeries.isNotEmpty)
                  Container(
                    height: 145,
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF0B1120) : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: CustomPaint(
                      painter: _LabTrendChartPainter(
                        entries: chartSeries,
                        isDark: isDark,
                      ),
                    ),
                  ),
              ],
              if (labHist.isEmpty)
                Text(
                  AppStrings.t(
                    'اضغط «إدخال يدوي» لتسجيل قراءاتك (السكر، الهيموجلوبين، الضغط) أو صوّر أي فحص في المحادثة لمتابعة التغيّر بالرسم البياني.',
                    'Tap "Add Manual" to log readings (Sugar, Hb, BP) or scan lab photos in Chat to track trends over time.',
                  ),
                  style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                )
              else
                ...labHist.take(12).map((h) {
                  final col = h.status == 'normal'
                      ? const Color(0xFF10B981)
                      : const Color(0xFFEA580C);
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.biotech_rounded, color: col),
                    title: Text(
                      AppStrings.isAr ? '${h.nameAr} (${h.nameEn})' : h.nameEn,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                    subtitle: Text(h.date, style: const TextStyle(fontSize: 11)),
                    trailing: Text(
                      '${h.value} ${h.unit}',
                      style: TextStyle(fontWeight: FontWeight.w900, color: col),
                    ),
                  );
                }),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _card(
          isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                AppStrings.t('حاسبة مؤشر كتلة الجسم (BMI)', 'BMI Calculator'),
                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _weightCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: AppStrings.t('الوزن (kg)', 'Weight (kg)'),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _heightCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: AppStrings.t('الطول (cm)', 'Height (cm)'),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () {
                    final w = double.tryParse(_weightCtrl.text) ?? 0;
                    final h = double.tryParse(_heightCtrl.text) ?? 0;
                    if (w <= 0 || h <= 0) return;
                    final bmi = w / ((h / 100) * (h / 100));
                    final cat = bmi < 18.5
                        ? AppStrings.t('نحافة', 'Underweight')
                        : bmi < 25
                            ? AppStrings.t('وزن طبيعي ✅', 'Normal ✅')
                            : bmi < 30
                                ? AppStrings.t('زيادة وزن', 'Overweight')
                                : AppStrings.t('سمنة', 'Obese');
                    setState(() => _bmiResult = 'BMI = ${bmi.toStringAsFixed(1)} ($cat)');
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0284C7),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(AppStrings.t('احسب BMI', 'Calculate BMI')),
                ),
              ),
              if (_bmiResult.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  _bmiResult,
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 14.5,
                    color: Color(0xFF0284C7),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  // ==================== 6. Longitudinal Health Timeline (v4.0.0) ====================
  Widget _buildLongitudinalTimeline(bool isDark) {
    final allEntries = LongitudinalHealthRecordService.instance.timeline;
    final entries = _timelineFilterType == null
        ? allEntries
        : allEntries.where((e) => e.type == _timelineFilterType).toList();
    return Column(
      children: [
        _card(
          isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                AppStrings.t('السجل الطبي الزمني المتكامل', 'Longitudinal Health Timeline'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 6),
              Text(
                AppStrings.t(
                  'سجّل التشخيصات والأعراض والأدوية والتحاليل والزيارات والعمليات مع توثيق مصدر كل معلومة.',
                  'Track diagnoses, symptoms, medications, labs, visits & procedures with full provenance.',
                ),
                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: HealthRecordEntryType.values.map((t) {
                  return ChoiceChip(
                    label: Text(t.name, style: const TextStyle(fontSize: 11)),
                    selected: _timelineType == t,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() => _timelineType = t),
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _timelineTitleCtrl,
                decoration: InputDecoration(
                  labelText: AppStrings.t('عنوان الحدث الطبي', 'Event Title'),
                  hintText: AppStrings.t('مثال: تشخيص ارتفاع ضغط الدم / فحص HbA1c', 'e.g., Hypertension diagnosis / HbA1c lab'),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _timelineDetailsCtrl,
                decoration: InputDecoration(
                  labelText: AppStrings.t('التفاصيل والملاحظات', 'Details & Notes'),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () async {
                    final title = _timelineTitleCtrl.text.trim();
                    if (title.isEmpty) return;
                    LongitudinalHealthRecordService.instance.addEntry(
                      LongitudinalHealthEntry(
                        id: 'tl_${DateTime.now().millisecondsSinceEpoch}',
                        type: _timelineType,
                        origin: HealthRecordOrigin.userEntered,
                        title: title,
                        details: _timelineDetailsCtrl.text.trim(),
                        occurredAt: DateTime.now(),
                      ),
                    );
                    await appController.persistLongitudinalHealthRecord();
                    _timelineTitleCtrl.clear();
                    _timelineDetailsCtrl.clear();
                    if (mounted) setState(() {});
                  },
                  icon: const Icon(Icons.add_circle_outline_rounded),
                  label: Text(AppStrings.t('إضافة إلى السجل الزمني', 'Add to Health Timeline')),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0284C7),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              if (allEntries.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          final exported = const JsonEncoder.withIndent('  ')
                              .convert(LongitudinalHealthRecordService.instance.exportJson());
                          await Clipboard.setData(ClipboardData(text: exported));
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  AppStrings.t(
                                    'تم نسخ السجل الطبي الزمني (JSON) للحافظة ✓',
                                    'Health timeline JSON copied to clipboard ✓',
                                  ),
                                ),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.ios_share_rounded, size: 17),
                        label: Text(AppStrings.t('تصدير السجل (JSON)', 'Export Timeline (JSON)'), style: const TextStyle(fontSize: 12)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    ChoiceChip(
                      label: Text(AppStrings.t('الكل (${allEntries.length})', 'All (${allEntries.length})'), style: const TextStyle(fontSize: 10.5)),
                      selected: _timelineFilterType == null,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() => _timelineFilterType = null),
                    ),
                    for (final ft in HealthRecordEntryType.values)
                      ChoiceChip(
                        label: Text(ft.name, style: const TextStyle(fontSize: 10.5)),
                        selected: _timelineFilterType == ft,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setState(() => _timelineFilterType = ft),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (entries.isEmpty)
          _card(
            isDark,
            child: Text(
              AppStrings.t('لا توجد أحداث طبية مسجلة بعد في السجل الزمني.', 'No timeline entries recorded yet.'),
              style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
            ),
          )
        else
          ...entries.map((e) {
            final dStr = '${e.occurredAt.year}-${e.occurredAt.month.toString().padLeft(2, '0')}-${e.occurredAt.day.toString().padLeft(2, '0')}';
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _card(
                isDark,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(e.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                          const SizedBox(height: 4),
                          Text(
                            '${e.type.name} • $dStr • ${e.originLabelAr}',
                            style: const TextStyle(fontSize: 11, color: Color(0xFF0284C7), fontWeight: FontWeight.w600),
                          ),
                          if (e.details.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(e.details, style: const TextStyle(fontSize: 12)),
                          ],
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.edit_outlined, color: Color(0xFF0284C7), size: 20),
                      onPressed: () async {
                        final editTitle = TextEditingController(text: e.title);
                        final editDetails = TextEditingController(text: e.details);
                        final saved = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: Text(AppStrings.t('تعديل الحدث الطبي', 'Edit Timeline Entry')),
                            content: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TextField(
                                  controller: editTitle,
                                  decoration: InputDecoration(labelText: AppStrings.t('العنوان', 'Title')),
                                ),
                                const SizedBox(height: 8),
                                TextField(
                                  controller: editDetails,
                                  decoration: InputDecoration(labelText: AppStrings.t('التفاصيل', 'Details')),
                                ),
                              ],
                            ),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(AppStrings.t('إلغاء', 'Cancel'))),
                              ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: Text(AppStrings.t('حفظ', 'Save'))),
                            ],
                          ),
                        );
                        if (saved == true && editTitle.text.trim().isNotEmpty) {
                          LongitudinalHealthRecordService.instance.editEntry(
                            LongitudinalHealthEntry(
                              id: e.id,
                              type: e.type,
                              origin: e.origin,
                              title: editTitle.text.trim(),
                              details: editDetails.text.trim(),
                              occurredAt: e.occurredAt,
                              sourceLabel: e.sourceLabel,
                            ),
                          );
                          await appController.persistLongitudinalHealthRecord();
                          if (mounted) setState(() {});
                        }
                        editTitle.dispose();
                        editDetails.dispose();
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFDC2626), size: 20),
                      onPressed: () async {
                        LongitudinalHealthRecordService.instance.deleteEntry(e.id);
                        await appController.persistLongitudinalHealthRecord();
                        if (mounted) setState(() {});
                      },
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  // ==================== 7. Smart Lab Interpretation (v4.0.0) ====================
  Widget _buildSmartLabAnalyzer(bool isDark) {
    return _card(
      isDark,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppStrings.t('محلل التحاليل الطبية المتقدم', 'Advanced Lab Interpretation'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 6),
          Text(
            AppStrings.t(
              'أدخل نص التقرير أو القيم (مثل: HbA1c 7.4 % ، Glucose 165 mg/dL) لاكتشاف القيم غير المقروءة واقتراح أسئلة للطبيب.',
              'Paste lab values (e.g., HbA1c 7.4 %, Glucose 165 mg/dL) to check unreadable tokens and generate doctor questions.',
            ),
            style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _smartLabCtrl,
            maxLines: 3,
            decoration: InputDecoration(
              hintText: 'HbA1c 7.4 %\nHemoglobin 10.8 g/dL\nGlucose 165 mg/dL',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () {
                final prevEntries = LabTrendService.instance.history
                    .map((last) => StructuredLabEntry(
                          testName: last.nameEn,
                          value: last.value,
                          unit: last.unit,
                          status: last.status,
                          hasMissingUnitWarning: last.unit.trim().isEmpty,
                          reportDate: DateTime.tryParse(last.date) ?? DateTime.now(),
                          labName: 'Saved History',
                        ))
                    .toList();
                setState(() {
                  _smartLabResult = AdvancedLabInterpretationService.analyzeReport(
                    rawReportText: _smartLabCtrl.text,
                    previousEntries: prevEntries,
                  );
                });
              },
              icon: const Icon(Icons.science_outlined),
              label: Text(AppStrings.t('تحليل التقرير الآن', 'Analyze Lab Report')),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0284C7),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
          if (_smartLabResult != null) ...[
            const SizedBox(height: 12),
            if (_smartLabResult!.unreadableValues.isNotEmpty)
              Text(
                '⚠️ ${AppStrings.t('قيم غير مقروءة:', 'Unreadable OCR tokens:')} ${_smartLabResult!.unreadableValues.join(", ")}',
                style: const TextStyle(fontSize: 12, color: Color(0xFFD97706), fontWeight: FontWeight.w700),
              ),
            if (_smartLabResult!.report != null && _smartLabResult!.report!.entries.isNotEmpty) ...[
              const SizedBox(height: 6),
              for (final e in _smartLabResult!.report!.entries)
                Text(
                  '• ${e.testName}: ${e.value} ${e.unit} (${e.status})',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
            ],
            const SizedBox(height: 8),
            Text(
              AppStrings.t('أسئلة مقترحة لمناقشتها مع طبيبك:', 'Suggested questions for your doctor:'),
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            if (_smartLabResult!.historicalComparisons.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                AppStrings.t('مقارنة مع النتائج السابقة:', 'Comparison with Previous Results:'),
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
              ),
              for (final cmp in _smartLabResult!.historicalComparisons)
                Text(
                  '• ${AppStrings.isAr ? cmp.noteAr : cmp.noteEn}',
                  style: TextStyle(
                    fontSize: 12,
                    color: cmp.unitMismatchDetected ? const Color(0xFFDC2626) : null,
                  ),
                ),
            ],
            for (final q in (AppStrings.isAr
                ? _smartLabResult!.suggestedDoctorQuestionsAr
                : _smartLabResult!.suggestedDoctorQuestionsEn))
              Text('• $q', style: const TextStyle(fontSize: 12)),
            if (_smartLabResult!.report != null && _smartLabResult!.report!.entries.isNotEmpty) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: Text(AppStrings.t('تأكيد الحفظ في السجل الصحي', 'Confirm Save to Health Timeline')),
                        content: Text(
                          AppStrings.t(
                            'هل تؤكد صحة القيم المستخرجة وتوافق على إضافتها إلى سجلك الطبي الزمني كمعلومة مستخرجة من تقرير؟',
                            'Do you confirm these extracted lab values and consent to adding them to your longitudinal health timeline?',
                          ),
                        ),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(AppStrings.t('إلغاء', 'Cancel'))),
                          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: Text(AppStrings.t('تأكيد وحفظ', 'Confirm & Save'))),
                        ],
                      ),
                    );
                    if (ok != true) return;
                    for (final e in _smartLabResult!.report!.entries) {
                      LongitudinalHealthRecordService.instance.addEntry(
                        LongitudinalHealthEntry(
                          id: 'lab_${DateTime.now().millisecondsSinceEpoch}_${e.testName}',
                          type: HealthRecordEntryType.labResult,
                          origin: HealthRecordOrigin.extractedFromReport,
                          title: '${e.testName}: ${e.value} ${e.unit}',
                          details: 'Status: ${e.status}',
                          occurredAt: e.reportDate,
                          sourceLabel: e.labName.isNotEmpty ? e.labName : 'Lab Report OCR',
                        ),
                      );
                    }
                    await appController.persistLongitudinalHealthRecord();
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            AppStrings.t(
                              'تمت إضافة نتائج التحليل إلى السجل الزمني بعد تأكيدك ✓',
                              'Lab results added to health timeline after confirmation ✓',
                            ),
                          ),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.verified_outlined, size: 18),
                  label: Text(AppStrings.t('تأكيد وحفظ النتائج في السجل الزمني', 'Confirm & Save to Timeline')),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _card(bool isDark, {required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF111C30) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? Colors.white.withOpacity(0.07) : const Color(0xFFE2E8F0),
        ),
      ),
      child: child,
    );
  }
}


class _LabTrendChartPainter extends CustomPainter {
  final List<LabTrendEntry> entries;
  final bool isDark;

  _LabTrendChartPainter({required this.entries, required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    if (entries.isEmpty) return;

    final values = entries.map((e) => e.value).toList();
    double minV = values.reduce((a, b) => a < b ? a : b);
    double maxV = values.reduce((a, b) => a > b ? a : b);
    if ((maxV - minV).abs() < 0.001) {
      minV -= 1;
      maxV += 1;
    }

    const padLeft = 18.0;
    const padRight = 18.0;
    const padTop = 20.0;
    const padBottom = 22.0;
    final chartW = (size.width - padLeft - padRight).clamp(20.0, size.width);
    final chartH = (size.height - padTop - padBottom).clamp(20.0, size.height);

    final gridPaint = Paint()
      ..color = (isDark ? Colors.white12 : const Color(0xFFE2E8F0))
      ..strokeWidth = 1;

    canvas.drawLine(
      Offset(padLeft, padTop),
      Offset(padLeft + chartW, padTop),
      gridPaint,
    );
    canvas.drawLine(
      Offset(padLeft, padTop + chartH),
      Offset(padLeft + chartW, padTop + chartH),
      gridPaint,
    );

    final points = <Offset>[];
    for (int i = 0; i < entries.length; i++) {
      final dx = entries.length == 1
          ? padLeft + chartW / 2
          : padLeft + (chartW * i / (entries.length - 1));
      final norm = (entries[i].value - minV) / (maxV - minV);
      final dy = padTop + chartH - (norm * chartH);
      points.add(Offset(dx, dy));
    }

    if (points.length >= 2) {
      final linePaint = Paint()
        ..color = const Color(0xFF0284C7)
        ..strokeWidth = 2.6
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (int i = 1; i < points.length; i++) {
        path.lineTo(points[i].dx, points[i].dy);
      }
      canvas.drawPath(path, linePaint);
    }

    for (int i = 0; i < points.length; i++) {
      final e = entries[i];
      final dotColor = e.status == 'normal'
          ? const Color(0xFF10B981)
          : const Color(0xFFEA580C);
      canvas.drawCircle(points[i], 5.0, Paint()..color = dotColor);
      canvas.drawCircle(
        points[i],
        2.2,
        Paint()..color = isDark ? const Color(0xFF0B1120) : Colors.white,
      );

      final tp = TextPainter(
        text: TextSpan(
          text: e.value.toStringAsFixed(e.value % 1 == 0 ? 0 : 1),
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            color: isDark ? Colors.white70 : const Color(0xFF0F172A),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(points[i].dx - tp.width / 2, points[i].dy - 17));
    }
  }

  @override
  bool shouldRepaint(covariant _LabTrendChartPainter oldDelegate) =>
      oldDelegate.entries != entries || oldDelegate.isDark != isDark;
}
