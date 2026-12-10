#!/usr/bin/env bash
# Runs the status file, the status page's server, start over and the setup watcher on Debian Trixie, with
# NetworkManager, Docker, systemd and wifi-connect replaced by stubs.
#
#   test/setup.sh
set -euo pipefail

REPO=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d)
NAME=openwaters-setup-test
cleanup() {
  docker rm --force "$NAME" >/dev/null 2>&1
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "ok: $*"; }

docker build --quiet --tag openwaters-agent-test "$REPO/test" >/dev/null
cat >"$WORK/agent.conf" <<CONF
AISCAST_URL=http://127.0.0.1:9
STATE_DIR=/state
RUN_DIR=/run/openwaters
VERSION_FILE=/etc/openwaters/version
CATCHER_STATS_URL=http://127.0.0.1:9/api/stat.json
INTERNET_CHECK_URL=http://127.0.0.1:9/
CONF
# One long-lived container stands for the device, so state is seen the same way by every step.
docker run --detach --rm --name "$NAME" \
  -v "$REPO/rootfs/usr/local:/usr/local:ro" -v "$REPO/rootfs/usr/share/openwaters:/usr/share/openwaters:ro" \
  -v "$REPO/test/stubs:/stubs:ro" -v "$WORK/agent.conf:/etc/openwaters/agent.conf:ro" \
  -e STUB_DIR=/stub -e PATH=/stubs:/usr/local/sbin:/usr/bin:/bin \
  -e OPENWATERS_WEB_PORT=8080 -e OPENWATERS_REQUEST_DIR=/run/openwaters-web \
  openwaters-agent-test sleep 600 >/dev/null
dev() { docker exec "$NAME" "$@"; }
sh() { docker exec "$NAME" bash -c "$1"; }

sh 'mkdir -p /stub /state /run/openwaters-web && openssl genpkey -algorithm ed25519 -out /state/station.key'
sh 'echo token >/state/station.token; echo cached >/state/config.json; mkdir -p /state/ais-catcher /state/replaced-connections'
sh 'echo connected >/stub/nmcli.state; echo "wifi:connected:Harbor:wlan0" >/stub/nmcli.devices; echo label >/stub/label'
sh 'printf "u1:802-11-wireless\nu2:802-3-ethernet\nu3:802-11-wireless\n" >/stub/nmcli.connections'

# Status file
dev openwaters-status
status=$(dev cat /run/openwaters/ui/static/status.json)
want=$(sh 'openssl pkey -in /state/station.key -pubout -outform DER | tail -c 32 | base64 | tr "+/" "-_" | tr -d "=\n"')
[ "$(jq -r .station <<<"$status")" = "ed25519:$want" ] || fail "status names the wrong station: $status"
[ "$(jq -r '.short_id | test("^[0-9A-F]{4}$")' <<<"$status")" = true ] || fail "no short ID: $status"
[ "$(jq -c .network <<<"$status")" = '{"mode":"wifi","name":"Harbor","address":"192.0.2.7"}' ] || fail "network is $(jq -c .network <<<"$status")"
[ "$(jq -c '[.internet, .open_waters]' <<<"$status")" = '[false,false]' ] || fail "an unreachable server was reported reachable"
[ "$(jq -c .receiver <<<"$status")" = '{"detected":true,"devices":["0bda:2838 Realtek Semiconductor Corp. RTL2838 DVB-T"]}' ] || fail "receiver is $(jq -c .receiver <<<"$status")"
[ "$(jq -c '[.ais_catcher.state, .ais_catcher.messages, .tailscale, .agent.ok]' <<<"$status")" = '["running",null,"NeedsLogin",true]' ] || fail "status is $status"
dev test -s /run/openwaters/ui/index.html || fail "the page was not put in the run directory"
pass "the status file reports the station, network, receiver and services"

sh 'echo restarting >/stub/state' && dev openwaters-status
[ "$(dev jq -c '[.receiver.detected, .ais_catcher.state]' /run/openwaters/ui/static/status.json)" = '[false,"restarting"]' ] || fail "a restarting AIS-catcher was not reported as no receiver"
sh 'rm /stub/state /stub/label /state/station.key; touch /run/openwaters/setup' && dev openwaters-status
[ "$(dev jq -c '[.station, .network.mode, .network.name, .ais_catcher.state]' /run/openwaters/ui/static/status.json)" = '[null,"setup","OpenWaters-SETUP","missing"]' ] || fail "status without a key or container is $(dev cat /run/openwaters/ui/static/status.json)"
sh 'rm /run/openwaters/setup; echo label >/stub/label; openssl genpkey -algorithm ed25519 -out /state/station.key'
pass "the status file copes with no receiver, no key and setup mode"

# Status page server
docker exec --detach "$NAME" python3 /usr/local/lib/openwaters/web-server
get() { sh "curl -s -o /dev/null -w '%{http_code}' $*"; }
for _ in $(seq 50); do [ "$(get http://127.0.0.1:8080/)" = 200 ] && break; sleep 0.2; done
[ "$(get http://127.0.0.1:8080/)" = 200 ] || fail "the status page is not served"
[ "$(get 'http://127.0.0.1:8080/static/status.json?1')" = 200 ] || fail "the status file is not served"
[ "$(get 'http://[::1]:8080/static/app.js')" = 200 ] || fail "the page is not served over IPv6"
# The page takes a 404 here to mean it is not on the setup access point.
[ "$(get http://127.0.0.1:8080/networks)" = 404 ] || fail "/networks answered on the local network"
[ "$(get --path-as-is http://127.0.0.1:8080/static/../../../etc/passwd)" != 200 ] || fail "a file outside the page was served"
[ "$(get -X POST http://127.0.0.1:8080/connect)" = 404 ] || fail "/connect answered on the local network"
post='-X POST http://127.0.0.1:8080/start-over'
json="-H 'Content-Type: application/json'"
own="-H 'X-Openwaters-Request: 1'"
[ "$(get "$post $json -d '{}'")" = 403 ] || fail "start over accepted without the request header"
[ "$(get "$post $own -d 'identity=true'")" = 403 ] || fail "start over accepted a form post"
[ "$(get "$post $own $json -d 'nonsense'")" = 400 ] || fail "start over accepted a body that is not JSON"
dev test ! -e /run/openwaters-web/start-over || fail "a refused request left a request file"
[ "$(get "$post $own $json -d '{\"identity\":\"yes\"}'")" = 202 ] || fail "start over was refused"
[ "$(dev cat /run/openwaters-web/start-over)" = settings ] || fail "anything but true asked for a new identity"
[ "$(get "$post $own $json -d '{\"identity\":true}'")" = 202 ] || fail "start over with identity was refused"
[ "$(dev cat /run/openwaters-web/start-over)" = identity ] || fail "the request file is $(dev cat /run/openwaters-web/start-over)"
pass "the status page serves only its files and takes a start over request only from itself"

# Start over
sh 'echo settings >/run/openwaters-web/start-over'
key_before=$(dev cat /state/station.key)
dev openwaters-start-over --request /run/openwaters-web/start-over 2>/dev/null
[ "$(dev cat /stub/nmcli.connections)" = "u2:802-3-ethernet" ] || fail "connections after start over: $(dev cat /stub/nmcli.connections)"
[ "$(dev cat /state/station.key)" = "$key_before" ] || fail "start over changed the station key"
dev test -e /state/station.token || fail "start over removed the token"
dev test ! -e /state/config.json || fail "start over kept cached settings"
dev test ! -e /run/openwaters-web/start-over || fail "the request file was left behind"
dev test -e /run/openwaters/setup-now || fail "start over did not ask for the setup access point"
pass "start over forgets Wi-Fi and settings and keeps the station"

sh 'echo "u4:802-11-wireless" >>/stub/nmcli.connections; echo junk >/run/openwaters-web/start-over'
dev openwaters-start-over --request /run/openwaters-web/start-over 2>/dev/null
dev test -e /state/station.key || fail "a request that does not say identity removed the key"
dev openwaters-start-over --request /run/openwaters-web/start-over 2>/dev/null
pass "an unknown or missing request never removes the station"

sh 'echo identity >/run/openwaters-web/start-over'
dev openwaters-start-over --request /run/openwaters-web/start-over 2>/dev/null
sh '[ ! -e /state/station.key ] && [ ! -e /state/station.token ] && [ ! -e /state/ais-catcher ]' || fail "start over with identity left the station behind"
dev grep -q '^rm --force ais-catcher' /stub/docker.calls || fail "the old station's AIS-catcher was left running"
dev grep -q 'start --no-block openwaters-agent.service' /stub/systemctl.calls || fail "the agent was not asked to make a new station"
dev openwaters-start-over --bogus 2>/dev/null && fail "an unknown option was accepted"
pass "start over with identity removes the station key, token and feeder"

# Setup watcher
watch() { docker exec -e NETWATCH_ONCE=1 -e POLL=15 "$@" "$NAME" openwaters-netwatch 2>/dev/null; }
calls() { sh 'cat /stub/wifi-connect.calls 2>/dev/null | wc -l'; }
sh 'openssl genpkey -algorithm ed25519 -out /state/station.key; rm -f /stub/systemctl.calls /run/openwaters/setup-now; echo "wifi:connected:Harbor:wlan0" >/stub/nmcli.devices'
watch
[ "$(calls)" = 0 ] || fail "the access point started while online"
sh 'echo disconnected >/stub/nmcli.state'
watch -e OFFLINE_GRACE=30 -e NEW_GRACE=30
[ "$(calls)" = 0 ] || fail "the access point started before the wait was over"
watch -e OFFLINE_GRACE=15 -e NEW_GRACE=15
[ "$(calls)" = 1 ] || fail "the access point did not start when offline"
id=$(sh 'openssl pkey -in /state/station.key -pubout -outform DER | tail -c 32 | sha256sum | cut -c1-4 | tr a-f A-F')
dev grep -q -- "--portal-ssid OpenWaters-$id --ui-directory /run/openwaters/ui" /stub/wifi-connect.calls || fail "wifi-connect was run as: $(dev cat /stub/wifi-connect.calls)"
[ "$(dev grep -c 'openwaters-web.service' /stub/systemctl.calls)" = 2 ] || fail "the status page was not stopped for the access point and started after"
dev test ! -e /run/openwaters/setup || fail "setup mode was left on"
sh 'echo "ethernet:connected:Wired:eth0" >/stub/nmcli.devices'
watch -e OFFLINE_GRACE=15 -e NEW_GRACE=15
[ "$(calls)" = 1 ] || fail "the access point started on a device with no Wi-Fi"
sh 'echo connected >/stub/nmcli.state; echo "wifi:connected:Harbor:wlan0" >/stub/nmcli.devices; touch /run/openwaters/setup-now'
watch
[ "$(calls)" = 2 ] || fail "a start over request did not start the access point"
dev test ! -e /run/openwaters/setup-now || fail "the start over request was not cleared"
pass "the watcher starts the access point when offline or asked, and only with Wi-Fi"
