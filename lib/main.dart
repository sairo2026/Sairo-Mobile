import 'package:flutter/widgets.dart';

void main() {
  runApp(const SairoApp());
}

class SairoApp extends StatelessWidget {
  const SairoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      color: const Color(0xFFFFFFFF),
      pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) {
        return PageRouteBuilder<T>(
          settings: settings,
          pageBuilder: (context, _, __) => builder(context),
        );
      },
      home: const Center(child: Text('사이로')),
    );
  }
}
