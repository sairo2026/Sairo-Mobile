import 'package:flutter_test/flutter_test.dart';
import 'package:sairo_mobile/core/api_error.dart';
import 'package:sairo_mobile/core/paged_list.dart';

void main() {
  const denied = ApiError(statusCode: 403, code: 'FORBIDDEN', message: '');
  for (final more in [true, false]) {
    test('${more ? "추가 조회" : "새로고침"} 중 권한이 없어지면 목록과 건수를 폐기한다', () async {
      var allowed = true;
      final list = PagedList<int>(
        fetch: (token, cancel) async {
          if (!allowed) throw denied;
          return const PageResult(items: [3], total: 2, hasNext: true, nextToken: '2');
        },
        idOf: (value) => value,
      );
      addTearDown(list.dispose);
      await list.reload();
      expect(list.items, [3]);
      allowed = false;
      await (more ? list.loadMore() : list.refresh());
      expect(list.items, isEmpty);
      expect(list.total, isNull);
      expect(list.hasNext, isFalse);
      expect(list.error, same(denied));
      expect(list.moreError, isNull);
      expect(list.refreshError, isNull);
    });
  }

  test('상세 권한이 사라지면 이전 상세 값을 폐기한다', () async {
    var allowed = true;
    final state = ResourceState<int>(fetch: (_) async {
      if (!allowed) throw denied;
      return 42;
    });
    addTearDown(state.dispose);
    await state.load();
    expect(state.value, 42);
    allowed = false;
    await state.load();
    expect(state.error, same(denied));
    expect(state.value, isNull);
  });
}
