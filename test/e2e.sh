#!/usr/bin/env bash
# Runs the agent on Debian Trixie against a local aiscast server, then feeds that server through the pinned
# AIS-catcher image with the config the agent wrote.
#
#   AISCAST_SRC=~/code/aiscast test/e2e.sh
set -euo pipefail

: "${AISCAST_SRC:?set AISCAST_SRC to an aiscast checkout}"
REPO=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d)
PORT=18080
SERVER_PID=
cleanup() {
  [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null
  docker rm --force openwaters-e2e-catcher >/dev/null 2>&1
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
(cd "$WORK/server" && ADDR=":$PORT" UDP_ADDR=127.0.0.1:11110 STORE=off ACCESS_DIR=off KYSTVERKET=0 DIGITRAFFIC=0 \
  PERSONAL_ISSUER_KEY="p:$seed" ISSUER_PUBKEYS="p:$issuer_pub" exec "$WORK/aiscast" >"$WORK/server.log" 2>&1) &
SERVER_PID=$!
for _ in $(seq 50); do curl -fs "localhost:$PORT/v1/stats" >/dev/null && break; sleep 0.2; done
curl -fs "localhost:$PORT/v1/stats" >/dev/null || { cat "$WORK/server.log"; fail "aiscast did not start"; }

docker build --quiet --tag openwaters-agent-test "$REPO/test" >/dev/null
mkdir -p "$WORK/state/nm" "$WORK/card" "$WORK/stub" "$WORK/run"
cat >"$WORK/agent.conf" <<CONF
AISCAST_URL=http://host.docker.internal:$PORT
AIS_CATCHER_IMAGE=example.invalid/ais-catcher@sha256:0
STATE_DIR=/state
CARD_DIR=/card
NM_CONNECTIONS_DIR=/state/nm
CONF
agent() {
  docker run --rm --add-host host.docker.internal:host-gateway \
    -v "$REPO/rootfs/usr/local:/usr/local:ro" \
    -v "$REPO/test/stubs:/stubs:ro" -v "$WORK/stub:/stub" -v "$WORK/state:/state" -v "$WORK/card:/card" -v "$WORK/run:/run/openwaters" \
    -v "$WORK/agent.conf:/etc/openwaters/agent.conf:ro" \
    -e STUB_DIR=/stub -e PATH=/stubs:/usr/local/sbin:/usr/bin:/bin \
    openwaters-agent-test openwaters-agent
}
# Changes the device's state from inside the container, where the agent sees it at once. A file deleted from
# the host can linger in the Docker VM's view of the shared directory.
in_state() {
  docker run --rm -v "$WORK/state:/state" openwaters-agent-test "$@"
}
runs() { grep -c '^run ' "$WORK/stub/docker.calls" 2>/dev/null || true; }

echo no >"$WORK/stub/clock"
agent 2>"$WORK/agent.log" && fail "agent succeeded with an unsynced clock"
[ -s "$WORK/state/station.key" ] || fail "no station key generated"
[ ! -e "$WORK/state/station.token" ] || fail "token minted before the clock synced"
[ "$(cat "$WORK/run/agent-state")" = waiting ] || fail "an unsynced clock left agent-state $(cat "$WORK/run/agent-state")"
pass "generates a key and waits for the clock"
key_before=$(cat "$WORK/state/station.key")

echo yes >"$WORK/stub/clock"
agent 2>"$WORK/agent.log" || { cat "$WORK/agent.log"; fail "agent failed"; }
[ "$(cat "$WORK/state/station.key")" = "$key_before" ] || fail "station key changed"
token=$(cat "$WORK/state/station.token")
pub=$(openssl pkey -in "$WORK/state/station.key" -pubout -outform DER | tail -c 32 | b64url)
sub=$(cut -d. -f2 <<<"$token" | tr '_-' '/+' | base64 -d 2>/dev/null | jq -r .sub)
[ "$sub" = "ed25519:$pub" ] || fail "token sub is $sub, want ed25519:$pub"
[ "$(runs)" = 1 ] || fail "AIS-catcher started $(runs) times, want 1"
[ "$(cat "$WORK/run/agent-state")" = ok ] || fail "a full run left agent-state $(cat "$WORK/run/agent-state")"
[ "$(stat -c %a "$WORK/state/station.key" 2>/dev/null || stat -f %Lp "$WORK/state/station.key")" = 600 ] || fail "station key is not mode 600"
pass "mints a signed token for its key and starts AIS-catcher"

agent 2>"$WORK/agent.log" || { cat "$WORK/agent.log"; fail "second run failed"; }
[ "$(cat "$WORK/state/station.token")" = "$token" ] || fail "token changed on a second run"
[ "$(runs)" = 1 ] || fail "second run restarted AIS-catcher"
pass "a second run changes nothing"

for state in created exited; do
  echo "$state" >"$WORK/stub/state"
  before=$(runs)
  agent 2>"$WORK/agent.log" || { cat "$WORK/agent.log"; fail "run with a $state container failed"; }
  [ "$(runs)" = $((before + 1)) ] || fail "a $state container was left alone"
done
echo restarting >"$WORK/stub/state"
before=$(runs)
agent 2>"$WORK/agent.log" || { cat "$WORK/agent.log"; fail "run with a restarting container failed"; }
[ "$(runs)" = "$before" ] || fail "a container waiting for a receiver was replaced"
rm "$WORK/stub/state"
pass "a container that is not running is replaced, and one waiting for a receiver is left alone"

in_state rm /state/station.key
agent 2>"$WORK/agent.log" || { cat "$WORK/agent.log"; fail "run after losing the key failed"; }
pub=$(openssl pkey -in "$WORK/state/station.key" -pubout -outform DER | tail -c 32 | b64url)
sub=$(cut -d. -f2 "$WORK/state/station.token" | tr '_-' '/+' | base64 -d 2>/dev/null | jq -r .sub)
[ "$sub" = "ed25519:$pub" ] || fail "a new key kept the old station's token"
in_state openssl genpkey -algorithm ed25519 -out /state/station.key
agent 2>"$WORK/agent.log" || { cat "$WORK/agent.log"; fail "run with a token for another key failed"; }
pub=$(openssl pkey -in "$WORK/state/station.key" -pubout -outform DER | tail -c 32 | b64url)
sub=$(cut -d. -f2 "$WORK/state/station.token" | tr '_-' '/+' | base64 -d 2>/dev/null | jq -r .sub)
[ "$sub" = "ed25519:$pub" ] || fail "a token for another key was kept"
pass "a token that does not belong to the key is replaced"

# aiscast refuses a signed request whose timestamp is not later than the key's last one.
sleep 1
in_state rm /state/station.token
agent 2>"$WORK/agent.log" || { cat "$WORK/agent.log"; fail "run after losing the token failed"; }
sub=$(cut -d. -f2 "$WORK/state/station.token" | tr '_-' '/+' | base64 -d 2>/dev/null | jq -r .sub)
[ "$sub" = "ed25519:$pub" ] || fail "no new token for a key that already signed a request"
pass "a key that has a token can mint another"

printf '[connection]\nid=Harbor\ntype=wifi\n\n[wifi]\nssid=Harbor\n' >"$WORK/card/harbor.nmconnection"
agent 2>"$WORK/agent.log" || { cat "$WORK/agent.log"; fail "run with a connection file on the card failed"; }
[ ! -e "$WORK/card/harbor.nmconnection" ] || fail "connection file left on the card"
[ "$(in_state stat -c '%a %U' /state/nm/harbor.nmconnection)" = "600 root" ] || fail "connection file not installed for root only"
grep -qx 'connection load /state/nm/harbor.nmconnection' "$WORK/stub/nmcli.calls" || fail "NetworkManager was not told to load the connection"
agent 2>"$WORK/agent.log" || { cat "$WORK/agent.log"; fail "run after installing a connection failed"; }
[ "$(grep -c load "$WORK/stub/nmcli.calls")" = 1 ] || fail "NetworkManager loaded a connection with nothing new on the card"
pass "a connection file on the card is installed for NetworkManager and removed from the card"

printf 'broken\n' >"$WORK/card/harbor.nmconnection"
printf 'broken\n' >"$WORK/card/other.nmconnection"
agent 2>"$WORK/agent.log" || { cat "$WORK/agent.log"; fail "a connection file NetworkManager refused stopped the run"; }
[ -e "$WORK/card/harbor.nmconnection" ] && [ -e "$WORK/card/other.nmconnection" ] || fail "a refused connection file was taken off the card"
in_state grep -q Harbor /state/nm/harbor.nmconnection || fail "a refused connection file replaced a working one"
[ "$(in_state ls /state/nm)" = harbor.nmconnection ] || fail "a refused connection file or a backup was left for NetworkManager to load"
[ -z "$(in_state ls /state/replaced-connections)" ] || fail "a replaced connection was left behind"
rm "$WORK/card/harbor.nmconnection" "$WORK/card/other.nmconnection"

# What a run that lost power partway leaves: an unaccepted file installed, and the working one set aside.
in_state sh -c 'cp /state/nm/harbor.nmconnection /state/replaced-connections/ && echo unfinished >/state/nm/harbor.nmconnection'
agent 2>"$WORK/agent.log" || { cat "$WORK/agent.log"; fail "run after an interrupted import failed"; }
in_state grep -q Harbor /state/nm/harbor.nmconnection || fail "the connection an interrupted import replaced was not put back"
[ -z "$(in_state ls /state/replaced-connections)" ] || fail "a restored connection was left behind"
pass "a connection file NetworkManager refuses stays on the card and replaces nothing"

runs_before_card=$(runs)
openssl genpkey -algorithm ed25519 -out "$WORK/card/station.key"
card_pub=$(openssl pkey -in "$WORK/card/station.key" -pubout -outform DER | tail -c 32 | b64url)
agent 2>"$WORK/agent.log" || { cat "$WORK/agent.log"; fail "run with a card key failed"; }
[ ! -e "$WORK/card/station.key" ] || fail "card key left on the card"
token=$(cat "$WORK/state/station.token")
sub=$(cut -d. -f2 <<<"$token" | tr '_-' '/+' | base64 -d 2>/dev/null | jq -r .sub)
[ "$sub" = "ed25519:$card_pub" ] || fail "token sub is $sub, want the card key ed25519:$card_pub"
[ "$(runs)" -gt "$runs_before_card" ] || fail "AIS-catcher not restarted for the new token"
pass "a key on the card becomes the station and is removed from the card"

echo garbage >"$WORK/card/station.key"
agent 2>"$WORK/agent.log" || { cat "$WORK/agent.log"; fail "run with a bad card key failed"; }
[ "$(cat "$WORK/state/station.token")" = "$token" ] || fail "a bad card key changed the station"
rm "$WORK/card/station.key.invalid"
openssl genpkey -algorithm rsa -out "$WORK/card/station.key" 2>/dev/null
agent 2>"$WORK/agent.log" || { cat "$WORK/agent.log"; fail "run with an RSA card key failed"; }
[ "$(cat "$WORK/state/station.token")" = "$token" ] || fail "an RSA card key changed the station"
[ -e "$WORK/card/station.key.invalid" ] || fail "an RSA card key was not set aside"
pass "a card key that is not Ed25519 is ignored"

# The real AIS-catcher image with the agent's config, plus a UDP input in place of a radio.
# shellcheck source=/dev/null
image=$(. "$REPO/rootfs/etc/openwaters/agent.conf" && echo "$AIS_CATCHER_IMAGE")
jq '.receiver = [{input: "udp", udpserver: {server: "0.0.0.0", port: "9999"}}]' "$WORK/state/ais-catcher/config.json" >"$WORK/catcher.json"
docker run --detach --name openwaters-e2e-catcher --add-host host.docker.internal:host-gateway \
  -p 127.0.0.1:19999:9999/udp -p 127.0.0.1:18100:8100 -v "$WORK/catcher.json:/config.json:ro" "$image" -C /config.json >/dev/null
station=
for _ in $(seq 30); do
  printf '!AIVDM,1,1,,A,13aEOK?P00PD2wVMdLDRhgvL289?,0*26\r\n' | nc -u -w1 127.0.0.1 19999
  station=$(curl -fs "localhost:$PORT/v1/stations" | jq -r --arg id "$card_pub" '[.. | strings | select(contains($id))] | first // empty')
  [ -n "$station" ] && break
  sleep 1
done
[ -n "$station" ] || { docker logs openwaters-e2e-catcher 2>&1 | tail -20; tail -20 "$WORK/server.log"; fail "station never appeared in /v1/stations"; }
pass "AIS-catcher feeds aiscast as $station"

# The status file reads these counts, and the dashboard is open to the local network.
stats=$(curl -fs localhost:18100/api/stat.json)
[ "$(jq -r '[.session.count, .last_minute.count] | map(type) | unique | join(",")' <<<"$stats")" = number ] || fail "AIS-catcher's statistics have no session and last minute counts: ${stats:0:200}"
[ "$(jq -r .session.count <<<"$stats")" -ge 1 ] || fail "AIS-catcher counted no messages"
token=$(cat "$WORK/state/station.token")
for path in "" api/stat.json api/ships.json api/config.json api/about.json api/system.json api/log.json custom/config.js metrics; do
  if curl -s "localhost:18100/$path" | grep -qF "$token"; then fail "AIS-catcher's web server gives out the station token at /$path"; fi
done
pass "AIS-catcher's web server reports message counts and not the token"
