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
NM_CONNECTIONS_DIR=/state/nm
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

sh 'mkdir -p /stub /state/nm /run/openwaters-web && openssl genpkey -algorithm ed25519 -out /state/station.key'
sh 'echo token >/state/station.token; mkdir -p /state/ais-catcher /state/replaced-connections'
sh 'printf "type=wifi\nssid=Old\n" >/state/replaced-connections/old.nmconnection; printf "type=ethernet\n" >/state/replaced-connections/wired.nmconnection'
sh 'echo connected >/stub/nmcli.state; echo "wifi:connected:wlan0:Harbor" >/stub/nmcli.devices; echo label >/stub/label'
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
[ "$(jq -c '[has("config_api"), has("release"), .tailscale_code]' <<<"$status")" = '[false,false,null]' ] || fail "status has settings-service fields or a Tailscale code with no login link: $status"
dev test -s /run/openwaters/ui/index.html || fail "the page was not put in the run directory"
dev test -s /run/openwaters/ui/settings.html || fail "the settings page was not put in the run directory"
published=$(dev cat /run/openwaters/ui/static/settings.json)
[ "$(jq -c '[(.updated | type), .name_error, .last_change, .settings.name, .settings.outputs]' <<<"$published")" = '["string",null,null,"",[]]' ] || fail "status did not publish empty settings: $published"
pass "the status file reports the station, network, receiver and services, and publishes the settings"

# The login link's code is shown, and only its code. Once the device has joined there is nothing to show.
sh 'echo https://login.tailscale.com/a/abc123def456 >/stub/tailscale-url' && dev openwaters-status
status=$(dev cat /run/openwaters/ui/static/status.json)
[ "$(jq -c '[.tailscale, .tailscale_code]' <<<"$status")" = '["NeedsLogin","abc123def456"]' ] || fail "status with a login link is $status"
grep -q 'login.tailscale.com' <<<"$status" && fail "status carries the whole login link: $status"
sh 'echo https://example.invalid/a/abc123 >/stub/tailscale-url' && dev openwaters-status
[ "$(dev jq -c .tailscale_code /run/openwaters/ui/static/status.json)" = null ] || fail "a link that is not Tailscale's gave a code"
sh 'echo https://login.tailscale.com/a/abc123def456 >/stub/tailscale-url; echo Running >/stub/tailscale-state' && dev openwaters-status
status=$(dev cat /run/openwaters/ui/static/status.json)
[ "$(jq -c '[.tailscale, .tailscale_code]' <<<"$status")" = '["Running",null]' ] || fail "status of a joined device is $status"
sh 'rm /stub/tailscale-url /stub/tailscale-state'
pass "the status file shows the code of Tailscale's login link until the device has joined"

sh 'echo restarting >/stub/state' && dev openwaters-status
[ "$(dev jq -c '[.receiver.detected, .ais_catcher.state]' /run/openwaters/ui/static/status.json)" = '[false,"restarting"]' ] || fail "a restarting AIS-catcher was not reported as no receiver"
sh 'rm /stub/state /stub/label /state/station.key; touch /run/openwaters/setup' && dev openwaters-status
[ "$(dev jq -c '[.station, .network.mode, .network.name, .ais_catcher.state]' /run/openwaters/ui/static/status.json)" = '[null,"setup","OpenWaters-SETUP","missing"]' ] || fail "status without a key or container is $(dev cat /run/openwaters/ui/static/status.json)"
sh 'rm /run/openwaters/setup; echo label >/stub/label; openssl genpkey -algorithm ed25519 -out /state/station.key'
sh 'echo "wifi:connected (externally):wlan0:Bob\\: Boat" >/stub/nmcli.devices; printf "ActiveState=activating\nResult=success\nExecMainExitTimestampMonotonic=0\n" >/stub/systemctl.show' && dev openwaters-status
[ "$(dev jq -c '[.network.name, .network.address, .agent.ok]' /run/openwaters/ui/static/status.json)" = '["Bob: Boat","192.0.2.7",null]' ] || fail "status with a colon in the network name and a running agent is $(dev cat /run/openwaters/ui/static/status.json)"
sh 'printf "ActiveState=failed\nResult=exit-code\nExecMainExitTimestampMonotonic=5\n" >/stub/systemctl.show' && dev openwaters-status
[ "$(dev jq -c .agent.ok /run/openwaters/ui/static/status.json)" = false ] || fail "a failed agent was not reported"
sh 'rm /stub/systemctl.show; echo "wifi:connected:wlan0:Harbor" >/stub/nmcli.devices'
pass "the status file copes with no receiver, no key, setup mode, odd network names and an agent mid-run"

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
# A page on another site that points its name at the device still sends its own name.
[ "$(get -H "'Host: evil.example'" http://127.0.0.1:8080/)" = 421 ] || fail "a request for another host was answered"
name=$(dev hostname)
[ "$(get -H "'Host: $name.local'" http://127.0.0.1:8080/)" = 200 ] || fail "the device's own name was refused"
[ "$(get -H "'Host: $name-2.local:80'" http://127.0.0.1:8080/)" = 200 ] || fail "the name avahi gives a second device was refused"
[ "$(get -H "'Host: $name.tail1234.ts.net'" http://127.0.0.1:8080/)" = 200 ] || fail "the device's Tailscale name was refused"
[ "$(get -H "'Host: $name-4cae.tail1234.ts.net'" http://127.0.0.1:8080/)" = 200 ] || fail "the device's Tailscale name with its short ID was refused"
[ "$(get -H "'Host: $name-4cae.local'" http://127.0.0.1:8080/)" = 421 ] || fail "a name with a short ID was answered outside Tailscale"
[ "$(get -H "'Host: $name-2.evil.example'" http://127.0.0.1:8080/)" = 421 ] || fail "a lookalike host was answered"
[ "$(sh "curl -s -I http://127.0.0.1:8080/static/app.js | grep -ci '^content-length'")" = 1 ] || fail "HEAD is not answered"
post='-X POST http://127.0.0.1:8080/start-over'
json="-H 'Content-Type: application/json'"
own="-H 'X-Openwaters-Request: 1'"
[ "$(get "$post $json -d '{}'")" = 403 ] || fail "start over accepted without the request header"
[ "$(get "$post $own -d 'identity=true'")" = 403 ] || fail "start over accepted a form post"
[ "$(get "$post $own $json -H 'Host: evil.example' -d '{}'")" = 421 ] || fail "start over accepted for another host"
[ "$(get "$post $own $json -H 'Origin: http://evil.example' -d '{}'")" = 403 ] || fail "start over accepted from another origin"
[ "$(get "$post $own $json -d 'nonsense'")" = 400 ] || fail "start over accepted a body that is not JSON"
dev test ! -e /run/openwaters-web/start-over || fail "a refused request left a request file"
[ "$(get "$post $own $json -d '{\"identity\":\"yes\"}'")" = 202 ] || fail "start over was refused"
[ "$(dev cat /run/openwaters-web/start-over)" = settings ] || fail "anything but true asked for a new identity"
[ "$(get "$post $own $json -H 'Origin: http://127.0.0.1:8080' -d '{\"identity\":true}'")" = 202 ] || fail "start over with identity was refused"
[ "$(dev cat /run/openwaters-web/start-over)" = identity ] || fail "the request file is $(dev cat /run/openwaters-web/start-over)"
pass "the status page serves only its files and takes a start over request only from itself"

# Settings page server
[ "$(get http://127.0.0.1:8080/settings)" = 200 ] || fail "the settings page is not served"
sconf='-X POST http://127.0.0.1:8080/settings'
valid='{"name":"  Test Boat ","wifi_country":"US","receiver":{"gain":30,"bias_tee":true},"outputs":[{"type":"udp","host":"10.0.0.5","port":10110}]}'
[ "$(get "$sconf $json -d '$valid'")" = 403 ] || fail "settings accepted without the request header"
[ "$(get "$sconf $own -H 'Content-Type: text/plain' -d '$valid'")" = 403 ] || fail "settings accepted as plain text"
[ "$(get "$sconf $own $json -H 'Origin: http://evil.example' -d '$valid'")" = 403 ] || fail "settings accepted from another origin"
[ "$(get "$sconf $own $json -H 'Host: evil.example' -d '$valid'")" = 421 ] || fail "settings accepted for another host"
dev test ! -e /run/openwaters-web/settings || fail "a refused settings request left a request file"
[ "$(get "$sconf $own $json -d '$valid'")" = 202 ] || fail "valid settings were refused"
[ "$(dev jq -c . /run/openwaters-web/settings)" = '{"name":"Test Boat","wifi_country":"US","receiver":{"gain":30,"ppm":null,"bias_tee":true,"config":null},"outputs":[{"type":"udp","host":"10.0.0.5","port":10110}]}' ] || fail "the settings request file is $(dev cat /run/openwaters-web/settings)"
dev rm /run/openwaters-web/settings
for body in 'nonsense' '[]' '{"nope":1}' '{"receiver":{"gain":99}}' '{"receiver":{"ppm":1.5}}' '{"wifi_country":"us"}' \
  '{"outputs":[{"type":"udp","host":"bad host","port":1}]}' '{"outputs":[{"type":"tcp","host":"a.example","port":0}]}' \
  '{"outputs":[{"type":"udp","host":"fe80::1%wlan0","port":10110}]}' '{"receiver":{"config":{"x":NaN}}}' \
  '{"receiver":{"config":{"x":1e999}}}' '{"name":"\ud800"}'; do
  reply=$(sh "curl -s -w ' %{http_code}' $sconf $own $json -d '$body'")
  [ "${reply##* }" = 400 ] || fail "settings $body answered ${reply##* }"
  [ "$(jq -r '.error | type' <<<"${reply% *}")" = string ] || fail "settings $body gave no error message: $reply"
done
# Characters outside ASCII are kept as sent, so what is written is no longer than what was accepted.
[ "$(get "$sconf $own $json -d '{\"name\":\"Sjøfugl é\"}'")" = 202 ] || fail "a name outside ASCII was refused"
[ "$(dev jq -r .name /run/openwaters-web/settings)" = "Sjøfugl é" ] || fail "a name outside ASCII was written as $(dev cat /run/openwaters-web/settings)"
dev grep -q 'u00' /run/openwaters-web/settings && fail "the settings request spells out characters outside ASCII"
dev rm /run/openwaters-web/settings
dev test ! -e /run/openwaters-web/settings || fail "a refused settings request left a request file"
pass "the settings page is served and takes settings only from itself, checked before they are kept"

# Start over
sh 'echo settings >/run/openwaters-web/start-over'
sh 'printf "%s\n" "{\"name\":\"Test Boat\",\"wifi_country\":\"US\",\"receiver\":{\"gain\":30,\"ppm\":null,\"bias_tee\":false,\"config\":null},\"outputs\":[{\"type\":\"udp\",\"host\":\"10.0.0.5\",\"port\":10110}]}" >/state/settings.json; echo good >/state/spec.good; echo tried >/state/spec.trial; echo failed >/state/spec.failed; echo "Test Boat" >/state/station.name'
settings_before=$(dev cat /state/settings.json)
key_before=$(dev cat /state/station.key)
dev openwaters-start-over --request /run/openwaters-web/start-over 2>/dev/null
[ "$(dev cat /stub/nmcli.connections)" = "u2:802-3-ethernet" ] || fail "connections after start over: $(dev cat /stub/nmcli.connections)"
[ "$(dev cat /state/station.key)" = "$key_before" ] || fail "start over changed the station key"
dev test -e /state/station.token || fail "start over removed the token"
[ "$(dev ls /state/replaced-connections)" = wired.nmconnection ] || fail "start over kept a set-aside Wi-Fi connection or removed a wired one"
dev grep -q '^stop openwaters-agent.service' /stub/systemctl.calls || fail "start over did not stop a running agent"
dev test ! -e /run/openwaters-web/start-over || fail "the request file was left behind"
dev test -e /run/openwaters/setup-now || fail "start over did not ask for the setup access point"
[ "$(dev cat /state/settings.json)" = "$settings_before" ] || fail "start over changed the settings: $(dev cat /state/settings.json)"
sh '[ -s /state/spec.good ] && [ -s /state/spec.trial ] && [ -s /state/spec.failed ] && [ -s /state/station.name ]' || fail "start over removed what the device learned about its receiver or its name"
pass "start over forgets Wi-Fi and keeps the station and its settings"

sh 'echo "u4:802-11-wireless" >>/stub/nmcli.connections; echo junk >/run/openwaters-web/start-over'
dev openwaters-start-over --request /run/openwaters-web/start-over 2>/dev/null
dev test -e /state/station.key || fail "a request that does not say identity removed the key"
dev openwaters-start-over --request /run/openwaters-web/start-over 2>/dev/null
pass "an unknown or missing request never removes the station"

sh 'echo identity >/run/openwaters-web/start-over; rm /stub/systemctl.calls; rm -f /run/openwaters/setup-now'
docker exec -e KEY_WAIT=1 "$NAME" openwaters-start-over --request /run/openwaters-web/start-over 2>/dev/null
sh '[ -e /run/openwaters/setup-now ] && [ ! -e /run/openwaters/starting-over ]' || fail "start over with identity did not ask for the access point or left its marker"
sh '[ ! -e /state/station.key ] && [ ! -e /state/station.token ] && [ ! -e /state/ais-catcher ] && [ ! -e /state/station.name ]' || fail "start over with identity left the station behind"
[ "$(dev jq -c '[.name, .wifi_country, .receiver.gain, .outputs]' /state/settings.json)" = '["","US",30,[{"type":"udp","host":"10.0.0.5","port":10110}]]' ] || fail "start over with identity left settings $(dev cat /state/settings.json)"
sh '[ -s /state/spec.good ]' || fail "start over with identity removed the spec that worked"
dev grep -q '^rm --force ais-catcher' /stub/docker.calls || fail "the old station's AIS-catcher was left running"
dev grep -q 'start --no-block openwaters-agent.service' /stub/systemctl.calls || fail "the agent was not started again"
dev openwaters-start-over --bogus 2>/dev/null && fail "an unknown option was accepted"
pass "start over with identity removes the station key, token and feeder, and blanks the name"

# Setup watcher
watch() { docker exec -e NETWATCH_ONCE=1 -e POLL=15 -e SETUP_POLL=1 "$@" "$NAME" openwaters-netwatch 2>/dev/null; }
calls() { sh 'cat /stub/wifi-connect.calls 2>/dev/null | wc -l'; }
sh 'rm -f /stub/systemctl.calls /run/openwaters/setup-now; echo "wifi:connected:wlan0:Harbor" >/stub/nmcli.devices; echo "u1:802-11-wireless" >/stub/nmcli.connections'
sh 'printf "[connection]\ntype=wifi\n\n[wifi]\nssid=Harbor\n" >/state/nm/harbor.nmconnection'
watch
[ "$(calls)" = 0 ] || fail "the access point started while online"
sh 'echo disconnected >/stub/nmcli.state'
watch -e OFFLINE_GRACE=30
[ "$(calls)" = 0 ] || fail "the access point started before the wait was over"
sh 'touch /run/openwaters/starting-over'
watch -e OFFLINE_GRACE=15
[ "$(calls)" = 0 ] || fail "the access point started while start over was running"
sh 'rm /run/openwaters/starting-over'
watch -e OFFLINE_GRACE=15
[ "$(calls)" = 1 ] || fail "the access point did not start when offline"
dev grep -q -- "--portal-ssid OpenWaters-SETUP " /stub/wifi-connect.calls || fail "with no key the access point was named: $(dev cat /stub/wifi-connect.calls)"
sh 'openssl genpkey -algorithm ed25519 -out /state/station.key; rm /stub/systemctl.calls'
watch -e OFFLINE_GRACE=15
id=$(sh 'openssl pkey -in /state/station.key -pubout -outform DER | tail -c 32 | sha256sum | cut -c1-4 | tr a-f A-F')
dev grep -q -- "--portal-ssid OpenWaters-$id --ui-directory /run/openwaters/ui" /stub/wifi-connect.calls || fail "wifi-connect was run as: $(dev cat /stub/wifi-connect.calls)"
[ "$(dev jq -r .short_id /run/openwaters/ui/static/status.json)" = "$id" ] || fail "the status page and the access point disagree on the short ID"
[ "$(dev grep -c 'openwaters-web.service' /stub/systemctl.calls)" = 2 ] || fail "the status page was not stopped for the access point and started after"
dev test ! -e /run/openwaters/setup || fail "setup mode was left on"
pass "the watcher starts the access point when offline, named after the station"

# With a saved network the short wait for a new receiver does not apply, and without one it does.
watch -e OFFLINE_GRACE=30 -e NEW_GRACE=15
[ "$(calls)" = 2 ] || fail "a receiver with a saved network used the wait for a new one"
sh ': >/stub/nmcli.connections'
watch -e OFFLINE_GRACE=30 -e NEW_GRACE=15
[ "$(calls)" = 3 ] || fail "a receiver with no saved network waited the long wait"
sh 'echo "u1:802-11-wireless" >/stub/nmcli.connections'

# wifi-connect removes a network's saved connection before it tries a new password.
sh 'printf "[connection]\r\ntype=802-11-wireless\r\n\r\n[wifi]\r\nssid=Harbor\r\n" >/state/nm/harbor.nmconnection; printf "type=wifi\nmode=ap\nssid=OpenWaters-X\n" >/state/nm/portal.nmconnection'
sh 'printf "/state/nm/harbor.nmconnection\n/state/nm/portal.nmconnection\n" >/stub/wifi-connect.delete'
watch -e OFFLINE_GRACE=15
dev grep -q '^ssid=Harbor' /state/nm/harbor.nmconnection || fail "a saved connection lost during setup was not put back"
# A connection made during setup for the same network is newer than the copy.
dev test ! -e /state/nm/portal.nmconnection || fail "wifi-connect's own access point connection was put back"
sh 'printf "type=wifi\nssid=Harbor\npsk=new\n" >/stub/keep; echo /state/nm/harbor.nmconnection >/stub/wifi-connect.add'
watch -e OFFLINE_GRACE=15
sh 'rm /stub/wifi-connect.add'
dev grep -q psk=new /state/nm/harbor.nmconnection || fail "an old copy went over the connection made during setup"
[ "$(dev ls /state/nm)" = harbor.nmconnection ] || fail "after setup the saved connections are: $(dev ls /state/nm)"
dev test ! -e /state/setup-connections || fail "the copies of saved connections were left behind"
sh 'rm /stub/wifi-connect.delete'
pass "a saved connection that setup removed and did not replace is put back"

# A watcher stopped partway leaves setup mode on and the status page stopped; the next one clears it.
sh 'touch /run/openwaters/setup; echo connected >/stub/nmcli.state; rm /stub/systemctl.calls'
watch
dev test ! -e /run/openwaters/setup || fail "setup mode left by a stopped watcher was not cleared"
dev grep -q '^start openwaters-web.service' /stub/systemctl.calls || fail "the status page was not started again"

sh 'echo disconnected >/stub/nmcli.state; echo "ethernet:disconnected:eth0:" >/stub/nmcli.devices'
before=$(calls)
watch -e OFFLINE_GRACE=15
[ "$(calls)" = "$before" ] || fail "the access point started on a device with no Wi-Fi"

# A cable with a route out, plugged in while the access point is up, closes it, unless a person asked for
# setup. A cable that leads nowhere does not.
sh 'printf "wifi:disconnected:wlan0:\nethernet:connected:eth0:Wired\n" >/stub/nmcli.devices; echo 4 >/stub/wifi-connect.stay'
start=$(date +%s)
watch -e OFFLINE_GRACE=15
[ $(($(date +%s) - start)) -ge 4 ] || fail "a cable with no route out closed the access point"
sh 'echo 60 >/stub/wifi-connect.stay; (sleep 3; echo connected >/stub/nmcli.state) >/dev/null 2>&1 &'
before=$(calls)
start=$(date +%s)
watch -e OFFLINE_GRACE=15
[ "$(calls)" = $((before + 1)) ] || fail "the access point did not start before the cable came up"
[ $(($(date +%s) - start)) -lt 30 ] || fail "the access point stayed up after a wired connection came up"
sh 'echo 3 >/stub/wifi-connect.stay; echo connected >/stub/nmcli.state; touch /run/openwaters/setup-now'
before=$(calls)
start=$(date +%s)
watch
[ "$(calls)" = $((before + 1)) ] || fail "a start over request did not start the access point"
[ $(($(date +%s) - start)) -ge 3 ] || fail "a wired connection closed an access point a person asked for"
dev test ! -e /run/openwaters/setup-now || fail "the start over request was not cleared"
pass "the watcher recovers from a stop, needs Wi-Fi, and yields to a cable unless asked"
