import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';
import '../auth/auth_controller.dart';
import '../auth/existing_notice.dart';
import '../auth/session_info.dart';
import '../auth/session_scope.dart';
import '../customers/customer_api.dart';
import '../customers/customer_list_screen.dart';
import '../home/calendar_api.dart';
import '../home/calendar_screen.dart';
import '../home/home_summary.dart';
import '../notifications/notification_api.dart';
import '../notifications/notification_screen.dart';
import '../office/office_screen.dart';
import '../properties/property_api.dart';
import '../properties/property_list_screen.dart';
import '../records/record_api.dart';
import '../records/record_screen.dart';
import '../tasks/task_api.dart';
import '../tasks/task_list_screen.dart';
import '../visits/visit_api.dart';
import '../visits/visit_screen.dart';
import 'home_screen.dart';
import 'more_screen.dart';

enum ShellTab {
  home('홈', Icons.home_outlined, Icons.home),
  properties('매물', Icons.apartment_outlined, Icons.apartment),
  customers('고객', Icons.people_outline, Icons.people),
  visits('방문 조율', Icons.event_outlined, Icons.event),
  more('더보기', Icons.more_horiz, Icons.more_horiz);

  const ShellTab(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// 계정이 열 수 있는 하단 탭. 서버 권한과 같이 매물·고객은 대표와 소속공인중개사만 보고(웹의 메뉴와 같다),
/// 업무 데이터를 읽을 수 없는 접근 상태에서는 홈과 더보기만 둔다.
/// 방문 조율은 직원 이상이 열며 중개보조원의 담당 범위는 서버가 제한한다.
List<ShellTab> shellTabsFor(SessionInfo session) => [
  ShellTab.home,
  if (session.canViewPropertiesAndCustomers) ...[
    ShellTab.properties,
    ShellTab.customers,
  ],
  if (session.canViewBusinessData && session.officeId != null) ShellTab.visits,
  ShellTab.more,
];

/// 로그인한 사람의 화면 틀. 하단 탭 화면들은 처음 열 때 만들고(열기 전에는 요청을 보내지 않는다)
/// 이후에는 상태를 유지한다. 상세 화면은 이 안의 자체 내비게이터에 쌓여서, 세션이 만료돼 로그인 화면이
/// 뜰 때 그 아래에 그대로 남는다.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.session,
    required this.controller,
    required this.client,
  });

  final SessionInfo session;
  final AuthController controller;
  final ApiClient client;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int? _noticeClosedIn;

  void _closeNotice({required bool confirmed}) {
    if (widget.controller.status != AuthStatus.signedIn) return;
    setState(() => _noticeClosedIn = widget.client.sessionGeneration);
    // 확인 성공과 보류를 구분한다. 권한 변경은 새 서버 응답으로만 적용한다.
    if (confirmed) widget.controller.retryLoad();
  }
  final _navigatorKey = GlobalKey<NavigatorState>();
  late final ValueNotifier<SessionInfo> _session = ValueNotifier(
    widget.session,
  );

  @override
  void didUpdateWidget(AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session)) {
      _session.value = widget.session;
    }
  }

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.session.legalNoticePending &&
        widget.session.identityKnown &&
        !widget.session.reconsentRequired &&
        _noticeClosedIn != widget.client.sessionGeneration) {
      return ExistingNotice(
        key: ObjectKey(widget.session),
        client: widget.client,
        onClose: () => _closeNotice(confirmed: false),
        onConfirmed: () => _closeNotice(confirmed: true),
      );
    }
    return SessionScope(
      session: _session,
      child: NavigatorPopHandler(
        onPopWithResult: (_) => _navigatorKey.currentState?.maybePop(),
        child: Navigator(
          key: _navigatorKey,
          onGenerateRoute: (settings) => MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => ValueListenableBuilder<SessionInfo>(
              valueListenable: _session,
              builder: (context, session, _) => _TabsScaffold(
                session: session,
                controller: widget.controller,
                client: widget.client,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TabsScaffold extends StatefulWidget {
  const _TabsScaffold({
    required this.session,
    required this.controller,
    required this.client,
  });

  final SessionInfo session;
  final AuthController controller;
  final ApiClient client;

  @override
  State<_TabsScaffold> createState() => _TabsScaffoldState();
}

class _TabsScaffoldState extends State<_TabsScaffold> {
  late final _home = HomeRepository(widget.client);
  late final _tasks = TaskRepository(widget.client);
  late final _customers = CustomerRepository(widget.client);
  late final _properties = PropertyRepository(widget.client);

  ShellTab _selected = ShellTab.home;
  final _visited = <ShellTab>{ShellTab.home};

  void _select(ShellTab tab) {
    setState(() {
      _selected = tab;
      _visited.add(tab);
    });
  }

  void _openCalendar() {
    final session = widget.session;
    final officeId = session.officeId;
    if (!session.canViewBusinessData || officeId == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CalendarScreen(
          repository: CalendarRepository(widget.client),
          visits: VisitRepository(widget.client, officeId),
          accessKey: session.accessKey,
        ),
      ),
    );
  }

  void _openTasks() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            TaskListScreen(session: widget.session, repository: _tasks,customers:_customers,properties:_properties),
      ),
    );
  }

  bool get _interactive =>
      widget.controller.status == AuthStatus.signedIn &&
      !widget.controller.busy &&
      ModalRoute.of(context)?.isCurrent == true;

  void _openOffice() {
    final session = widget.session;
    if (!_interactive || !OfficeScreen.allowed(session)) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OfficeScreen(session: session, client: widget.client),
      ),
    );
  }

  void _refreshAccess() {
    if (!_interactive) return;
    widget.controller.retryLoad();
  }

  void _openRecord(RecordKind kind) {
    final session=widget.session;
    if (widget.controller.busy || !kind.allowed(session)) {
      return;
    }
    final records = RecordRepository(widget.client, session);
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => RecordScreen(repository: records, kind: kind),
    ));
  }

  void _openNotifications() {
    if (!widget.session.canViewBusinessData) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NotificationScreen(
          repository: NotificationRepository(widget.client),
        ),
      ),
    );
  }

  Widget _page(ShellTab tab) => switch (tab) {
    ShellTab.home => HomeScreen(
      session: widget.session,
      repository: _home,
      onOpenTasks: _openTasks,
      onOpenCalendar: _openCalendar,
      onOpenOffice: OfficeScreen.allowed(widget.session) ? _openOffice : null,
      onRefreshAccess: _refreshAccess,
    ),
    ShellTab.properties => PropertyListScreen(
      repository: _properties,
      customers: _customers,
    ),
    ShellTab.customers => CustomerListScreen(repository: _customers),
    ShellTab.visits => VisitListScreen(
      key: ValueKey(widget.session.accessKey),
      repository: VisitRepository(widget.client, widget.session.officeId!),
    ),
    ShellTab.more => ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => MoreScreen(
        session: widget.session,
        signingOut: widget.controller.busy,
        onSignOut: widget.controller.signOut,
        onOpenOffice: OfficeScreen.allowed(widget.session) ? _openOffice : null,
        onOpenRecord: _openRecord,
        onOpenNotifications: widget.session.canViewBusinessData
            ? _openNotifications
            : null,
      ),
    ),
  };

  @override
  Widget build(BuildContext context) {
    final tabs = shellTabsFor(widget.session);
    final current = tabs.contains(_selected) ? _selected : ShellTab.home;
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          for (final tab in tabs)
            if (_visited.contains(tab) || tab == current)
              Offstage(
                key: ValueKey(tab),
                offstage: tab != current,
                child: TickerMode(enabled: tab == current, child: _page(tab)),
              ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tabs.indexOf(current),
        onDestinationSelected: (index) => _select(tabs[index]),
        destinations: [
          for (final tab in tabs)
            NavigationDestination(
              icon: Icon(tab.icon),
              selectedIcon: Icon(tab.selectedIcon),
              label: tab.label,
            ),
        ],
      ),
    );
  }
}
