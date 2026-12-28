import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../core/paged_list.dart';
import '../../core/widgets/info_row.dart';
import '../../core/widgets/status_views.dart';
import '../auth/session_info.dart';
import '../home/home_summary.dart';

export '../../core/format.dart' show formatKstDateTime;

/// 접근 상태별 안내. [webNote]는 그 상태에서 웹으로 실제 할 수 있는 일을 알릴 때만 붙인다.
/// 접근이 끝난 상태(REMOVED·RETURN_EXPIRED)와 웹에서도 할 일이 없는 대기 상태에는 붙이지 않는다.
class AccessNotice {
  const AccessNotice(this.title, this.body, {this.webNote});

  final String title;
  final String body;
  final String? webNote;

  String get description => webNote == null ? body : '$body $webNote';

  /// 업무 화면을 열 수 없는 이유를 알리는 안내. 접근 상태가 `ACTIVE`이면 역할을 알 수 있을 때 업무 화면이
  /// 열리므로(홈이 이 안내를 보이지 않는다) 이 안내는 역할을 확인하지 못한 경우에만 쓰인다.
  static AccessNotice of(SessionInfo session) {
    final owner = session.roleGroup == 'OWNER';
    final returnEnds = session.returnPeriodEndsAt;
    if (session.reconsentRequired) {
      return const AccessNotice(
        '약관 재동의가 필요합니다',
        '개정된 약관에 다시 동의해야 업무를 이어갈 수 있습니다.',
        webNote: '동의는 사이로 웹(PC·모바일 브라우저)에서 할 수 있습니다. '
            '동의한 뒤 앱에서 다시 로그인하면 이용할 수 있습니다.',
      );
    }
    return switch (session.accessCondition) {
      AccessCondition.active => const AccessNotice(
          '계정의 역할을 확인하지 못했습니다',
          '이 계정으로는 이 앱에서 열 수 있는 업무 화면이 없습니다.',
        ),
      AccessCondition.preVerification => const AccessNotice(
          '사무소 설정이 필요합니다',
          '사무소를 만들거나 참여 요청을 마쳐야 업무를 시작할 수 있습니다.',
          webNote: '대표의 사무소 등록은 사이로 웹(PC·모바일 브라우저)에서 신청해 주세요.',
        ),
      // 서버는 이 상태(소속 전)에서 role·roleGroup을 내리지 않는다(null). 신청자 본인이라 역할과 무관하게 안내한다.
      AccessCondition.officeUnderReview => const AccessNotice(
          '사무소 인증을 심사하고 있습니다',
          '심사 중에는 업무 데이터를 사용할 수 없습니다.',
          webNote: '사무소 심사 상태 확인과 보완 서류 제출은 사이로 웹(PC·모바일 브라우저)에서 할 수 있습니다.',
        ),
      AccessCondition.verifiedUnpaid => AccessNotice(
          owner ? '사무소 이용 시작이 필요합니다' : '대표의 이용 시작을 기다리고 있습니다',
          owner
              ? '사무소 인증은 끝났지만 아직 업무 기능을 사용할 수 없습니다.'
              : '사무소 인증은 끝났습니다. 대표가 이용을 시작해야 업무 기능을 쓸 수 있습니다.',
          webNote: owner ? '이용 시작은 사이로 웹(PC·모바일 브라우저)의 구독·결제에서 할 수 있습니다.' : null,
        ),
      // 서버는 미납 제한과 구독 종료 후 반환 기간을 모두 PAYMENT_OVERDUE로 주고,
      // 반환 기간일 때만 returnPeriodEndsAt을 함께 보낸다.
      AccessCondition.paymentOverdue when returnEnds != null => AccessNotice(
          '구독이 종료되어 데이터 반환 기간입니다',
          '${formatKstDateTime(returnEnds)}까지만 기존 내용을 볼 수 있고 새 내용은 저장할 수 없습니다.',
          webNote: '조회와 허용된 내보내기는 사이로 웹(PC·모바일 브라우저)에서 할 수 있습니다.',
        ),
      AccessCondition.paymentOverdue => AccessNotice(
          '결제가 지연되어 읽기만 가능합니다',
          '새 내용을 저장할 수 없습니다.',
          webNote: owner
              ? '기존 내용 조회와 결제는 사이로 웹(PC·모바일 브라우저)에서 할 수 있습니다.'
              : '기존 내용 조회는 사이로 웹(PC·모바일 브라우저)에서 할 수 있습니다.',
        ),
      AccessCondition.authRevoked => AccessNotice(
          session.restrictionReason == 'REVERIFICATION_SUSPENDED'
              ? '재인증이 중단되어 접근이 제한되었습니다'
              : '사무소 인증이 회수되어 접근이 제한되었습니다',
          owner
              ? '업무 화면을 사용할 수 없습니다.'
              : '대표가 인증을 정리할 때까지 사무소 데이터를 볼 수 없습니다.',
          webNote: owner ? '인증 소명과 구독·결제는 사이로 웹(PC·모바일 브라우저)에서 할 수 있습니다.' : null,
        ),
      AccessCondition.removed => AccessNotice(
          switch (session.removalReason) {
            'RESIGNED' => '사무소에서 나가셨습니다',
            'SUSPENDED' => '사무소 접근이 정지되었습니다',
            _ => '사무소에서 내보내졌습니다',
          },
          '이전 사무소 데이터는 더 이상 볼 수 없습니다.',
        ),
      AccessCondition.returnExpired => const AccessNotice(
          '데이터 반환 기간이 끝났습니다',
          '사무소 업무 데이터에는 더 이상 접근할 수 없습니다.',
        ),
      null => const AccessNotice('계정 상태를 확인했습니다', '이 앱에서 아직 표시하지 못하는 상태입니다.'),
    };
  }
}


/// 홈에서 업무 목록 요약에 보이는 최대 건수.
const _homeTaskPreview = 5;

/// 로그인 뒤 첫 화면. 세션 확인 결과(내 이름·사무소·역할)는 항상 보이고, 업무 데이터를 볼 수 있는 계정이면
/// 오늘 방문 일정과 오늘까지 마감인 미완료 업무 요약을 서버에서 받아 함께 보인다.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.session,
    required this.repository,
    required this.onOpenTasks,
    required this.onOpenCalendar,
    this.onOpenOffice,
    this.onRefreshAccess,
  });

  final SessionInfo session;
  final HomeRepository repository;
  final VoidCallback onOpenCalendar;
  final VoidCallback? onOpenOffice;
  final VoidCallback? onRefreshAccess;
  final VoidCallback onOpenTasks;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final ResourceState<HomeSummary> _summary = ResourceState(
    fetch: (CancelToken cancel) => widget.repository.fetch(cancel),
  );

  @override
  void initState() {
    super.initState();
    if (widget.session.canViewBusinessData) {
      _summary.load();
    }
  }

  @override
  void didUpdateWidget(HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.session.canViewBusinessData &&
        !oldWidget.session.canViewBusinessData) {
      _summary.load();
    }
  }

  @override
  void dispose() {
    _summary.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (widget.session.canViewBusinessData) {
      await _summary.load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final businessData = session.canViewBusinessData;
    return Scaffold(
      appBar: AppBar(
        title: const Text('홈'),
        actions: [
          if (businessData && session.officeId != null)
            TextButton(
              onPressed: widget.onOpenCalendar,
              child: const Text('날짜별 일정'),
            ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(24),
            children: [
              Semantics(
                header: true,
                child: Text(
                  session.displayName.isEmpty
                      ? '안녕하세요.'
                      : '${session.displayName}님, 안녕하세요.',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              if (!businessData || session.isReadOnlyOffice) ...[
                const SizedBox(height: 16),
                _NoticeCard(notice: AccessNotice.of(session)),
                if (!businessData && widget.onOpenOffice != null) ...[
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: widget.onOpenOffice,
                    child: const Text('사무소 참여·신청 내역'),
                  ),
                ],
              ],
              if (businessData) ...[
                const SizedBox(height: 16),
                ListenableBuilder(
                  listenable: _summary,
                  builder: (context, _) => _SummarySection(
                    state: _summary,
                    onOpenTasks: widget.onOpenTasks,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              InfoRow(
                label: '사무소',
                value: session.officeName ?? '소속 사무소가 없습니다',
              ),
              if (session.roleLabel != null)
                InfoRow(label: '역할', value: session.roleLabel!),
              if (widget.onRefreshAccess != null)
                TextButton.icon(
                  onPressed: widget.onRefreshAccess,
                  icon: const Icon(Icons.refresh),
                  label: const Text('접근 상태 새로 확인'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({required this.notice});

  final AccessNotice notice;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            notice.title,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(notice.description,
              style: const TextStyle(color: SairoColors.ink2)),
        ],
      ),
    );
  }
}

class _SummarySection extends StatelessWidget {
  const _SummarySection({required this.state, required this.onOpenTasks});

  final ResourceState<HomeSummary> state;
  final VoidCallback onOpenTasks;

  @override
  Widget build(BuildContext context) {
    final summary = state.value;
    final error = state.error;
    if (summary == null && error == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: LoadingView(label: '오늘 일정을 불러오는 중입니다.'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 새로고침이 실패해도 이전에 받은 요약은 그대로 둔다.
        if (error != null) InlineError(error: error, onRetry: state.load),
        if (summary != null) ...[
          if (error != null) const SizedBox(height: 12),
          _VisitsCard(summary: summary),
          const SizedBox(height: 12),
          _TasksCard(summary: summary, onOpenTasks: onOpenTasks),
        ],
      ],
    );
  }
}

class _VisitsCard extends StatelessWidget {
  const _VisitsCard({required this.summary});

  final HomeSummary summary;

  @override
  Widget build(BuildContext context) {
    final visits = summary.todayVisits;
    final hidden = summary.todayVisitCount - visits.length;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              '오늘 방문 일정 ${formatCount(summary.todayVisitCount)}건',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          if (visits.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                '오늘 예정된 방문이 없습니다.',
                style: TextStyle(color: SairoColors.ink2),
              ),
            ),
          for (final visit in visits)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${formatKstTime(visit.scheduledStartAt)} · ${visit.propertyAddress}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      visit.customerName,
                      style: const TextStyle(color: SairoColors.ink2),
                    ),
                  ],
                ),
              ),
            ),
          if (hidden > 0)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                '나머지 ${formatCount(hidden)}건은 날짜별 일정에서 확인할 수 있습니다.',
                style: const TextStyle(color: SairoColors.ink2),
              ),
            ),
        ],
      ),
    );
  }
}

class _TasksCard extends StatelessWidget {
  const _TasksCard({required this.summary, required this.onOpenTasks});

  final HomeSummary summary;
  final VoidCallback onOpenTasks;

  @override
  Widget build(BuildContext context) {
    final tasks = summary.openTasks;
    final countText = summary.openTasksMayBeTruncated
        ? '${HomeSummary.openTaskServerLimit}건 이상'
        : '${formatCount(tasks.length)}건';
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              '오늘까지 마감인 미완료 업무 $countText',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          if (tasks.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                '오늘까지 마감인 미완료 업무가 없습니다.',
                style: TextStyle(color: SairoColors.ink2),
              ),
            ),
          for (final task in tasks.take(_homeTaskPreview))
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      [
                        '${formatCalendarDate(task.dueDate)}까지',
                        if (task.overdue) '기한이 지났습니다',
                        if (task.assigneeName.isNotEmpty) task.assigneeName,
                      ].join(' · '),
                      style: TextStyle(
                        color: task.overdue
                            ? SairoColors.error
                            : SairoColors.ink2,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          OutlinedButton(
            key: const Key('open-tasks'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: onOpenTasks,
            child: const Text('업무 목록 보기'),
          ),
        ],
      ),
    );
  }
}
