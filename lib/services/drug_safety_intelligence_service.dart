import '../core/utils/arabic_normalizer.dart';
import 'drug_interaction_service.dart';
import 'health_profile_service.dart';

class RichDrugMonograph {
  final String activeIngredient;
  final List<String> tradeNames;
  final String therapeuticClass;
  final String strength;
  final String dosageForm;
  final String routeOfAdministration;
  final String approvedUsageAndDosingAr;
  final String contraindicationsAr;
  final String pregnancyLactationCautionAr;
  final String pediatricCautionAr;
  final String renalHepaticCautionAr;
  final String sourceName;
  final String reviewedAt;

  const RichDrugMonograph({
    required this.activeIngredient,
    required this.tradeNames,
    required this.therapeuticClass,
    required this.strength,
    required this.dosageForm,
    required this.routeOfAdministration,
    this.approvedUsageAndDosingAr = 'تُحدد الجرعة الدقيقة ومدة الاستخدام وفق وصفة الطبيب أو الصيدلي وحسب العمر والوزن.',
    required this.contraindicationsAr,
    required this.pregnancyLactationCautionAr,
    required this.pediatricCautionAr,
    required this.renalHepaticCautionAr,
    required this.sourceName,
    required this.reviewedAt,
  });
}

class DrugSafetyIntelligenceReport {
  final List<RichDrugMonograph> matchedDrugs;
  final List<String> activeIngredientDuplicates;
  final List<String> therapeuticClassDuplicates;
  final List<String> interactionAlerts;
  final List<String> patientSpecificCautions;
  final String sourceSummary;

  const DrugSafetyIntelligenceReport({
    this.matchedDrugs = const [],
    this.activeIngredientDuplicates = const [],
    this.therapeuticClassDuplicates = const [],
    this.interactionAlerts = const [],
    this.patientSpecificCautions = const [],
    this.sourceSummary = 'WHO EML 2024 / MoPHP Yemen 2023 • مراجعة 2026.3',
  });

  bool get hasCriticalWarning =>
      activeIngredientDuplicates.isNotEmpty ||
      therapeuticClassDuplicates.isNotEmpty ||
      interactionAlerts.isNotEmpty ||
      patientSpecificCautions.isNotEmpty;
}

/// خدمة التحقق المتقدم من سلامة الأدوية (DrugSafetyIntelligenceService — MEDIQ AI v3.3.0 / v4.0.0)
/// توفر بيانات صيدلانية منظمة (التركيز، الشكل الصيدلاني، طريق الاستخدام، موانع الاستعمال، الفئة العلاجية،
/// احتياطات الحمل والرضاعة والأطفال والكلى والكبد) وتكشف التكرار العلاجي وتكرار المادة الفعالة.
class DrugSafetyIntelligenceService {
  DrugSafetyIntelligenceService._();

  static const List<RichDrugMonograph> monographs = [
    RichDrugMonograph(
      activeIngredient: 'Paracetamol',
      tradeNames: ['Panadol', 'Fevadol', 'Adol', 'بنادول', 'فيفادول', 'أدول'],
      therapeuticClass: 'Analgesic / Antipyretic',
      strength: '500 mg / 1000 mg',
      dosageForm: 'أقراص / شراب / تحاميل',
      routeOfAdministration: 'فموي / شرجي',
      contraindicationsAr: 'فرط الحساسية للمادة الفعالة أو الفشل الكبدي الحاد.',
      pregnancyLactationCautionAr: 'يُعد عموماً الخيار المسكن الأول عند الحاجة بأقل جرعة فعالة وتحت إشراف الطبيب.',
      pediatricCautionAr: 'تُحسب الجرعة للأطفال بدقة حسب الوزن (ملغ/كجم) عبر الطبيب أو الصيدلي.',
      renalHepaticCautionAr: 'يُستخدم بحذر وتخفيض الحد اليومي لدى مرضى الكبد.',
      sourceName: 'WHO EML 2024',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Diclofenac',
      tradeNames: ['Voltaren', 'Cataflam', 'Olfen', 'فولتارين', 'كتافلام', 'أولفين'],
      therapeuticClass: 'NSAID',
      strength: '25 mg / 50 mg / 75 mg',
      dosageForm: 'أقراص / تحاميل / جل موضعي',
      routeOfAdministration: 'فموي / موضعي',
      contraindicationsAr: 'قرحة المعدة النشطة، النزيف الهضمي، القصور الكلوي الشديد، حساسية NSAIDs.',
      pregnancyLactationCautionAr: 'يُمنع في الثلث الثالث من الحمل ويُتجنب أثناء الحمل إلا بضرورة طبية.',
      pediatricCautionAr: 'يتطلب وصفة طبيب أطفال ولا يُستخدم عشوائياً للأطفال.',
      renalHepaticCautionAr: 'قد يفاقم قصور الكلى ويرفع ضغط الدم؛ حذر شديد لمرضى الكلى والقلب.',
      sourceName: 'WHO EML 2024 / MoPHP Yemen',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Ibuprofen',
      tradeNames: ['Brufen', 'Advil', 'Nurofen', 'بروفين', 'أدفيل'],
      therapeuticClass: 'NSAID',
      strength: '200 mg / 400 mg / 600 mg',
      dosageForm: 'أقراص / معلق فموي',
      routeOfAdministration: 'فموي (بعد الطعام)',
      contraindicationsAr: 'قرحة معدية نشطة، قصور كلوي حاد، حساسية الأسبرين/المسكنات.',
      pregnancyLactationCautionAr: 'يُمنع في الثلث الثالث من الحمل؛ يُراجع الطبيب أثناء الحمل.',
      pediatricCautionAr: 'لا يُعطى للرضع أقل من 6 أشهر؛ الجرعة للأطفال حسب الوزن وبإشراف طبي.',
      renalHepaticCautionAr: 'يُتجنب في القصور الكلوي أو الجفاف الشديد.',
      sourceName: 'WHO EML 2024',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Amoxicillin',
      tradeNames: ['Augmentin', 'Klavox', 'Amoxil', 'أوجمنتين', 'كلافوكس', 'أموكسيل'],
      therapeuticClass: 'Penicillin Antibiotic',
      strength: '500 mg / 875 mg + 125 mg Clavulanate',
      dosageForm: 'أقراص / معلق فموي',
      routeOfAdministration: 'فموي',
      contraindicationsAr: 'حساسية البنسلين أو السيفالوسبورين الشديدة.',
      pregnancyLactationCautionAr: 'يُستخدم عند وجود استطباب بكتيري مؤكد وبوصفة الطبيب.',
      pediatricCautionAr: 'معلق فموي بجرعة محسوبة حسب الوزن وبوصفة طبية فقط.',
      renalHepaticCautionAr: 'قد يتطلب تعديل الفاصل الزمني للجرعة في القصور الكلوي الشديد.',
      sourceName: 'WHO EML 2024 / MoPHP Yemen',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Metformin',
      tradeNames: ['Glucophage', 'Cidophage', 'جلوكوفاج', 'سيدوفاج'],
      therapeuticClass: 'Biguanide Antidiabetic',
      strength: '500 mg / 850 mg / 1000 mg',
      dosageForm: 'أقراص فورية / ممتدة المفعول',
      routeOfAdministration: 'فموي (مع الوجبة)',
      contraindicationsAr: 'القصور الكلوي الشديد (eGFR < 30)، الحماض اللاكتيكي.',
      pregnancyLactationCautionAr: 'يُستخدم في سكري الحمل تحت إشراف مباشر من الطبيب المختص.',
      pediatricCautionAr: 'يُحدد استخدامه للأطفال فوق 10 سنوات عبر طبيب غدد صماء فقط.',
      renalHepaticCautionAr: 'تجب مراقبة وظائف الكلى دورياً وإيقافه مؤقتاً قبل بعض فحوصات الصبغة حسب توجيه الطبيب.',
      sourceName: 'WHO PHC Guidelines',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Aspirin',
      tradeNames: ['Aspocid', 'Jusprin', 'Baby Aspirin', 'أسبرين', 'أسبوسيد', 'جوسبرين'],
      therapeuticClass: 'NSAID / Antiplatelet',
      strength: '75 mg / 81 mg / 100 mg / 300 mg',
      dosageForm: 'أقراص / أقراص مغلّفة معوياً',
      routeOfAdministration: 'فموي (بعد الطعام)',
      contraindicationsAr: 'قرحة معدية نشطة، نزيف، حساسية الساليسيلات، الأطفال تحت 16 سنة (خطر متلازمة راي).',
      pregnancyLactationCautionAr: 'الجرعة الوقائية المنخفضة تُحدد عبر الطبيبة فقط؛ يُمنع بجرعات عالية في الحمل.',
      pediatricCautionAr: 'يُمنع للأطفال والمراهقين لعلاج الحمى الفيروسية بسبب متلازمة راي.',
      renalHepaticCautionAr: 'حذر في القصور الكلوي أو الكبدي الشديد.',
      sourceName: 'WHO EML 2024',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Naproxen',
      tradeNames: ['Naprosyn', 'Proxen', 'نابروكسين', 'بروكسين'],
      therapeuticClass: 'NSAID',
      strength: '250 mg / 500 mg',
      dosageForm: 'أقراص',
      routeOfAdministration: 'فموي (بعد الأكل)',
      contraindicationsAr: 'قرحة معدية، نزيف هضمي، قصور كلوي أو قلبي شديد.',
      pregnancyLactationCautionAr: 'يُمنع في الثلث الثالث من الحمل ويُتجنب دون إشراف طبي.',
      pediatricCautionAr: 'بوصفة طبيب أطفال فقط في استطبابات محددة.',
      renalHepaticCautionAr: 'يُتجنب في القصور الكلوي أو الكبدي.',
      sourceName: 'WHO EML 2024',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Azithromycin',
      tradeNames: ['Zithromax', 'Azimax', 'Zomax', 'أزيثرومايسين', 'زيثروماكس', 'أزيماكس'],
      therapeuticClass: 'Macrolide Antibiotic',
      strength: '250 mg / 500 mg / 200 mg/5mL',
      dosageForm: 'أقراص / كبسولات / معلق فموي',
      routeOfAdministration: 'فموي',
      contraindicationsAr: 'حساسية الماكروليدات أو تاريخ يرقان ركودي سابق مرتبط بالدواء.',
      pregnancyLactationCautionAr: 'يُستخدم عند الاستطباب الطبي الواضح وبوصفة طبيب.',
      pediatricCautionAr: 'معلق فموي يُحسب بدقة حسب الوزن وبوصفة طبية.',
      renalHepaticCautionAr: 'يُستخدم بحذر في أمراض الكبد المزمنة واضطراب نظم القلب (إطالة QT).',
      sourceName: 'WHO EML 2024',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Ciprofloxacin',
      tradeNames: ['Cipro', 'Ciproxin', 'Ciprobay', 'سيبروفلوكساسين', 'سيبرو'],
      therapeuticClass: 'Fluoroquinolone Antibiotic',
      strength: '250 mg / 500 mg / 750 mg',
      dosageForm: 'أقراص',
      routeOfAdministration: 'فموي (بفاصل عن الحليب والحديد والكالسيوم)',
      contraindicationsAr: 'الحمل، الرضاعة، حساسية الكينولونات، تاريخ تمزق الأوتار.',
      pregnancyLactationCautionAr: 'يُتجنب أثناء الحمل والرضاعة إلا لضرورة قصوى يحددها الطبيب.',
      pediatricCautionAr: 'لا يُستخدم روتينياً للأطفال بسبب تأثيره المحتمل على الغضاريف.',
      renalHepaticCautionAr: 'يتطلب تعديل الجرعة في القصور الكلوي المتوسط والشديد.',
      sourceName: 'WHO EML 2024',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Metronidazole',
      tradeNames: ['Flagyl', 'Amrizole', 'فلاجيل', 'ميترونيدازول', 'أمريزول'],
      therapeuticClass: 'Nitroimidazole Antimicrobial',
      strength: '250 mg / 500 mg / 125 mg/5mL',
      dosageForm: 'أقراص / معلق فموي',
      routeOfAdministration: 'فموي (بعد الطعام)',
      contraindicationsAr: 'حساسية الدواء؛ يمنع تناول الكحول أثناء العلاج وبعده بـ 48 ساعة.',
      pregnancyLactationCautionAr: 'يُتجنب في الثلث الأول من الحمل ويُستخدم بإشراف الطبيب فقط.',
      pediatricCautionAr: 'الجرعة حسب الوزن وبوصفة طبية.',
      renalHepaticCautionAr: 'تخفيض الجرعة في القصور الكبدي الشديد.',
      sourceName: 'WHO EML 2024 / MoPHP Yemen',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Cefixime',
      tradeNames: ['Suprax', 'Winex', 'سيفيكسيم', 'سوبراكس'],
      therapeuticClass: 'Cephalosporin Antibiotic',
      strength: '200 mg / 400 mg / 100 mg/5mL',
      dosageForm: 'كبسولات / معلق فموي',
      routeOfAdministration: 'فموي',
      contraindicationsAr: 'حساسية السيفالوسبورينات أو حساسية البنسلين التآقية الشديدة.',
      pregnancyLactationCautionAr: 'يُستخدم عند الضرورة السريرية وبوصفة طبية.',
      pediatricCautionAr: 'معلق فموي حسب الوزن للأطفال فوق 6 أشهر وبوصفة طبيب.',
      renalHepaticCautionAr: 'تعديل الجرعة عند انخفاض وظائف الكلى (CrCl < 60).',
      sourceName: 'WHO EML 2024',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Amlodipine',
      tradeNames: ['Norvasc', 'Amlor', 'أملوديبين', 'نورفاسك'],
      therapeuticClass: 'Calcium Channel Blocker',
      strength: '5 mg / 10 mg',
      dosageForm: 'أقراص',
      routeOfAdministration: 'فموي (مرة يومياً)',
      contraindicationsAr: 'هبوط الضغط الشديد أو الصدمة القلبية.',
      pregnancyLactationCautionAr: 'يُراجع الطبيب لتحديد خافض الضغط الأنسب للحمل.',
      pediatricCautionAr: 'لأخصائي قلب/كلى أطفال فقط.',
      renalHepaticCautionAr: 'يُبدأ بجرعة منخفضة في القصور الكبدي.',
      sourceName: 'WHO PHC Guidelines',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Losartan',
      tradeNames: ['Cozaar', 'Losar', 'لوسارتان', 'كوزار'],
      therapeuticClass: 'ARB Antihypertensive',
      strength: '50 mg / 100 mg',
      dosageForm: 'أقراص',
      routeOfAdministration: 'فموي (مرة يومياً)',
      contraindicationsAr: 'الحمل (يُمنع تماماً)، ارتفاع البوتاسيوم الشديد، تضيق شرياني كلوي ثنائي.',
      pregnancyLactationCautionAr: 'ممنوع تماماً أثناء الحمل (خطر تشوه/فشل كلوي للجنين) — راجعي الطبيب فوراً.',
      pediatricCautionAr: 'بوصفة أخصائي فقط.',
      renalHepaticCautionAr: 'مراقبة الكرياتينين والبوتاسيوم دورياً.',
      sourceName: 'WHO PHC Guidelines',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Atenolol',
      tradeNames: ['Tenormin', 'أتينولول', 'تينورمين'],
      therapeuticClass: 'Beta-Blocker',
      strength: '25 mg / 50 mg / 100 mg',
      dosageForm: 'أقراص',
      routeOfAdministration: 'فموي (لا يُوقف فجأة)',
      contraindicationsAr: 'الربو الشديد، بطء القلب الشديد، إحصار القلب من الدرجة الثانية/الثالثة.',
      pregnancyLactationCautionAr: 'يُراجع الطبيب لاختيار البديل الأنسب أثناء الحمل والرضاعة.',
      pediatricCautionAr: 'بوصفة أخصائي قلب فقط.',
      renalHepaticCautionAr: 'تعديل الجرعة في القصور الكلوي.',
      sourceName: 'WHO EML 2024',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Atorvastatin',
      tradeNames: ['Lipitor', 'Ator', 'أتورفاستاتين', 'ليبيتور'],
      therapeuticClass: 'Statin Lipid-Lowering',
      strength: '10 mg / 20 mg / 40 mg',
      dosageForm: 'أقراص',
      routeOfAdministration: 'فموي (مرة يومياً)',
      contraindicationsAr: 'مرض كبدي نشط، الحمل والرضاعة.',
      pregnancyLactationCautionAr: 'يُمنع استخدامه أثناء الحمل والرضاعة.',
      pediatricCautionAr: 'في فرط الكوليسترول العائلي بإشراف أخصائي فقط.',
      renalHepaticCautionAr: 'فحص إنزيمات الكبد عند اللزوم ومراجعة أي ألم عضلي غير مفسر.',
      sourceName: 'WHO PHC Guidelines',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Omeprazole',
      tradeNames: ['Losec', 'Gasec', 'Risek', 'أوميبرازول', 'رايسك', 'جازيك'],
      therapeuticClass: 'Proton Pump Inhibitor (PPI)',
      strength: '20 mg / 40 mg',
      dosageForm: 'كبسولات مقاومة للحمض',
      routeOfAdministration: 'فموي (قبل الإفطار بـ 30–60 دقيقة)',
      contraindicationsAr: 'حساسية مثبطات مضخة البروتون؛ يتداخل مع كلوبيدوجريل (بلافيكس).',
      pregnancyLactationCautionAr: 'يُستخدم عند الحاجة وتحت إشراف الطبيب.',
      pediatricCautionAr: 'بوصفة طبيب أطفال حسب الوزن.',
      renalHepaticCautionAr: 'تخفيض الجرعة القصوى في القصور الكبدي الشديد.',
      sourceName: 'WHO EML 2024',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Salbutamol',
      tradeNames: ['Ventolin', 'سالبوتامول', 'فنتولين'],
      therapeuticClass: 'Short-Acting Beta-2 Agonist',
      strength: '100 mcg/puff / 2 mg',
      dosageForm: 'بخاخ استنشاقي / محلول تبخير',
      routeOfAdministration: 'استنشاقي',
      contraindicationsAr: 'حساسية الدواء؛ حذر في اضطرابات نظم القلب وفرط نشاط الدرقية.',
      pregnancyLactationCautionAr: 'الاستنشاقي يُعد خياراً آمناً نسبياً للسيطرة على نوبات الربو بإشراف الطبيب.',
      pediatricCautionAr: 'يُفضل استخدامه عبر حجرة استنشاق (Spacer) بإشراف الطبيب.',
      renalHepaticCautionAr: 'آمن عموماً بجرعات الاستنشاق المعتادة.',
      sourceName: 'WHO EML 2024',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Cetirizine',
      tradeNames: ['Zyrtec', 'سيتيريزين', 'زيرتك'],
      therapeuticClass: 'Second-Generation Antihistamine',
      strength: '10 mg / 5 mg/5mL',
      dosageForm: 'أقراص / شراب',
      routeOfAdministration: 'فموي (يفضّل مساءً)',
      contraindicationsAr: 'القصور الكلوي النهائي، حساسية الهيدروكسيزين/السيتيريزين.',
      pregnancyLactationCautionAr: 'يُستشار الطبيب قبل الاستخدام في الحمل والرضاعة.',
      pediatricCautionAr: 'شراب بجرعة مناسبة للعمر فوق سنتين وبإشراف طبي.',
      renalHepaticCautionAr: 'تعديل الجرعة في القصور الكلوي المتوسط والشديد.',
      sourceName: 'WHO EML 2024',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Insulin',
      tradeNames: ['Lantus', 'Mixtard', 'NovoRapid', 'أنسولين', 'لانتوس', 'ميكستارد'],
      therapeuticClass: 'Antidiabetic Hormone',
      strength: '100 IU/mL',
      dosageForm: 'أقلام / قوارير حقن تحت الجلد',
      routeOfAdministration: 'حقن تحت الجلد (تدوير مواقع الحقن)',
      contraindicationsAr: 'نوبات هبوط السكر الحاد (<70 mg/dL).',
      pregnancyLactationCautionAr: 'الخيار الأساسي الآمن لضبط السكري أثناء الحمل بمتابعة دقيقة.',
      pediatricCautionAr: 'تُضبط الجرعة حصراً بواسطة طبيب غدد صماء.',
      renalHepaticCautionAr: 'انخفاض وظائف الكلى قد يزيد خطر هبوط السكر ويتطلب مراجعة الجرعة.',
      sourceName: 'WHO EML 2024 / MoPHP Yemen',
      reviewedAt: '2026.3',
    ),
    RichDrugMonograph(
      activeIngredient: 'Artemether-Lumefantrine',
      tradeNames: ['Coartem', 'كوارتم', 'أرتيميثر'],
      therapeuticClass: 'ACT Antimalarial',
      strength: '20 mg / 120 mg',
      dosageForm: 'أقراص',
      routeOfAdministration: 'فموي (مع وجبة تحتوي دهوناً أو حليب لتحسين الامتصاص)',
      contraindicationsAr: 'الملاريا الشديدة/المعقّدة (تتطلب علاجاً وريدياً في المستشفى)، إطالة QT.',
      pregnancyLactationCautionAr: 'يُحدد البروتوكول الآمن للحامل عبر الطبيب حسب الثلث.',
      pediatricCautionAr: 'جرعة محددة بالوزن ضمن بروتوكول وزارة الصحة اليمنية ومنظمة الصحة.',
      renalHepaticCautionAr: 'مراقبة طبية في القصور الكلوي أو الكبدي الشديد.',
      sourceName: 'WHO Malaria Guidelines / MoPHP Yemen',
      reviewedAt: '2026.3',
    ),
  ];

  static RichDrugMonograph? findMonograph(String drugName) {
    final norm = ArabicNormalizer.normalizeForSearch(drugName);
    if (norm.isEmpty) return null;
    for (final m in monographs) {
      if (norm.contains(m.activeIngredient.toLowerCase())) return m;
      for (final t in m.tradeNames) {
        if (norm.contains(ArabicNormalizer.normalizeForSearch(t))) return m;
      }
    }
    return null;
  }

  static DrugSafetyIntelligenceReport evaluateRegimen({
    required List<String> drugNames,
    SmartHealthProfile? profile,
    bool inEnglish = false,
  }) {
    final matched = <RichDrugMonograph>[];
    final byIngredient = <String, List<String>>{};
    final byClass = <String, List<String>>{};

    for (final raw in drugNames) {
      final m = findMonograph(raw);
      if (m != null) {
        matched.add(m);
        byIngredient.putIfAbsent(m.activeIngredient, () => []).add(raw);
        byClass.putIfAbsent(m.therapeuticClass, () => []).add(raw);
      }
    }

    final ingredientDups = <String>[];
    for (final e in byIngredient.entries) {
      if (e.value.length >= 2) {
        ingredientDups.add(
          inEnglish
              ? 'Duplicate active ingredient (${e.key}): ${e.value.join(" + ")}'
              : 'تكرار نفس المادة الفعالة (${e.key}): ${e.value.join(" + ")}',
        );
      }
    }

    final classDups = <String>[];
    for (final e in byClass.entries) {
      final uniqueIngredients = e.value
          .map((d) => findMonograph(d)?.activeIngredient ?? d)
          .toSet();
      if (uniqueIngredients.length >= 2) {
        classDups.add(
          inEnglish
              ? 'Therapeutic class duplication (${e.key}): ${e.value.join(" + ")} — avoid combining without physician approval.'
              : 'تكرار علاجي من نفس الفئة (${e.key}): ${e.value.join(" + ")} — تجنب الجمع بينهما دون توجيه الطبيب أو الصيدلي.',
        );
      }
    }

    final interactions = DrugInteractionService.checkTextForMultipleDrugs(
      drugNames.join(' + '),
    ).map((i) => inEnglish ? '${i.drugA} + ${i.drugB}: ${i.summaryEn}' : '${i.drugA} + ${i.drugB}: ${i.summaryAr}').toList();

    final patientCautions = <String>[];
    if (profile != null && profile.isConfigured) {
      for (final raw in drugNames) {
        patientCautions.addAll(profile.checkPersonalWarnings(raw, inEnglish: inEnglish));
      }
      if (profile.isPregnant && matched.any((m) => m.therapeuticClass == 'NSAID')) {
        patientCautions.add(
          inEnglish
              ? 'Pregnancy caution: NSAID detected in regimen.'
              : 'تنبيه للحامل: يوجد مضاد التهاب غير ستيرويدي (NSAID) ضمن القائمة — راجعي الطبيبة.',
        );
      }
    }

    return DrugSafetyIntelligenceReport(
      matchedDrugs: matched,
      activeIngredientDuplicates: ingredientDups,
      therapeuticClassDuplicates: classDups,
      interactionAlerts: interactions,
      patientSpecificCautions: patientCautions.toSet().toList(),
    );
  }

  static final RegExp _unverifiedDosingOrPrescriptionEditRx = RegExp(
    r'(?:ضاعف\s+(?:الجرعة|جرعتك|جرعة)|'
    r'زد\s+(?:الجرعة|جرعتك)\s+(?:إلى|الى|فوراً|فورا|بنفسك)|'
    r'غيّ?ر\s+(?:وصفتك|الجرعة|جرعتك|دواءك|دوائك)\s+(?:بنفسك|فوراً|فورا|إلى|الى)|'
    r'استبدل\s+(?:وصفتك|دواءك|دوائك)\s+بـ?|'
    r'تناول\s+\d+\s*(?:أقراص|اقراص|حبات|كبسولات)\s+(?:كل|دفعة\s+واحدة)|'
    r'double\s+(?:your\s+)?dose|'
    r'increase\s+(?:your\s+)?dose\s+to|'
    r'change\s+(?:your\s+)?prescription|'
    r'replace\s+your\s+prescribed\s+(?:medication|drug)|'
    r'take\s+\d+\s*(?:tablets|pills|capsules)\s+at\s+once)',
    caseSensitive: false,
  );

  /// منع النموذج اللغوي من إنشاء جرعات علاجية غير موثقة أو تعديل وصفة المستخدم
  static bool blocksUnverifiedDosingOrPrescriptionEdit(String draftAnswer) {
    return _unverifiedDosingOrPrescriptionEditRx.hasMatch(draftAnswer);
  }
}
