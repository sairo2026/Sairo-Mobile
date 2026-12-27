import 'api_error.dart';

/// 서버 JSON을 읽는 도우미. 계약과 다른 모양은 모두 [ApiError.contract]로 던진다.
///
/// 선택 필드는 키가 없거나 null일 때만 "없음"이다. 값이 있는데 타입·형식이 다르면(숫자 자리에 문자열,
/// 존재하지 않는 날짜 등) 서버 처리 결과를 믿을 수 없으므로 계약 오류다.
typedef Json = Map<String, dynamic>;

Json asObject(Object? value) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  throw ApiError.contract();
}

List<Object?> asList(Object? value) {
  if (value is List) {
    return value;
  }
  throw ApiError.contract();
}

String reqString(Json json, String key) {
  final value = json[key];
  if (value is String) {
    return value;
  }
  throw ApiError.contract();
}

/// 비어 있지 않은 문자열(앞뒤 공백 제외). 이름·제목처럼 서버가 반드시 채우는 값에 쓴다.
String reqText(Json json, String key) {
  final value = reqString(json, key).trim();
  if (value.isEmpty) {
    throw ApiError.contract();
  }
  return value;
}

/// 키가 없거나 null일 때만 "없음"(null). 문자열은 앞뒤 공백을 지운 값을 돌려주고, 빈 문자열·공백뿐인 문자열과
/// 그 밖의 타입은 계약 오류다(서버는 빈 값을 null로 저장하며 빈 문자열을 내리지 않는다).
String? optString(Json json, String key) {
  final value = json[key];
  if (value == null) {
    return null;
  }
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      throw ApiError.contract();
    }
    return trimmed;
  }
  throw ApiError.contract();
}

/// 키가 없거나 null이면 null, 문자열이면 있는 그대로(공백도 지우지 않는다). 서버가 준 이어 읽기 표지처럼
/// 그대로 되돌려 보내야 하는 값에 쓴다.
String? optRawString(Json json, String key) {
  final value = json[key];
  if (value == null) {
    return null;
  }
  if (value is String) {
    return value;
  }
  throw ApiError.contract();
}

int reqInt(Json json, String key) {
  final value = json[key];
  if (value is int) {
    return value;
  }
  throw ApiError.contract();
}

/// 서버 번호(식별자). 1 이상의 정수다.
int reqId(Json json, String key) {
  final value = reqInt(json, key);
  if (value < 1) {
    throw ApiError.contract();
  }
  return value;
}

int? optId(Json json, String key) {
  if (json[key] == null) {
    return null;
  }
  return reqId(json, key);
}

/// 건수·쪽 번호처럼 0 이상인 정수.
int reqCount(Json json, String key) {
  final value = reqInt(json, key);
  if (value < 0) {
    throw ApiError.contract();
  }
  return value;
}

/// 금액처럼 0 이상인 선택 정수.
int? optAmount(Json json, String key) {
  final value = json[key];
  if (value == null) {
    return null;
  }
  if (value is int && value >= 0) {
    return value;
  }
  throw ApiError.contract();
}

/// 면적처럼 0 이상인 유한한 선택 숫자.
num? optNonNegativeNum(Json json, String key) {
  final value = json[key];
  if (value == null) {
    return null;
  }
  if (value is num && value.isFinite && value >= 0) {
    return value;
  }
  throw ApiError.contract();
}

bool reqBool(Json json, String key) {
  final value = json[key];
  if (value is bool) {
    return value;
  }
  throw ApiError.contract();
}

bool? optBool(Json json, String key) {
  final value = json[key];
  if (value == null) {
    return null;
  }
  if (value is bool) {
    return value;
  }
  throw ApiError.contract();
}

List<T> reqList<T>(Json json, String key, T Function(Object? element) map) =>
    List.unmodifiable(asList(json[key]).map(map));

List<String> reqStringList(Json json, String key) => reqList(json, key, (element) {
      if (element is String) {
        return element;
      }
      throw ApiError.contract();
    });

final _instantPattern = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.\d{1,9})?'
  r'(?:[zZ]|[+-](\d{2})(?::?(\d{2}))?)$',
);

final _datePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
final _timePattern = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$');

bool _isLeapYear(int year) =>
    (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;

int _daysInMonth(int year, int month) => switch (month) {
      2 => _isLeapYear(year) ? 29 : 28,
      4 || 6 || 9 || 11 => 30,
      _ => 31,
    };

bool _isRealDate(int year, int month, int day) =>
    year >= 1 && month >= 1 && month <= 12 && day >= 1 && day <= _daysInMonth(year, month);

/// 시각(ISO-8601, 시간대 표기 필수)을 읽는다. null이면 null(그 값이 없다는 뜻)이다.
/// 값이 있는데 문자열이 아니거나, 시간대 표기가 없거나, 존재하지 않는 날짜·시각(2월 30일, 13월,
/// 24시, 60초 등)이면 계약 오류다. `DateTime.parse`는 2월 30일을 3월 2일로 보정하므로
/// 먼저 각 구성 요소를 직접 범위 검사한 뒤에만 해석한다.
DateTime? parseInstantOrNull(Object? raw) {
  if (raw == null) {
    return null;
  }
  final match = raw is String ? _instantPattern.firstMatch(raw) : null;
  if (match == null) {
    throw ApiError.contract();
  }
  int part(int group) => int.parse(match.group(group)!);
  final offsetHour = match.group(7) == null ? 0 : part(7);
  final offsetMinute = match.group(8) == null ? 0 : part(8);
  if (!_isRealDate(part(1), part(2), part(3)) ||
      part(4) > 23 ||
      part(5) > 59 ||
      part(6) > 59 ||
      offsetHour > 23 ||
      offsetMinute > 59) {
    throw ApiError.contract();
  }
  final parsed = DateTime.tryParse(raw as String);
  if (parsed == null) {
    throw ApiError.contract();
  }
  return parsed.toUtc();
}

DateTime reqInstant(Json json, String key) {
  final value = parseInstantOrNull(json[key]);
  if (value == null) {
    throw ApiError.contract();
  }
  return value;
}

DateTime? optInstant(Json json, String key) => parseInstantOrNull(json[key]);

/// `yyyy-MM-dd` 날짜를 읽는다. 존재하지 않는 날짜는 계약 오류다.
/// 시간대와 무관한 달력 날짜라서 UTC 자정의 [DateTime]으로 들고 있고, 표시할 때 연·월·일만 쓴다.
DateTime parseCalendarDate(Object? raw) {
  final match = raw is String ? _datePattern.firstMatch(raw) : null;
  if (match == null) {
    throw ApiError.contract();
  }
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  if (!_isRealDate(year, month, day)) {
    throw ApiError.contract();
  }
  return DateTime.utc(year, month, day);
}

DateTime reqDate(Json json, String key) => parseCalendarDate(json[key]);

DateTime? optDate(Json json, String key) =>
    json[key] == null ? null : parseCalendarDate(json[key]);

/// `HH:mm` 시각(00:00~23:59). 키가 없거나 null이면 null이다.
String? optTime(Json json, String key) {
  final value = json[key];
  if (value == null) {
    return null;
  }
  if (value is String && _timePattern.hasMatch(value)) {
    return value;
  }
  throw ApiError.contract();
}
