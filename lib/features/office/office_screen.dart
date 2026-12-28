import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/api_client.dart';
import '../../core/api_error.dart';
import '../../core/error_messages.dart';
import '../../core/format.dart';
import '../../core/widgets/debounced_search_field.dart';
import '../../core/wire.dart';
import '../auth/session_info.dart';
import '../auth/session_scope.dart';
import 'office_api.dart';

part 'office_search.dart';

const _accessChanged = '사무소 또는 접근 상태가 바뀌었습니다. 홈에서 ‘접근 상태 새로 확인’을 눌러 주세요.';
String _message(Object error) => describeError(
  error,
  overrides: const {
    'PENDING_MEMBERSHIP_EXISTS':
        '이미 소속되어 있거나 진행 중인 참여 요청·초대가 있습니다. 신청 내역을 다시 확인해 주세요.',
    'INVALID_TRANSITION': '신청 상태가 달라졌거나 기한이 지났습니다. 신청 내역을 다시 확인해 주세요.',
    'OFFICE_ACCESS_CHANGED': _accessChanged,
    'PENDING_REGISTRATION_EXISTS':
        '진행 중인 사무소 등록이 있습니다. 사이로 웹에서 등록 초안과 신청 상태를 먼저 확인해 주세요.',
    'LEGAL_NOTICE_STALE': '현재 안내 문구를 확인할 수 없습니다. 앱 버전을 확인한 뒤 다시 불러와 주세요.',
    'OFFICE_NO_SEATS': '현재 요금제에서 직원을 추가할 수 없습니다. 구독 상태와 사용자 정원을 확인해 주세요.',
    'DEPUTY_QUOTA_EXCEEDED': '허용 인원을 초과해 승인할 수 없습니다. 사무소의 인원 구성을 확인해 주세요.',
  },
).message;

class OfficeScreen extends StatefulWidget {
  const OfficeScreen({super.key, required this.session, required this.client});

  final SessionInfo session;
  final ApiClient client;
  static bool allowed(SessionInfo session) =>
      session.userId > 0 &&
      !session.reconsentRequired &&
      !session.legalNoticePending &&
      (((session.accessCondition == AccessCondition.preVerification &&
                      session.removalReason == null ||
                  session.accessCondition == AccessCondition.removed &&
                      session.removalReason == 'RESIGNED') &&
              session.officeId == null &&
              session.officeName == null &&
              session.role == null &&
              session.roleGroup == null) ||
          (session.accessCondition == AccessCondition.active &&
              (session.officeId ?? 0) > 0 &&
              session.role == OfficeRole.owner &&
              session.roleGroup == 'OWNER'));

  @override
  State<OfficeScreen> createState() => _OfficeScreenState();
}

class _OfficeScreenState extends State<OfficeScreen> {
  late final _api = OfficeApi(widget.client, widget.session);
  final _reason = TextEditingController();
  bool _started = false, _lost = false, _busy = true, _posting = false;
  bool _open = false, _checked = false;
  CancelToken? _token;
  OfficePage<Membership>? _pending;
  Membership? _mine, _member;
  OfficeAction? _action;
  OfficeCandidate? _selected;
  OfficeNotice? _notice;
  String? _error, _info, _openingError;

  bool get _owner => _api.session.role == OfficeRole.owner;
  bool get _allowed =>
      !_lost &&
      _api.generation == widget.client.sessionGeneration &&
      identical(_api.client, widget.client) &&
      OfficeScreen.allowed(widget.session) &&
      widget.session.continuesAccessOf(_api.session);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = SessionScope.maybeOf(context) ?? widget.session;
    if (!_allowed ||
        !OfficeScreen.allowed(active) ||
        !active.continuesAccessOf(_api.session)) {
      _revoke();
    } else if (!_started) {
      _started = true;
      _load();
    }
  }

  @override
  void didUpdateWidget(OfficeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_allowed) _revoke();
  }

  void _revoke() {
    _lost = true;
    _token?.cancel();
    _mine = null;
    _pending = null;
    _close();
  }

  @override
  void dispose() {
    _token?.cancel();
    _reason.dispose();
    super.dispose();
  }

  void _close() {
    _action = null;
    _selected = null;
    _member = null;
    _notice = null;
    _checked = false;
    _reason.clear();
  }

  bool _current(CancelToken token) =>
      mounted && _allowed && token == _token && !token.isCancelled;

  CancelToken _begin() {
    _token?.cancel();
    final token = CancelToken();
    _token = token;
    _busy = true;
    _error = null;
    return token;
  }

  Future<void> _load({int page = 0, String? info}) async {
    if (!_allowed || _posting) return;
    final token = _begin();
    setState(() {
      _close();
      _mine = null;
      _pending = null;
      _info = info;
      _openingError = null;
      _open = false;
    });
    try {
      final pendingId = await _api.checkAccess(token);
      if (_owner) {
        final rows = await _api.pending(page, token);
        if (!_current(token)) return;
        _pending = rows;
      } else {
        final mine = await _api.mine(token);
        if (!_current(token)) return;
        if (pendingId != (mine?.pending == true ? mine?.id : null)) {
          throw const ApiError(
            statusCode: 409,
            code: 'INVALID_TRANSITION',
            message: '',
          );
        }
        _mine = mine;
      }
      final resolved = await _api.reconcile(_mine, token, _pending);
      if (!_current(token)) return;
      if (resolved != null) _info = resolved;
      try {
        final open = await _api.admissions(token);
        if (_current(token)) _open = open;
      } on ApiError catch (error) {
        if (_current(token)) _openingError = _message(error);
      }
    } catch (error) {
      if (!_current(token)) return;
      _error = _message(error);
      _mine = null;
      _pending = null;
    } finally {
      if (_current(token)) setState(() => _busy = false);
    }
  }

  Future<void> _review(
    OfficeAction action, {
    Membership? member,
    OfficeCandidate? selected,
  }) async {
    if (_busy ||
        _action != null ||
        !_allowed ||
        _api.changeFor(member?.id) != null ||
        (action.route != null && !_open)) {
      return;
    }
    final token = _begin();
    setState(() {
      _action = action;
      _member = member;
      _selected = selected;
      _info = null;
    });
    try {
      if (action.route != null) {
        final notice = await _api.notice(action, token);
        if (_current(token)) _notice = notice;
      }
    } catch (error) {
      if (!_current(token)) return;
      _error = _message(error);
      _close();
    } finally {
      if (_current(token)) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    final action = _action;
    if (!_allowed ||
        _busy ||
        action == null ||
        _api.changeFor(_member?.id) != null ||
        (action.route != null &&
            (!_checked || _notice?.route != action.route))) {
      return;
    }
    if (action == OfficeAction.reject &&
        (_reason.text.trim().isEmpty || _reason.text.length > 1000)) {
      setState(() => _error = '거절 사유를 1자 이상 1,000자 이내로 적어 주세요.');
      return;
    }
    final token = _begin();
    setState(() => _posting = true);
    try {
      await _api.submit(
        action,
        token,
        member: _member ?? _mine,
        office: _selected?.id ?? _member!.office,
        confirmed: _notice,
        reason: _reason.text,
        page: _pending?.page ?? 0,
      );
      if (!_current(token)) return;
      _posting = false;
      await _load(info: '${_label(action)} 처리를 완료했습니다.');
    } catch (error) {
      if (!_current(token)) return;
      setState(() {
        _busy = false;
        _posting = false;
        if (_api.changeFor(_member?.id) != null) {
          _error = null;
          _close();
        } else {
          _error = _message(error);
          if (error is ApiError &&
              (error.statusCode == 403 || error.statusCode == 401)) {
            _mine = null;
            _pending = null;
          }
          if (error is! ApiError ||
              error.statusCode != 400 ||
              action != OfficeAction.reject) {
            _close();
          }
        }
      });
    }
  }

  String _label(OfficeAction action) =>
      action == OfficeAction.cancel && _member?.awaitingInvite == true
      ? '초대 거절'
      : action.label;

  @override
  Widget build(BuildContext context) {
    if (!_allowed) return const NoAccessScreen(title: '사무소 참여');
    return PopScope(
      canPop: !_posting,
      child: Scaffold(
        appBar: AppBar(title: Text(_owner ? '직원 참여 관리' : '사무소 참여')),
        body: SafeArea(
          child: _busy
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      if (_posting) const Text('처리 결과를 확인하고 있습니다.'),
                    ],
                  ),
                )
              : ListView(
                  key: ValueKey(_action),
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (_info != null) Text(_info!),
                    if (_error != null)
                      Text(
                        _error!,
                        style: const TextStyle(color: SairoColors.error),
                      ),
                    if (_api.changeFor(null) != null) ...[
                      Text(
                        _api.changeFor(null)!.sending
                            ? '요청을 처리하고 있습니다. 잠시 뒤 결과를 확인해 주세요.'
                            : '처리 결과가 아직 확인되지 않았습니다. 다시 보내지 말고 결과를 확인해 주세요. 계속 확인되지 않으면 고객지원에 문의해 주세요.',
                      ),
                      FilledButton(
                        onPressed: () => _load(),
                        child: const Text('처리 결과 다시 확인'),
                      ),
                    ] else if (_action != null)
                      ..._confirmation(_action!)
                    else ...[
                      if (_owner) Text(widget.session.officeName ?? '내 사무소'),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () => _load(),
                          icon: const Icon(Icons.refresh),
                          label: const Text('신청 내역 새로고침'),
                        ),
                      ),
                      if (_error == null) ...[
                        if (!_open)
                          Text(_openingError ?? '지금은 새 참여 요청과 승인을 받지 않습니다.'),
                        if (_owner)
                          ..._approvals(_pending!)
                        else
                          ..._employee(),
                      ],
                    ],
                  ],
                ),
        ),
      ),
    );
  }

  List<Widget> _confirmation(OfficeAction action) {
    final notice = _notice;
    final label = _label(action);
    return [
      Text('$label 확인', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 16),
      Text(
        _selected?.name ?? _member!.name,
        style: Theme.of(context).textTheme.titleMedium,
      ),
      if (_selected != null) Text(_selected!.description),
      if (action.owner) Text(widget.session.officeName ?? '내 사무소'),
      if (action.creates)
        const Text('대표가 승인하면 참여가 확정됩니다. 요청 후 30일이 지나면 만료됩니다.'),
      if (action == OfficeAction.accept) const Text('초대를 수락한 뒤 대표의 승인이 필요합니다.'),
      if (action == OfficeAction.cancel) const Text('처리하면 기존 요청이 닫힙니다.'),
      if (action == OfficeAction.reject)
        TextField(
          controller: _reason,
          maxLength: 1000,
          maxLines: 3,
          enableIMEPersonalizedLearning: false,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: '거절 사유',
            helperText: '신청자에게 전달됩니다. 개인정보는 적지 마세요.',
            helperMaxLines: 2,
          ),
        ),
      if (notice != null) ...[
        const SizedBox(height: 16),
        Text(notice.title, style: Theme.of(context).textTheme.titleMedium),
        Text(notice.body),
        CheckboxListTile(
          value: _checked,
          onChanged: (value) => setState(() => _checked = value == true),
          title: const Text(OfficeNotice.confirm),
          controlAffinity: ListTileControlAffinity.leading,
        ),
      ],
      FilledButton(
        onPressed: notice == null || _checked ? _submit : null,
        child: Text('$label 확정'),
      ),
      TextButton(
        onPressed: () => setState(() {
          _close();
          _error = null;
        }),
        child: const Text('돌아가기'),
      ),
    ];
  }

  List<Widget> _employee() {
    final mine = _mine;
    return [
      if (mine != null) ...[
        Text(mine.name, style: Theme.of(context).textTheme.titleMedium),
        Text(mine.label),
        if (mine.expiry != null) Text('기한 ${formatKstDateTime(mine.expiry!)}'),
        if (mine.reason != null) Text('거절 사유 · ${mine.reason}'),
        if (mine.pending && !mine.expired) ...[
          if (mine.awaitingInvite && _open)
            FilledButton(
              onPressed: () => _review(OfficeAction.accept, member: mine),
              child: const Text('초대 수락'),
            ),
          OutlinedButton(
            onPressed: () => _review(OfficeAction.cancel, member: mine),
            child: Text(mine.awaitingInvite ? '초대 거절' : '요청 철회'),
          ),
        ],
        if (mine.canReapply && _open)
          FilledButton(
            onPressed: () => _review(OfficeAction.reapply, member: mine),
            child: const Text('재신청'),
          ),
        if (mine.pending || mine.status == 'APPROVED')
          const Text('대표가 승인한 후 홈에서 ‘접근 상태 새로 확인’을 눌러 주세요.'),
      ],
      if (_open && (mine == null || mine.canSearch))
        _OfficeSearch(
          api: _api,
          choose: (candidate) =>
              _review(OfficeAction.apply, selected: candidate),
        ),
    ];
  }

  List<Widget> _approvals(OfficePage<Membership> page) => [
    Text(
      '참여 요청 · ${page.total}건',
      style: Theme.of(context).textTheme.titleMedium,
    ),
    if (_api.hasUnconfirmed) ...[
      const Text(
        '처리 결과가 확인되지 않은 신청이 있습니다. 해당 신청은 다시 보내지 않습니다. 계속 확인되지 않으면 고객지원에 문의해 주세요.',
      ),
      OutlinedButton(
        onPressed: () => _load(page: page.page),
        child: const Text('처리 결과 다시 확인'),
      ),
    ],
    if (page.items.isEmpty) const Text('승인 대기 중인 요청이 없습니다.'),
    for (final row in page.items)
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(row.name, style: Theme.of(context).textTheme.titleMedium),
              Text('직원 · ${row.label}'),
              if (row.expiry != null)
                Text('기한 ${formatKstDateTime(row.expiry!)}'),
              if (_api.changeFor(row.id) != null)
                const Text('처리 결과 확인 중')
              else if (!row.awaitingInvite && !row.expired)
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(
                      onPressed: _open
                          ? () => _review(OfficeAction.approve, member: row)
                          : null,
                      child: const Text('승인'),
                    ),
                    OutlinedButton(
                      onPressed: () =>
                          _review(OfficeAction.reject, member: row),
                      child: const Text('거절'),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    _pages(page, (number) => _load(page: number)),
  ];
}

Widget _pages<T>(OfficePage<T> page, ValueChanged<int> select) => Wrap(
  children: [
    if (page.page > 0)
      TextButton(
        onPressed: () => select(page.page - 1),
        child: const Text('이전 페이지'),
      ),
    if (page.more)
      TextButton(
        onPressed: () => select(page.page + 1),
        child: const Text('다음 페이지'),
      ),
  ],
);
