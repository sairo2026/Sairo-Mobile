import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../api_error.dart';
import '../error_messages.dart';

/// 오류 화면의 제목을 고르는 분류. 문구 자체는 [describeError]가 정한다.
enum ErrorKind { connection, server, forbidden, saveUnknown, generic }

ErrorKind classifyError(Object error, {bool isWrite = false}) {
  if (error is! ApiError) {
    return ErrorKind.generic;
  }
  if (isWrite && error.isWriteOutcomeUnknown) {
    return ErrorKind.saveUnknown;
  }
  if (error.isContractError || error.statusCode >= 500) {
    return ErrorKind.server;
  }
  if (error.isNetworkError) {
    return ErrorKind.connection;
  }
  if (error.statusCode == 403) {
    return ErrorKind.forbidden;
  }
  return ErrorKind.generic;
}

const _titles = <ErrorKind, String>{
  ErrorKind.connection: '연결하지 못했습니다',
  ErrorKind.server: '서버가 응답하지 못했습니다',
  ErrorKind.forbidden: '권한이 없습니다',
  ErrorKind.saveUnknown: '저장 결과를 확인하지 못했습니다',
  ErrorKind.generic: '처리하지 못했습니다',
};

/// 불러오는 중 화면. 스크린 리더는 [label]을 읽는다.
class LoadingView extends StatelessWidget {
  const LoadingView({super.key, this.label = '불러오는 중입니다.'});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Semantics(
        liveRegion: true,
        label: label,
        child: ExcludeSemantics(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(label, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}

/// 입력 칸 아래나 화면 위쪽에 붙이는 한 덩어리 오류 안내.
class ErrorBanner extends StatelessWidget {
  const ErrorBanner({super.key, required this.copy, this.extra});

  final ErrorCopy copy;
  final String? extra;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: SairoColors.errorBg,
          border: Border.all(color: SairoColors.error),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              copy.message,
              style: const TextStyle(color: SairoColors.error),
            ),
            if (extra != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(extra!,
                    style: const TextStyle(color: SairoColors.error)),
              ),
            if (copy.reference != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: SelectableText(
                  '오류 참조번호: ${copy.reference}',
                  style: const TextStyle(color: SairoColors.ink2, fontSize: 13),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 화면 전체를 대신하는 오류 안내. 연결 실패·서버 오류·권한 부족·저장 결과 미확정을 같은 틀로 보인다.
class ErrorView extends StatelessWidget {
  const ErrorView({
    super.key,
    required this.error,
    this.isWrite = false,
    this.onRetry,
    this.secondaryLabel,
    this.onSecondary,
  });

  final Object error;

  /// 저장 요청에서 난 오류인지. true면 결과 미확정 오류에 저장 여부 확인 안내를 보인다.
  final bool isWrite;
  final VoidCallback? onRetry;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  @override
  Widget build(BuildContext context) {
    final kind = classifyError(error, isWrite: isWrite);
    final copy = isWrite ? describeWriteError(error) : describeError(error);
    return Center(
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
                  _titles[kind]!,
                  style: Theme.of(context).textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                copy.message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: SairoColors.ink2),
              ),
              if (copy.reference != null) ...[
                const SizedBox(height: 8),
                SelectableText(
                  '오류 참조번호: ${copy.reference}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: SairoColors.ink2, fontSize: 13),
                ),
              ],
              if (onRetry != null) ...[
                const SizedBox(height: 24),
                FilledButton(onPressed: onRetry, child: const Text('다시 시도')),
              ],
              if (onSecondary != null && secondaryLabel != null) ...[
                const SizedBox(height: 8),
                TextButton(onPressed: onSecondary, child: Text(secondaryLabel!)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 목록이 비었을 때의 안내. 당겨서 새로고침이 되도록 스크롤 가능한 목록 안에 넣어 쓴다.
class EmptyView extends StatelessWidget {
  const EmptyView({super.key, required this.title, this.body});

  final String title;
  final String? body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Semantics(
        container: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            if (body != null) ...[
              const SizedBox(height: 8),
              Text(
                body!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: SairoColors.ink2),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 화면 일부(목록 안·카드 안)에서 쓰는 오류 안내. 전체 화면 오류인 [ErrorView]와 달리 스크롤 영역 안에 넣을 수 있다.
class InlineError extends StatelessWidget {
  const InlineError({super.key, required this.error, this.onRetry});

  final Object error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final retryable = classifyError(error) != ErrorKind.forbidden;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ErrorBanner(copy: describeError(error)),
        if (onRetry != null && retryable)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: onRetry,
              child: const Text('다시 시도'),
            ),
          ),
      ],
    );
  }
}
