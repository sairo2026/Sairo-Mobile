#!/usr/bin/env bash
# 에뮬레이터에서 통합 시험을 실행한다. 에뮬레이터의 localhost를 러너의 웹과 모의 서버로 잇는다.
set -euo pipefail
adb reverse tcp:3000 tcp:3000
adb reverse tcp:8080 tcp:8080
run() { flutter test "$1" --flavor internal -d emulator-5554 "${@:2}"; }
run integration_test/shell_test.dart
run integration_test/web_app_test.dart --dart-define=WEB_ORIGIN=http://localhost:3000
