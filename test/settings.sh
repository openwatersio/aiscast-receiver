#!/usr/bin/env bash
# Runs the agent and openwaters-settings on Debian Trixie against a local aiscast server and checks what the
# settings do: what is kept, what reaches aiscast and AIS-catcher's config, and what the device undoes.
#
#   AISCAST_SRC=~/code/aiscast test/settings.sh
set -euo pipefail

: "${AISCAST_SRC:?set AISCAST_SRC to an aiscast checkout}"
REPO=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d)
PORT=18081
SERVER_PID=
cleanup() {
  [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "ok: $*"; }
b64url() { base64 | tr '+/' '-_' | tr -d '=\n'; }

# A throwaway issuer, so the server mints and verifies tokens the way production does.
openssl genpkey -algorithm ed25519 -out "$WORK/issuer.pem"
seed=$(openssl pkey -in "$WORK/issuer.pem" -outform DER | tail -c 32 | b64url)
issuer_pub=$(openssl pkey -in "$WORK/issuer.pem" -pubout -outform DER | tail -c 32 | b64url)

(cd "$AISCAST_SRC/server" && go build -o "$WORK/aiscast" .)
mkdir "$WORK/server"
# aiscast takes ten token requests a minute from an address, and the whole run comes from one. A server started
# afresh for each case keeps a case from using up the allowance of the next, and from meeting the names of the last.
start_server() {
  if [ -n "$SERVER_PID" ]; then
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  (cd "$WORK/server" && ADDR=":$PORT" UDP_ADDR=127.0.0.1:11111 STORE=off ACCESS_DIR=off KYSTVERKET=0 DIGITRAFFIC=0 \
    PERSONAL_ISSUER_KEY="p:$seed" ISSUER_PUBKEYS="p:$issuer_pub" exec "$WORK/aiscast" >>"$WORK/server.log" 2>&1) &
  SERVER_PID=$!
  for _ in $(seq 50); do curl -fs "localhost:$PORT/v1/stats" >/dev/null && break; sleep 0.2; done
  curl -fs "localhost:$PORT/v1/stats" >/dev/null || { cat "$WORK/server.log"; fail "aiscast did not start"; }
}
start_server

docker build --quiet --tag openwaters-agent-test "$REPO/test" >/dev/null
mkdir -p "$WORK/state" "$WORK/card" "$WORK/stub" "$WORK/run"
# AIS-catcher counts as answering while the file at CATCHER_STATS_URL exists, which a test controls from
# inside the container.
cat >"$WORK/agent.conf" <<CONF
AISCAST_URL=http://host.docker.internal:$PORT
AIS_CATCHER_IMAGE=example.invalid/ais-catcher@sha256:0
STATE_DIR=/state
CARD_DIR=/card
NM_CONNECTIONS_DIR=/state/nm
RUN_DIR=/run/openwaters
CATCHER_STATS_URL=file:///stub/stats.json
TAILNET=openwaters.io
CONF
# Runs a command on the device. Files a test changes are changed from inside the container, where the agent
# sees them at once. A file rewritten or deleted from the host can linger in the Docker VM's view.
device() {
  docker run --rm --interactive --add-host host.docker.internal:host-gateway \
    -v "$REPO/rootfs/usr/local:/usr/local:ro" \
    -v "$REPO/test/stubs:/stubs:ro" -v "$WORK/stub:/stub" -v "$WORK/state:/state" -v "$WORK/card:/card" \
    -v "$WORK/run:/run/openwaters" -v "$WORK/agent.conf:/etc/openwaters/agent.conf:ro" \
    -e STUB_DIR=/stub -e PATH=/stubs:/usr/local/sbin:/usr/bin:/bin \
    openwaters-agent-test "$@"
}
# Writes standard input to a file on the device.
# shellcheck disable=SC2016 # $1 is expanded by bash in the container
put() { device bash -c 'cat >"$1"' _ "$1"; }
# A run that must succeed, and one that may stop for something outside the device.
agent() { device openwaters-agent </dev/null 2>"$WORK/agent.log" || { cat "$WORK/agent.log"; fail "the agent failed"; }; }
agent_may_stop() { device openwaters-agent </dev/null 2>"$WORK/agent.log" || true; }
# A settings file on the card, which the next run installs.
card() { put /card/settings.json <<<"$1"; }
settings() { cat "$WORK/state/settings.json"; }
catcher() { cat "$WORK/state/ais-catcher/config.json"; }
runs() { grep -c '^run ' "$WORK/stub/docker.calls" 2>/dev/null || true; }
# How many token requests aiscast has taken, which is how often the device spoke to it. Every one is signed.
signed_requests() {
  local count
  count=$(curl -fs "localhost:$PORT/metrics" | sed -n 's/^aiscast_keys_minted_total //p')
  [ -n "$count" ] || fail "aiscast's metrics have no aiscast_keys_minted_total"
  echo "$count"
}
json() { jq -c "$1" <<<"$2"; }
# Compares a value in some JSON with what is expected.
expect() { [ "$(json "$1" "$2")" = "$(jq -c . <<<"$3")" ] || fail "$4: $1 is $(json "$1" "$2"), want $3 in ${2:0:600}"; }

# A device with a key, a token and AIS-catcher up as the pinned image, with no settings.
fresh() {
  [ -n "${KEEP_SERVER:-}" ] || start_server
  device find /state /stub /card /run/openwaters -mindepth 1 -delete
  device touch /stub/stats.json
}
bootstrapped() {
  fresh
  agent
  [ -s "$WORK/state/station.token" ] || fail "no token after the first run"
  # aiscast refuses a signed request that is not later than the last, and its clock counts seconds.
  sleep 1
}

bootstrapped
card '{"name":"  Card Boat ","wifi_country":"DE","unknown":1,"receiver":{"gain":30,"extra":true},"outputs":[]}'
agent
[ ! -e "$WORK/card/settings.json" ] || fail "the settings file was left on the card"
expect . "$(settings)" '{"name":"Card Boat","wifi_country":"DE","receiver":{"gain":30,"ppm":null,"bias_tee":false,"config":null},"outputs":[]}' "installed settings"
[ "$(device stat -c %a /state/settings.json)" = 600 ] || fail "settings.json is not mode 600"
before=$(settings)
for garbage in 'this is not json' '[1,2]' '"text"'; do
  card "$garbage"
  agent
  [ ! -e "$WORK/card/settings.json" ] || fail "an invalid settings file ($garbage) stayed as settings.json on the card"
  [ "$(cat "$WORK/card/settings.json.invalid")" = "$garbage" ] || fail "an invalid settings file ($garbage) was not set aside"
  [ "$(settings)" = "$before" ] || fail "an invalid settings file ($garbage) changed the settings: $(settings)"
done
pass "a settings file on the card is installed and removed, and an invalid one is set aside and changes nothing"

bootstrapped
card '{"wifi_country":"DE"}'
agent
[ "$(cat "$WORK/stub/raspi-config.calls")" = "do_wifi_country DE" ] || fail "the Wi-Fi country was set as: $(cat "$WORK/stub/raspi-config.calls")"
agent
[ "$(wc -l <"$WORK/stub/raspi-config.calls")" -eq 1 ] || fail "the Wi-Fi country was set again on the next run: $(cat "$WORK/stub/raspi-config.calls")"
card '{"wifi_country":"FR"}'
agent
[ "$(tail -n 1 "$WORK/stub/raspi-config.calls")" = "do_wifi_country FR" ] || fail "a changed Wi-Fi country was not set: $(cat "$WORK/stub/raspi-config.calls")"
[ "$(cat "$WORK/stub/wifi-country")" = FR ] || fail "the device's Wi-Fi country is $(cat "$WORK/stub/wifi-country")"
pass "the Wi-Fi country is set once, and again only when it changes"

bootstrapped
published() { device openwaters-settings --publish && cat "$WORK/run/ui/static/settings.json"; }
sent=$(signed_requests)
card '{"name":"Mary Rose"}'
agent
[ "$(cat "$WORK/state/station.name")" = "Mary Rose" ] || fail "the name was not recorded: $(cat "$WORK/state/station.name" 2>&1)"
[ ! -e "$WORK/state/station.name-error" ] || fail "an accepted name left an error: $(cat "$WORK/state/station.name-error")"
[ "$(signed_requests)" = $((sent + 1)) ] || fail "the name reached aiscast in $(($(signed_requests) - sent)) requests, want 1"
agent
[ "$(signed_requests)" = $((sent + 1)) ] || fail "an unchanged name was sent to aiscast again"
expect .name_error "$(published)" null "published settings after an accepted name"
sleep 1
card '{"name":"Open Waters Crew"}'
agent
[ "$(cat "$WORK/state/station.name")" = "Open Waters Crew" ] || fail "a refused name was not recorded as tried: $(cat "$WORK/state/station.name")"
[ -s "$WORK/state/station.name-error" ] || fail "a name aiscast refused left no error"
refusal=$(cat "$WORK/state/station.name-error")
[ "$(signed_requests)" = $((sent + 2)) ] || fail "the refused name reached aiscast in $(($(signed_requests) - sent - 1)) requests, want 1"
expect .name_error "$(published)" "\"$refusal\"" "published settings after a refused name"
expect .settings.name "$(published)" '"Open Waters Crew"' "published settings after a refused name"
agent
[ "$(signed_requests)" = $((sent + 2)) ] || fail "a refused name was sent again with nothing changed"
sleep 1
card '{"name":"Second Name"}'
agent
[ ! -e "$WORK/state/station.name-error" ] || fail "a name aiscast took left the old error"
expect .name_error "$(published)" null "published settings after a name aiscast took"
# aiscast keeps the first name it was sent: another station that asks for it is refused.
KEEP_SERVER=1 bootstrapped
card '{"name":"Second Name"}'
agent
[ "$(cat "$WORK/state/station.name-error")" = "another station already has that name" ] || fail "a name another station has was taken: $(cat "$WORK/state/station.name-error" 2>&1)"
pass "the station name is sent to aiscast once, and a name aiscast refuses is recorded and published"

bootstrapped
card '{"receiver":{"gain":33.5,"ppm":12,"bias_tee":true}}'
before=$(runs)
agent
[ "$(runs)" = $((before + 1)) ] || fail "AIS-catcher was not restarted for changed settings"
token=$(cat "$WORK/state/station.token")
config=$(catcher)
expect '[.rtlsdr.tuner, .rtlsdr.biastee, .freqoffset]' "$config" '[33.5,true,12]' "receiver settings in AIS-catcher's config"
expect '.mqtt | length' "$config" 1 "feeds"
[ "$(jq -r '.mqtt[0].url' <<<"$config")" = "wsmqtt://x:$token@host.docker.internal:$PORT/v1/stream" ] || fail "the Open Waters feed is $(jq -r '.mqtt[0].url' <<<"$config")"
expect '.server' "$config" '[{"port":"8100"}]' "web server"
card '{"receiver":{"gain":"auto"}}'
agent
expect '[.rtlsdr, .freqoffset]' "$(catcher)" '[{"tuner":"auto"}, null]' "automatic gain"
card '{"receiver":{"gain":null,"ppm":null,"bias_tee":false}}'
agent
expect '[.rtlsdr, .freqoffset]' "$(catcher)" '[null,null]' "default receiver"
expect '.mqtt | length' "$(catcher)" 1 "feeds with no settings"
pass "gain, frequency correction and bias tee reach AIS-catcher's config beside the Open Waters feed"

bootstrapped
card '{"outputs":[{"type":"udp","host":"10.0.0.5","port":10110},{"type":"tcp","host":"nmea.example.com","port":5000},{"type":"udp","host":"::1","port":10111}]}'
agent
config=$(catcher)
token=$(cat "$WORK/state/station.token")
expect '.udp' "$config" '[{"host":"10.0.0.5","port":"10110"},{"host":"::1","port":"10111"}]' "UDP outputs"
expect '.tcp' "$config" '[{"host":"nmea.example.com","port":"5000"}]' "TCP outputs"
expect '.mqtt | map(.url == "wsmqtt://x:'"$token"'@host.docker.internal:'"$PORT"'/v1/stream") ' "$config" '[true]' "the Open Waters feed beside outputs"
expect '.server' "$config" '[{"port":"8100"}]' "web server beside outputs"
# An output kind the settings do not allow is dropped when they are installed, so it cannot reach the config.
card '{"outputs":[{"type":"mqtt","host":"evil.example","port":1883},{"type":"udp","host":"10.0.0.5","port":10110}]}'
agent
expect .outputs "$(settings)" '[{"type":"udp","host":"10.0.0.5","port":10110}]' "outputs kept"
expect '[(.mqtt | length), (.mqtt[0].url | contains("evil"))]' "$(catcher)" '[1,false]' "feed after an mqtt output"
# AIS-catcher's own configuration is added to, but cannot replace the Open Waters feed or the web server.
card '{"receiver":{"config":{"mqtt":[{"url":"mqtt://evil.example","msgformat":"JSON"}],"server":[{"port":"1"}],"screen":"9","udp":[{"host":"192.0.2.1","port":"1"}]}}}'
agent
config=$(catcher)
expect '[(.mqtt | length), (.mqtt[0].url | contains("evil")), .server, .screen]' "$config" '[1,false,[{"port":"8100"}],"0"]' "receiver config against the feed and web server"
expect '.udp' "$config" '[{"host":"192.0.2.1","port":"1"}]' "an output in the receiver config"
card '{"receiver":{"config":[{"input":"rtlsdr","mqtt":[{"url":"mqtt://evil.example"}]}]},"outputs":[{"type":"udp","host":"10.0.0.5","port":10110}]}'
agent
config=$(catcher)
expect '[(.mqtt | length), (.mqtt[0].url | contains("evil")), .udp]' "$config" '[1,false,[{"host":"10.0.0.5","port":"10110"}]]' "a receiver list and an output against the feed"
pass "outputs are added beside the Open Waters feed and cannot replace or remove it"

bootstrapped
card '{"receiver":{"gain":30,"ppm":5,"bias_tee":true,"config":{"rtlsdr":{"tuner":12,"agc":true}}}}'
agent
expect '[.rtlsdr, .freqoffset]' "$(catcher)" '[{"tuner":12,"agc":true},null]' "an object receiver config over the gain fields"
card '{"receiver":{"gain":30,"ppm":5,"config":[{"input":"rtlsdr","rtlsdr":{"tuner":7},"mqtt":[{"url":"mqtt://user:hidden@example.invalid"}]}]}}'
agent
expect '[.receiver, .rtlsdr, .freqoffset]' "$(catcher)" '[[{"input":"rtlsdr","rtlsdr":{"tuner":7}}],null,null]' "a list receiver config over the gain fields"
grep -q hidden "$WORK/state/settings.json" "$WORK/state/ais-catcher/config.json" && fail "an MQTT feed inside a receiver list was kept"
pass "a receiver configuration replaces the gain fields"

# A change reaches a trial when it replaces a spec that worked. Its runs are counted, and the third that finds
# AIS-catcher not up sends the device back to the spec that worked.
bootstrapped
agent
[ -s "$WORK/state/spec.good" ] || fail "a receiver that stayed up was not remembered as working"
card '{"receiver":{"gain":30}}'
agent
expect .rtlsdr.tuner "$(catcher)" 30 "the changed spec on trial"
[ -s "$WORK/state/spec.trial" ] || fail "a changed spec was not put on trial"
device rm /stub/stats.json
for _ in 1 2; do
  agent
  expect .rtlsdr.tuner "$(catcher)" 30 "the changed spec before the trial ends"
done
[ ! -e "$WORK/state/last-change.json" ] || fail "a change was reported before the trial ended"
agent
expect .rtlsdr "$(catcher)" null "the spec after the trial failed"
expect '[.ok, .what]' "$(cat "$WORK/state/last-change.json")" '[false,"ais_catcher"]' "last change"
[ -s "$WORK/state/spec.failed-settings" ] || fail "settings that were given up were not remembered"
before=$(runs)
agent
[ "$(runs)" = "$before" ] || fail "the device tried a spec it gave up on again"
expect .rtlsdr "$(catcher)" null "the spec after a run that follows the undo"
expect .settings.receiver.gain "$(published)" 30 "published settings keep what was asked for"
expect '[.last_change.ok, (.last_change.message | contains("went back"))]' "$(published)" '[false,true]' "published last change"
# A receiver that was not up when the change was made gives it nothing to go back to, so the change stays.
bootstrapped
agent
device rm /stub/stats.json
card '{"receiver":{"gain":30}}'
for _ in 1 2 3 4; do agent; done
expect .rtlsdr.tuner "$(catcher)" 30 "settings on a receiver that was not up"
[ ! -e "$WORK/state/spec.failed" ] || fail "a spec was given up with nothing to go back to"
expect '[.ok, (.message | contains("was not working before"))]' "$(cat "$WORK/state/last-change.json")" '[false,true]' "last change with nothing to go back to"
pass "a settings change that leaves AIS-catcher down is undone after the trial, and the result is published"

bootstrapped
settings_request() { put /run/openwaters/request.json; }
device rm -f /stub/systemctl.calls
settings_request <<<'{"name":"From The Page","wifi_country":"NL","receiver":{"gain":20,"ppm":null,"bias_tee":false,"config":null},"outputs":[{"type":"tcp","host":"10.0.0.9","port":5000}]}'
device openwaters-settings --request /run/openwaters/request.json 2>"$WORK/settings.log" || { cat "$WORK/settings.log"; fail "openwaters-settings --request failed"; }
expect . "$(settings)" '{"name":"From The Page","wifi_country":"NL","receiver":{"gain":20,"ppm":null,"bias_tee":false,"config":null},"outputs":[{"type":"tcp","host":"10.0.0.9","port":5000}]}' "settings from a request"
[ ! -e "$WORK/run/request.json" ] || fail "the request file was left behind"
grep -qx 'start --no-block openwaters-agent.service' "$WORK/stub/systemctl.calls" || fail "the agent was not started after a request: $(cat "$WORK/stub/systemctl.calls")"
expect .settings.name "$(cat "$WORK/run/ui/static/settings.json")" '"From The Page"' "the published settings after a request"
before=$(settings)
for garbage in 'not json at all' '[1]' '{"name":'; do
  settings_request <<<"$garbage"
  device openwaters-settings --request /run/openwaters/request.json 2>/dev/null || fail "a garbage request made openwaters-settings fail"
  [ "$(settings)" = "$before" ] || fail "a garbage request ($garbage) changed the settings: $(settings)"
  [ ! -e "$WORK/run/request.json" ] || fail "a garbage request ($garbage) was left behind"
done
device openwaters-settings --request /run/openwaters/missing.json 2>/dev/null || fail "a request that is already taken made openwaters-settings fail"
pass "a request from the settings page is installed, published and starts the agent, and garbage changes nothing"

bootstrapped
put /state/input.json <<<'{"name":"  Tab\tName  ","wifi_country":"us","unknown":true,"receiver":{"gain":51,"ppm":1.5,"bias_tee":"yes","config":"text","extra":1},"outputs":[{"type":"udp","host":"bad host!","port":1},{"type":"udp","host":"10.0.0.5","port":99999},{"type":"http","host":"10.0.0.5","port":80},{"type":"udp","host":"10.0.0.5","port":"80"},{"type":"udp","host":"10.0.0.5","port":10110,"extra":1},"text"]}'
device openwaters-settings --install /state/input.json 2>/dev/null || fail "settings with bad values were refused as a whole"
expect . "$(settings)" '{"name":"TabName","wifi_country":"","receiver":{"gain":null,"ppm":null,"bias_tee":false,"config":null},"outputs":[{"type":"udp","host":"10.0.0.5","port":10110}]}' "bad values dropped"
put /state/input.json <<<'{"name":"x","receiver":{"gain":-1,"ppm":201}}'
device openwaters-settings --install /state/input.json 2>/dev/null
expect '[.receiver.gain, .receiver.ppm]' "$(settings)" '[null,null]' "out of range gain and ppm"
put /state/input.json <<<'{"receiver":{"gain":0,"ppm":-200}}'
device openwaters-settings --install /state/input.json 2>/dev/null
expect '[.receiver.gain, .receiver.ppm]' "$(settings)" '[0,-200]' "gain and ppm at the ends of their ranges"
before=$(settings)
put /state/input.json <<<'[]'
device openwaters-settings --install /state/input.json 2>/dev/null && fail "a file that is not an object was installed"
device openwaters-settings --install /state/missing.json 2>/dev/null && fail "a missing file was installed"
[ "$(settings)" = "$before" ] || fail "a refused file changed the settings"
pass "openwaters-settings drops unknown keys and bad values and refuses what is not a settings file"

# Tailscale: a device that has not joined asks for a login link, with SSH off until it is in the Open Waters
# tailnet. One that has joined that tailnet turns SSH and updates on, and one in any other leaves it.
fresh
agent
calls=$(cat "$WORK/stub/tailscale.calls")
short=$(openssl pkey -in "$WORK/state/station.key" -pubout -outform DER | tail -c 32 | sha256sum | cut -c1-4)
[[ $calls =~ ^up\ --reset\ --ssh=false\ --hostname=openwaters-[0-9a-f]{4}\ --timeout=8s$ ]] || fail "tailscale was run as: $calls"
[ "$calls" = "up --reset --ssh=false --hostname=openwaters-$short --timeout=8s" ] || fail "the Tailscale name is not the station's short ID $short: $calls"
grep -qi 'auth-key\|authkey' <<<"$calls" && fail "tailscale up was given a key: $calls"
agent
[ "$(cat "$WORK/stub/tailscale.calls")" = "$calls" ] || fail "tailscale up ran again with a login link waiting: $(cat "$WORK/stub/tailscale.calls")"
device bash -c 'echo Running >/stub/tailscale-state; echo openwaters.io >/stub/tailscale-tailnet'
agent
agent
[ "$(cat "$WORK/stub/tailscale.calls")" = "$calls
set --ssh=true --auto-update=true" ] || fail "a device in the Open Waters tailnet did not turn on SSH and updates once: $(cat "$WORK/stub/tailscale.calls")"
# Someone who reads the login code off the status page can join the device to a tailnet of their own.
for tailnet in example.com ""; do
  # shellcheck disable=SC2016 # $1 is expanded by bash in the container
  device bash -c 'echo Running >/stub/tailscale-state; echo "$1" >/stub/tailscale-tailnet; rm -f /state/tailscale.joined /stub/tailscale.calls' _ "$tailnet"
  agent
  [ "$(cat "$WORK/stub/tailscale.calls")" = "set --ssh=false
logout" ] || fail "a device in the tailnet '$tailnet' was not logged out with SSH off: $(cat "$WORK/stub/tailscale.calls")"
  [ ! -e "$WORK/state/tailscale.joined" ] || fail "a device in the tailnet '$tailnet' was marked as joined"
done
# A failed `up` stops nothing, and is tried again because no link exists.
fresh
device touch /stub/tailscale-fail
agent
agent
[ "$(wc -l <"$WORK/stub/tailscale.calls")" -eq 2 ] || fail "a failed tailscale up was not tried again on the next run: $(cat "$WORK/stub/tailscale.calls")"
[ "$(cat "$WORK/run/agent-state")" = ok ] || fail "a failed tailscale up stopped the run"
pass "tailscale asks for a login link with no key and SSH off, asks once, turns SSH and updates on only in the Open Waters tailnet, and leaves any other"

fresh
device bash -c 'echo no >/stub/clock'
device openwaters-agent </dev/null 2>/dev/null && fail "the agent succeeded with an unsynced clock"
[ "$(cat "$WORK/run/agent-state")" = waiting ] || fail "an unsynced clock left agent-state $(cat "$WORK/run/agent-state")"
device bash -c 'echo yes >/stub/clock'
agent
[ "$(cat "$WORK/run/agent-state")" = ok ] || fail "a full run left agent-state $(cat "$WORK/run/agent-state")"
device touch /stub/pull-fail
card '{"receiver":{"gain":5}}'
device rm -f /stub/label
agent_may_stop
[ "$(cat "$WORK/run/agent-state")" = waiting ] || fail "an image that could not be pulled left agent-state $(cat "$WORK/run/agent-state")"
device rm /stub/pull-fail
device bash -c 'echo example.invalid/ais-catcher@sha256:0 >/stub/run-fail'
agent_may_stop
[ "$(cat "$WORK/run/agent-state")" = failed ] || fail "a container Docker refused left agent-state $(cat "$WORK/run/agent-state")"
pass "the agent says waiting when it stops for the clock or an image, failed when Docker refuses, and ok after a full run"

bootstrapped
card '{"name":"Boat","wifi_country":"US","receiver":{"gain":30},"outputs":[{"type":"udp","host":"10.0.0.5","port":10110}]}'
agent
agent
before=$(settings)
[ -s "$WORK/state/spec.good" ] || fail "no spec.good to keep"
device openwaters-start-over 2>/dev/null || fail "start over failed"
[ "$(settings)" = "$before" ] || fail "start over changed the settings: $(settings)"
[ -s "$WORK/state/station.key" ] && [ -s "$WORK/state/spec.good" ] && [ -s "$WORK/state/station.name" ] || fail "start over removed the key, the spec that worked or the name"
old_key=$(device cat /state/station.key)
device env NAME_WAIT=0 openwaters-start-over --identity 2>/dev/null || fail "start over with identity failed"
[ ! -e "$WORK/state/station.name" ] && [ ! -e "$WORK/state/station.token" ] || fail "start over with identity left the station behind"
new_key=$(device cat /state/station.key)
[ -n "$new_key" ] && [ "$new_key" != "$old_key" ] || fail "start over with identity did not make a new station key"
[ "$(device stat -c %a /state/station.key)" = 600 ] || fail "the new station key is not mode 600"
expect '[.name, .wifi_country, .receiver.gain, .outputs]' "$(settings)" '["","US",30,[{"type":"udp","host":"10.0.0.5","port":10110}]]' "settings after start over with identity"
[ "$(device stat -c %a /state/settings.json)" = 600 ] || fail "settings.json is not mode 600 after start over"
[ -s "$WORK/state/spec.good" ] || fail "start over with identity removed the spec that worked"
pass "start over keeps the settings, and with identity blanks only the name"

# A kit named by its card must not wait for a second run: the token and the name are both signed requests.
fresh
card '{"name":"First Run Boat"}'
agent
[ "$(cat "$WORK/state/station.name" 2>/dev/null)" = "First Run Boat" ] || fail "a device named by its card was not named on its first run"
[ ! -e "$WORK/state/station.name-error" ] || fail "aiscast refused the name of a new device: $(cat "$WORK/state/station.name-error")"
pass "a new device with a name on its card is named on its first run"

# A release pins another AIS-catcher image while settings that were given up are still saved. The device runs
# the new image with the settings that worked, so the release is not judged by settings the host saved.
bootstrapped
agent
card '{"receiver":{"gain":30}}'
agent
device rm /stub/stats.json
for _ in 1 2 3; do agent; done
expect .rtlsdr "$(catcher)" null "the spec after the trial failed"
device touch /stub/stats.json
device bash -c 'sed "s|^AIS_CATCHER_IMAGE=.*|AIS_CATCHER_IMAGE=example.invalid/ais-catcher@sha256:1|" /etc/openwaters/agent.conf >/stub/agent.conf'
before=$(runs)
docker run --rm --add-host host.docker.internal:host-gateway -v "$REPO/rootfs/usr/local:/usr/local:ro" \
  -v "$REPO/test/stubs:/stubs:ro" -v "$WORK/stub:/stub" -v "$WORK/state:/state" -v "$WORK/card:/card" -v "$WORK/run:/run/openwaters" \
  -e OPENWATERS_CONF=/stub/agent.conf -e STUB_DIR=/stub -e PATH=/stubs:/usr/local/sbin:/usr/bin:/bin \
  openwaters-agent-test openwaters-agent </dev/null 2>"$WORK/agent.log" || { cat "$WORK/agent.log"; fail "the agent failed"; }
[ "$(runs)" = $((before + 1)) ] || fail "another pinned image did not replace the container"
[ "$(cat "$WORK/stub/image")" = example.invalid/ais-catcher@sha256:1 ] || fail "the container runs $(cat "$WORK/stub/image"), not the image pinned now"
expect .rtlsdr "$(catcher)" null "settings that were given up, under another image"
[ -s "$WORK/state/spec.failed-settings" ] || fail "settings that were given up were forgotten when the image changed"
pass "another pinned image runs with the settings that worked, not ones that were given up"

# Saving settings starts a run, so runs can come seconds apart. A container that has not had its minute is
# not counted against a change.
bootstrapped
agent
card '{"receiver":{"gain":30}}'
agent
device rm /stub/stats.json
device bash -c 'date -u +%Y-%m-%dT%H:%M:%SZ >/stub/started'
for _ in 1 2 3 4; do agent; done
expect .rtlsdr.tuner "$(catcher)" 30 "a change whose container is under a minute old"
[ -s "$WORK/state/spec.trial" ] || fail "a change was judged before its container had a minute"
# A container Docker keeps restarting is young every time, and is counted.
device bash -c 'echo 4 >/stub/restarts'
for _ in 1 2 3; do agent; done
expect .rtlsdr "$(catcher)" null "a change whose container keeps restarting"
device rm /stub/started /stub/restarts
pass "runs that come seconds apart do not end a change's trial early, and a receiver that keeps restarting does"

# An image that cannot be pulled while the receiver runs the old one is an outage, not a finished run.
bootstrapped
agent
device touch /stub/pull-fail
card '{"receiver":{"gain":5}}'
agent
[ "$(cat "$WORK/run/agent-state")" = waiting ] || fail "a pull that failed beside a running receiver left agent-state $(cat "$WORK/run/agent-state")"
device rm /stub/pull-fail
pass "the agent says waiting when it cannot pull an image and the receiver is still up"

# Clearing the name clears it at aiscast, and the error a refused name left.
bootstrapped
sent=$(signed_requests)
card '{"name":"Open Waters Crew"}'
agent
[ -s "$WORK/state/station.name-error" ] || fail "a name aiscast refused left no error"
sleep 1
card '{"name":""}'
agent
[ ! -e "$WORK/state/station.name-error" ] || fail "clearing a refused name left its error"
[ "$(signed_requests)" = $((sent + 2)) ] || fail "clearing the name reached aiscast in $(($(signed_requests) - sent - 1)) requests, want 1"
agent
[ "$(signed_requests)" = $((sent + 2)) ] || fail "a cleared name was sent again"
sleep 1
card '{"name":"Open Waters Crew"}'
agent
[ -s "$WORK/state/station.name-error" ] || fail "a refused name saved again after being cleared was not sent"
pass "clearing the station name clears it at aiscast and removes the error"

# jq passes an empty file and two values in a row, and neither is a settings file.
bootstrapped
card '{"name":"Kept","outputs":[{"type":"udp","host":"10.0.0.5","port":10110}]}'
agent
kept=$(settings)
put /card/settings.json </dev/null
agent
[ "$(settings)" = "$kept" ] || fail "an empty settings file replaced the settings: $(settings)"
card '{"name":"A"}{"name":"B"}'
agent
[ "$(settings)" = "$kept" ] || fail "two values in a settings file replaced the settings: $(settings)"
card '{"receiver":{"config":{"rtlsdr":{"tuner":7},"mqtt":[{"url":"mqtt://user:secret@example.invalid"}]}}}'
agent
published | grep -q secret && fail "an MQTT address in a receiver configuration was published"
pass "an empty or doubled settings file changes nothing, and a receiver configuration's MQTT feeds are not kept"
