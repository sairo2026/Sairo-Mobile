import 'package:material_ui/material_ui.dart';

import 'app/theme.dart';

void main() {
  runApp(const SairoApp());
}

/// 앱 뼈대. 화면·인증·API 연결은 아직 없다(이 저장소에서 PR로 이어서 추가한다).
class SairoApp extends StatelessWidget {
  const SairoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '사이로',
      debugShowCheckedModeBanner: false,
      theme: buildSairoTheme(),
      home: const _StartPlaceholder(),
    );
  }
}

class _StartPlaceholder extends StatelessWidget {
  const _StartPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: Text('사이로', key: Key('app-title')),
      ),
    );
  }
}
