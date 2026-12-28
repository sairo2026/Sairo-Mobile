import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/api_error.dart';
import '../../core/error_messages.dart';
import '../../core/format.dart';
import '../../core/widgets/info_row.dart';
import '../../core/widgets/status_views.dart';
import '../auth/session_info.dart';
import '../auth/session_scope.dart';
import 'task_api.dart';
import 'task_assignment_screen.dart';

/// 업무 상세. 서버에 단건 조회 경로가 없어 목록의 버전으로 상태만 바꾼다.
class TaskDetailScreen extends StatefulWidget {
  const TaskDetailScreen({
    super.key,
    required this.task,
    required this.session,
    required this.repository,
    required this.onWrite,
  });

  final TaskItem task;
  final SessionInfo session;
  final TaskRepository repository;
  final ValueChanged<Future<SaveOutcome?>> onWrite;

  @override
  State<TaskDetailScreen> createState() => _TaskDetailScreenState();
}

class _TaskDetailScreenState extends State<TaskDetailScreen> {
  TaskCompletion? _completion;
  ApiError? _error;
  bool _saving = false;
  bool _needsReadback = false;
  bool _forbidden = false;

  String get _status => _completion?.status ?? widget.task.status;
  int? get _version => _completion?.version ?? widget.task.version;

  bool _canView(SessionInfo session) =>
      !_forbidden &&
      session.canViewBusinessData &&
      session.continuesAccessOf(widget.session) &&
      (widget.task.officeId == null ||
          widget.task.officeId == session.officeId);

  bool _canChange(SessionInfo session) =>
      _canView(session) &&
      !session.isReadOnlyOffice &&
      widget.task.officeId != null &&
      _version != null &&
      (_status == 'TODO' || _status == 'DONE');

  Future<void> _manage() async {
    final active = SessionScope.maybeOf(context) ?? widget.session;
    if (_saving ||
        _needsReadback ||
        _completion != null ||
        !_canView(active) ||
        !widget.task.canAssign(active)) {
      return;
    }
    var wrote = false;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TaskAssignmentScreen(
          session: active,
          task: widget.task,
          repository: widget.repository,
          onWrite: (future) {
            wrote = true;
            widget.onWrite(future);
          },
        ),
      ),
    );
    // 저장을 시도했다면 뒤로 가더라도 이전 버전의 상세를 다시 쓰지 않는다.
    if (mounted && wrote && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _changeCompletion() async {
    final session = SessionScope.maybeOf(context) ?? widget.session;
    if (_saving || _needsReadback || !_canChange(session)) return;
    // 뒤로 가더라도 서버 응답을 받은 뒤 목록을 갱신한다.
    final settled = Completer<SaveOutcome?>();
    widget.onWrite(settled.future);
    SaveOutcome? outcome = SaveOutcome.unknown;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final completion = await widget.repository.setCompletion(
        taskId: widget.task.taskId,
        officeId: widget.task.officeId!,
        version: _version!,
        complete: _status == 'TODO',
      );
      outcome = null;
      if (!mounted ||
          !_canView(SessionScope.maybeOf(context) ?? widget.session)) {
        return;
      }
      setState(() => _completion = completion);
    } on RequestCancelledException {
      if (mounted) setState(() => _needsReadback = true);
    } on ApiError catch (error) {
      outcome = error.writeOutcome();
      if (!mounted ||
          !_canView(SessionScope.maybeOf(context) ?? widget.session)) {
        return;
      }
      setState(() {
        _forbidden = error.statusCode == 403;
        _needsReadback =
            error.code == 'VERSION_CONFLICT' ||
            error.statusCode == 404 ||
            error.isWriteOutcomeUnknown;
        _error = error;
      });
    } finally {
      settled.complete(outcome);
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.maybeOf(context) ?? widget.session;
    if (!_canView(session)) return const NoAccessScreen(title: '업무 상세');
    final task = widget.task;
    final completion = _completion;
    final statusLabel = taskStatusLabel(_status);
    final completionAction = _status == 'DONE' ? '완료 취소' : '완료 처리';
    final completedAt = completion == null
        ? task.completedAt
        : completion.completedAt;
    final error = _error;
    final due =
        '${formatCalendarDate(task.dueDate)}'
        '${task.dueTime == null ? '' : ' ${task.dueTime}'}';
    return Scaffold(
      appBar: AppBar(title: const Text('업무 상세')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Semantics(
              header: true,
              child: Text(
                task.title,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            const SizedBox(height: 12),
            if (statusLabel != null) InfoRow(label: '상태', value: statusLabel),
            InfoRow(label: '마감', value: due),
            if (completedAt != null)
              InfoRow(label: '완료 시각', value: formatKstDateTime(completedAt)),
            if (task.assigneeName.isNotEmpty)
              InfoRow(label: '담당자', value: task.assigneeName),
            if (task.sourceLabel != null)
              InfoRow(label: '종류', value: task.sourceLabel!),
            if (task.relatedCustomerName != null)
              InfoRow(label: '관련 고객', value: task.relatedCustomerName!),
            if (task.relatedPropertyName != null)
              InfoRow(label: '관련 매물', value: task.relatedPropertyName!),
            if (task.memo != null) ...[
              const SizedBox(height: 8),
              const Text('메모', style: TextStyle(color: SairoColors.ink2)),
              const SizedBox(height: 4),
              Text(task.memo!),
            ],
            if (error != null || _needsReadback) ...[
              const SizedBox(height: 16),
              ErrorBanner(
                copy: error == null
                    ? const ErrorCopy('업무 변경 결과를 확인하지 못했습니다.')
                    : describeError(error),
                extra: _needsReadback ? '업무 목록에서 최신 상태를 확인해 주세요.' : null,
              ),
            ],
            if (_completion == null && task.canAssign(session)) ...[
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: _saving || _needsReadback ? null : _manage,
                child: const Text('담당자 관리'),
              ),
            ],
            if (_canChange(session)) ...[
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _saving || _needsReadback ? null : _changeCompletion,
                child: Text(_saving ? '저장 중…' : completionAction),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
