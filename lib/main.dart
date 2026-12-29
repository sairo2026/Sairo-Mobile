import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/services.dart' show appFlavor;
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'core/api_client.dart';
import 'shell/app_environment.dart';
import 'shell/shell_app.dart';

export 'app/app.dart' show SairoApp;

void main() {
  final config = AppConfig.resolve(
    flavor: appFlavor,
    release: kReleaseMode,
    entry: const String.fromEnvironment('APP_ENTRY'),
    webOrigin: const String.fromEnvironment('WEB_ORIGIN'),
    apiBaseUrl: apiBaseUrl,
    allowProductionApiInTest: const bool.fromEnvironment(
      'ALLOW_PRODUCTION_API_IN_TEST',
    ),
  );
  runApp(buildApp(config));
}

Widget buildApp(AppConfig config) => switch (config) {
  ShellConfig() => ShellApp.fromConfig(config),
  NativeConfig() => SairoApp(
    checkVersion: true,
    client: ApiClient(baseUrl: config.apiBaseUrl),
  ),
  ConfigProblem() => ConfigProblemApp(problem: config),
};
