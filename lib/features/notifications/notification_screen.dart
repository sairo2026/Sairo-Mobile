import 'package:material_ui/material_ui.dart';

import '../../core/api_error.dart';
import '../../core/format.dart';
import '../../core/paged_list.dart';
import '../../core/widgets/paged_list_body.dart';
import '../auth/session_scope.dart';
import 'notification_api.dart';

class NotificationScreen extends StatefulWidget {
  const NotificationScreen({super.key, required this.repository});
  final NotificationRepository repository;

  @override
  State<NotificationScreen> createState() => _NotificationScreenState();
}

class _NotificationScreenState extends State<NotificationScreen> {
  bool _unreadOnly = false;
  bool _saving = false;
  bool _needsReadback = false;
  String? _notice;

  late PagedList<InboxNotification>? _list = PagedList(
    fetch: (token, cancel) => widget.repository.list(
      page: token == null ? 0 : int.parse(token),
      unreadOnly: _unreadOnly,
      cancel: cancel,
    ),
    idOf: (item) => item.id,
  );

  @override
  void initState() {
    super.initState();
    _list?.reload();
  }

  @override
  void dispose() {
    _list?.dispose();
    super.dispose();
  }

  void _filter(bool next) {
    if (_saving || next == _unreadOnly) return;
    setState(() => _unreadOnly = next);
    _list?.reload();
  }

  Future<void> _readback() async {
    final list = _list;
    if (list == null) return;
    await list.reload();
    if (!mounted || list != _list || list.error != null) return;
    setState(() {
      _needsReadback = false;
      _notice = null;
    });
  }

  Future<void> _markRead(int? id) async {
    final session = SessionScope.maybeOf(context);
    final list = _list;
    if (list == null ||
        _saving ||
        _needsReadback ||
        session == null ||
        !session.canViewBusinessData ||
        session.isReadOnlyOffice) {
      return;
    }
    setState(() {
      _saving = true;
      _notice = null;
    });
    try {
      await widget.repository.markRead(id);
      if (!mounted) return;
      await _readback();
      if (mounted && list.error != null) {
        setState(() {
          _needsReadback = true;
          _notice = '읽음 처리 결과를 목록에서 확인하지 못했습니다.';
        });
      }
    } on RequestCancelledException {
      return;
    } on ApiError catch (error) {
      if (!mounted) return;
      if (error.statusCode == 403) {
        setState(() {
          _list = null;
          _notice = null;
        });
        list.dispose();
        return;
      }
      setState(() {
        _needsReadback =
            error.isNetworkError ||
            error.isContractError ||
            error.statusCode >= 500 ||
            error.statusCode == 408;
        _notice = _needsReadback
            ? '읽음 처리 결과를 확인하지 못했습니다. 목록을 먼저 다시 확인해 주세요.'
            : '읽음 처리하지 못했습니다. 권한이나 알림 상태를 확인해 주세요.';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.maybeOf(context);
    final list = _list;
    if (list == null || session == null || !session.canViewBusinessData) {
      return const NoAccessScreen(title: '알림함');
    }
    final canMark = !session.isReadOnlyOffice && !_saving && !_needsReadback;
    return Scaffold(
      appBar: AppBar(title: const Text('알림함')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  ChoiceChip(
                    label: const Text('전체'),
                    selected: !_unreadOnly,
                    onSelected: (_) => _filter(false),
                  ),
                  ChoiceChip(
                    label: const Text('새 알림'),
                    selected: _unreadOnly,
                    onSelected: (_) => _filter(true),
                  ),
                  ListenableBuilder(
                    listenable: list,
                    builder: (context, _) => TextButton(
                      onPressed: canMark && list.items.isNotEmpty
                          ? () => _markRead(null)
                          : null,
                      child: const Text('모두 읽음'),
                    ),
                  ),
                ],
              ),
            ),
            if (_notice case final notice?)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Semantics(
                  liveRegion: true,
                  child: Column(
                    children: [
                      Text(notice),
                      if (_needsReadback)
                        TextButton(
                          onPressed: _saving ? null : _readback,
                          child: const Text('목록 다시 확인'),
                        ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: PagedListBody<InboxNotification>(
                list: list,
                emptyTitle: _unreadOnly ? '새 알림이 없습니다.' : '받은 알림이 없습니다.',
                emptyBody: '새로 받은 알림은 여기에 표시됩니다.',
                itemBuilder: (context, item) => Card(
                  child: ListTile(
                    title: Text(item.message),
                    subtitle: Text(formatKstDateTime(item.createdAt)),
                    trailing: item.read
                        ? null
                        : TextButton(
                            onPressed: canMark
                                ? () => _markRead(item.id)
                                : null,
                            child: const Text('읽음'),
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
