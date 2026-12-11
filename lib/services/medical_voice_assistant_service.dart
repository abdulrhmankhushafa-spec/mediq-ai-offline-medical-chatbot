import 'medical_intent_classifier.dart';

enum VoicePlaybackState {
  idle,
  speaking,
  paused,
  stopped,
}

/// المساعد الطبي الصوتي المحلي (MedicalVoiceAssistantService — MEDIQ AI v2.5.0)
/// يدعم تطبيع الكلام العربي واللهجة اليمنية والمصطلحات الطبية، وإدارة حالة القراءة الصوتية
/// (بدء، إيقاف مؤقت، استكمال، إيقاف كامل) بالكامل محلياً دون إرسال الصوت لأي خادم خارجي.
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

  /// تطبيع النص المحوّل من الصوت (العربية الفصحى + اللهجة اليمنية + المصطلحات الطبية الشائعة)
  static String normalizeSpokenMedicalArabic(String rawTranscript) {
    final cleaned = rawTranscript
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) return '';
    return MedicalIntentClassifier.normalizeQueryForClassification(cleaned);
  }

  /// تجهيز نص الإجابة الطبية للقراءة الصوتية الواضحة (إزالة رموز Markdown وتوضيح الاختصارات)
  static String prepareTextForSpeech(String markdownAnswer, {bool inEnglish = false}) {
    var text = markdownAnswer
        .replaceAll(RegExp(r'\*\*|__|`|\*'), '')
        .replaceAll(RegExp(r'#+ '), '')
        .replaceAll(RegExp(r'[🚨⚠️ℹ️✅❌📋🩺]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    if (!inEnglish) {
      text = text
          .replaceAll('CBC', 'تعداد الدم الكامل')
          .replaceAll('HbA1c', 'السكر التراكمي')
          .replaceAll('ECG', 'تخطيط القلب')
          .replaceAll('ORS', 'محلول الإرواء الفموي')
          .replaceAll('mmHg', 'ملليمتر زئبق');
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
