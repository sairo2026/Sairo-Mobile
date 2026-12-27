import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../core/paged_list.dart';
import '../../core/widgets/info_row.dart';
import '../../core/widgets/status_views.dart';
import '../auth/session_scope.dart';
import '../visits/visit_api.dart';
import '../visits/visit_screen.dart';
import 'calendar_api.dart';

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({
    super.key,
    required this.repository,
    required this.visits,
    required this.accessKey,
  });

  final CalendarRepository repository;
  final VisitRepository visits;
  final String accessKey;

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  DateTime _day = seoulDay(DateTime.now());

  void _select(DateTime day) {
    if (day.year < 1 || day.year > 9999) return;
    setState(() => _day = day);
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.maybeOf(context);
    if (session == null ||
        !session.canViewBusinessData ||
        session.officeId != widget.visits.officeId ||
        session.accessKey != widget.accessKey) {
      return const NoAccessScreen(title: '날짜별 일정');
    }
    return Scaffold(
      appBar: AppBar(title: const Text('날짜별 일정')),
      body: SafeArea(
        child: Column(
          children: [
            Semantics(
              header: true,
              liveRegion: true,
              child: Text('${formatCalendarDate(_day)} · 한국 시간'),
            ),
            Wrap(
              children: [
                TextButton(
                  onPressed: () =>
                      _select(_day.subtract(const Duration(days: 1))),
                  child: const Text('전날'),
                ),
                TextButton(
                  onPressed: () => _select(seoulDay(DateTime.now())),
                  child: const Text('오늘'),
                ),
                TextButton(
                  onPressed: () => _select(_day.add(const Duration(days: 1))),
                  child: const Text('다음 날'),
                ),
              ],
            ),
            Expanded(
              // 날짜가 바뀌면 직전 요청과 데이터도 함께 폐기한다.
              child: _DayView(
                key: ValueKey(_day),
                date: _day,
                repository: widget.repository,
                visits: widget.visits,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DayView extends StatefulWidget {
  const _DayView({
    required super.key,
    required this.date,
    required this.repository,
    required this.visits,
  });

  final DateTime date;
  final CalendarRepository repository;
  final VisitRepository visits;

  @override
  State<_DayView> createState() => _DayViewState();
}

class _DayViewState extends State<_DayView> {
  bool _more = false;
  late final ResourceState<DaySchedule> _state = ResourceState(
    fetch: (cancel) => widget.repository.fetch(
      widget.date,
      cancel,
      previous: _more ? _state.value : null,
    ),
  );

  Future<void> _load({bool more = false}) async {
    if (_state.loading) return;
    _more = more;
    await _state.load();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _state,
      builder: (context, _) {
        final error = _state.error;
        final schedule = _state.value;
        if (error is CalendarChanged) {
          return Center(
            child: ListView(
              padding: const EdgeInsets.all(20),
              shrinkWrap: true,
              children: [
                const Text('조회 중 방문 목록이 바뀌었습니다. 처음부터 다시 확인해 주세요.'),
                TextButton(onPressed: _load, child: const Text('일정 다시 불러오기')),
              ],
            ),
          );
        }
        if (error != null) {
          return ErrorView(
            error: error,
            onRetry: classifyError(error) == ErrorKind.forbidden ? null : _load,
          );
        }
        if (schedule == null || (_state.loading && !_more)) {
          return const LoadingView(label: '일정을 불러오는 중입니다.');
        }
        final visits = schedule.visits;
        final tasks = schedule.tasks;
        return RefreshIndicator(
          onRefresh: _load,
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            itemCount: 3 + visits.length + tasks.length,
            itemBuilder: (context, index) {
              if (index == 0) {
                return _heading(context, '방문 ${formatCount(schedule.total)}건');
              }
              if (index <= visits.length) {
                return _visit(context, visits[index - 1]);
              }
              if (index == visits.length + 1) {
                return visits.length < schedule.total
                    ? OutlinedButton(
                        onPressed: _state.loading
                            ? null
                            : () => _load(more: true),
                        child: Text(_state.loading ? '불러오는 중입니다' : '방문 더 보기'),
                      )
                    : const SizedBox(height: 8);
              }
              if (index == visits.length + 2) {
                return _heading(context, '업무 ${formatCount(tasks.length)}건');
              }
              final task = tasks[index - visits.length - 3];
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SectionCard(
                  child: Text('${task.time ?? '시간 미정'} · ${task.title}'),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _heading(BuildContext context, String label) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Semantics(
      header: true,
      child: Text(label, style: Theme.of(context).textTheme.titleMedium),
    ),
  );

  Widget _visit(BuildContext context, CalendarVisit visit) {
    final end = seoulDay(visit.end) == widget.date
        ? formatKstTime(visit.end)
        : formatKstDateTime(visit.end);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SectionCard(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => VisitDetailScreen(
              repository: widget.visits,
              id: visit.coordinationId,
            ),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(visit.property ?? '매물명 미등록'),
                  Text(
                    '${formatKstTime(visit.start)} ~ $end · ${visitResultLabel(visit.result)}',
                    style: const TextStyle(color: SairoColors.ink2),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, semanticLabel: '방문 조율 상세 보기'),
          ],
        ),
      ),
    );
  }
}
