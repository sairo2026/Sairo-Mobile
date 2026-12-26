import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../auth/session_info.dart';

/// 접근 상태별 안내. 앱이 아직 지원하지 않는 처리는 웹에서 한다고 알린다.
class AccessNotice {
  const AccessNotice(this.title, this.description);

  final String title;
  final String description;

  static AccessNotice? of(SessionInfo session) {
    final owner = session.roleGroup == 'OWNER';
    return switch (session.accessCondition) {
      AccessCondition.active => null,
      AccessCondition.preVerification => const AccessNotice(
          '사무소 설정이 필요합니다',
          '사무소를 만들거나 참여 요청을 마쳐야 업무를 시작할 수 있습니다. 사이로 웹에서 진행해 주세요.'),
      AccessCondition.officeUnderReview => const AccessNotice(
          '사무소 인증을 심사하고 있습니다', '심사가 끝나면 업무 화면을 사용할 수 있습니다.'),
      AccessCondition.verifiedUnpaid => AccessNotice(
          owner ? '사무소 이용 시작이 필요합니다' : '대표의 이용 시작을 기다리고 있습니다',
          owner
              ? '사무소 인증은 끝났습니다. 사이로 웹의 구독·결제에서 이용을 시작해 주세요.'
              : '사무소 인증은 끝났습니다. 대표가 이용을 시작하면 업무 화면을 사용할 수 있습니다.'),
      AccessCondition.paymentOverdue => const AccessNotice(
          '결제가 지연되어 읽기만 가능합니다', '새 내용을 저장할 수 없습니다. 대표는 사이로 웹에서 결제를 확인할 수 있습니다.'),
      AccessCondition.authRevoked => const AccessNotice(
          '사무소 인증이 제한되었습니다', '지금은 업무 화면을 사용할 수 없습니다. 자세한 처리는 사이로 웹에서 확인해 주세요.'),
      AccessCondition.removed => const AccessNotice(
          '사무소 접근이 종료되었습니다', '이전 사무소 데이터는 더 이상 볼 수 없습니다.'),
      AccessCondition.returnExpired => const AccessNotice(
          '데이터 반환 기간이 끝났습니다', '사무소 업무 데이터에는 더 이상 접근할 수 없습니다.'),
      null => const AccessNotice(
          '계정 상태를 확인했습니다', '이 앱에서 아직 표시하지 못하는 상태입니다. 사이로 웹에서 확인해 주세요.'),
    };
  }
}

/// 로그인 뒤 첫 화면. 세션 확인 결과(내 이름·사무소·역할)만 실제 값으로 보인다.
class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.session,
    required this.onSignOut,
    this.signingOut = false,
  });

  final SessionInfo session;
  final VoidCallback onSignOut;
  final bool signingOut;

  @override
  Widget build(BuildContext context) {
    final notice = AccessNotice.of(session);
    return Scaffold(
      appBar: AppBar(
        title: const Text('홈'),
        actions: [
          IconButton(
            key: const Key('logout'),
            tooltip: '로그아웃',
            icon: const Icon(Icons.logout),
            onPressed: signingOut ? null : onSignOut,
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Semantics(
              header: true,
              child: Text(
                '${session.displayName}님, 안녕하세요.',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            const SizedBox(height: 16),
            if (notice != null) ...[
              _NoticeCard(notice: notice),
              const SizedBox(height: 16),
            ],
            _InfoRow(label: '사무소', value: session.officeName ?? '소속 사무소가 없습니다'),
            if (session.roleLabel != null)
              _InfoRow(label: '역할', value: session.roleLabel!),
          ],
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
    return Semantics(
      container: true,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: SairoColors.line),
          borderRadius: BorderRadius.circular(8),
        ),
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
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Semantics(
        container: true,
        label: '$label $value',
        child: ExcludeSemantics(
          child: Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [
              Text(label, style: const TextStyle(color: SairoColors.ink2)),
              Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}
