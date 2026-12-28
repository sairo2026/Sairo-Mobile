import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/api_error.dart';
import '../../core/format.dart';
import '../../core/paged_list.dart';
import '../../core/widgets/info_row.dart';
import '../../core/widgets/paged_list_body.dart';
import '../../core/widgets/status_views.dart';
import '../auth/session_info.dart';
import '../auth/session_scope.dart';
import '../customers/customer_api.dart';
import '../properties/property_api.dart';
import 'task_create_screen.dart';
import 'task_api.dart';
import 'task_detail_screen.dart';

/// 업무 목록. 중개보조원은 서버가 본인 업무만 주므로 담당자 조건을 보내지 않고,
/// 대표·소속공인중개사는 전체 업무 또는 내 업무로 거를 수 있다.
class TaskListScreen extends StatefulWidget {
  const TaskListScreen({
    super.key,
    required this.session,
    required this.repository,
    this.customers,
    this.properties,
  });

  final SessionInfo session;
  final TaskRepository repository;
  final CustomerRepository? customers;
  final PropertyRepository? properties;

  @override
  State<TaskListScreen> createState() => _TaskListScreenState();
}

class _TaskListScreenState extends State<TaskListScreen> {
  late final PagedList<TaskItem> _list = PagedList(
    fetch: _fetch,
    idOf: (task) => task.taskId,
  );
  TaskStatusFilter _status = TaskStatusFilter.todo;
  bool _mine = false;
  bool _checkingWrite = false;
  bool _writeOutcomeUnknown = false;
  MyMembership? _membership;

  bool get _canFilterAssignee => widget.session.role != OfficeRole.deputy;

  @override
  void initState() {
    super.initState();
    if (widget.repository.needsCreateReview) {
      _status = TaskStatusFilter.all;
    }
    _list.reload();
  }

  @override
  void dispose() {
    _list.dispose();
    super.dispose();
  }

  Future<PageResult<TaskItem>> _fetch(String? token, CancelToken cancel) async {
    int? assignee;
    if (_canFilterAssignee && _mine) {
      // 내 소속 번호를 확인하기 전에는 담당자 조건 없이 목록을 부르지 않는다.
      final membership =
          _membership ??
          await widget.repository.myMembership(widget.session, cancel);
      _membership = membership;
      assignee = membership.membershipId;
    }
    return widget.repository.list(
      page: token == null ? 0 : int.parse(token),
      status: _status,
      officeId: widget.session.officeId,
      assigneeMembershipId: assignee,
      cancel: cancel,
    );
  }

  void _selectStatus(TaskStatusFilter status) {
    if (status == _status) {
      return;
    }
    setState(() => _status = status);
    _list.reload();
  }

  void _selectMine(bool mine) {
    if (mine == _mine) {
      return;
    }
    setState(() => _mine = mine);
    _list.reload();
  }

  Future<void> _create() async {
    final active = SessionScope.maybeOf(context) ?? widget.session;
    if (!active.continuesAccessOf(widget.session) ||
        !canCreateTask(active) ||
        widget.repository.needsCreateReview ||
        widget.repository.creating) {
      return;
    }
    final saved = await Navigator.of(context).push<int>(
      MaterialPageRoute<int>(
        builder: (_) => TaskCreateScreen(
          session: active,
          repository: widget.repository,
          customers: widget.customers!,
          properties: widget.properties!,
        ),
      ),
    );
    if (!mounted ||
        !(SessionScope.maybeOf(context) ?? widget.session).continuesAccessOf(
          active,
        )) {
      return;
    }
    if (saved == null && !widget.repository.needsCreateReview) return;
    setState(() {
      _status = widget.repository.needsCreateReview
          ? TaskStatusFilter.all
          : TaskStatusFilter.todo;
      _mine = false;
    });
    await _list.reload();
    if (mounted && saved != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('업무를 만들었습니다.')));
    }
  }

  Future<void> _open(TaskItem task) async {
    Future<SaveOutcome?>? pendingWrite;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TaskDetailScreen(
          task: task,
          session: widget.session,
          repository: widget.repository,
          onWrite: (settlement) => pendingWrite = settlement,
        ),
      ),
    );
    final settlement = pendingWrite;
    if (!mounted || settlement == null) return;
    setState(() => _checkingWrite = true);
    final outcome = await settlement;
    if (!mounted) return;
    final session = SessionScope.maybeOf(context) ?? widget.session;
    if (session.continuesAccessOf(widget.session)) {
      // 담당자 변경이 실제로 처리되면 '내 업무'에서는 해당 업무가 사라진다.
      if (widget.repository.needsAssignmentReview(task.taskId)) {
        setState(() {
          _mine = false;
          _status = TaskStatusFilter.all;
        });
      }
      await _list.reload();
    }
    if (!mounted) return;
    setState(() {
      _checkingWrite = false;
      _writeOutcomeUnknown = outcome == SaveOutcome.unknown;
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.maybeOf(context) ?? widget.session;
    if (!session.canViewBusinessData ||
        !session.continuesAccessOf(widget.session)) {
      return const NoAccessScreen(title: '업무');
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('업무'),
        actions: [
          if (canCreateTask(session) &&
              widget.customers != null &&
              widget.properties != null &&
              !widget.repository.needsCreateReview)
            TextButton(
              key: const Key('task-create'),
              onPressed: _checkingWrite ? null : _create,
              child: const Text('업무 만들기'),
            ),
        ],
      ),
      body: SafeArea(
        child: _checkingWrite
            ? const LoadingView(label: '업무 변경 결과를 확인하는 중입니다.')
            : _buildList(),
      ),
    );
  }

  Widget _buildList() {
    return Column(
      children: [
        if (widget.repository.needsCreateReview)
          ListenableBuilder(
            listenable: _list,
            builder: (context, _) {
              final ready =
                  widget.repository.canConfirmCreateReview &&
                  _status == TaskStatusFilter.all &&
                  !_mine &&
                  _list.loaded &&
                  !_list.hasNext &&
                  _list.items.length == _list.total &&
                  !_list.loading &&
                  !_list.refreshing &&
                  !_list.loadingMore &&
                  _list.error == null &&
                  _list.refreshError == null &&
                  _list.moreError == null;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  children: [
                    Text(
                      ready && widget.repository.matchingTasks > 0
                          ? '입력 내용과 일치하는 업무가 ${widget.repository.matchingTasks}건 있습니다. 목록에서 확인해 주세요.'
                          : '업무 생성 결과가 확실하지 않습니다. 전체 상태에서 마지막 업무까지 확인해 주세요.',
                    ),
                    TextButton(
                      onPressed: ready
                          ? () =>
                                setState(widget.repository.confirmCreateReview)
                          : null,
                      child: const Text('전체 업무 목록을 확인했습니다'),
                    ),
                  ],
                ),
              );
            },
          ),
        if (_writeOutcomeUnknown)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text('업무 변경 결과를 확인하지 못했습니다. 목록의 최신 상태를 확인해 주세요.'),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                children: [
                  for (final status in TaskStatusFilter.values)
                    ChoiceChip(
                      key: Key('task-status-${status.name}'),
                      label: Text(status.label),
                      selected: _status == status,
                      onSelected: (_) => _selectStatus(status),
                    ),
                ],
              ),
              if (_canFilterAssignee)
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      key: const Key('task-assignee-all'),
                      label: const Text('전체 담당자'),
                      selected: !_mine,
                      onSelected: (_) => _selectMine(false),
                    ),
                    ChoiceChip(
                      key: const Key('task-assignee-mine'),
                      label: const Text('내 업무'),
                      selected: _mine,
                      onSelected: (_) => _selectMine(true),
                    ),
                  ],
                )
              else
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    '본인에게 배정된 업무만 보입니다.',
                    style: TextStyle(color: SairoColors.ink2),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: PagedListBody<TaskItem>(
            list: _list,
            emptyTitle: '표시할 업무가 없습니다.',
            emptyBody: _mine
                ? '내 업무 가운데 이 조건에 맞는 업무가 없습니다.'
                : '선택한 조건에 맞는 업무가 없습니다.',
            summary: ListenableBuilder(
              listenable: _list,
              builder: (context, _) {
                final total = _list.total;
                return total == null
                    ? const SizedBox.shrink()
                    : Text(
                        '총 ${formatCount(total)}건',
                        style: const TextStyle(color: SairoColors.ink2),
                      );
              },
            ),
            itemBuilder: (context, task) =>
                _TaskCard(task: task, onTap: () => _open(task)),
          ),
        ),
      ],
    );
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard({required this.task, required this.onTap});

  final TaskItem task;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final due =
        '${formatCalendarDate(task.dueDate)}'
        '${task.dueTime == null ? '' : ' ${task.dueTime}'}까지';
    final meta = [
      due,
      if (task.statusLabel != null) task.statusLabel!,
      if (task.assigneeName.isNotEmpty) task.assigneeName,
    ].join(' · ');
    return SectionCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            task.title,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
          ),
          const SizedBox(height: 4),
          Text(meta, style: const TextStyle(color: SairoColors.ink2)),
          if (task.sourceLabel != null && task.sourceType != 'MANUAL')
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                task.sourceLabel!,
                style: const TextStyle(color: SairoColors.ink2, fontSize: 13),
              ),
            ),
        ],
      ),
    );
  }
}
