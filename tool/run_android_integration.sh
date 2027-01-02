#!/usr/bin/env bash
set -euo pipefail
adb -s emulator-5554 reverse tcp:3000 tcp:3000
adb -s emulator-5554 reverse tcp:8080 tcp:8080
adb -s emulator-5554 reverse tcp:9443 tcp:9443
failed=0
bash tool/ci_test.sh shell integration_test/shell_test.dart --flavor internal -d emulator-5554 || failed=1
bash tool/ci_test.sh android integration_test/web_app_test.dart --flavor internal -d emulator-5554 --dart-define=WEB_ORIGIN=http://localhost:3000 || failed=1
exit "$failed"
