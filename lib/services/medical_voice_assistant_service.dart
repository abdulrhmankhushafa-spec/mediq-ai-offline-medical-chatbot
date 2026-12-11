import 'medical_intent_classifier.dart';

enum VoicePlaybackState {
  idle,
  speaking,
  paused,
  stopped,
}

/// المساعد الطبي الصوتي المحلي (MedicalVoiceAssistantService — MEDIQ AI v2.9.0 / v3.0.0)
/// يدعم تطبيع الكلام العربي واللهجة اليمنية والأخطاء الإملائية الشائعة والمصطلحات الطبية،
/// وإدارة حالة القراءة الصوتية (بدء، إيقاف مؤقت، استكمال، إيقاف كامل) محلياً 100% دون إنترنت.
class MedicalVoiceAssistantService {
  MedicalVoiceAssistantService._();
  static final MedicalVoiceAssistantService instance =
      MedicalVoiceAssistantService._();

  VoicePlaybackState _state = VoicePlaybackState.idle;
  String _currentUtterance = '';
  int _resumeCharOffset = 0;

  VoicePlaybackState get state => _state;
  String get currentUtterance => _currentUtterance;
  int get resumeCharOffset => _resumeCharOffset;

  static const Map<String, String> _yemeniAndTypoCorrections = {
    'ضغطي طالع': 'ارتفاع ضغط الدم',
    'الضغط طالع': 'ارتفاع ضغط الدم',
    'ضغطي نازل': 'انخفاض ضغط الدم',
    'راسي يوجعني': 'صداع',
    'رأسي يوجعني': 'صداع',
    'بطني تمغصني': 'مغص وآلام في البطن',
    'بطني توجعني': 'ألم في البطن',
    'سكري طالع': 'ارتفاع سكر الدم',
    'سكري نازل': 'انخفاض سكر الدم',
    'صدري يكتم': 'ضيق التنفس',
    'صدري يوجعني': 'ألم في الصدر',
    'حرارتي مرتفعه': 'ارتفاع درجة الحرارة الحمى',
    'حرقان في البول': 'التهاب المسالك البولية حرقان البول',
    'دوخه': 'دوخة ودوار',
    'كحه': 'سعال كحة',
    'اسهال': 'إسهال',
    'استفراغ': 'تقيؤ وغثيان',
    'طرش': 'تقيؤ وغثيان',
    'انيميا': 'فقر الدم',
    'الانيميا': 'فقر الدم',
    'جرثومه المعده': 'جرثومة المعدة التهاب المعدة',
    'قرحه': 'قرحة المعدة',
    'شقيقه': 'صداع الشقيقة النصفي',
  };

  /// تطبيع النص المحوّل من الصوت (العربية الفصحى + اللهجة اليمنية + الأخطاء الإملائية + المصطلحات الطبية)
  static String normalizeSpokenMedicalArabic(String rawTranscript) {
    var cleaned = rawTranscript
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) return '';
    for (final entry in _yemeniAndTypoCorrections.entries) {
      if (cleaned.contains(entry.key)) {
        cleaned = cleaned.replaceAll(entry.key, entry.value);
      }
    }
    return MedicalIntentClassifier.normalizeQueryForClassification(cleaned);
  }

  /// تجهيز نص الإجابة الطبية للقراءة الصوتية الواضحة (إزالة رموز Markdown وتوضيح الاختصارات)
  static String prepareTextForSpeech(String markdownAnswer, {bool inEnglish = false}) {
    var text = markdownAnswer
        .replaceAll(RegExp(r'\*\*|__|`|\*'), '')
        .replaceAll(RegExp(r'#+ '), '')
        .replaceAll(RegExp(r'[🚨⚠️ℹ️✅❌📋🩺📚]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    if (!inEnglish) {
      text = text
          .replaceAll('CBC', 'تعداد الدم الكامل')
          .replaceAll('HbA1c', 'السكر التراكمي')
          .replaceAll('ECG', 'تخطيط القلب')
          .replaceAll('ORS', 'محلول الإرواء الفموي')
          .replaceAll('mmHg', 'ملليمتر زئبق')
          .replaceAll('mg/dL', 'ملليغرام لكل ديسيلتر');
    }
    return text;
  }

  void startReading(String text, {bool inEnglish = false}) {
    _currentUtterance = prepareTextForSpeech(text, inEnglish: inEnglish);
    _resumeCharOffset = 0;
    _state = _currentUtterance.isEmpty
        ? VoicePlaybackState.idle
        : VoicePlaybackState.speaking;
  }

  void pauseReading({int? atCharOffset}) {
    if (_state == VoicePlaybackState.speaking) {
      if (atCharOffset != null && atCharOffset >= 0 && atCharOffset <= _currentUtterance.length) {
        _resumeCharOffset = atCharOffset;
      }
      _state = VoicePlaybackState.paused;
    }
  }

  void resumeReading() {
    if (_state == VoicePlaybackState.paused && _currentUtterance.isNotEmpty) {
      _state = VoicePlaybackState.speaking;
    }
  }

  void stopReading() {
    _state = VoicePlaybackState.stopped;
    _resumeCharOffset = 0;
  }
}
