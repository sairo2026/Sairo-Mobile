import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../core/paged_list.dart';
import '../../core/widgets/info_row.dart';
import '../../core/widgets/paged_list_body.dart';
import '../../core/widgets/status_views.dart';
import '../auth/session_scope.dart';
import 'visit_api.dart';

bool _allowed(BuildContext context, VisitRepository repository) {
  final session = SessionScope.maybeOf(context);
  return session != null &&
      session.canViewBusinessData &&
      session.officeId == repository.officeId;
}

class VisitListScreen extends StatefulWidget {
  const VisitListScreen({super.key, required this.repository});
  final VisitRepository repository;
  @override
  State<VisitListScreen> createState() => _VisitListScreenState();
}

class _VisitListScreenState extends State<VisitListScreen> {
  VisitFilter _filter = VisitFilter.pending;
  late final _list = PagedList<Visit>(
    fetch: (token, cancel) => widget.repository.list(
      _filter,
      token == null ? 0 : int.parse(token),
      cancel,
    ),
    idOf: (visit) => visit.id,
  );

  @override
  void initState() {
    super.initState();
    _list.reload();
  }

  @override
  void dispose() {
    _list.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_allowed(context, widget.repository)) {
      return const NoAccessScreen(title: '방문 조율');
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '방문 조율',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final filter in VisitFilter.values)
                  ChoiceChip(
                    label: Text(filter.label),
                    selected: filter == _filter,
                    onSelected: (_) {
                      if (filter == _filter) return;
                      setState(() => _filter = filter);
                      _list.reload();
                    },
                  ),
              ],
            ),
            Expanded(
              child: PagedListBody<Visit>(
                list: _list,
                emptyTitle: '이 상태에 해당하는 방문 조율이 없습니다.',
                itemBuilder: (context, visit) => SectionCard(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => VisitDetailScreen(
                        repository: widget.repository,
                        id: visit.id,
                      ),
                    ),
                  ),
                  child: _Summary(visit: visit),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.visit});
  final Visit visit;

  @override
  Widget build(BuildContext context) {
    final names = visit.properties.values;
    const meta = TextStyle(fontSize: 13, color: SairoColors.ink2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          visit.statusLabel,
          style: const TextStyle(fontSize: 12, color: SairoColors.primary),
        ),
        const SizedBox(height: 6),
        Text(
          names.isEmpty
              ? '후보 매물 없음'
              : names.length == 1
              ? names.first
              : '${names.first} 외 ${names.length - 1}건',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Text(
          '고객 ${visit.customerLabel} · 담당 ${visit.managerLabel}',
          style: meta,
        ),
        Text(
          '${formatCalendarDate(visit.start)} ~ ${formatCalendarDate(visit.end)}',
          style: meta,
        ),
      ],
    );
  }
}

class VisitDetailScreen extends StatefulWidget {
  const VisitDetailScreen({super.key, required this.repository, required this.id});
  final VisitRepository repository;
  final int id;
  @override
  State<VisitDetailScreen> createState() => _VisitDetailState();
}

String _times(List<VisitTime> times) => times.isEmpty
    ? '등록된 시간 없음'
    : times
          .map(
            (time) =>
                '${formatKstDateTime(time.start)} ~ ${formatKstDateTime(time.end)}',
          )
          .join('\n');

class _VisitDetailState extends State<VisitDetailScreen> {
  late final _state = ResourceState<VisitDetails>(
    fetch: (cancel) => widget.repository.detail(widget.id, cancel),
  );
  @override
  void initState() {
    super.initState();
    _state.load();
  }

  @override
  void dispose() {
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_allowed(context, widget.repository)) {
      return const NoAccessScreen(title: '방문 조율 상세');
    }
    return Scaffold(
      appBar: AppBar(title: const Text('방문 조율 상세')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _state,
          builder: (context, _) {
            final data = _state.value;
            final error = _state.error;
            if (error != null) {
              return ErrorView(
                error: error,
                onRetry: classifyError(error) == ErrorKind.forbidden
                    ? null
                    : _state.load,
              );
            }
            if (data == null) return const LoadingView();
            return RefreshIndicator(
              onRefresh: _state.load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                children: [
                  _Summary(visit: data.visit),
                  const SizedBox(height: 16),
                  if (data.respondedAt != null)
                    InfoRow(
                      label: '고객 회신',
                      value: formatKstDateTime(data.respondedAt!),
                    ),
                  InfoRow(label: '고객 가능 시간', value: _times(data.preferences)),
                  if (data.schedule.isNotEmpty)
                    const Text(
                      '방문 일정',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  for (final item in data.schedule)
                    InfoRow(
                      label:
                          data.visit.properties[item.candidateId] ?? '이전 후보 매물',
                      value: [
                        item.resultLabel,
                        if (item.result == 'SCHEDULED' &&
                            item.state == 'RESCHEDULE_REQUIRED')
                          '재조율 필요',
                        if (item.state != 'RESCHEDULE_REQUIRED' &&
                            item.state != 'VALID')
                          '상태 확인 필요',
                        if (item.start == null)
                          '시간 미정'
                        else
                          '${formatKstDateTime(item.start!)} ~ ${formatKstDateTime(item.end!)}',
                      ].join('\n'),
                    ),
                  for (final candidate in data.candidates)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: SectionCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              data.visit.properties[candidate.id]!,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (candidate.closed)
                              const Text('거래 종료')
                            else ...[
                              InfoRow(
                                label: '방문 소요 시간',
                                value: '${candidate.duration}분',
                              ),
                              if (data.showsApplicableTimes(candidate.id))
                                InfoRow(
                                  label: '신청 가능 시간',
                                  value: candidate.available.isEmpty
                                      ? '현재 신청할 수 있는 시간 없음'
                                      : _times(candidate.available),
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
