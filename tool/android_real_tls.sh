#!/usr/bin/env bash
# An ephemeral CA is trusted only by this one internalDebug build on localhost.
set -euo pipefail
umask 077
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]
[[ ! -e android/key.properties && ! -e "$RUNNER_TEMP/trial-tls" ]]
res=android/app/src/internalDebug/res
mkdir "$RUNNER_TEMP/trial-tls"
mkdir -p "$res/raw" "$res/xml"
[[ ! -e "$res/raw/trial_ca.pem" && ! -e "$res/xml/network_security_config.xml" ]]
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj '/CN=Loopback trial' \
  -addext 'basicConstraints=critical,CA:TRUE,pathlen:0' -addext 'keyUsage=critical,keyCertSign' \
  -keyout "$RUNNER_TEMP/trial-tls/root-key.pem" -out "$res/raw/trial_ca.pem"
(
  cd "$RUNNER_TEMP/trial-tls"
  openssl req -newkey rsa:2048 -nodes -subj '/CN=localhost' -keyout key.pem -out localhost.csr
  printf '%s\n' 'subjectAltName=DNS:localhost' 'basicConstraints=critical,CA:FALSE' \
    'extendedKeyUsage=serverAuth' 'keyUsage=critical,digitalSignature,keyEncipherment' > loopback.ext
  openssl x509 -req -in localhost.csr -days 1 -CA "$GITHUB_WORKSPACE/$res/raw/trial_ca.pem" \
    -CAkey root-key.pem -set_serial 1 -extfile loopback.ext -out localhost.pem
  openssl verify -verify_hostname localhost -purpose sslserver \
    -CAfile "$GITHUB_WORKSPACE/$res/raw/trial_ca.pem" localhost.pem
)
cat > "$res/xml/network_security_config.xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<network-security-config>
    <base-config cleartextTrafficPermitted="false">
        <trust-anchors><certificates src="system"/></trust-anchors>
    </base-config>
    <domain-config cleartextTrafficPermitted="true">
        <domain includeSubdomains="false">localhost</domain>
        <trust-anchors><certificates src="@raw/trial_ca"/></trust-anchors>
    </domain-config>
    <domain-config cleartextTrafficPermitted="true">
        <domain includeSubdomains="false">127.0.0.1</domain>
    </domain-config>
</network-security-config>
XML
