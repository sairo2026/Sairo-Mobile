import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import 'shell_engine.dart';

typedef _Copy = ({String title, String body});

const _failures = <LoadFailure, _Copy>{
  LoadFailure.offline: (
    title: '연결하지 못했습니다',
    body: '인터넷 연결을 확인한 뒤 다시 시도해 주세요. 저장하던 내용이 있으면 다시 열린 화면에서 저장됐는지 먼저 확인해 주세요.',
  ),
  LoadFailure.timeout: (
    title: '응답이 늦어지고 있습니다',
    body: '잠시 후 다시 시도해 주세요. 저장하던 내용이 있으면 다시 열린 화면에서 저장됐는지 먼저 확인해 주세요.',
  ),
  LoadFailure.insecure: (
    title: '안전한 연결을 확인하지 못했습니다',
    body: '보안 인증서를 확인할 수 없어 열지 않았습니다. 기기의 날짜와 시간을 확인하고, 공용 와이파이라면 다른 네트워크로 바꿔 주세요.',
  ),
  LoadFailure.server: (
    title: '서버가 응답하지 못했습니다',
    body: '잠시 후 다시 시도해 주세요.',
  ),
  LoadFailure.blocked: (
    title: '허용되지 않은 주소입니다',
    body: '사이로가 확인하지 않은 주소라 열지 않았습니다. 처음 화면으로 돌아갑니다.',
  ),
  LoadFailure.crashed: (
    title: '화면이 중단됐습니다',
    body: '기기 메모리가 부족해 화면이 닫혔습니다. 다시 시도해 주세요.',
  ),
  LoadFailure.unsupported: (
    title: '웹 구성 요소를 업데이트해 주세요',
    body: '스토어에서 Android System WebView와 Chrome을 최신 버전으로 업데이트한 뒤 다시 시도해 주세요.',
  ),
  LoadFailure.unknown: (
    title: '화면을 열지 못했습니다',
    body: '잠시 후 다시 시도해 주세요.',
  ),
};

/// 웹 화면을 대신해 전체를 덮는 안내. 아래 웹 화면이나 주소가 비쳐 보이지 않게 배경을 채운다.
class ShellStatusView extends StatelessWidget {
  ShellStatusView.failure(
    LoadFailure failure, {
    super.key,
    required VoidCallback this.onRetry,
  }) : title = _failures[failure]!.title,
       body = _failures[failure]!.body,
       retryLabel = failure == LoadFailure.blocked ? '처음 화면으로' : '다시 시도';

  const ShellStatusView.cleanupFailed({
    super.key,
    required VoidCallback this.onRetry,
  }) : title = '로그아웃을 마치지 못했습니다',
       body = '이 기기에 남은 이전 계정의 자료를 모두 지우지 못했습니다. 다시 시도해 주세요.',
       retryLabel = '다시 정리하기';

  const ShellStatusView.message({
    super.key,
    required this.title,
    required this.body,
  }) : onRetry = null,
       retryLabel = '';

  final String title;
  final String body;
  final String retryLabel;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: SairoColors.surface,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  liveRegion: true,
                  header: true,
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  body,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: SairoColors.ink2),
                ),
                if (onRetry != null) ...[
                  const SizedBox(height: 24),
                  FilledButton(onPressed: onRetry, child: Text(retryLabel)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
