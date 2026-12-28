import 'package:material_ui/material_ui.dart';

import '../../core/widgets/info_row.dart';
import '../auth/session_info.dart';
import '../records/record_api.dart';

/// 더보기: 알림함, 계정 정보와 로그아웃. 권한 있는 기능만 둔다.
class MoreScreen extends StatelessWidget {
  const MoreScreen({
    super.key,
    required this.session,
    required this.signingOut,
    required this.onSignOut,
    this.onOpenNotifications,
    this.onOpenRecord,
    this.onOpenOffice,
  });

  final SessionInfo session;
  final bool signingOut;
  final VoidCallback onSignOut;
  final VoidCallback? onOpenNotifications;
  final VoidCallback? onOpenOffice;
  final ValueChanged<RecordKind>? onOpenRecord;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('더보기')),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
          child: OutlinedButton.icon(
            key: const Key('logout'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: signingOut ? null : onSignOut,
            icon: const Icon(Icons.logout),
            label: const Text('로그아웃'),
          ),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            if (onOpenRecord != null)
              for (final kind in RecordKind.values)
                if (kind.allowed(session))
                  ListTile(
                    leading: Icon(switch (kind) {
                      RecordKind.contracts => Icons.description_outlined,
                      RecordKind.subscription => Icons.receipt_long_outlined,
                      RecordKind.privacy => Icons.privacy_tip_outlined,
                    }),
                    title: Text(kind.label),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: signingOut ? null : () => onOpenRecord!(kind),
                  ),
            if (onOpenOffice != null)
              ListTile(
                leading: const Icon(Icons.business_outlined),
                title: Text(
                  session.role == OfficeRole.owner
                      ? '직원 참여 관리'
                      : '사무소 참여·신청 내역',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: signingOut ? null : onOpenOffice,
              ),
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
          ],
        ),
      ),
    );
  }
}
