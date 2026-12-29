/// Android `intent:` 주소에서 판정에 필요한 값만 읽는다. 실제 실행은 네이티브가 다시 검사한다.
class IntentUri {
  const IntentUri._({this.scheme, this.package, this.fallback});

  final String? scheme;
  final String? package;
  final String? fallback;

  /// 특정 화면을 직접 지정하는 주소(component, SEL)는 받지 않는다.
  static IntentUri? tryParse(String raw) {
    if (!raw.toLowerCase().startsWith('intent:')) return null;
    final marker = raw.indexOf('#Intent;');
    if (marker < 0) return null;
    final fields = raw.substring(marker + '#Intent;'.length).split(';');
    if (!fields.contains('end')) return null;
    final values = <String, String>{};
    for (final field in fields) {
      if (field == 'end') break;
      if (field.isEmpty) continue;
      if (field == 'SEL') return null;
      final equals = field.indexOf('=');
      if (equals <= 0) return null;
      final key = field.substring(0, equals);
      final String value;
      try {
        value = Uri.decodeComponent(field.substring(equals + 1));
      } on ArgumentError {
        return null;
      } on FormatException {
        return null;
      }
      if (key == 'component' || values.containsKey(key)) return null;
      values[key] = value;
    }
    final package = values['package'];
    if (package != null &&
        !RegExp(r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$').hasMatch(package)) {
      return null;
    }
    return IntentUri._(
      scheme: values['scheme']?.toLowerCase(),
      package: package,
      fallback: values['S.browser_fallback_url'],
    );
  }
}
