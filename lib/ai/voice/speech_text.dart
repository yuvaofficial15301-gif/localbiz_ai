/// Prepares reply text for the text-to-speech engine so numbers, currency and
/// units are read the way a person would say them.
class SpeechText {
  static const Map<String, String> _rupee = {
    'en': 'rupees', 'ta_en': 'rupees', 'ta': 'ரூபாய்', 'ml': 'രൂപ',
    'kn': 'ರೂಪಾಯಿ', 'te': 'రూపాయలు', 'hi': 'रुपये',
  };
  static const Map<String, String> _paise = {
    'en': 'paise', 'ta_en': 'paise', 'ta': 'பைசா', 'ml': 'പൈസ',
    'kn': 'ಪೈಸೆ', 'te': 'పైసలు', 'hi': 'पैसे',
  };
  static const Map<String, Map<String, String>> _units = {
    'en': {'kg': 'kilograms', 'g': 'grams', 'l': 'litres', 'ml': 'millilitres', 'piece': 'pieces', 'packet': 'packets', 'box': 'boxes', 'dozen': 'dozen'},
    'ta_en': {'kg': 'kilograms', 'g': 'grams', 'l': 'litres', 'ml': 'millilitres', 'piece': 'pieces', 'packet': 'packets', 'box': 'boxes', 'dozen': 'dozen'},
    'ta': {'kg': 'கிலோ', 'g': 'கிராம்', 'l': 'லிட்டர்', 'ml': 'மில்லி லிட்டர்', 'piece': 'துண்டுகள்', 'packet': 'பாக்கெட்', 'box': 'பெட்டி', 'dozen': 'டசன்'},
    'ml': {'kg': 'കിലോ', 'g': 'ഗ്രാം', 'l': 'ലിറ്റർ', 'ml': 'മില്ലി ലിറ്റർ', 'piece': 'എണ്ണം', 'packet': 'പാക്കറ്റ്', 'box': 'ബോക്സ്', 'dozen': 'ഡസൻ'},
    'kn': {'kg': 'ಕಿಲೋ', 'g': 'ಗ್ರಾಂ', 'l': 'ಲೀಟರ್', 'ml': 'ಮಿಲಿ ಲೀಟರ್', 'piece': 'ತುಂಡು', 'packet': 'ಪ್ಯಾಕೆಟ್', 'box': 'ಬಾಕ್ಸ್', 'dozen': 'ಡಜನ್'},
    'te': {'kg': 'కిలో', 'g': 'గ్రాములు', 'l': 'లీటర్', 'ml': 'మిల్లీ లీటర్', 'piece': 'ముక్కలు', 'packet': 'ప్యాకెట్', 'box': 'బాక్స్', 'dozen': 'డజను'},
    'hi': {'kg': 'किलो', 'g': 'ग्राम', 'l': 'लीटर', 'ml': 'मिलीलीटर', 'piece': 'नग', 'packet': 'पैकेट', 'box': 'डिब्बा', 'dozen': 'दर्जन'},
  };

  static String prepare(String text, String lang) {
    var s = text;
    final rupee = _rupee[lang] ?? 'rupees';
    final paise = _paise[lang] ?? 'paise';

    // ₹12,34,567.50  ->  1234567 rupees 50 paise
    s = s.replaceAllMapped(RegExp(r'[₹]\s?(\d[\d,]*)(?:\.(\d{1,2}))?'), (m) {
      final whole = (m.group(1) ?? '').replaceAll(',', '');
      final frac = m.group(2);
      if (frac == null || int.tryParse(frac.padRight(2, '0')) == 0) {
        return '$whole $rupee';
      }
      return '$whole $rupee ${int.parse(frac.padRight(2, '0'))} $paise';
    });
    // plain thousands separators inside numbers: 1,200 -> 1200
    s = s.replaceAllMapped(RegExp(r'(\d),(?=\d{2,3}\b)'), (m) => m.group(1)!);

    // units after a number: "5 kg" -> "5 kilograms"
    final units = _units[lang] ?? _units['en']!;
    units.forEach((code, word) {
      s = s.replaceAllMapped(
          RegExp(r'(\d(?:\.\d+)?)\s*' + code + r'(?![A-Za-z])'), (m) => '${m.group(1)} $word');
    });

    s = s
        .replaceAll('→', ' to ')
        .replaceAll('•', ',')
        .replaceAll('…', '.')
        .replaceAll('“', '')
        .replaceAll('”', '')
        .replaceAll('"', '')
        .replaceAll(' - ', ', ')
        .replaceAll('  ', ' ');
    return s.trim();
  }
}
