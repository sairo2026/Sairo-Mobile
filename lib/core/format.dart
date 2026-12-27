String _two(int value) => value.toString().padLeft(2, '0');

DateTime _kst(DateTime instant) =>
    instant.toUtc().add(const Duration(hours: 9));

/// KST(UTC+9) 날짜·시각 표기. 예: 2027년 1월 26일 00:30.
/// 서버는 종료 "시각"부터 접근을 끊으므로 날짜만 쓰면 그날 중 이용할 수 있다고 오해하게 된다.
String formatKstDateTime(DateTime instant) {
  final kst = _kst(instant);
  return '${kst.year}년 ${kst.month}월 ${kst.day}일 ${_two(kst.hour)}:${_two(kst.minute)}';
}

/// KST 시각만. 예: 14:30.
String formatKstTime(DateTime instant) {
  final kst = _kst(instant);
  return '${_two(kst.hour)}:${_two(kst.minute)}';
}

/// 시간대 없는 달력 날짜(`parseCalendarDate`가 만든 값). 예: 2027년 1월 26일.
String formatCalendarDate(DateTime date) =>
    '${date.year}년 ${date.month}월 ${date.day}일';

/// 3자리마다 쉼표. 예: 1234567 -> 1,234,567.
String formatCount(int value) {
  final digits = value.abs().toString();
  final buffer = StringBuffer(value < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) {
      buffer.write(',');
    }
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

/// 원 단위 금액을 "1억 2,000만원"처럼 읽기 쉽게 쓴다. 값이 없으면 [empty].
String formatWon(int? amount, {String empty = '미입력'}) {
  if (amount == null) {
    return empty;
  }
  if (amount == 0) {
    return '0원';
  }
  final eok = amount ~/ 100000000;
  final man = (amount % 100000000) ~/ 10000;
  final rest = amount % 10000;
  final parts = <String>[
    if (eok > 0) '${formatCount(eok)}억',
    if (man > 0) '${formatCount(man)}만',
    if (rest > 0) formatCount(rest),
  ];
  return '${parts.join(' ')}원';
}

/// 제곱미터 면적. 소수 둘째 자리까지, 끝의 0은 지운다. 예: 84.5㎡, 84㎡.
String formatArea(num value) {
  var text = value.toStringAsFixed(2);
  if (text.contains('.')) {
    text = text.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }
  return '$text㎡';
}
