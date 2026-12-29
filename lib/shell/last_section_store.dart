import 'package:shared_preferences/shared_preferences.dart';

/// 앱이 다시 시작됐을 때 이어서 열 화면. 고객·매물 번호와 검색어는 남기지 않고 메뉴 이름만 기록한다.
class LastSectionStore {
  LastSectionStore({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static const _key = 'shell.lastSection';
  static const _keptFor = Duration(minutes: 30);
  static const sections = {
    'home',
    'customers',
    'properties',
    'coordinations',
    'contracts',
    'tasks',
    'notifications',
    'settlements',
    'members',
    'support',
    'settings',
  };

  final DateTime Function() _now;
  String? _written;

  static String? sectionOf(Uri uri) {
    final first = uri.pathSegments.where((part) => part.isNotEmpty).firstOrNull;
    return sections.contains(first) ? first : null;
  }

  Future<void> remember(Uri uri) async {
    final section = sectionOf(uri);
    if (section == null || section == _written) return;
    _written = section;
    await _write(section);
  }

  /// 화면을 떠날 때 시각을 새로 적는다. 이 시각부터 [_keptFor] 동안만 이어서 연다.
  Future<void> touch() async {
    final section = _written;
    if (section != null) await _write(section);
  }

  Future<void> _write(String section) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      _key,
      '$section@${_now().millisecondsSinceEpoch}',
    );
  }

  Future<String?> restorePath() async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.get(_key);
    if (raw is! String) return null;
    final parts = raw.split('@');
    final at = parts.length == 2 ? int.tryParse(parts[1]) : null;
    if (at == null || !sections.contains(parts[0])) return null;
    final age = _now().millisecondsSinceEpoch - at;
    if (age < 0 || age > _keptFor.inMilliseconds) return null;
    return '/${parts[0]}';
  }

  Future<void> clear() async {
    _written = null;
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_key);
  }
}
