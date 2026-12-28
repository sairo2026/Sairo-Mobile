import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'core/api_client.dart';

export 'app/app.dart' show SairoApp;

void main() {
  runApp(
    SairoApp(
      checkVersion: true,
      client: isAllowedBaseUrl(apiBaseUrl) ? ApiClient(baseUrl: apiBaseUrl) : null,
    ),
  );
}
