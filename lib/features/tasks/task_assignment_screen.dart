import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';

import '../../core/api_error.dart';
import '../../core/paged_list.dart';
import '../../core/widgets/debounced_search_field.dart';
import '../../core/widgets/status_views.dart';
import '../auth/session_info.dart';
import '../auth/session_scope.dart';
import 'task_api.dart';

class TaskAssignmentScreen extends StatefulWidget {
  const TaskAssignmentScreen({
    super.key,
    required this.session,
    required this.task,
    required this.repository,
    required this.onWrite,
  });
  final SessionInfo session;
  final TaskItem task;
  final TaskRepository repository;
  final ValueChanged<Future<SaveOutcome?>> onWrite;

  @override
  State<TaskAssignmentScreen> createState() => _TaskAssignmentScreenState();
}

class _TaskAssignmentScreenState extends State<TaskAssignmentScreen> {
  late final ResourceState<TaskAssignment> _state = ResourceState(
    fetch: (cancel) =>
        widget.repository.assignment(widget.task, widget.session, cancel),
  );
  AssignmentAction _mode = AssignmentAction.reassign;
  final _selected = <int>{};
  String? _query = '';
  bool _started = false;
  bool _confirming = false;
  bool _lostAccess = false;
  CancelToken? _saving;
  Object? _error;

  SessionInfo get _active => SessionScope.maybeOf(context) ?? widget.session;
  bool get _allowed =>
      !_lostAccess &&
      _active.continuesAccessOf(widget.session) &&
      widget.task.canAssign(_active);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_allowed) {
      _lostAccess = true;
      _saving?.cancel();
      if (_started) {
        _state.dispose();
      }
      _started = false;
    } else if (!_started) {
      _started = true;
      _state.load();
    }
  }

  @override
  void dispose() {
    _saving?.cancel();
    if (_started) {
      _state.dispose();
    }
    super.dispose();
  }

  void _changeMode(AssignmentAction mode, TaskAssignment info) {
    if (_mode == mode) {
      return;
    }
    setState(() {
      _mode = mode;
      _query = '';
      _selected.clear();
      if (mode == AssignmentAction.share) {
        _selected.addAll(info.shared);
      }
    });
  }

  Future<void> _save(TaskAssignment info) async {
    if (!_confirming ||
        _saving != null ||
        _error != null ||
        !_allowed ||
        !info.allows(_mode, _selected)) {
      return;
    }
    final settled = Completer<SaveOutcome?>();
    final cancel = CancelToken();
    setState(() => _saving = cancel);
    widget.onWrite(settled.future);
    SaveOutcome? outcome = SaveOutcome.unknown;
    try {
      await info.save(_active, _mode, _selected, cancel);
      outcome = null;
      if (mounted && _allowed) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('담당자 정보를 변경했습니다.')));
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (error is ApiError) {
        outcome = error.writeOutcome();
      }
      if (mounted && _allowed) {
        setState(() {
          _error = error;
          _saving = null;
        });
      }
    } finally {
      settled.complete(outcome);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_allowed) {
      return const NoAccessScreen(title: '담당자 관리');
    }
    return PopScope(
      canPop: _saving == null,
      child: Scaffold(
        appBar: AppBar(title: const Text('담당자 관리')),
        body: SafeArea(
          child: ListenableBuilder(
            listenable: _state,
            builder: (context, _) {
              if (_error != null) {
                return ErrorView(
                  error: _error!,
                  isWrite: true,
                  secondaryLabel: '목록에서 확인하기',
                  onSecondary: () => Navigator.of(context).pop(),
                );
              }
              if (_state.loading) {
                return const LoadingView();
              }
              final error = _state.error;
              if (error != null) {
                return ErrorView(
                  error: error,
                  onRetry:
                      error is ApiError &&
                          const {403, 404, 409}.contains(error.statusCode)
                      ? null
                      : _state.load,
                );
              }
              final info = _state.value;
              if (info == null) {
                return const LoadingView();
              }
              return _editor(info);
            },
          ),
        ),
      ),
    );
  }

  String _label(TaskAssignment info, int id) {
    final member = info.members[id];
    if (member == null) {
      return '현재 선택 불가 · 소속 $id';
    }
    final role = member.role == OfficeRole.owner ? '대표' : '직원';
    return '${member.name} · $role · 소속 $id${id == info.self ? ' (나)' : ''}';
  }

  String _names(TaskAssignment info, Set<int> ids) =>
      ids.isEmpty ? '없음' : ids.map((id) => _label(info, id)).join(', ');

  String _summary(TaskAssignment info) => switch (_mode) {
    AssignmentAction.reassign =>
      '담당자를 ${_names(info, _selected)} 님으로 바꿉니다. 새 담당자에게 알림이 갈 수 있습니다.',
    AssignmentAction.claim => '내가 공유 업무를 맡습니다. 기존 담당자에게 알림이 갈 수 있습니다.',
    AssignmentAction.recall => '직전 담당자에게 업무를 돌려줍니다. 그 담당자가 없거나 맡을 수 없으면 내가 담당하게 됩니다. 회수할 수 없는 경우 서버가 변경을 거절합니다.',
    AssignmentAction.share =>
      '공동 담당을 다음과 같이 변경합니다. 새 공동 담당자에게 알림이 갈 수 있습니다.\n추가 · ${_names(info, _selected.difference(info.shared))}\n해제 · ${_names(info, info.shared.difference(_selected))}',
  };

  Widget _editor(TaskAssignment info) {
    final share = _mode == AssignmentAction.share;
    final search = share || _mode == AssignmentAction.reassign;
    final unavailable = info.shared.where((id) => !info.canShareWith(id));
    final visible = info.members.values
        .where(
          (member) =>
              (share
                  ? info.canShareWith(member.id)
                  : member.id != widget.task.assigneeId) &&
              _query != null &&
              member.name.toLowerCase().contains(_query!),
        )
        .toList();
    final canSave = info.allows(_mode, _selected);
    final current = widget.task.assigneeId!;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          widget.task.title,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 12),
        Text(
          '현재 담당자 · ${info.members.containsKey(current) ? _label(info, current) : widget.task.assigneeName}',
        ),
        if (widget.task.hasWorkFields)
          Text('현재 공동 담당 · ${_names(info, info.shared)}'),
        if (widget.task.shared == true)
          Text(
            widget.task.claimed == true
                ? '누군가 맡은 공유 업무입니다.'
                : '아직 맡기 전인 공유 업무입니다.',
          ),
        const SizedBox(height: 16),
        if (info.needsReview) ...[
          const Text(
            '이전 변경 결과가 미확정입니다. 다시 읽은 담당자와 공동 담당을 먼저 확인해 주세요. 이미 반영된 변경을 반복하지 마세요.',
          ),
          FilledButton(
            onPressed: () => setState(info.confirmReview),
            child: const Text('최신 담당 정보를 확인했습니다'),
          ),
        ] else if (_confirming) ...[
          Text(_summary(info)),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _saving == null && canSave ? () => _save(info) : null,
            child: Text(_saving == null ? '변경 확정' : '저장 중…'),
          ),
          TextButton(
            onPressed: _saving == null
                ? () => setState(() {
                    _confirming = false;
                    _query = '';
                  })
                : null,
            child: const Text('취소'),
          ),
        ] else ...[
          Wrap(
            spacing: 8,
            children: [
              for (final entry in {
                AssignmentAction.reassign: '담당자 변경',
                if (widget.task.hasWorkFields) AssignmentAction.share: '공동 담당',
                if (info.canRecall) AssignmentAction.recall: '배정 회수',
                if (info.canClaim) AssignmentAction.claim: '내가 맡기',
              }.entries)
                ChoiceChip(
                  label: Text(entry.value),
                  selected: _mode == entry.key,
                  onSelected: (_) => _changeMode(entry.key, info),
                ),
            ],
          ),
          if (search) ...[
            DebouncedSearchField(
              key: ValueKey(_mode),
              label: '담당자 검색',
              hint: '이름 입력',
              onPending: () => setState(() => _query = null),
              onSearch: (value) => setState(() => _query = value.toLowerCase()),
            ),
            if (share)
              Text('공동 담당 ${_selected.length}/20명 · 목록을 비우면 모두 해제됩니다.'),
            if (share && unavailable.isNotEmpty) ...[
              const Text('현재 공동 담당 자격이 없는 구성원이 있습니다. 변경하려면 해제할 소속을 확인해 주세요.'),
              for (final id in unavailable)
                CheckboxListTile(
                  title: Text('소속 $id 공동 담당 해제'),
                  value: !_selected.contains(id),
                  onChanged: (remove) => setState(() {
                    if (remove == true) {
                      _selected.remove(id);
                    } else {
                      _selected.add(id);
                    }
                  }),
                ),
            ],
            Text('선택 · ${_names(info, _selected)}'),
            if (_query == null)
              const Text('이름 입력 중…')
            else if (visible.isEmpty)
              const Text('선택할 수 있는 구성원이 없습니다.'),
            for (final member in visible)
              CheckboxListTile(
                title: Text(_label(info, member.id)),
                value: _selected.contains(member.id),
                onChanged: (checked) => setState(() {
                  if (!share) {
                    _selected.clear();
                  }
                  if (checked == true) {
                    _selected.add(member.id);
                  } else {
                    _selected.remove(member.id);
                  }
                }),
              ),
          ],
          FilledButton(
            onPressed: canSave && _query != null
                ? () => setState(() => _confirming = true)
                : null,
            child: Text(
              share
                  ? '공동 담당 저장'
                  : _mode == AssignmentAction.reassign
                  ? '담당자 저장'
                  : '변경 내용 확인',
            ),
          ),
        ],
      ],
    );
  }
}
