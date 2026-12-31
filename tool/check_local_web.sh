#!/usr/bin/env bash
set -euo pipefail
web=http://localhost:3000
jar="$RUNNER_TEMP/jar"
failed=0
check() {
  local want="$1" got; shift
  got="$(curl -s -o "$RUNNER_TEMP/body" -w '%{http_code}' -b "$jar" -c "$jar" "$@")"
  [ "$got" = "$want" ] || failed=1
}
check 200 $web/login
check 401 $web/api/auth/context
check 200 -H 'content-type: application/json' -d '{"email":"agent@example.com","password":"mock-password-1"}' $web/api/auth/login
check 200 $web/api/auth/context
grep -q OWNER "$RUNNER_TEMP/body" || { failed=1; }
for path in home customers properties visit-coordinations; do check 200 "$web/api/$path"; done
exit "$failed"
