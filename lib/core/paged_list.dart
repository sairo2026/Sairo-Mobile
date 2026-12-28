import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';

import 'api_error.dart';
import 'wire.dart';

/// 한 쪽의 결과. [nextToken]은 서버가 준 이어 읽기 표지(커서)이거나 다음 쪽 번호다.
class PageResult<T> {
  const PageResult({
    required this.items,
    required this.hasNext,
    this.nextToken,
    this.total,
  }) : assert(!hasNext || nextToken != null);

  final List<T> items;
  final bool hasNext;
  final String? nextToken;

  /// 서버가 전체 건수를 알려 주는 목록에서만 있다.
  final int? total;
}

/// 고객·매물 목록이 같은 모양(`items`, `hasNext`, `nextCursor`)으로 돌려주는 쪽 응답을 읽는다.
PageResult<T> parseSlicePage<T>(Object? body, T Function(Object? item) map) {
  final json = asObject(body);
  final items = reqList(json, 'items', map);
  final hasNext = reqBool(json, 'hasNext');
  final next = optRawString(json, 'nextCursor');
  // 다음 쪽이 있다면 비어 있지 않은 표지가 있어야 하고, 없다면 표지는 null이어야 한다(빈 문자열도 오류).
  if (hasNext ? (next == null || next.trim().isEmpty) : next != null) {
    throw ApiError.contract();
  }
  return PageResult(items: items, hasNext: hasNext, nextToken: next);
}

/// 첫 페이지와 이어 읽기 모두 응답 전체의 소속을 확인한 뒤에만 개인정보를 표시한다.
void verifySliceOffice(Object? raw, int? officeId) {
  if (officeId == null) return;
  final rows = asObject(raw)['items'];
  if (rows is! List) throw ApiError.contract();
  for (final row in rows) {
    final office = asObject(row)['officeId'];
    if (office is! int || office != officeId) {
      throw const ApiError(statusCode: 403, code: 'FORBIDDEN', message: '');
    }
  }
}

/// [token]이 null이면 첫 쪽이다. 같은 조건으로 이어 읽을 때만 이전 결과의 nextToken을 넘긴다.
typedef PageFetcher<T> = Future<PageResult<T>> Function(
  String? token,
  CancelToken cancel,
);

/// 목록 한 벌의 상태. 처음 읽기·검색 조건 바뀜(reload), 당겨서 새로고침(refresh), 다음 쪽(loadMore)이
/// 서로 겹쳐도 가장 나중에 시작한 흐름의 결과만 반영한다(이전 요청은 취소하고, 취소가 늦어 이미 도착한
/// 응답은 세대 번호로 버린다).
class PagedList<T> extends ChangeNotifier {
  PagedList({required this.fetch, required this.idOf});

  final PageFetcher<T> fetch;
  final int Function(T item) idOf;

  List<T> _items = <T>[];
  bool _loaded = false;
  bool _loading = false;
  bool _refreshing = false;
  bool _loadingMore = false;
  bool _hasNext = false;
  String? _nextToken;
  int? _total;
  Object? _error;
  Object? _refreshError;
  Object? _moreError;

  int _generation = 0;
  CancelToken? _token;
  CancelToken? _moreToken;
  bool _disposed = false;

  List<T> get items => _items;

  /// 첫 쪽을 한 번이라도 받았다.
  bool get loaded => _loaded;

  /// 화면에 보일 항목이 없는 채로 첫 쪽을 기다리는 중.
  bool get loading => _loading;
  bool get refreshing => _refreshing;
  bool get loadingMore => _loadingMore;
  bool get hasNext => _hasNext;

  /// 서버가 알려 준 전체 건수(없으면 null).
  int? get total => _total;

  /// 첫 쪽을 받지 못해 보여 줄 항목이 없는 오류.
  Object? get error => _error;

  /// 새로고침에 실패했지만 이전에 받은 항목은 그대로 보이는 상태의 오류.
  Object? get refreshError => _refreshError;

  /// 다음 쪽을 받지 못한 오류. 자동으로 다시 시도하지 않고 사용자가 누를 때만 다시 보낸다.
  Object? get moreError => _moreError;

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _cancelRequests() {
    _token?.cancel();
    _moreToken?.cancel();
    _token = null;
    _moreToken = null;
  }

  /// 조건이 바뀌었을 때(처음·검색어·필터): 이전 목록을 비우고 첫 쪽부터 다시 읽는다.
  Future<void> reload() => _start(keepItems: false);

  /// 당겨서 새로고침: 이전 항목을 남긴 채 첫 쪽부터 다시 읽는다. 실패하면 이전 항목을 그대로 둔다.
  Future<void> refresh() => _start(keepItems: _loaded);

  // 권한을 잃으면 새로고침이나 다음 페이지 요청 전의 개인정보도 남기지 않는다.
  bool _clearIfForbidden(Object error) {
    if (error is! ApiError || error.statusCode != 403) {
      return false;
    }
    _clearPage();
    _error = error;
    return true;
  }

  void _clearPage() {
    _items = <T>[];
    _loaded = false;
    _hasNext = false;
    _nextToken = null;
    _total = null;
    _error = null;
    _refreshError = null;
    _moreError = null;
  }

  /// 검색어가 바뀐 순간 이전 페이지와 요청을 폐기한다. 다음 검색은 입력이 끝나면 시작한다.
  void invalidate() {
    if (_disposed) return;
    _generation++;
    _cancelRequests();
    _clearPage();
    _loading = false;
    _loadingMore = false;
    _refreshing = false;
    _notify();
  }

  Future<void> _start({required bool keepItems}) async {
    if (_disposed) {
      return;
    }
    _cancelRequests();
    final generation = ++_generation;
    final token = _token = CancelToken();
    if (keepItems) {
      _refreshing = true;
    } else {
      _clearPage();
      _loading = true;
      _refreshing = false;
    }
    _error = null;
    _refreshError = null;
    _moreError = null;
    _loadingMore = false;
    _notify();
    try {
      final page = await fetch(null, token);
      if (generation != _generation || _disposed) {
        return;
      }
      _items = _merge(<T>[], page.items);
      _hasNext = page.hasNext;
      _nextToken = page.nextToken;
      _total = page.total;
      _loaded = true;
    } on RequestCancelledException {
      // 다른 읽기가 대신한 것이 아니라 세션이 바뀌어 취소된 요청이다. 멈춰 있지 않도록 다시 시도할 수 있게 알린다.
      if (generation != _generation || _disposed) {
        return;
      }
      if (keepItems) {
        _refreshError = ApiError.network();
      } else {
        _error = ApiError.network();
      }
    } on Object catch (error) {
      if (generation != _generation || _disposed) {
        return;
      }
      if (keepItems && !_clearIfForbidden(error)) {
        _refreshError = error;
      } else {
        _error = error;
      }
    }
    _loading = false;
    _refreshing = false;
    _notify();
  }

  /// 다음 쪽을 이어 읽는다. 한 번에 하나만 보내고, 실패하면 [moreError]를 두고 멈춘다.
  Future<void> loadMore() async {
    final requested = _nextToken;
    if (_disposed ||
        !_loaded ||
        !_hasNext ||
        requested == null ||
        _loadingMore ||
        _loading ||
        _refreshing) {
      return;
    }
    final generation = _generation;
    final token = _moreToken = CancelToken();
    _loadingMore = true;
    _moreError = null;
    _notify();
    try {
      final page = await fetch(requested, token);
      if (generation != _generation || _disposed) {
        return;
      }
      if (page.hasNext && page.nextToken == requested) {
        // 같은 쪽을 계속 돌려주면 무한히 이어 읽게 되므로 계약 오류로 멈춘다.
        throw ApiError.contract();
      }
      _items = _merge(_items, page.items);
      _hasNext = page.hasNext;
      _nextToken = page.nextToken;
      _total = page.total ?? _total;
    } on RequestCancelledException {
      // 다른 읽기가 대신한 것이 아니라 세션이 바뀌어 취소된 요청이다. 멈춰 있지 않도록 다시 시도할 수 있게 알린다.
      if (generation != _generation || _disposed) {
        return;
      }
      _moreError = ApiError.network();
    } on Object catch (error) {
      if (generation != _generation || _disposed) {
        return;
      }
      if (!_clearIfForbidden(error)) {
        _moreError = error;
      }
    }
    _loadingMore = false;
    _notify();
  }

  /// 이미 받은 항목과 번호가 같은 항목은 한 번만 둔다(쪽 사이에 데이터가 바뀌어 겹칠 수 있다).
  List<T> _merge(List<T> existing, List<T> incoming) {
    final seen = <int>{for (final item in existing) idOf(item)};
    final merged = [...existing];
    for (final item in incoming) {
      if (seen.add(idOf(item))) {
        merged.add(item);
      }
    }
    return List.unmodifiable(merged);
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelRequests();
    super.dispose();
  }
}

/// 상세 화면처럼 한 건을 읽는 흐름의 상태.
class ResourceState<T> extends ChangeNotifier {
  ResourceState({required this.fetch});

  final Future<T> Function(CancelToken cancel) fetch;

  T? _value;
  Object? _error;
  bool _loading = false;
  int _generation = 0;
  CancelToken? _token;
  bool _disposed = false;

  T? get value => _value;
  Object? get error => _error;
  bool get loading => _loading;

  Future<void> load() async {
    if (_disposed) {
      return;
    }
    _token?.cancel();
    final generation = ++_generation;
    final token = _token = CancelToken();
    _loading = true;
    _error = null;
    if (!_disposed) {
      notifyListeners();
    }
    try {
      final result = await fetch(token);
      if (generation != _generation || _disposed) {
        return;
      }
      _value = result;
    } on RequestCancelledException {
      // 다른 읽기가 대신한 것이 아니라 세션이 바뀌어 취소된 요청이다. 멈춰 있지 않도록 다시 시도할 수 있게 알린다.
      if (generation != _generation || _disposed) {
        return;
      }
      _error = ApiError.network();
    } on Object catch (error) {
      if (generation != _generation || _disposed) {
        return;
      }
      if (error is ApiError && error.statusCode == 403) {
        _value = null;
      }
      _error = error;
    }
    _loading = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _token?.cancel();
    super.dispose();
  }
}
