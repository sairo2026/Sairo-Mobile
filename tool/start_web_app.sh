#!/usr/bin/env bash
# Sairo-FE 폴더($1)의 빌드 결과와 모의 서버를 이 기기에서만 띄운다. CI 전용이다.
set -euo pipefail
mock="$(cd "$(dirname "$0")" && pwd)/web_mock_server.mjs"
cd "$1"
cp "$mock" .app-mock.mjs
nohup node .app-mock.mjs > app-mock.log 2>&1 &
NODE_OPTIONS="--require=$(dirname "$mock")/first_document.cjs" \
  nohup npm run start -- --hostname 127.0.0.1 --port 3000 > app-web.log 2>&1 &
for _ in $(seq 60); do
  if grep -q 'mock api ready' app-mock.log && curl --max-time 5 -sf -H "Accept: */*" -o /dev/null http://localhost:3000/login; then
    echo 'web app and mock api are ready'
    exit 0
  fi
  sleep 1
done
echo "Loopback services did not become ready"
exit 1
