/// 푸시 알림 연결 지점. 서버의 발송 기능과 FCM·APNs 설정이 아직 없어 기본 구현은 아무 일도 하지 않는다.
/// 서버에 있는 것과 없는 것은 docs/webview-inventory.md의 "푸시 알림 계약"에 있다.
abstract class PushGateway {
  /// 이 기기의 푸시 등록을 지운다(로그아웃·계정 전환).
  Future<void> unregister();

  /// 사용자가 누른 알림이 가리키는 웹 화면 경로(예: `/tasks`). 출처나 토큰을 담지 않는다.
  Stream<String> get openedPaths;
}

class NoPushGateway implements PushGateway {
  const NoPushGateway();

  @override
  Future<void> unregister() async {}

  @override
  Stream<String> get openedPaths => const Stream.empty();
}
