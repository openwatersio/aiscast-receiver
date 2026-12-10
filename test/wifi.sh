#!/usr/bin/env bash
# Runs what the pages ask of root about Wi-Fi on Debian Trixie, with NetworkManager, iw and systemd replaced
# by stubs: saving a network from the settings page, the list of networks in range, and the country the
# setup page asks for.
#
#   test/wifi.sh
set -euo pipefail

REPO=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d)
NAME=openwaters-wifi-test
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
SCAN_WAIT=0
JOIN_WAIT=1
CONF
docker run --detach --rm --name "$NAME" \
  -v "$REPO/rootfs/usr/local:/usr/local:ro" -v "$REPO/rootfs/usr/share/openwaters:/usr/share/openwaters:ro" \
  -v "$REPO/test/stubs:/stubs:ro" -v "$WORK/agent.conf:/etc/openwaters/agent.conf:ro" \
  -e STUB_DIR=/stub -e NM_CONNECTIONS_DIR=/state/nm -e PATH=/stubs:/usr/local/sbin:/usr/bin:/bin \
  openwaters-agent-test sleep 600 >/dev/null
dev() { docker exec "$NAME" "$@"; }
sh() { docker exec "$NAME" bash -c "$1"; }
# Leaves a request as the settings page's server does, and runs the service that takes it.
ask() {
  docker exec --interactive "$NAME" bash -c 'cat >/run/openwaters-web/wifi' <<<"$1"
  dev openwaters-wifi --request /run/openwaters-web/wifi 2>>"$WORK/wifi.log" || true
}
change() { dev jq -c "$1" /state/last-wifi.json; }
saved() { sh 'grep -l "^type=wifi" /state/nm/*.nmconnection 2>/dev/null | wc -l'; }

sh 'mkdir -p /stub /state/nm /run/openwaters /run/openwaters-web'
# A device on the network Harbor, with that one connection saved.
sh 'printf "[connection]\nid=Harbor\nuuid=u1\ntype=wifi\n[wifi]\nssid=Harbor\n" >/state/nm/Harbor.nmconnection'
sh 'echo "u1:802-11-wireless" >/stub/nmcli.connections; echo "u1:802-11-wireless" >/stub/nmcli.active; echo Harbor >/stub/nmcli.ssid.u1'
sh 'echo connected >/stub/nmcli.state; echo "wifi:connected:wlan0:Harbor" >/stub/nmcli.devices'

# The networks NetworkManager lists as in range, as nmcli prints them.
inrange() { docker exec --interactive "$NAME" bash -c 'cat >/stub/nmcli.wifi' <<<"$1"; }
conn() { sh "grep -l '^ssid=$1\$' /state/nm/*.nmconnection"; }

# A network in range with the right password.
inrange $'Harbor:WPA2:70\nMarina Guest:WPA1 WPA2:60'
ask '{"ssid":"Marina Guest","password":"pass \\word 1"}'
[ "$(change '[.ok, .ssid]')" = '[true,"Marina Guest"]' ] || fail "joining a network in range reported $(change .)"
file=$(conn 'Marina Guest') || fail "no connection file holds the network's name"
[ "$(dev stat -c '%a %U' "$file")" = "600 root" ] || fail "the connection file is $(dev stat -c '%a %U' "$file")"
dev grep -qxF 'psk=pass\s\\word\s1' "$file" || fail "the password was not written for a connection file: $(dev grep '^psk=' "$file")"
dev grep -qx 'key-mgmt=wpa-psk' "$file" || fail "a WPA2 network was saved as $(dev grep '^key-mgmt' "$file")"
dev grep -q 'hidden=true' "$file" && fail "a network that shows its name was saved as hidden"
dev grep -q 'connection up uuid' /stub/nmcli.calls || fail "the network in range was not joined"
dev test -f /state/nm/Harbor.nmconnection || fail "joining a network removed the one the device was on"
grep -q 'word' "$WORK/wifi.log" && fail "the password was logged"
dev jq -e '.wifi_change.ok == true and (.wifi_change.time | test("\\.[0-9]{3}Z$"))' /run/openwaters/ui/static/settings.json >/dev/null || fail "the result was not published for the settings page"
pass "a network in range is saved with its password and joined, and the old one stays saved"

# The wrong password: nothing of the try is kept, and the device goes back to the network it was on.
before=$(saved)
inrange $'Harbor:WPA2:70\nMarina Guest:WPA2:60\nCafe:WPA2:50'
sh 'echo new >/stub/nmcli.up-fail; rm -f /stub/nmcli.calls'
ask '{"ssid":"Cafe","password":"wrongpass"}'
[ "$(change '[.ok, (.message | contains("could not join Cafe")), (.message | contains("back on"))]')" = '[false,true,true]' ] || fail "a network that could not be joined reported $(change .)"
[ "$(saved)" = "$before" ] || fail "a network that could not be joined was kept: $(saved) saved, want $before"
dev grep -qx -- '--wait 1 connection up uuid u1' /stub/nmcli.calls || fail "the device did not go back to the network it was on"
dev test -f /state/nm/Harbor.nmconnection || fail "a failed join removed the network the device was on"
pass "a network that cannot be joined is not kept, and the device goes back"

# A device that cannot list networks does not know the network is out of range, so it tries to join.
sh 'touch /stub/nmcli.list-fail; rm -f /stub/nmcli.calls'
ask '{"ssid":"Cafe","password":"wrongpass"}'
[ "$(change .ok)" = false ] || fail "a network was kept as out of range when the device could not list networks: $(change .)"
[ "$(saved)" = "$before" ] || fail "a network was saved when the device could not list networks and could not join it"
sh 'rm /stub/nmcli.list-fail /stub/nmcli.up-fail'
pass "a device that cannot list networks tries the network, and does not call it out of range"

# A network that is not in range is saved for when it is, without leaving the one the device is on.
sh 'rm -f /stub/nmcli.calls'
ask '{"ssid":"New Home","password":""}'
[ "$(change '[.ok, (.message | contains("when it is in range"))]')" = '[true,true]' ] || fail "a network out of range reported $(change .)"
[ "$(saved)" = $((before + 1)) ] || fail "a network out of range was not saved"
dev grep -q 'connection up' /stub/nmcli.calls && fail "the device tried to join a network that is not in range"
dev grep -q 'device wifi rescan ssid New Home' /stub/nmcli.calls || fail "the network was not asked for by name before it was called out of range"
dev grep -q 'wifi-security' "$(conn 'New Home')" && fail "an open network was saved with a password section"
# Saved again with a password, it has one connection, the new one.
sh "sed -n 's/^uuid=//p' $(conn 'New Home') >/stub/u; echo 'New Home' >/stub/nmcli.ssid.\$(cat /stub/u)"
ask '{"ssid":"New Home","password":"now with a password"}'
[ "$(conn 'New Home' | wc -l | tr -d ' ')" = 1 ] || fail "a network out of range that was saved twice has $(conn 'New Home' | wc -l | tr -d ' ') connections"
dev grep -q '^psk=' "$(conn 'New Home')" || fail "the connection kept for a network saved twice is the old one"
# The network the device is on, saved again when the scan misses it, keeps the connection it is using.
sh 'rm -f /stub/nmcli.wifi /stub/nmcli.calls'
ask '{"ssid":"Harbor","password":"a new password"}'
dev test -f /state/nm/Harbor.nmconnection || fail "saving the network the device is on, missed by the scan, removed the connection in use"
dev grep -q 'connection delete uuid u1' /stub/nmcli.calls && fail "the connection in use was deleted"
sh 'for f in $(grep -l "^ssid=Harbor$" /state/nm/openwaters-*.nmconnection); do rm "$f"; done'
pass "a network out of range is saved for later, and saving it again replaces it"

# A network that hides its name answers only when asked for by name, and is saved as hidden.
sh 'echo "Quiet:WPA2:40" >/stub/nmcli.hidden'
ask '{"ssid":"Quiet","password":"longenough"}'
[ "$(change '[.ok, (.message | contains("joined Quiet"))]')" = '[true,true]' ] || fail "a hidden network in range reported $(change .)"
dev grep -qx 'hidden=true' "$(conn Quiet)" || fail "a network that hides its name was not saved as hidden"
sh 'rm /stub/nmcli.hidden'
pass "a network that hides its name is found by asking for it, joined and saved as hidden"

# A network that takes only WPA3, and a name a connection file cannot hold as text.
inrange $'Harbor:WPA2:70\nNew Router:WPA3:60\nCaf\xc3\xa9; 5G:WPA2:50'
ask '{"ssid":"New Router","password":"longenough"}'
dev grep -qx 'key-mgmt=sae' "$(conn 'New Router')" || fail "a WPA3 network was saved as $(dev grep '^key-mgmt' "$(conn 'New Router')")"
ask '{"ssid":"Café; 5G","password":"longenough"}'
[ "$(change '[.ok, .ssid]')" = '[true,"Café; 5G"]' ] || fail "a name with an accent and a semicolon reported $(change .)"
conn '67;97;102;195;169;59;32;53;71;' >/dev/null || fail "a name a connection file cannot hold as text was not written as bytes"
# A backslash starts an escape in a connection file, and digits alone can be read as a list of bytes.
ask '{"ssid":"a\\b","password":""}'
conn '97;92;98;' >/dev/null || fail "a name with a backslash was not written as bytes"
ask '{"ssid":"42","password":""}'
conn '52;50;' >/dev/null || fail "a name of digits alone was not written as bytes"
pass "a WPA3 network is saved as one, and an awkward name is written as bytes"

# Saving a network again replaces its connection once the new one has joined.
old=$(conn 'Marina Guest')
sh "sed -n 's/^uuid=//p' $old >/stub/old-uuid; echo 'Marina Guest' >/stub/nmcli.ssid.\$(cat /stub/old-uuid)"
inrange $'Harbor:WPA2:70\nMarina Guest:WPA2:60'
ask '{"ssid":"Marina Guest","password":"another password"}'
[ "$(change .ok)" = true ] || fail "saving a network again reported $(change .)"
dev test ! -e "$old" || fail "the connection a network had before was kept beside the new one"
[ "$(conn 'Marina Guest' | wc -l | tr -d ' ')" = 1 ] || fail "the network has more than one saved connection"
pass "saving a network again replaces its connection"

# Requests that are not a network change nothing. A link is not read, and neither is a request left long ago.
before=$(saved)
ask '{"ssid":"","password":"longenough"}'
ask '{"ssid":"Short","password":"short"}'
ask 'nonsense'
sh 'echo "{\"ssid\":\"Linked\",\"password\":\"\"}" >/stub/linked; ln -s /stub/linked /run/openwaters-web/wifi'
dev openwaters-wifi --request /run/openwaters-web/wifi 2>/dev/null || true
sh 'echo "{\"ssid\":\"Left Behind\",\"password\":\"\"}" >/run/openwaters-web/wifi; touch -d "10 minutes ago" /run/openwaters-web/wifi'
dev openwaters-wifi --request /run/openwaters-web/wifi 2>/dev/null || true
[ "$(saved)" = "$before" ] || fail "a request that is not a network saved one"
[ "$(change '[.ok, .ssid]')" = '[false,"Left Behind"]' ] || fail "a request dropped for its age was not reported: $(change .)"
# A request that waits while a reset holds the lock is the reset's to remove, and one still there when the
# wait runs out is reported.
sh 'echo "{\"ssid\":\"During Reset\",\"password\":\"\"}" >/run/openwaters-web/wifi'
sh '( flock 9; sleep 3; rm -f /run/openwaters-web/wifi; sleep 1 ) 9>/state/.lock & sleep 1; openwaters-wifi --request /run/openwaters-web/wifi 2>/dev/null; wait'
[ "$(saved)" = "$before" ] || fail "a network asked for during a reset was saved after it"
[ "$(change .ssid)" = '"Left Behind"' ] || fail "a request a reset removed left a result: $(change .)"
sh 'echo "{\"ssid\":\"Busy\",\"password\":\"\"}" >/run/openwaters-web/wifi'
sh '( flock 9; sleep 4 ) 9>/state/.lock & sleep 1; LOCK_WAIT=1 openwaters-wifi --request /run/openwaters-web/wifi 2>/dev/null; wait'
[ "$(change '[.ok, .ssid, (.message | contains("busy"))]')" = '[false,"Busy",true]' ] || fail "a request that could not get the lock reported $(change .)"
[ "$(saved)" = "$before" ] || fail "a request that could not get the lock saved a network"
pass "a request with no name, an impossible password, a link in its place, a long wait or a reset ahead of it saves nothing"

# Anyone on the local network can save a network, so only so many are kept.
sh 'for n in 1 2 3 4 5 6 7 8 9 10 11 12; do echo "x$n:802-11-wireless"; done >>/stub/nmcli.connections'
ask '{"ssid":"One Too Many","password":""}'
[ "$(change '[.ok, (.message | contains("too many"))]')" = '[false,true]' ] || fail "a network past the limit reported $(change .)"
[ "$(saved)" = "$before" ] || fail "a network past the limit was saved"
sh 'sed -i "/^x[0-9]*:/d" /stub/nmcli.connections'
pass "the device stops saving networks at its limit"

# The setup watcher puts back a connection setup removed. One written as bytes is the same network as one
# written as text, and is not put back beside it.
sh 'mkdir -p /state/setup-connections; printf "[connection]\nid=a\ntype=wifi\n[wifi]\nssid=72;97;114;98;111;114;\n" >/state/setup-connections/bytes.nmconnection; printf "[connection]\nid=b\ntype=wifi\n[wifi]\nssid=71;111;110;101;\n" >/state/setup-connections/gone.nmconnection'
# NetworkManager writes a name that starts with a space as text with an escape.
sh 'printf "[connection]\nid=c\ntype=wifi\n[wifi]\nssid=32;66;111;97;116;\n" >/state/setup-connections/escaped.nmconnection; printf "[connection]\nid=d\ntype=wifi\n[wifi]\nssid=\\\\sBoat\n" >/state/nm/boat.nmconnection'
sh 'printf "[connection]\nid=e\ntype=wifi\n[wifi]\nssid=97;59;98;\n" >/state/setup-connections/semi.nmconnection; printf "[connection]\nid=f\ntype=wifi\n[wifi]\nssid=a\\\\\\\\;b\n" >/state/nm/semi-nm.nmconnection'
sh 'NETWATCH_ONCE=1 openwaters-netwatch 2>/stub/netwatch.log'
dev grep -qxF 'ssid=a\\;b' /state/nm/semi-nm.nmconnection || fail "the test did not write a semicolon name as NetworkManager does: $(dev grep ssid= /state/nm/semi-nm.nmconnection)"
dev test ! -e /state/nm/semi.nmconnection || fail "a connection was put back beside one whose file writes a semicolon with escapes"
sh 'rm -f /state/nm/semi-nm.nmconnection'
dev grep -qxF 'ssid=\sBoat' /state/nm/boat.nmconnection || fail "the test did not write an escaped name: $(dev grep ssid= /state/nm/boat.nmconnection)"
dev test ! -e /state/nm/escaped.nmconnection || fail "a connection was put back beside one whose file writes the name with an escape"
sh 'rm -f /state/nm/boat.nmconnection'
dev test ! -e /state/nm/bytes.nmconnection || fail "a connection was put back beside one for the same network: $(dev cat /stub/netwatch.log)"
dev test -f /state/nm/gone.nmconnection || fail "a connection whose network has none was not put back"
dev grep -q 'put back the saved connection for Gone' /stub/netwatch.log || fail "the watcher did not name the network it put back: $(dev cat /stub/netwatch.log)"
sh 'rm -f /state/nm/gone.nmconnection'
pass "the setup watcher knows a network by its name, however its connection file writes it"

# The networks in range, as NetworkManager lists them: a colon in a name, an open network, a duplicate.
sh 'printf "%s\n" "Harbor:WPA2:70" "Harbor:WPA2:40" "Pier\\:9:WPA2 802.1X:55" "Free:--:90" ":WPA2:99" "OpenWaters-AB12::80" "trailer" "Half:WPA2" >/stub/nmcli.wifi'
dev openwaters-networks
[ "$(dev jq -c '.networks' /run/openwaters/ui/static/networks.json)" = '[{"ssid":"Free","security":"none","signal":90},{"ssid":"Harbor","security":"wpa","signal":70},{"ssid":"Pier:9","security":"enterprise","signal":55}]' ] ||
  fail "the networks in range are $(dev jq -c .networks /run/openwaters/ui/static/networks.json)"
dev jq -e '.updated | test("^20")' /run/openwaters/ui/static/networks.json >/dev/null || fail "the list has no time"
pass "the networks in range are listed strongest first, once each, without hidden ones or a setup network"

# On the setup access point the radio is asked. A scan that fails leaves the list alone.
sh 'touch /run/openwaters/setup; cp /run/openwaters/ui/static/networks.json /stub/before.json'
dev openwaters-networks
dev cmp -s /stub/before.json /run/openwaters/ui/static/networks.json || fail "a scan that failed replaced the list"
sh 'printf "BSS aa:bb:cc:dd:ee:01(on wlan0)\n\tsignal: -50.00 dBm\n\tcapability: ESS Privacy (0x0411)\n\tSSID: Dock\n\tRSN:\t * Version: 1\n\t\t * Authentication suites: PSK\nBSS aa:bb:cc:dd:ee:02(on wlan0)\n\tsignal: -80.00 dBm\n\tcapability: ESS (0x0401)\n\tSSID: Cafe Open\nBSS aa:bb:cc:dd:ee:03(on wlan0)\n\tsignal: -60.00 dBm\n\tSSID: Work\n\tRSN:\t * Version: 1\n\t\t * Authentication suites: IEEE 802.1X\nBSS aa:bb:cc:dd:ee:04(on wlan0)\n\tsignal: -40.00 dBm\n\tSSID: \\\\xe2\\\\x98\nBSS aa:bb:cc:dd:ee:05(on wlan0)\n\tsignal: -70.00 dBm\n\tSSID: Caf\\\\xc3\\\\xa9\n" >/stub/iw.scan'
dev openwaters-networks
[ "$(dev jq -c '.networks' /run/openwaters/ui/static/networks.json)" = '[{"ssid":"Dock","security":"wpa","signal":100},{"ssid":"Work","security":"enterprise","signal":80},{"ssid":"Café","security":"none","signal":60},{"ssid":"Cafe Open","security":"none","signal":40}]' ] ||
  fail "the networks the radio found are $(dev jq -c .networks /run/openwaters/ui/static/networks.json)"
sh 'rm /run/openwaters/setup'
pass "on the setup access point the list comes from the radio with names outside ASCII, and a scan that fails changes nothing"

# The country the setup page asks for is merged into the settings, and nothing else is taken from it.
sh 'echo "{\"name\":\"Kept\",\"wifi_country\":\"US\"}" >/stub/s.json; openwaters-settings --install /stub/s.json; rm -f /stub/systemctl.calls'
sh 'printf "NL\n" >/run/openwaters-web/settings-country'
dev openwaters-settings --requests /run/openwaters-web 2>/dev/null
[ "$(dev jq -c '[.name, .wifi_country]' /state/settings.json)" = '["Kept","NL"]' ] || fail "the settings after a country from the setup page are $(dev cat /state/settings.json)"
dev grep -q 'start --no-block openwaters-agent.service' /stub/systemctl.calls || fail "the agent was not started to apply the country"
[ "$(dev cat /stub/wifi-country)" = NL ] || fail "the country was not applied before the request was done: $(dev cat /stub/wifi-country 2>&1)"
for bad in 'nl' 'NLD' '{"wifi_country":"DE"}'; do
  docker exec --interactive "$NAME" bash -c 'cat >/run/openwaters-web/settings-country' <<<"$bad"
  dev openwaters-settings --requests /run/openwaters-web 2>/dev/null
done
sh 'ln -s /state/settings.json /run/openwaters-web/settings-country; openwaters-settings --requests /run/openwaters-web 2>/dev/null; ln -s /stub/s.json /run/openwaters-web/settings; openwaters-settings --requests /run/openwaters-web 2>/dev/null'
[ "$(dev jq -c '[.name, .wifi_country]' /state/settings.json)" = '["Kept","NL"]' ] || fail "a country that is not two letters, or a link, changed the settings: $(dev cat /state/settings.json)"
pass "the country from the setup page is merged into the settings, and anything else changes nothing"

echo "all wifi tests passed"
