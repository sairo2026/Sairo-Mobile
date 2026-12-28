import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';

import '../../core/api_error.dart';
import '../../core/error_messages.dart';
import '../../core/paged_list.dart';
import '../../core/widgets/debounced_search_field.dart';
import '../../core/widgets/status_views.dart';
import '../auth/session_info.dart';
import '../auth/session_scope.dart';
import '../customers/customer_api.dart';
import '../customers/customer_list_screen.dart';
import '../properties/property_api.dart';
import '../properties/property_list_screen.dart';
import 'task_api.dart';

class TaskCreateScreen extends StatefulWidget {
  const TaskCreateScreen({
    super.key,
    required this.session,
    required this.repository,
    required this.customers,
    required this.properties,
  });
  final SessionInfo session;
  final TaskRepository repository;
  final CustomerRepository customers;
  final PropertyRepository properties;

  @override
  State<TaskCreateScreen> createState() => _TaskCreateScreenState();
}

class _TaskCreateScreenState extends State<TaskCreateScreen> {
  final _title = TextEditingController();
  final _date = TextEditingController(
    text: DateTime.now()
        .toUtc()
        .add(const Duration(hours: 9))
        .toIso8601String()
        .substring(0, 10),
  );
  final _time = TextEditingController();
  final _memo = TextEditingController();
  late final ResourceState<MyMembership> _self = ResourceState(
    fetch: (cancel) => widget.repository.myMembership(widget.session, cancel),
  );
  TaskMember? _member;
  CustomerSummary? _customer;
  PropertySummary? _property;
  bool _started = false;
  bool _saving = false;
  bool _forbidden = false;
  String? _error;
  CancelToken? _cancel;

  bool get _uncertain => widget.repository.needsCreateReview;
  bool get _restricted => widget.session.role == OfficeRole.deputy;
  bool get _permitted {
    final active = SessionScope.maybeOf(context) ?? widget.session;
    return !_forbidden &&
        canCreateTask(active) &&
        active.continuesAccessOf(widget.session);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started && _permitted) {
      _started = true;
      _self.load();
    }
  }

  @override
  void dispose() {
    _cancel?.cancel();
    _self.dispose();
    for (final controller in [_title, _date, _time, _memo]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _pick<T>(Widget screen, ValueChanged<T> select) async {
    if (_saving || _uncertain || _restricted || !_permitted) return;
    final picked = await Navigator.of(context)
        .push<T>(MaterialPageRoute<T>(builder: (_) => screen));
    if (mounted && picked != null && _permitted) {
      setState(() => select(picked));
    }
  }

  Future<void> _save() async {
    final self = _self.value;
    if (_saving || _uncertain || self == null || !_permitted) return;
    final draft = TaskDraft(
      title: _title.text,
      dueDate: _date.text,
      dueTime: _time.text,
      assigneeId: _member?.id ?? self.membershipId,
      memo: _memo.text,
      customerId: _customer?.customerId,
      propertyId: _property?.propertyId,
    );
    final invalid = draft.invalid;
    if (invalid != null) {
      setState(() => _error = invalid);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    final token = _cancel = CancelToken();
    try {
      final id = await widget.repository.createTask(
        draft: draft,
        session: widget.session,
        self: self,
        cancel: token,
      );
      if (mounted && _permitted) {
        Navigator.of(context).pop(id);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _forbidden = error is ApiError && error.statusCode == 403;
        if (!_uncertain) {
          _error =
              error is ApiError &&
                  (error.statusCode == 400 || error.statusCode == 422)
              ? '입력 내용과 담당자, 연결한 고객·매물의 상태를 다시 확인해 주세요.'
              : describeWriteError(error).message;
        }
      });
    }
  }

  Widget _field(
    TextEditingController controller,
    String key,
    String label, {
    int? length,
    int lines = 1,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextField(
        controller: controller,
        key: Key('task-$key'),
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
        maxLength: length,
        maxLines: lines,
        autocorrect: false,
        enableIMEPersonalizedLearning: false,
        enableSuggestions: false,
        enabled: !_saving && !_uncertain,
      ),
    );
  }

  Widget _choice(
    String label,
    String? value,
    VoidCallback? choose, {
    VoidCallback? clear,
  }) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: Text(value ?? '선택 안 함'),
      onTap: choose,
      trailing: clear != null
          ? IconButton(
              tooltip: '$label 연결 해제',
              onPressed: clear,
              icon: const Icon(Icons.close),
            )
          : choose == null
          ? null
          : const Icon(Icons.chevron_right),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_permitted) return const NoAccessScreen(title: '업무 만들기');
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('업무 만들기')),
        body: SafeArea(
          child: ListenableBuilder(
            listenable: _self,
            builder: (context, _) {
              final self = _self.value;
              if (_self.error != null) {
                return ErrorView(
                  error: _self.error!,
                  onRetry: classifyError(_self.error!) == ErrorKind.forbidden
                      ? null
                      : _self.load,
                );
              }
              if (self == null) return const LoadingView();
              final enabled = !_saving && !_uncertain;
              final other = _member != null && _member!.id != self.membershipId;
              return SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _field(_title, 'title', '할 일 제목', length: 200),
                    _choice(
                      '담당자',
                      other
                          ? _member!.name
                          : '본인 · ${widget.session.displayName}',
                      !enabled || _restricted
                          ? null
                          : () => _pick<TaskMember>(
                              _Assignees(
                                session: widget.session,
                                repository: widget.repository,
                                self: self.membershipId,
                              ),
                              (item) => _member = item,
                            ),
                    ),
                    if (other) const Text('업무를 만들면 선택한 담당자에게 알림이 갑니다.'),
                    const SizedBox(height: 16),
                    _field(_date, 'date', '예정일 (연도-월-일)'),
                    _field(_time, 'time', '예정 시간 (선택, 09:30)'),
                    if (!_restricted) ...[
                      _choice(
                        '관련 고객',
                        _customer?.name,
                        !enabled
                            ? null
                            : () => _pick<CustomerSummary>(
                                CustomerListScreen(
                                  repository: widget.customers,
                                  selecting: true,
                                ),
                                (item) => _customer = item,
                              ),
                        clear: enabled && _customer != null
                            ? () => setState(() => _customer = null)
                            : null,
                      ),
                      _choice(
                        '관련 매물',
                        _property?.name,
                        !enabled
                            ? null
                            : () => _pick<PropertySummary>(
                                PropertyListScreen(
                                  repository: widget.properties,
                                  customers: widget.customers,
                                  selecting: true,
                                ),
                                (item) => _property = item,
                              ),
                        clear: enabled && _property != null
                            ? () => setState(() => _property = null)
                            : null,
                      ),
                      const SizedBox(height: 16),
                    ],
                    _field(_memo, 'memo', '메모 (선택)', length: 2000, lines: 3),
                    if (_error != null)
                      Semantics(liveRegion: true, child: Text(_error!)),
                    if (_uncertain) ...[
                      const Text(
                        '저장 결과를 확인하지 못했습니다. 같은 업무를 다시 만들기 전에 목록에서 확인해 주세요.',
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('목록에서 확인하기'),
                      ),
                    ] else
                      FilledButton(
                        key: const Key('task-create-save'),
                        onPressed: enabled ? _save : null,
                        child: Text(_saving ? '저장 중' : '업무 생성'),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Assignees extends StatefulWidget {
  const _Assignees({
    required this.session,
    required this.repository,
    required this.self,
  });
  final SessionInfo session;
  final TaskRepository repository;
  final int self;
  @override
  State<_Assignees> createState() => _AssigneesState();
}

class _AssigneesState extends State<_Assignees> {
  late final ResourceState<List<TaskMember>> _members = ResourceState(
    fetch: (cancel) => widget.repository.assignees(widget.session, cancel),
  );
  String _query = '';
  bool _pending = false;
  @override
  void initState() {
    super.initState();
    _members.load();
  }

  @override
  void dispose() {
    _members.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.maybeOf(context) ?? widget.session;
    if (!canCreateTask(session) ||
        !session.continuesAccessOf(widget.session) ||
        session.role == OfficeRole.deputy) {
      return const NoAccessScreen(title: '담당자 선택');
    }
    return Scaffold(
      appBar: AppBar(title: const Text('담당자 선택')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _members,
          builder: (context, _) {
            if (_members.error != null) {
              return ErrorView(
                error: _members.error!,
                onRetry: classifyError(_members.error!) == ErrorKind.forbidden
                    ? null
                    : _members.load,
              );
            }
            final rows = _members.value;
            if (rows == null) return const LoadingView();
            final items = rows
                .where((e) => e.name.toLowerCase().contains(_query))
                .toList();
            return Column(
              children: [
                DebouncedSearchField(
                  label: '담당자 검색',
                  hint: '이름을 입력해 주세요.',
                  onPending: () => setState(() => _pending = true),
                  onSearch: (q) => setState(() {
                    _query = q.toLowerCase();
                    _pending = false;
                  }),
                ),
                Expanded(
                  child: _pending
                      ? const SizedBox.shrink()
                      : items.isEmpty
                      ? const Center(child: Text('일치하는 담당자가 없습니다.'))
                      : ListView.builder(
                          itemCount: items.length,
                          itemBuilder: (context, index) {
                            final item = items[index];
                            final role = item.role == OfficeRole.owner
                                ? '대표'
                                : '직원';
                            return ListTile(
                              title: Text(item.name),
                              subtitle: Text(
                                item.id == widget.self
                                    ? '$role · 본인'
                                    : '$role · 소속 번호 ${item.id}',
                              ),
                              onTap: () => Navigator.pop(context, item),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
