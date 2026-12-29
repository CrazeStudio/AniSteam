/// Validates and sanitizes protected playback HTTP headers.
class HeaderValidator {
  const HeaderValidator._();

  static final RegExp _validHeaderName = RegExp(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$");

  static bool isHeaderValueSafe(String value) {
    for (var i = 0; i < value.length; i++) {
      final code = value.codeUnitAt(i);
      if (code == 0x0A || code == 0x0D || code == 0x00) {
        return false;
      }
    }
    return true;
  }

  static bool isHeaderNameValid(String name) {
    return name.isNotEmpty && _validHeaderName.hasMatch(name);
  }

  static Map<String, String> sanitize(Map<String, dynamic>? rawHeaders) {
    if (rawHeaders == null || rawHeaders.isEmpty) return const {};
    final safe = <String, String>{};
    rawHeaders.forEach((rawKey, rawVal) {
      final key = rawKey.trim();
      if (!isHeaderNameValid(key) || rawVal == null) return;
      final value = rawVal.toString().trim();
      if (value.isEmpty || !isHeaderValueSafe(value)) return;
      safe[key] = value;
    });
    return Map<String, String>.unmodifiable(safe);
  }
}
