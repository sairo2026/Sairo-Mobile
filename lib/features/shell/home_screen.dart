import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../auth/session_info.dart';

/// 이 앱에 업무 화면이 없다는 사실. 앱에서 곧 제공된다는 약속은 하지 않는다.
const webOnlyNote = '업무 기능은 사이로 웹(PC·모바일 브라우저)에서 이용할 수 있습니다.';

/// KST(UTC+9) 날짜·시각 표기. 예: 2027년 1월 26일 00:30.
/// 서버는 종료 "시각"부터 접근을 끊으므로 날짜만 쓰면 그날 중 이용할 수 있다고 오해하게 된다.
String formatKstDateTime(DateTime instant) {
  final kst = instant.toUtc().add(const Duration(hours: 9));
  String two(int value) => value.toString().padLeft(2, '0');
  return '${kst.year}년 ${kst.month}월 ${kst.day}일 ${two(kst.hour)}:${two(kst.minute)}';
}

/// 접근 상태별 안내. [webNote]는 그 상태에서 웹으로 실제 할 수 있는 일을 알릴 때만 붙인다.
/// 접근이 끝난 상태(REMOVED·RETURN_EXPIRED)와 웹에서도 할 일이 없는 대기 상태에는 붙이지 않는다.
class AccessNotice {
  const AccessNotice(this.title, this.body, {this.webNote});

  final String title;
  final String body;
  final String? webNote;

  String get description => webNote == null ? body : '$body $webNote';

  static AccessNotice of(SessionInfo session) {
    final owner = session.roleGroup == 'OWNER';
    final returnEnds = session.returnPeriodEndsAt;
    return switch (session.accessCondition) {
      AccessCondition.active => const AccessNotice(
          '업무는 사이로 웹에서 이용해 주세요',
          '이 앱에는 아직 업무 화면이 없습니다.',
          webNote: webOnlyNote,
        ),
      AccessCondition.preVerification => const AccessNotice(
          '사무소 설정이 필요합니다',
          '사무소를 만들거나 참여 요청을 마쳐야 업무를 시작할 수 있습니다.',
          webNote: '사무소 만들기와 참여 요청은 사이로 웹(PC·모바일 브라우저)에서 할 수 있습니다.',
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
            _NoticeCard(notice: notice),
            const SizedBox(height: 16),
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
