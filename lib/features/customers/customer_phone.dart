import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// 서버의 연락처 형식만 허용한다. 내선 명령, 서비스 코드, URI 매개변수 등은 넘기지 않는다.
Uri? customerPhoneUri(String? phone) {
  final value = phone?.trim() ?? '';
  if (value.length > 30 || !RegExp(r'^\+?[0-9()\- ]+$').hasMatch(value)) {
    return null;
  }
  final digits = value.replaceAll(RegExp(r'\D'), '');
  if (digits.length < 7 || digits.length > 15) return null;
  return Uri(scheme: 'tel', path: value.startsWith('+') ? '+$digits' : digits);
}

Future<bool> _openPhone(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

class CustomerPhoneButton extends StatefulWidget {
  const CustomerPhoneButton({
    super.key,
    required this.phone,
    required this.label,
    this.open = _openPhone,
  });

  final String? phone;
  final String label;
  final Future<bool> Function(Uri) open;

  @override
  State<CustomerPhoneButton> createState() => _CustomerPhoneButtonState();
}

class _CustomerPhoneButtonState extends State<CustomerPhoneButton> {
  bool _opening = false;
  bool _failed = false;

  Future<void> _dial(Uri uri) async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _failed = false;
    });
    var opened = false;
    try {
      // Android의 지원 여부 조회는 URI를 로그에 남길 수 있으므로 앱을 직접 열고 실패를 처리한다.
      opened = await widget.open(uri);
    } on Exception {
      opened = false;
    }
    if (!mounted) return;
    setState(() {
      _opening = false;
      _failed = !opened;
    });
  }

  @override
  Widget build(BuildContext context) {
    final uri = customerPhoneUri(widget.phone);
    if (uri == null) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        OutlinedButton.icon(
          onPressed: _opening ? null : () => _dial(uri),
          label: Text(widget.label),
          icon: const Icon(Icons.phone_outlined),
        ),
        if (_failed)
          Semantics(
            liveRegion: true,
            child: const Text('전화 앱을 열 수 없습니다. 이 기기의 전화 앱 설정을 확인해 주세요.'),
          ),
      ],
    );
  }
}
