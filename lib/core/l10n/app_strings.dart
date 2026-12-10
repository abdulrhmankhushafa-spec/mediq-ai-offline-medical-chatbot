import '../../controllers/app_controller.dart';

/// نظام الترجمة الثنائي (العربية / الإنجليزية) لتطبيق MEDIQ AI
class AppStrings {
  static bool get isAr => appController.isArabic;

  /// ترجمة سريعة حسب لغة التطبيق الحالية
  static String t(String ar, String en) => isAr ? ar : en;

  /// كشف لغة النص المدخل بدقة: إذا احتوى النص على كلمتين عربيتين فأكثر يُعد عربياً
  /// حتى لو تضمّن أسماء أدوية أو تحاليل إنجليزية طويلة مثل "ما هو Paracetamol؟"
  static bool isEnglishText(String text) {
    final arabicChars = RegExp(r'[\u0600-\u06FF]').allMatches(text).length;
    final latinChars = RegExp(r'[A-Za-z]').allMatches(text).length;
    if (arabicChars == 0 && latinChars > 0) return true;
    if (arabicChars == 0) return false;
    final arabicWords = RegExp(r'[\u0600-\u06FF]{2,}').allMatches(text).length;
    final latinWords = RegExp(r'[A-Za-z]{2,}').allMatches(text).length;
    if (arabicWords >= 2 && arabicChars >= 4) return false;
    if (arabicWords == 1 && latinWords <= 2) return false;
    return latinChars > arabicChars * 2;
  }

  // Navigation
  static String get navChat => t('المحادثة', 'Chat');
  static String get navExplore => t('استكشاف', 'Explore');
  static String get navTools => t('الحاسبات', 'Tools');
  static String get navStudents => t('الطلاب', 'Students');
  static String get navSettings => t('الإعدادات', 'Settings');
  static String get navHistory => t('السجل', 'History');

  // Chat screen
  static String get appSubtitle => t('مساعدك الطبي الذكي بدون إنترنت', 'Your Offline Medical AI Assistant');
  static String get welcomeHeading => t('كيف يمكنني مساعدتك اليوم؟', 'How can I help you today?');
  static String get welcomeSub => t(
        'اسأل عن أي مرض، عرض، دواء، أو أرسل صورة فحص مخبري أو علبة دواء',
        'Ask about any condition, symptom, medication, or scan a lab report or drug box',
      );
  static String get inputHint => t('اسأل MEDIQ AI عن أي معلومة طبية...', 'Ask MEDIQ AI any medical question...');
  static String get newChat => t('محادثة جديدة', 'New Chat');
  static String get stop => t('إيقاف', 'Stop');
  static String get copy => t('نسخ', 'Copy');
  static String get copied => t('تم نسخ الإجابة ✓', 'Response copied ✓');
  static String get regenerate => t('إعادة', 'Regenerate');
  static String get thinking => t('جاري التفكير...', 'Thinking...');
  static String get analyzingImage => t('جاري قراءة وتحليل الصورة الطبية...', 'Scanning & analyzing medical image...');
  static String get offlineReady => t('محلي جاهز', 'Offline Ready');
  static String get llmLoading => t('جاري تحميل النموذج...', 'Loading Model...');
  static String get ragMode => t('وضع المعرفة المحلية', 'Local KB Mode');
  static String get medicalNoticeShort => t(
        'معلومات للتثقيف الصحي العام ولا تغني عن استشارة الطبيب.',
        'For general health education only; not a substitute for a doctor.',
      );
  static String get sourceLabel => t('المصدر', 'Source');
  static String get scanTitle => t('تحليل صورة فحص أو دواء', 'Scan Lab Report or Medication');
  static String get scanSub => t(
        'التقط صورة واضحة لتقرير الفحص المخبري أو علبة الدواء لتحليلها محلياً فوراً.',
        'Take or pick a clear photo of a lab report or medication box for instant offline analysis.',
      );
  static String get takePhoto => t('التقاط صورة بالكاميرا', 'Take Photo with Camera');
  static String get pickGallery => t('اختيار صورة من المعرض', 'Choose from Gallery');
}
