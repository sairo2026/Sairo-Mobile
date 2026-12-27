import 'package:material_ui/material_ui.dart';

import '../paged_list.dart';
import 'status_views.dart';

/// [PagedList]를 화면으로 그린다: 불러오는 중·연결 실패·권한 부족·빈 목록·다음 쪽·당겨서 새로고침.
class PagedListBody<T> extends StatelessWidget {
  const PagedListBody({
    super.key,
    required this.list,
    required this.itemBuilder,
    required this.emptyTitle,
    this.emptyBody,
    this.summary,
  });

  final PagedList<T> list;
  final Widget Function(BuildContext context, T item) itemBuilder;
  final String emptyTitle;
  final String? emptyBody;

  /// 목록 맨 위에 붙이는 한 줄 요약(예: 총 건수). 항목이 있을 때만 보인다.
  final Widget? summary;

  static const _loadMoreDistance = 240.0;

  bool _onScroll(ScrollNotification notification) {
    if (notification is ScrollUpdateNotification &&
        notification.metrics.extentAfter < _loadMoreDistance &&
        list.hasNext &&
        list.moreError == null) {
      list.loadMore();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: list,
      builder: (context, _) {
        if (list.loading) {
          return const LoadingView();
        }
        final error = list.error;
        if (error != null) {
          return ErrorView(
            error: error,
            onRetry:
                classifyError(error) == ErrorKind.forbidden ? null : list.reload,
          );
        }
        final refreshError = list.refreshError;
        final items = list.items;
        final children = <Widget>[
          if (refreshError != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: InlineError(error: refreshError, onRetry: list.refresh),
            ),
          if (items.isEmpty)
            EmptyView(title: emptyTitle, body: emptyBody)
          else ...[
            if (summary != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: summary,
              ),
            for (final item in items)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: itemBuilder(context, item),
              ),
            _Footer<T>(list: list),
          ],
        ];
        return NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: RefreshIndicator(
            onRefresh: list.refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 16),
              children: children,
            ),
          ),
        );
      },
    );
  }
}

class _Footer<T> extends StatelessWidget {
  const _Footer({required this.list});

  final PagedList<T> list;

  @override
  Widget build(BuildContext context) {
    if (list.loadingMore) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: LoadingView(label: '다음 목록을 불러오는 중입니다.'),
      );
    }
    final moreError = list.moreError;
    if (moreError != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: InlineError(error: moreError, onRetry: list.loadMore),
      );
    }
    if (list.hasNext) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: OutlinedButton(
          key: const Key('load-more'),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: list.loadMore,
          child: const Text('더 보기'),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}
