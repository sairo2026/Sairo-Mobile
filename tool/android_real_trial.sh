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
echo 'Starting isolated onboarding' >&3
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
     AND EXISTS(SELECT FROM flyway_schema_history WHERE version = '147' AND success)
     AND EXISTS(SELECT FROM flyway_schema_history WHERE version = '148' AND success)
     AND EXISTS(SELECT FROM flyway_schema_history WHERE version = '149' AND success)
     AND EXISTS(SELECT FROM pg_attribute WHERE attrelid = 'public.billing_invoice'::regclass
                AND attname = 'service_period_end' AND NOT attisdropped)
     AND EXISTS(SELECT FROM pg_trigger WHERE tgrelid = 'public.billing_invoice'::regclass
                AND tgname = 'billing_guard_first_paid_service_period' AND tgenabled IN ('O', 'A'))
     AND EXISTS(SELECT FROM pg_index WHERE indexrelid = to_regclass('public.ix_contract_active_office_count')
                AND indrelid = 'public.contract'::regclass AND indisvalid AND indisready)
     AND NOT EXISTS(SELECT FROM flyway_schema_history WHERE NOT success)
     AND (SELECT count(*) FROM billing_launch_trial_entitlement) = 3
     AND (SELECT count(*) FROM promotion_period WHERE charged_amount = 0) = 3
     AND NOT EXISTS(SELECT FROM billing_invoice)
     AND NOT EXISTS(SELECT FROM billing_charge_attempt);")" == t ]]
}
check_database
echo 'Local onboarding passed=3 skipped=0, schema and empty charge ledger verified' >&3

phase=localtls
tls="$RUNNER_TEMP/trial-tls"
node "$GITHUB_WORKSPACE/tool/android_real_https.cjs" >"$private_dir/loopback.log" 2>&1 &
proxy_pid=$!
# The disposable runner also cleans up if setup fails before the account starts.
trap 'kill "$proxy_pid" 2>/dev/null || true; cleanup' EXIT
for attempt in {1..40}; do
  kill -0 "$proxy_pid"
  if curl --silent --fail --max-time 2 --noproxy '*' --resolve localhost:9445:127.0.0.1 \
    --cacert "$GITHUB_WORKSPACE/android/app/src/internalDebug/res/raw/trial_ca.pem" \
    https://localhost:9445/api/public/launch-offer | jq -e '.published == true and .purchaseEnabled == false' >/dev/null; then
    break
  fi
  [[ "$attempt" != 40 ]]
  sleep 0.25
done
adb -s emulator-5554 reverse tcp:9445 tcp:9445
adb -s emulator-5554 reverse tcp:9446 tcp:9446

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
echo 'Starting internal Android journey' >&3
awk '/MemAvailable|SwapFree/ {printf "%s %d MB\n", $1, $2/1024}' /proc/meminfo >&3
df -Pm "$GITHUB_WORKSPACE" | awk 'NR == 2 {print "Disk free: " $4 " MB"}' >&3
cd "$GITHUB_WORKSPACE"
# No server admin settings, database configuration or test mail access in the app process.
app_result=0
(
  unset POSTGRES_PASSWORD POSTGRES_USER E2E_FIXTURE_TOKEN E2E_BOOTSTRAP_INVITATION_FILE
  unset E2E_OPERATOR_STATE E2E_JOURNEY_WORLD
  # Bound only this hosted test process, including install and attachment to Flutter.
  timeout --kill-after=60s 20m bash tool/ci_test.sh android-real integration_test/android_real_test.dart \
    --flavor internal -d emulator-5554
) >&3 || app_result=$?
if (( app_result == 124 || app_result == 137 )); then
  echo 'Internal Android journey timed out or was terminated' >&3
fi
if (( app_result != 0 )) && [[ ! -e "$tls/http-reached" ]]; then
  echo 'App test ended before its WebView opened the first loopback page' >&3
fi
# Only the name of an absent milestone may be printed on failure.
phase=loopback
[[ -f "$tls/http-reached" && -f "$tls/https-reached" ]]
phase=securemarkers
[[ -f "$tls/https-host" && -f "$tls/https-secure" ]]
if [[ -f "$tls/http-host" && -f "$tls/http-secure" ]]; then
  echo 'Synthetic scope check: HTTPS=2 HTTP=2' >&3
elif [[ -f "$tls/http-host" || -f "$tls/http-secure" ]]; then
  echo 'Synthetic scope check: HTTPS=2 HTTP=1' >&3
else
  echo 'Synthetic scope check: HTTPS=2 HTTP=0' >&3
fi
phase=loginrequest
[[ -f "$tls/login-request" && ! -e "$tls/repeated-login" ]]
phase=loginresponse
[[ -f "$tls/login-response" ]]
phase=authorized
[[ -f "$tls/office-response" ]]
phase=android
((app_result == 0))
phase=signout
[[ -f "$tls/logout-response" && -f "$tls/signed-out" ]]
wait "$account_pid"
phase=subscription
[[ -f "$tls/billing-read" && ! -e "$tls/billing-write" ]]
phase=invoices
[[ -f "$tls/invoice-read" ]]
phase=reconciliation
curl --fail --silent --max-time 5 "$E2E_API_ORIGIN/actuator/health" | jq -e '.status == "UP"' >/dev/null
check_database
echo 'Android WebView and Spring API verified, invoices=0 charge-attempts=0 billing-writes=0' >&3
printf '%s %s\n' "$WEB_COMMIT" "$LAUNCH_BE_REF" > "$RUNNER_TEMP/android-real-ok"
