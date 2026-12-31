#!/usr/bin/env bash
# Disposable GitHub-hosted runner only. No mock app API and no shared device-control port.
set -euo pipefail
umask 077
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]
[[ "$API_PROXY_TARGET" == http://127.0.0.1:8080 && "$NEXT_PUBLIC_API_MOCKING" == disabled ]]
[[ "$WEB_COMMIT" =~ ^[a-f0-9]{40}$ && "$LAUNCH_BE_REF" =~ ^[a-f0-9]{40}$ ]]
[[ "$(git -C frontend rev-parse HEAD)" == "$WEB_COMMIT" ]]
[[ "$(git -C backend rev-parse HEAD)" == "$LAUNCH_BE_REF" ]]
[[ ! -e "$RUNNER_TEMP/android-real-ok" ]]
exec 3>&1
exec >"$RUNNER_TEMP/android-real.log" 2>&1
phase=setup
trap 'printf "Isolated Android check failed during %s\n" "$phase" >&3' ERR

# Source the pinned entry point as a whole. Its original checks and EXIT cleanup
# stay active until after Flutter has finished with the same server and database.
cd "$GITHUB_WORKSPACE/frontend"
export E2E_JOURNEY_WORLD="$RUNNER_TEMP/android-trial-office.json"
[[ ! -e "$E2E_JOURNEY_WORLD" ]]
phase=onboarding
source scripts/launch-trial-real-ci.sh
[[ -s "$E2E_JOURNEY_WORLD" ]]
mv "$E2E_JOURNEY_WORLD" "$private_dir/android-office.json"
export E2E_JOURNEY_WORLD="$private_dir/android-office.json"
jq -e '.stats.expected == 3 and .stats.unexpected == 0 and .stats.skipped == 0 and .stats.flaky == 0' \
  "$private_dir/playwright.json" >/dev/null
[[ "$E2E_API_ORIGIN" == http://127.0.0.1:8080 && "$E2E_PORT" == 3000 ]]
phase=ledger
check_database() {
  [[ "$(sql -c "SELECT
     EXISTS(SELECT FROM flyway_schema_history WHERE version = '146' AND success)
     AND NOT EXISTS(SELECT FROM flyway_schema_history WHERE NOT success)
     AND (SELECT count(*) FROM billing_launch_trial_entitlement) = 3
     AND (SELECT count(*) FROM promotion_period WHERE charged_amount = 0) = 3
     AND NOT EXISTS(SELECT FROM billing_invoice)
     AND NOT EXISTS(SELECT FROM billing_charge_attempt);")" == t ]]
}
check_database
echo 'Local onboarding passed=3 skipped=0, schema and empty charge ledger verified' >&3

phase=fixture
adb -s emulator-5554 reverse tcp:3000 tcp:3000
adb -s emulator-5554 reverse tcp:9321 tcp:9321
node "$GITHUB_WORKSPACE/tool/android_real_account.cjs" >"$private_dir/trial-account.log" 2>&1 &
account_pid=$!
for _ in {1..50}; do
  if grep -qx 'ready' "$private_dir/trial-account.log"; then break; fi
  kill -0 "$account_pid"
  sleep 0.4
done
grep -qx 'ready' "$private_dir/trial-account.log"

phase=android
cd "$GITHUB_WORKSPACE"
# No server admin settings, database configuration or test mail access in the app process.
(
  unset POSTGRES_PASSWORD POSTGRES_USER E2E_FIXTURE_TOKEN E2E_BOOTSTRAP_INVITATION_FILE
  unset E2E_OPERATOR_STATE E2E_JOURNEY_WORLD
  bash tool/ci_test.sh android-real integration_test/android_real_test.dart \
    --flavor internal -d emulator-5554
) >&3
wait "$account_pid"
phase=reconciliation
curl --fail --silent --max-time 5 "$E2E_API_ORIGIN/actuator/health" | jq -e '.status == "UP"' >/dev/null
check_database
echo 'Android WebView and Spring API verified, invoices=0 charge-attempts=0' >&3
printf '%s %s\n' "$WEB_COMMIT" "$LAUNCH_BE_REF" > "$RUNNER_TEMP/android-real-ok"
