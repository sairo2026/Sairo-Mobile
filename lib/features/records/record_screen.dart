import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';

import '../../core/api_error.dart';
import '../../core/paged_list.dart';
import '../../core/widgets/debounced_search_field.dart';
import '../../core/widgets/info_row.dart';
import '../../core/widgets/paged_list_body.dart';
import '../../core/widgets/status_views.dart';
import '../auth/session_info.dart';
import '../auth/session_scope.dart';
import 'record_api.dart';

class RecordScreen extends StatefulWidget {
  const RecordScreen({
    super.key,
    required this.repository,
    required this.kind,
    this.id,
    this.onDenied,
  });
  final RecordRepository repository;
  final RecordKind kind;
  final int? id;
  final VoidCallback? onDenied;
  @override
  State<RecordScreen> createState() => _RecordScreenState();
}

class _RecordScreenState extends State<RecordScreen> {
  bool _revoked = false;
  bool _started = false;
  ContractSearch _search = ContractSearch.address;
  String _keyword = '';
  bool _pending = false;
  bool _opening = false;

  bool get _detail =>
      widget.id != null || widget.kind == RecordKind.subscription;
  SessionInfo? get _active => SessionScope.maybeOf(context);
  bool get _allowed {
    final current = _active;
    return !_revoked &&
        current != null &&
        current.continuesAccessOf(widget.repository.session) &&
        widget.kind.allowed(current);
  }

  late final PagedList<RecordEntry> _list = PagedList(
    fetch: _fetch,
    idOf: (item) => item.id,
  );
  late final ResourceState<RecordDetails> _data = ResourceState(fetch: _load);

  void _deny() {
    if (!mounted || _revoked) {
      return;
    }
    setState(() => _revoked = true);
    _disposeData();
  }

  Future<T> _checked<T>(Future<T> Function(SessionInfo session) request) async {
    if (!mounted || !_allowed || _opening) {
      throw const RequestCancelledException();
    }
    try {
      return await request(_active!);
    } on ApiError catch (error) {
      // 상세에서 권한이 거절되면 뒤로 돌아가도 이전 목록을 표시하지 않는다.
      if (mounted && error.statusCode == 403) {
        widget.onDenied?.call();
        _deny();
      }
      rethrow;
    }
  }

  Future<PageResult<RecordEntry>> _fetch(String? token, CancelToken cancel) =>
      _checked(
        (current) => widget.repository.list(
          kind: widget.kind,
          active: current,
          page: token == null ? 0 : int.parse(token),
          cancel: cancel,
          search: _search,
          keyword: _keyword,
        ),
      );

  Future<RecordDetails> _load(CancelToken cancel) => _checked(
    (current) =>
        widget.repository.detail(widget.kind, current, widget.id, cancel),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_allowed) {
      _revoked = true;
      _disposeData();
    } else if (!_started) {
      _started = true;
      if (_detail) {
        _data.load();
      } else {
        _list.reload();
      }
    }
  }

  void _disposeData() {
    if (!_started) {
      return;
    }
    _started = false;
    if (_detail) {
      _data.dispose();
    } else {
      _list.dispose();
    }
  }

  @override
  void dispose() {
    _disposeData();
    super.dispose();
  }

  Future<void> _open(RecordEntry entry) async {
    // 새로고침과 추가 조회 중에는 권한 거절이 도착할 수 있어 기존 행을 열지 않는다.
    if (!_allowed ||
        _pending ||
        _opening ||
        _list.loading ||
        _list.refreshing ||
        _list.loadingMore ||
        !_list.items.contains(entry)) {
      return;
    }
    _opening = true;
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => RecordScreen(
            repository: widget.repository,
            kind: widget.kind,
            id: entry.id,
            onDenied: _deny,
          ),
        ),
      );
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = _detail ? widget.kind.title : widget.kind.label;
    if (!_allowed) {
      return NoAccessScreen(title: title);
    }
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(child: _detail ? _details() : _entries()),
    );
  }

  Widget _details() => ListenableBuilder(
    listenable: _data,
    builder: (context, _) {
      if (_data.loading) {
        return const LoadingView();
      }
      if (_data.error != null) {
        return ErrorView(error: _data.error!, onRetry: _data.load);
      }
      final details = _data.value;
      if (details == null) {
        return const LoadingView();
      }
      return RefreshIndicator(
        onRefresh: _data.load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(20),
          children: [
            Semantics(
              header: true,
              child: Text(
                details.heading,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            const SizedBox(height: 16),
            SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final entry in details.fields.entries)
                    InfoRow(label: entry.key, value: entry.value),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  void _switchSearch(ContractSearch next) {
    if (_search == next || !_allowed) {
      return;
    }
    setState(() {
      _search = next;
      _pending = false;
      _keyword = '';
    });
    _list.reload();
  }

  Widget _entries() {
    final contracts = widget.kind == RecordKind.contracts;
    return Column(
      children: [
        if (contracts) ...[
          Wrap(
            spacing: 8,
            children: [
              for (final field in ContractSearch.values)
                ChoiceChip(
                  label: Text(field.label),
                  selected: _search == field,
                  onSelected: (_) => _switchSearch(field),
                ),
            ],
          ),
          DebouncedSearchField(
            key: ValueKey(_search),
            label: '${_search.label} 검색',
            hint: _search == ContractSearch.address ? '주소 입력' : '이름 입력',
            onPending: () {
              if (!_allowed) {
                return;
              }
              setState(() => _pending = true);
              _list.invalidate();
            },
            onSearch: (value) {
              if (!_allowed) {
                return;
              }
              setState(() {
                _keyword = value;
                _pending = false;
              });
              _list.reload();
            },
          ),
        ],
        Expanded(
          child: _pending
              ? const Center(child: Text('검색어 입력 중…'))
              : PagedListBody<RecordEntry>(
                  list: _list,
                  emptyTitle: contracts
                      ? (_keyword.isEmpty ? '등록된 계약이 없습니다.' : '검색 결과가 없습니다.')
                      : '개인정보 요청 내역이 없습니다.',
                  itemBuilder: (context, entry) => SectionCard(
                    onTap: () => _open(entry),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                entry.title,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 6),
                              Text(entry.subtitle),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right),
                      ],
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}
