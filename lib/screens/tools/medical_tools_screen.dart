import 'package:flutter/material.dart';
import '../../core/constants/app_keys.dart';
import '../../core/l10n/app_strings.dart';
import '../../controllers/app_controller.dart';
import '../../services/drug_interaction_service.dart';
import '../../services/lab_trend_service.dart';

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

  const MedicalToolsScreen({
    super.key,
    this.embedded = false,
    this.onOpenDrawer,
    this.onAskAi,
  });

  @override
  State<MedicalToolsScreen> createState() => _MedicalToolsScreenState();
}

class _MedicalToolsScreenState extends State<MedicalToolsScreen> {
  int _tab = 0;

  // 0. Symptom Triage state
  final TextEditingController _symptomCtrl = TextEditingController();
  String _duration = '1-3 أيام';
  final Set<String> _redFlagsChecked = {};

  // 1. Drug Interaction state
  final TextEditingController _drug1Ctrl = TextEditingController();
  final TextEditingController _drug2Ctrl = TextEditingController();
  List<DrugInteractionMatch>? _interactionResults;

  // 3. Pediatric Dose state
  final TextEditingController _childWeightCtrl = TextEditingController(text: '15');
  String _pedsDrug = 'paracetamol';

  // 4. Daily Meds Checklist
  final TextEditingController _newMedCtrl = TextEditingController();
  String _newMedTiming = 'بعد الأكل';

  // 5. BMI state
  final TextEditingController _weightCtrl = TextEditingController(text: '70');
  final TextEditingController _heightCtrl = TextEditingController(text: '175');
  String _bmiResult = '';

  @override
  void initState() {
    super.initState();
    LabTrendService.instance.load().then((_) {
      if (mounted) setState(() {});
    });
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
                _ => _buildTrendsAndBmi(isDark),
              },
            ),
          ),
        ],
      ),
    );
  }

  // ==================== 0. Interactive Symptom Triage ====================
  Widget _buildSymptomTriage(bool isDark) {
    final redFlagItems = AppStrings.isAr
        ? [
            'ألم أو ضغط في الصدر',
            'ضيق شديد في التنفس',
            'حمى مرتفعة ≥39°م لا تنخفض',
            'دوخة شديدة أو إغماء',
            'نزيف غير طبيعي أو قيء دموي',
          ]
        : [
            'Chest pain or pressure',
            'Severe shortness of breath',
            'High persistent fever ≥39°C',
            'Severe dizziness or fainting',
            'Abnormal bleeding or vomiting blood',
          ];

    final hasEmergency = _redFlagsChecked.isNotEmpty;
    final urgencyColor = hasEmergency
        ? const Color(0xFFDC2626)
        : (_duration.contains('أسبوع') || _duration.contains('Week'))
            ? const Color(0xFFD97706)
            : const Color(0xFF10B981);

    final urgencyTitle = hasEmergency
        ? AppStrings.t('🔴 طوارئ فورية — توجّه لأقرب مستشفى', '🔴 Emergency — Go to ER Immediately')
        : (_duration.contains('أسبوع') || _duration.contains('Week'))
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
            decoration: InputDecoration(
              labelText: AppStrings.t('ما هو العرض الرئيسي؟', 'Main Symptom'),
              hintText: AppStrings.t('مثال: صداع، سعال، ألم بطن...', 'e.g., headache, cough, abdominal pain...'),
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
            children: (AppStrings.isAr
                    ? ['اليوم', '1-3 أيام', 'أكثر من أسبوع']
                    : ['Today', '1-3 Days', 'Over a Week'])
                .map((d) => ChoiceChip(
                      label: Text(d, style: const TextStyle(fontSize: 12)),
                      selected: _duration == d,
                      onSelected: (_) => setState(() => _duration = d),
                    ))
                .toList(),
          ),
          const SizedBox(height: 12),
          Text(
            AppStrings.t('هل يوجد أي من هذه العلامات التحذيرية؟', 'Any of these warning signs?'),
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
          const SizedBox(height: 6),
          ...redFlagItems.map((rf) {
            final checked = _redFlagsChecked.contains(rf);
            return CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(rf, style: const TextStyle(fontSize: 13)),
              value: checked,
              activeColor: const Color(0xFFDC2626),
              onChanged: (v) => setState(() {
                if (v == true) {
                  _redFlagsChecked.add(rf);
                } else {
                  _redFlagsChecked.remove(rf);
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
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () {
                final sym = _symptomCtrl.text.trim();
                if (sym.isEmpty) return;
                final prompt = AppStrings.isAr
                    ? 'أعاني من $sym منذ $_duration${hasEmergency ? ' مع وجود: ${_redFlagsChecked.join("، ")}' : ''}. ما الأسباب المحتملة وماذا أفعل؟'
                    : 'I have $sym for $_duration${hasEmergency ? ' with warning signs: ${_redFlagsChecked.join(", ")}' : ''}. What are possible causes and next steps?';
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
    final weight = double.tryParse(_childWeightCtrl.text) ?? 0;
    final isPara = _pedsDrug == 'paracetamol';
    // Paracetamol: 10-15 mg/kg/dose q4-6h (syrup 120mg/5ml => 24mg/ml)
    // Ibuprofen (>6 months): 5-10 mg/kg/dose q6-8h (syrup 100mg/5ml => 20mg/ml)
    final minMg = isPara ? weight * 10 : weight * 5;
    final maxMg = isPara ? weight * 15 : weight * 10;
    final minMl = isPara ? minMg / 24 : minMg / 20;
    final maxMl = isPara ? maxMg / 24 : maxMg / 20;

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
          const SizedBox(height: 12),
          TextField(
            controller: _childWeightCtrl,
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: AppStrings.t('وزن الطفل بالكيلوجرام (kg)', 'Child Weight (kg)'),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 14),
          if (weight > 2 && weight <= 60)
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
                    appController.medsList.insert(0, {
                      'name': name,
                      'time': _newMedTiming,
                      'status': false,
                    });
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
            children: (AppStrings.isAr
                    ? ['قبل الأكل', 'بعد الأكل', 'قبل النوم']
                    : ['Before meal', 'After meal', 'Bedtime'])
                .map((tm) => ChoiceChip(
                      label: Text(tm, style: const TextStyle(fontSize: 11.5)),
                      selected: _newMedTiming == tm,
                      onSelected: (_) => setState(() => _newMedTiming = tm),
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

  // ==================== 5. Lab Trends History & BMI ====================
  Widget _buildTrendsAndBmi(bool isDark) {
    final labHist = LabTrendService.instance.history;
    return Column(
      children: [
        _card(
          isDark,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                AppStrings.t('سجل مقارنة الفحوصات المصوّرة', 'Scanned Lab Trend History'),
                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 8),
              if (labHist.isEmpty)
                Text(
                  AppStrings.t(
                    'عند تصوير أي فحص مخبري في المحادثة سيتم حفظ نتائجه هنا تلقائياً لمقارنتها مستقبلاً.',
                    'Scanned lab reports from Chat are automatically saved here to track trends over time.',
                  ),
                  style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                )
              else
                ...labHist.take(10).map((h) {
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
