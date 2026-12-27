import 'package:material_ui/material_ui.dart';

import '../../core/widgets/info_row.dart';
import '../auth/session_info.dart';

/// 더보기: 알림함, 계정 정보와 로그아웃. 권한 있는 기능만 둔다.
class MoreScreen extends StatelessWidget {
  const MoreScreen({
    super.key,
    required this.session,
    required this.signingOut,
    required this.onSignOut,
    this.onOpenNotifications,
  });

  final SessionInfo session;
  final bool signingOut;
  final VoidCallback onSignOut;
  final VoidCallback? onOpenNotifications;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('더보기')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            if (onOpenNotifications != null) ...[
              ListTile(
                leading: const Icon(Icons.notifications_outlined),
                title: const Text('알림함'),
                trailing: const Icon(Icons.chevron_right),
                onTap: onOpenNotifications,
              ),
              const SizedBox(height: 16),
            ],
            Semantics(
              header: true,
              child: Text(
                '계정 정보',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: 8),
            if (session.displayName.isNotEmpty)
              InfoRow(label: '이름', value: session.displayName),
            InfoRow(label: '사무소', value: session.officeName ?? '소속 사무소가 없습니다'),
            if (session.roleLabel != null)
              InfoRow(label: '역할', value: session.roleLabel!),
            const SizedBox(height: 24),
            OutlinedButton.icon(
              key: const Key('logout'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: signingOut ? null : onSignOut,
              icon: const Icon(Icons.logout),
              label: const Text('로그아웃'),
            ),
          ],
        ),
      ),
    );
  }
}
