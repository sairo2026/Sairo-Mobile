#!/usr/bin/env bash
# 에뮬레이터에서 통합 시험을 실행한다. 에뮬레이터의 localhost를 러너의 웹과 모의 서버로 잇는다.
set -euo pipefail
adb -s emulator-5554 reverse tcp:3000 tcp:3000
adb -s emulator-5554 reverse tcp:8080 tcp:8080
run() { flutter test "$1" --flavor internal -d emulator-5554 "${@:2}"; }
# 앞 시험이 실패해도 뒤 시험의 결과와 화면 사진을 남긴다. 하나라도 실패하면 실패다.
failed=0
run integration_test/shell_test.dart || failed=1
run integration_test/web_app_test.dart --dart-define=WEB_ORIGIN=http://localhost:3000 || failed=1
exit $failed
