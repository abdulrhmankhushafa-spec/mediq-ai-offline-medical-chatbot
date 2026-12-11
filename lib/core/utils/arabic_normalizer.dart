/// أداة تطبيع النصوص العربية والإنجليزية الموحّدة في MEDIQ AI
/// تعالج: الأرقام العربية-الهندية (٠-٩ -> 0-9)، التشكيل والتطويل، الهمزات (أ/إ/آ -> ا، ؤ -> و، ئ -> ي)،
/// والتاء المربوطة (ة -> ه)، والألف المقصورة (ى -> ي)، وتوحيد التهجئة المعرّبة والـ Arabizi الشائعة لضمان اتساق كامل.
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
    // Preserve common hyphenated & Arabic-spaced medical terms before punctuation removal
    t = t
        .replaceAll(RegExp(r'(?:^|\s)(?:b|ب)[\s\-]*12(?=$|\s|[؟?،,.])'), ' b12 ')
        .replaceAll(RegExp(r'(?:^|\s)(?:b|ب)[\s\-]*6(?=$|\s|[؟?،,.])'), ' b6 ')
        .replaceAll(RegExp(r'(?:^|\s)(?:b|ب)[\s\-]*9(?=$|\s|[؟?،,.])'), ' b9 ')
        .replaceAll(RegExp(r'(?:^|\s)(?:b|ب)[\s\-]*1(?=$|\s|[؟?،,.])'), ' b1 ')
        .replaceAll(RegExp(r'(?:^|\s)(?:d|د)[\s\-]*3(?=$|\s|[؟?،,.])'), ' vitamin d ')
        .replaceAll(RegExp(r'\bcovid[\s\-]*19\b'), 'covid19')
        .replaceAll(RegExp(r'\bh[\.\s]*pylori\b'), 'helicobacter pylori');
    // Unify common Arabic medical transliteration, regional brand variants & Arabizi
    t = t
        .replaceAll('هيموجلوبين', 'هيموغلوبين')
        .replaceAll('غلوكوز', 'جلوكوز')
        .replaceAll('كولسترول', 'كوليسترول')
        .replaceAll('فايروس', 'فيروس')
        .replaceAll('بكتريا', 'بكتيريا')
        .replaceAll('براسيتامول', 'باراسيتامول')
        .replaceAll('بانادول', 'بنادول')
        .replaceAll('كتافلام', 'كاتافلام')
        .replaceAll('فولترين', 'فولتارين')
        .replaceAll('دكلوفيناك', 'ديكلوفيناك')
        .replaceAll('متفورمين', 'ميتفورمين')
        .replaceAll('اميبرازول', 'اوميبرازول')
        .replaceAll('اوقمنتين', 'اوجمنتين')
        .replaceAll('كلافكس', 'كلافوكس')
        .replaceAll('نيكسيم', 'نيكسيوم')
        .replaceAll('كونكر', 'كونكور')
        .replaceAll('زيرتيك', 'زيرتك')
        // Common mobile keyboard typos in Arabic medical queries
        .replaceAll('ظغط', 'ضغط')
        .replaceAll('مغض', 'مغص')
        .replaceAll('سكرى', 'سكري')
        .replaceAll('حراراه', 'حراره')
        .replaceAll('سخونيه', 'سخونه')
        .replaceAll('تعبانه', 'تعب')
        .replaceAll('مصدع', 'صداع');
    // Strip punctuation FIRST so word-boundary replacements (e.g. "صدع؟") match cleanly
    t = t.replaceAll(_nonWord, ' ');
    t = t.replaceAll(_multiSpace, ' ').trim();
    t = t
        .replaceAll(RegExp(r'(?:^|\s)صدع(?=$|\s)'), ' صداع ')
        .replaceAll(RegExp(r'(?:^|\s)suda3(?=$|\s)'), ' صداع ')
        .replaceAll(RegExp(r'(?:^|\s)su3al(?=$|\s)'), ' سعال ')
        .replaceAll(RegExp(r'(?:^|\s)daght(?=$|\s)'), ' ضغط ')
        .replaceAll(RegExp(r'(?:^|\s)sukar(?=$|\s)'), ' سكري ')
        .replaceAll(RegExp(r'(?:^|\s)ishal(?=$|\s)'), ' اسهال ')
        .replaceAll(RegExp(r'(?:^|\s)harara(?=$|\s)'), ' حراره ');
    return t.replaceAll(_multiSpace, ' ').trim();
  }

  /// توحيد الأرقام الهندية/العربية والفاصلة العشرية (مثل ١٢٠/٨٠ أو ٣٩٫٥ أو 39,5 -> 39.5)
  static String normalizeNumbers(String input) {
    const arabicIndic = '٠١٢٣٤٥٦٧٨٩';
    const easternIndic = '۰۱۲۳۴۵۶۷۸۹';
    final buf = StringBuffer();
    for (int i = 0; i < input.length; i++) {
      final ch = input[i];
      final aIdx = arabicIndic.indexOf(ch);
      if (aIdx != -1) {
        buf.write(aIdx);
      } else {
        final eIdx = easternIndic.indexOf(ch);
        if (eIdx != -1) {
          buf.write(eIdx);
        } else if (ch == '٫') {
          buf.write('.');
        } else {
          buf.write(ch);
        }
      }
    }
    return buf.toString().replaceAllMapped(
      RegExp(r'(\d),(\d)'),
      (m) => '${m.group(1)}.${m.group(2)}',
    );
  }

  /// منع انقلاب رموز < و > بصرياً داخل النصوص العربية (RTL)
  static String sanitizeRtlMath(String input) {
    if (input.isEmpty || !RegExp(r'[\u0600-\u06FF]').hasMatch(input)) {
      return input;
    }
    return input
        .replaceAllMapped(RegExp(r'≤\s*(\d+(?:\.\d+)?)'), (m) => '${m.group(1)} أو أقل')
        .replaceAllMapped(RegExp(r'≥\s*(\d+(?:\.\d+)?)'), (m) => '${m.group(1)} أو أكثر')
        .replaceAllMapped(RegExp(r'<=\s*(\d+(?:\.\d+)?)'), (m) => '${m.group(1)} أو أقل')
        .replaceAllMapped(RegExp(r'>=\s*(\d+(?:\.\d+)?)'), (m) => '${m.group(1)} أو أكثر')
        .replaceAllMapped(RegExp(r'<\s*(\d+(?:\.\d+)?)'), (m) => 'أقل من ${m.group(1)}')
        .replaceAllMapped(RegExp(r'>\s*(\d+(?:\.\d+)?)'), (m) => 'أكثر من ${m.group(1)}');
  }
}
