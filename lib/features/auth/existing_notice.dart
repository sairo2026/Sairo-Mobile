import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';
import '../../core/api_error.dart';
import '../../core/wire.dart';

/// 실제 화면에 표시할 문구와 서버의 확인 대상이 일치할 때만 전송한다.
const _notice = {
  'routeCode': 'EXISTING_USER_NOTICE',
  'itemCode': 'LN_ROLE_CHANGE_NOTICE',
  'version': '2026-12-24.v1',
  'contentHash':
      '7016cb9c66a3c4f24daec4fa2d3ad2c01e49d4b745e1038e59c25263205d98e6',
};

const _display = {
  ..._notice,
  'title': '계정 역할 변경 안내',
  'body': '사이로의 계정 역할이 대표와 직원 두 가지로 단순해졌습니다. 기존에 입력된 자격·고용 관련 기록은 삭제되지 않으며 대표만 볼 수 있습니다. 사이로의 계정 역할은 소프트웨어 이용 권한이며 법적 자격이나 중개행위 권한과 별개입니다.',
  'confirmText': '확인',
  'confirmationMethod': 'BUTTON',
};

class ExistingNotice extends StatefulWidget {
  const ExistingNotice({
    super.key,
    required this.client,
    required this.onClose,
    required this.onConfirmed,
  });
  final ApiClient client;
  final VoidCallback onClose;
  final VoidCallback onConfirmed;
  @override
  State<ExistingNotice> createState() => _ExistingNoticeState();
}

class _ExistingNoticeState extends State<ExistingNotice> {
  bool _busy = true;
  String? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = widget.client.sessionGeneration;
    try {
      final status = await widget.client.send(
        'GET',
        '/api/legal-notices/status',
      );
      if (!mounted || generation != widget.client.sessionGeneration) return;
      if (!reqBool(asObject(status.data), 'legalNoticePending')) {
        widget.onConfirmed();
        return;
      }
      final catalog = await widget.client.send(
        'GET',
        '/api/legal-notices/catalog',
      );
      if (!mounted || generation != widget.client.sessionGeneration) return;
      final matches = reqList(
        asObject(catalog.data),
        'items',
        asObject,
      ).where((item) => item['routeCode'] == _notice['routeCode']).toList();
      if (matches.length != 1 ||
          !_display.entries.every((e) => matches.single[e.key] == e.value)) {
        throw ApiError.contract();
      }
      setState(() {
        _busy = false;
        _message = null;
      });
    } on RequestCancelledException {
      return;
    } on ApiError {
      if (!mounted || generation != widget.client.sessionGeneration) return;
      setState(() {
        _busy = false;
        _message = '현재 안내 문구를 확인할 수 없습니다. 연결 상태와 앱 버전을 확인한 뒤 다시 시도해 주세요.';
      });
    }
  }

  Future<void> _act() async {
    if (_busy) return;
    setState(() => _busy = true);
    if (_message != null) {
      await _load();
      return;
    }
    final generation = widget.client.sessionGeneration;
    try {
      final result = await widget.client.send(
        'POST',
        '/api/legal-notices/confirmations',
        data: _notice,
        requireXsrf: true,
      );
      if (!mounted || generation != widget.client.sessionGeneration) return;
      final json = asObject(result.data);
      if (!_notice.entries.every((e) => json[e.key] == e.value)) {
        throw ApiError.contract();
      }
      reqBool(json, 'alreadyConfirmed');
      reqInstant(json, 'confirmedAt');
      widget.onConfirmed();
    } on RequestCancelledException {
      return;
    } on ApiError catch (error) {
      if (!mounted || generation != widget.client.sessionGeneration) return;
      setState(() {
        _busy = false;
        _message = error.isWriteOutcomeUnknown
            ? '확인 기록이 저장됐는지 알 수 없습니다. 다시 시도하면 저장 여부부터 확인합니다.'
            : error.isLegalNoticeStale
            ? '안내 문구가 변경됐습니다. 다시 불러와 확인해 주세요.'
            : '확인을 기록하지 못했습니다. 잠시 뒤 다시 시도해 주세요.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final message = _message;
    return Scaffold(
      appBar: AppBar(title: Text(_display['title']!)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            if (_busy)
              const LinearProgressIndicator()
            else if (message != null)
              Semantics(liveRegion: true, child: Text(message))
            else
              Text(_display['body']!),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _busy ? null : _act,
              child: Text(message == null ? _display['confirmText']! : '다시 시도'),
            ),
            if (!_busy && message != null)
              TextButton(
                onPressed: widget.onClose,
                child: const Text('나중에 다시 확인'),
              ),
          ],
        ),
      ),
    );
  }
}
