/// أداة تطبيع النصوص العربية والإنجليزية الموحّدة في MEDIQ AI
/// تعالج: الأرقام العربية-الهندية (٠-٩ -> 0-9)، التشكيل والتطويل، الهمزات (أ/إ/آ -> ا، ؤ -> و، ئ -> ي)،
/// والتاء المربوطة (ة -> ه)، والألف المقصورة (ى -> ي)، وتوحيد التهجئة المعرّبة الشائعة لضمان اتساق كامل.
class ArabicNormalizer {
  static final RegExp _diacritics = RegExp(r'[\u064B-\u065F\u0670\u0640]');
  static final RegExp _nonWord = RegExp(r'[^\u0621-\u064Aa-zA-Z0-9\s]');
  static final RegExp _multiSpace = RegExp(r'\s+');

  /// تحويل الأرقام العربية-الهندية والفارسية إلى أرقام إنجليزية (0-9)
  static String normalizeDigits(String input) {
    if (input.isEmpty) return '';
    final sb = StringBuffer();
    for (int i = 0; i < input.length; i++) {
      final code = input.codeUnitAt(i);
      if (code >= 0x0660 && code <= 0x0669) {
        sb.writeCharCode(0x30 + (code - 0x0660));
      } else if (code >= 0x06F0 && code <= 0x06F9) {
        sb.writeCharCode(0x30 + (code - 0x06F0));
      } else {
        sb.writeCharCode(code);
      }
    }
    return sb.toString();
  }

  /// تطبيع كامل للنص العربي والإنجليزي مع الحفاظ على المسافات وعلامات الترقيم الأساسية
  static String normalize(String input) {
    if (input.isEmpty) return '';
    var t = normalizeDigits(input).toLowerCase();
    t = t.replaceAll(_diacritics, '');
    t = t
        .replaceAll('أ', 'ا')
        .replaceAll('إ', 'ا')
        .replaceAll('آ', 'ا')
        .replaceAll('ة', 'ه')
        .replaceAll('ى', 'ي')
        .replaceAll('ؤ', 'و')
        .replaceAll('ئ', 'ي');
    return t.replaceAll(_multiSpace, ' ').trim();
  }

  /// تطبيع للبحث والتضمين (يزيل علامات الترقيم ويوحّد التهجئة المعرّبة والاختصارات الطبية)
  static String normalizeForSearch(String input) {
    if (input.isEmpty) return '';
    var t = normalize(input);
    // Preserve common hyphenated medical terms before punctuation removal
    t = t
        .replaceAll(RegExp(r'\bb[\s\-]*12\b'), 'b12')
        .replaceAll(RegExp(r'\bb[\s\-]*6\b'), 'b6')
        .replaceAll(RegExp(r'\bb[\s\-]*9\b'), 'b9')
        .replaceAll(RegExp(r'\bb[\s\-]*1\b'), 'b1')
        .replaceAll(RegExp(r'\bd[\s\-]*3\b'), 'd3')
        .replaceAll(RegExp(r'\bcovid[\s\-]*19\b'), 'covid19')
        .replaceAll(RegExp(r'\bh[\.\s]*pylori\b'), 'hpylori');
    // Unify common Arabic medical transliteration variants (ج/غ، كولسترول/كوليسترول، فايروس/فيروس...)
    t = t
        .replaceAll('هيموجلوبين', 'هيموغلوبين')
        .replaceAll('غلوكوز', 'جلوكوز')
        .replaceAll('كولسترول', 'كوليسترول')
        .replaceAll('فايروس', 'فيروس')
        .replaceAll('بكتريا', 'بكتيريا')
        .replaceAll('براسيتامول', 'باراسيتامول')
        .replaceAll('دكلوفيناك', 'ديكلوفيناك')
        .replaceAll('متفورمين', 'ميتفورمين')
        .replaceAll('اميبرازول', 'اوميبرازول');
    t = t.replaceAll(_nonWord, ' ');
    return t.replaceAll(_multiSpace, ' ').trim();
  }
}
