#!/usr/bin/env bash
# shellcheck disable=SC2016
# Runs the updater on Debian Trixie against releases built by release/build.sh and served from this machine.
# The container's own root filesystem is the device: apply.sh installs onto it, with stand-ins for systemd,
# apt and Docker. Covers installing a release, confirming it, undoing one that does not come up, and the
# cases where a release must be left alone.
#
#   test/update.sh
set -euo pipefail

REPO=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d)
NAME=openwaters-update-test
PORT=18090
SERVER_PID=
cleanup() {
  [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null
  docker rm --force "$NAME" >/dev/null 2>&1
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() {
  echo "FAIL: $*" >&2
  [ -f "$WORK/update.log" ] && tail -n 30 "$WORK/update.log" >&2
  exit 1
}
pass() { echo "ok: $*"; }
sha256() { (sha256sum "$1" 2>/dev/null || shasum -a 256 "$1") | cut -d' ' -f1; }

# Builds a release and publishes it as the latest. A function named after the version, if there is one,
# changes the bundle first.
export COPYFILE_DISABLE=1
publish() {
  local version=$1 out=$WORK/build
  rm -rf "$out"
  OPENWATERS_VERSION=$version OPENWATERS_WIFI_CONNECT=skip "$REPO/release/build.sh" "$out" 2>/dev/null
  mkdir -p "$out/bundle/rootfs/usr/local/share"
  echo "$version" >"$out/bundle/rootfs/usr/local/share/marker"
  if [ -n "${2:-}" ]; then (cd "$out/bundle" && "$2"); fi
  tar -C "$out/bundle" -czf "$out/openwaters-receiver.tar.gz" .
  echo "$(sha256 "$out/openwaters-receiver.tar.gz")  openwaters-receiver.tar.gz" >"$out/openwaters-receiver.tar.gz.sha256"
  mkdir -p "$WORK/www"
  cp "$out/openwaters-receiver.tar.gz" "$out/openwaters-receiver.tar.gz.sha256" "$out/version" "$WORK/www/"
}

mkdir -p "$WORK/www"
(cd "$WORK/www" && exec python3 -m http.server "$PORT" --bind 0.0.0.0 >"$WORK/www.log" 2>&1) &
SERVER_PID=$!

docker build --quiet --tag openwaters-agent-test "$REPO/test" >/dev/null
docker rm --force "$NAME" >/dev/null 2>&1 || true
docker run --detach --rm --name "$NAME" --add-host host.docker.internal:host-gateway \
  -v "$REPO/test/stubs:/stubs:ro" \
  -e STUB_DIR=/stub -e OPENWATERS_CONF=/test/agent.conf -e PATH=/stubs:/usr/local/sbin:/usr/sbin:/usr/bin:/sbin:/bin \
  openwaters-agent-test sleep infinity >/dev/null
dev() { docker exec "$NAME" "$@"; }
sh() { dev bash -c "$1"; }
update() { dev openwaters-update >>"$WORK/update.log" 2>&1 || fail "the updater stopped with an error"; }
version() { dev cat /etc/openwaters/version; }
marker() { dev cat /usr/local/share/marker; }

# The scripts read this file in place of the one a release installs, so the test's addresses and short waits
# hold across releases.
sh 'mkdir -p /test /stub /srv/static /var/lib/openwaters/releases /run/openwaters'
docker exec --interactive "$NAME" bash -c "cat >/test/agent.conf" <<CONF
AIS_CATCHER_IMAGE=example.invalid/ais-catcher@sha256:1
RELEASE_URL=http://host.docker.internal:$PORT
VERIFY_INTERVAL=1
VERIFY_FAILS=3
VERIFY_LIMIT=4
AGENT_WAIT=5
STATUS_URL=http://127.0.0.1:8081
CATCHER_STATS_URL=http://127.0.0.1:8081/static/status.json
CONF
# The status page and AIS-catcher's web server, as far as a release's check asks them.
sh 'echo "{\"updated\":\"now\"}" >/srv/static/status.json; echo settings >/srv/settings'
docker exec --detach "$NAME" python3 -m http.server 8081 --directory /srv
# A receiver that is up, on the image the settings pin, whose agent finishes its runs.
sh 'echo label >/stub/label; echo example.invalid/ais-catcher@sha256:1 >/stub/image; echo ok >/stub/agent-result'

# A device as the image build leaves it: the bundle applied in full and kept as the release it runs.
publish 202601010000-a
docker cp "$WORK/build/bundle" "$NAME:/var/lib/openwaters/releases/current" >/dev/null
dev bash /var/lib/openwaters/releases/current/apply.sh --all 2>>"$WORK/update.log" || fail "apply.sh failed on a fresh device"
[ "$(version)" = 202601010000-a ] || fail "the version is $(version)"
dev test -x /usr/local/sbin/openwaters-update || fail "the updater was not installed"
dev test -x /usr/local/sbin/openwaters-agent || fail "the agent was not installed"
while read -r unit; do
  dev grep -qx "enable --quiet $unit" /stub/systemctl.calls </dev/null || fail "$unit was not enabled"
done < <(grep -v '^#' "$REPO/release/units")
dev grep -q '^restart --no-block openwaters-update.timer' /stub/systemctl.calls || fail "the updater's timer was not started"
dev grep -qx 'HandlePowerKey=reboot' /etc/systemd/logind.conf.d/10-openwaters.conf || fail "the power button setting was not installed"
dev grep -qx 'reload systemd-logind.service' /stub/systemctl.calls || fail "logind was not told to read its settings again"
pass "apply.sh installs a release on a fresh device and enables its units"

update
[ "$(version)" = 202601010000-a ] || fail "the device moved to $(version) with nothing newer published"
dev test ! -e /var/lib/openwaters/releases/pending || fail "a release was left on trial with nothing newer published"
pass "a device on the latest release changes nothing"

# A release with another updater, an added unit and a changed file.
v2() {
  echo '# release b' >>rootfs/usr/local/sbin/openwaters-update
  printf '[Unit]\nDescription=Extra\n[Service]\nExecStart=/bin/true\n' >rootfs/etc/systemd/system/openwaters-extra.service
  echo openwaters-extra.service >>units
}
publish 202601020000-b v2
sh 'rm -f /stub/systemctl.calls'
update
[ "$(version)" = 202601020000-b ] || fail "the device is on $(version), want 202601020000-b"
[ "$(marker)" = 202601020000-b ] || fail "the release's files were not installed"
[ "$(dev cat /var/lib/openwaters/releases/current/version)" = 202601020000-b ] || fail "the release was not kept as the confirmed one"
dev test ! -e /var/lib/openwaters/releases/pending || fail "the release is still on trial"
dev grep -qx 'enable --quiet openwaters-extra.service' /stub/systemctl.calls || fail "the release's added unit was not enabled"
dev grep -q 'start --no-block openwaters-agent.service' /stub/systemctl.calls || fail "the agent was not started after the release"
dev grep -q '^# release b' /usr/local/sbin/openwaters-update || fail "the confirmed release's updater was not installed"
pass "a newer release is installed, confirmed by its own check, and brings its updater"

# A release whose agent never finishes a run. It drops the unit the last release added and brings another.
v3() {
  echo '# release c' >>rootfs/usr/local/sbin/openwaters-update
  printf '[Unit]\nDescription=Other\n[Service]\nExecStart=/bin/true\n' >rootfs/etc/systemd/system/openwaters-other.service
  echo openwaters-other.service >>units
}
publish 202601030000-c v3
sh 'echo failed >/stub/agent-result; rm -f /stub/systemctl.calls'
update
[ "$(version)" = 202601020000-b ] || fail "the device is on $(version) after a release that did not come up"
[ "$(marker)" = 202601020000-b ] || fail "the files of the release before were not put back"
dev test -f /etc/systemd/system/openwaters-extra.service || fail "the unit of the release before was not put back"
dev test ! -e /etc/systemd/system/openwaters-other.service || fail "the failed release's unit was left behind"
dev grep -q 'disable --quiet --now openwaters-other.service' /stub/systemctl.calls || fail "the failed release's unit was not stopped"
dev grep -qx 202601030000-c /var/lib/openwaters/releases/failed || fail "the failed release was not set aside"
dev test ! -e /var/lib/openwaters/releases/pending || fail "the failed release is still on trial"
dev grep -q '^# release b' /usr/local/sbin/openwaters-update || fail "the updater changed"
dev grep -q '^# release c' /usr/local/sbin/openwaters-update && fail "a release that was undone replaced the updater"
pass "a release whose check keeps failing is undone by the updater that installed it"

sh 'echo ok >/stub/agent-result'
: >"$WORK/update.log"
update
[ "$(version)" = 202601020000-b ] || fail "a failed release was installed again"
grep -q 'installing release' "$WORK/update.log" && fail "a failed release was downloaded and tried again"
pass "a release that failed is not installed again"

publish 202601040000-d
echo "0000000000000000000000000000000000000000000000000000000000000000  openwaters-receiver.tar.gz" >"$WORK/www/openwaters-receiver.tar.gz.sha256"
update
[ "$(version)" = 202601020000-b ] || fail "a release with a wrong checksum was installed"
dev grep -qx 202601040000-d /var/lib/openwaters/releases/failed && fail "a download that did not match was set aside for good"
cp "$WORK/build/openwaters-receiver.tar.gz.sha256" "$WORK/www/"
update
[ "$(version)" = 202601040000-d ] || fail "the release was not installed once its checksum matched"
pass "a download that does not match its checksum is refused and tried again"

# The agent stops for something outside the device, such as aiscast being down.
publish 202601050000-e
sh 'echo waiting >/stub/agent-result'
update
[ "$(version)" = 202601050000-e ] || fail "the release was not applied"
dev test -d /var/lib/openwaters/releases/pending || fail "a release that could not be judged was not left on trial"
dev grep -qx 202601050000-e /var/lib/openwaters/releases/failed && fail "an outage was blamed on the release"
sh 'echo ok >/run/openwaters/agent-state'
update
dev test ! -e /var/lib/openwaters/releases/pending || fail "the release on trial was not judged by the next run"
[ "$(dev cat /var/lib/openwaters/releases/current/version)" = 202601050000-e ] || fail "the release on trial was not confirmed"
pass "a release that cannot be judged stays on trial, and a later run confirms it"

# A receiver that worked before the release and does not after.
v6() { echo 'echo restarting >/stub/state' >>apply.sh; }
publish 202601060000-f v6
sh 'echo ok >/stub/agent-result'
update
[ "$(version)" = 202601050000-e ] || fail "a release that stopped a working receiver was kept"
sh 'rm -f /stub/state'
pass "a release under which a working receiver stops is undone"

v7() { echo newpkg >>packages; }
publish 202601070000-g v7
sh 'echo newpkg >/stub/missing-packages; touch /stub/apt-fail'
update
[ "$(version)" = 202601050000-e ] || fail "a release was applied without its package"
[ "$(marker)" = 202601050000-e ] || fail "a release whose package could not be installed changed files"
dev test ! -e /var/lib/openwaters/releases/pending || fail "a release whose package could not be installed was left on trial"
dev grep -qx 202601070000-g /var/lib/openwaters/releases/failed && fail "a package that could not be installed set the release aside for good"
sh 'rm /stub/apt-fail'
update
[ "$(version)" = 202601070000-g ] || fail "the release was not installed once its package could be"
dev grep -q '^install .*newpkg' /stub/apt.calls || fail "the release's package was not installed"
pass "a release's package is installed first, and a package that cannot be installed changes nothing"

# The latest release is older than what the device runs, as on a card flashed from a newer image.
publish 202601010000-a
update
[ "$(version)" = 202601070000-g ] || fail "the device went back to an older release"
pass "a device never goes back to an older release"

# Two commits made in the same second give two releases with the same time, which their counts order.
publish 202601070000.9-g2
update
[ "$(version)" = 202601070000.9-g2 ] || fail "a release with the same time and a higher count was not installed"
: >"$WORK/update.log"
for same in 202601070000.9-g2 202601070000.9-g2-dirty 202601070000.8-g3 202601070000-g4; do
  publish "$same"
  update
  [ "$(version)" = 202601070000.9-g2 ] || fail "the device moved to $same, which is not later"
done
! grep -q "installing release" "$WORK/update.log" || fail "a release that is not later was installed"
pass "the count orders releases with the same time, and a release with the same time and count is left alone"

# Publishing refuses a release that devices on an earlier one would skip. gh is stood in for: v2 and v1
# are published. v0, when it is listed, has no version file.
mkdir "$WORK/gh"
cat >"$WORK/gh/gh" <<'GH'
#!/usr/bin/env bash
case "$2 $3" in
"list "*) printf 'v2\nv1\n%s\n' "${GH_MORE:-}" ;;
"view v2" | "view v1") echo version ;;
"view "*) echo notes.txt ;;
"download v2") echo 202601070000.9-b >"${*: -1}/version" ;;
"download v1") cat "${GH_V1:-/dev/null}" >"${*: -1}/version"; [ -n "${GH_V1:-}" ] || echo 202601060000.5-a >"${*: -1}/version" ;;
*) exit 1 ;;
esac
GH
chmod +x "$WORK/gh/gh"
order() { echo "$1" >"$WORK/candidate" && PATH="$WORK/gh:$PATH" "$REPO/release/check-order" "$WORK/candidate" 2>/dev/null; }
order 202601070000.10-c || fail "a release later than every published one was refused"
! order 202601070000.9-c || fail "a release with the time and count of a published one was accepted"
! order 202601061200.50-c || fail "a release earlier than a published one was accepted"
echo 202601070000.10-c >"$WORK/candidate"
refusal=$(PATH="$WORK/gh:$PATH" GH_MORE=v0 "$REPO/release/check-order" "$WORK/candidate" 2>&1) && fail "a release was accepted while another had no version file"
[[ $refusal == *"v0 has no version file"* ]] || fail "a release with no version file was refused for another reason: $refusal"
: >"$WORK/empty"
! GH_V1=$WORK/empty order 202601070000.10-c || fail "a release was accepted over a published version that cannot be read"
printf '#!/bin/sh\nexit 1\n' >"$WORK/gh/gh"
! order 202601070000.10-c || fail "a release was accepted when the published releases could not be read"
pass "publishing refuses a release that is not later than one already published"

# Publishing keeps a release a draft until GitHub holds every file whole. gh is stood in for: it keeps one
# release, as a draft or published, and the files uploaded to it.
mkdir "$WORK/gh2" "$WORK/pub"
cat >"$WORK/gh2/gh" <<'GH'
#!/usr/bin/env bash
state=$GH_STATE
echo "$*" >>"$state/calls"
case "$1 $2" in
"release view")
  if [ -e "$state/draft" ]; then echo "true repos/example/releases/1"; elif [ -e "$state/published" ]; then echo "false repos/example/releases/1"; else exit 1; fi
  ;;
"release create")
  [ ! -e "$state/draft" ] && [ ! -e "$state/published" ] || exit 1
  touch "$state/draft"; mkdir -p "$state/assets"
  ;;
"release upload")
  [ ! -e "$state/upload-fail" ] || { rm "$state/upload-fail"; exit 1; }
  for f in "${@:4}"; do
    [ -f "$f" ] || continue
    cp "$f" "$state/assets/"
    [ "$(basename "$f")" != "${GH_DAMAGE:-}" ] || echo damage >>"$state/assets/$(basename "$f")"
  done
  ;;
"release edit") [ -e "$state/draft" ] && mv "$state/draft" "$state/published" ;;
"api --method")
  # As GitHub does, this removes the release whether or not it is a draft.
  rm -rf "$state/draft" "$state/published" "$state/assets"
  ;;
"api "*)
  [ "$NAME" != "${GH_NO_DIGEST:-}" ] || exit 0
  echo "sha256:$(sha256sum "$state/assets/$NAME" | cut -d' ' -f1)"
  ;;
*) exit 1 ;;
esac
GH
chmod +x "$WORK/gh2/gh"
pubv=202601070000.10-c
pubimg=openwaters-receiver-$pubv.img.xz
files() {
  rm -rf "$WORK/pub/out" "$WORK/pub/state" && mkdir "$WORK/pub/out" "$WORK/pub/state"
  (cd "$WORK/pub/out" && echo "$pubv" >version && echo bundle >openwaters-receiver.tar.gz && echo image >"$pubimg" &&
    sha256sum openwaters-receiver.tar.gz >openwaters-receiver.tar.gz.sha256 && sha256sum "$pubimg" >"$pubimg.sha256")
}
pub() { PATH="$WORK/gh2:$PATH" GH_STATE=$WORK/pub/state OPENWATERS_PUBLISH_WAIT=0 "$REPO/release/publish" "$WORK/pub/out" abc123 2>>"$WORK/update.log"; }
files
touch "$WORK/pub/state/draft" "$WORK/pub/state/upload-fail"
pub || fail "a release with every file whole was not published"
[ -e "$WORK/pub/state/published" ] || fail "the release was left a draft"
[ "$(find "$WORK/pub/state/assets" -type f | wc -l)" -eq 5 ] || fail "the release does not hold its five files"
grep -qx 'api --method DELETE repos/example/releases/1' "$WORK/pub/state/calls" || fail "a draft left by an earlier run was not replaced"
grep -q "^release create $pubv --draft --target abc123 " "$WORK/pub/state/calls" || fail "the release was not made as a draft of the commit"
pass "publishing uploads every file to a draft, tries a failed upload again, and then publishes"

for damaged in "$pubimg" version; do
  files
  ! GH_DAMAGE=$damaged pub || fail "a release whose $damaged was damaged on its way up was published"
  [ ! -e "$WORK/pub/state/published" ] && [ ! -e "$WORK/pub/state/draft" ] || fail "a release with a damaged $damaged was left behind"
done
files
! GH_NO_DIGEST=$pubimg pub || fail "a release was published with a file GitHub gave no digest for"
[ ! -e "$WORK/pub/state/published" ] && [ ! -e "$WORK/pub/state/draft" ] || fail "a release with an unchecked file was left behind"
files
rm "$WORK/pub/out/$pubimg"
! pub || fail "a release was published without its image"
[ ! -s "$WORK/pub/state/calls" ] || fail "a release without its image got as far as GitHub"
files
echo other >"$WORK/pub/out/$pubimg"
! pub || fail "a release was published with an image that does not match its checksum"
files
(cd "$WORK/pub/out" && sed -i.bak 's/  .*/  version/' openwaters-receiver.tar.gz.sha256 && rm openwaters-receiver.tar.gz.sha256.bak)
! pub || fail "a release was published with a checksum file that names another file"
[ ! -s "$WORK/pub/state/calls" ] || fail "a release with a wrong checksum file got as far as GitHub"
files
touch "$WORK/pub/state/published"
! pub || fail "a version that is already published was published again"
[ -e "$WORK/pub/state/published" ] || fail "a published release was removed"
! grep -q -e '^release create' -e '^release upload' -e '^api --method' "$WORK/pub/state/calls" || fail "a published release was written to"
pass "publishing leaves nothing behind when a file is missing, damaged or unchecked, and never touches a published release"

# A release whose updater cannot find a release would leave the device on it for good.
v8() { printf '#!/usr/bin/env bash\nexit 1\n' >rootfs/usr/local/sbin/openwaters-update; }
publish 202601080000-h v8
update
[ "$(version)" = 202601080000-h ] || fail "the release was not installed"
dev grep -q 'flock' /usr/local/sbin/openwaters-update || fail "an updater that cannot find a release replaced the one that can"
publish 202601090000-i
update
[ "$(version)" = 202601090000-i ] || fail "the device could not update after a release with a broken updater"
pass "an updater that cannot find a release is not installed"

v10() { rm verify; }
publish 202601100000-j v10
update
[ "$(version)" = 202601090000-i ] || fail "a bundle with no check was installed"
dev grep -qx 202601100000-j /var/lib/openwaters/releases/failed || fail "a bundle with no check was not set aside"
pass "a bundle without its check is refused"

# The run that was installing a release stopped before apply.sh finished, as at a power cut.
publish 202601110000-k
docker cp "$WORK/build/bundle" "$NAME:/var/lib/openwaters/releases/pending" >/dev/null
update
[ "$(version)" = 202601110000-k ] || fail "a release whose install was cut short was not finished, the device is on $(version)"
[ "$(dev cat /var/lib/openwaters/releases/current/version)" = 202601110000-k ] || fail "a release whose install was cut short was not confirmed"
dev grep -qx 202601110000-k /var/lib/openwaters/releases/failed && fail "a release whose install was cut short was set aside"
pass "a release whose install was cut short is finished by the next run"

# The same cut, after the release had already cost the device its remote support. The check still compares
# with the device as it was before the release.
publish 202601110100-k2
docker cp "$WORK/build/bundle" "$NAME:/var/lib/openwaters/releases/pending" >/dev/null
sh 'echo running >/var/lib/openwaters/releases/pending/before; touch /var/lib/openwaters/releases/pending/before-joined; rm -f /var/lib/openwaters/tailscale.joined'
update
[ "$(version)" = 202601110000-k ] || fail "a release that lost remote support before a power cut was kept, the device is on $(version)"
pass "an install that is finished after a power cut is still compared with the device before the release"

# Going back fails once, then works.
publish 202601120000-l
sh 'echo failed >/stub/agent-result; sed -i "2i [ ! -e /stub/undo-fail ] || exit 1" /var/lib/openwaters/releases/current/apply.sh; touch /stub/undo-fail'
update
[ "$(version)" = 202601120000-l ] || fail "the device is on $(version) after going back failed"
dev test -s /var/lib/openwaters/releases/pending/undo || fail "a release that could not be undone was not kept to undo later"
sh 'rm /stub/undo-fail; echo ok >/stub/agent-result'
update
[ "$(version)" = 202601110000-k ] || fail "the next run did not go back, the device is on $(version)"
dev test ! -e /var/lib/openwaters/releases/pending || fail "the release that was undone is still on trial"
[ "$(dev grep -cx 202601120000-l /var/lib/openwaters/releases/failed)" = 1 ] || fail "the failed release is not listed once"
pass "going back that fails is tried again by the next run"

# A release that can never be judged is replaced by the next one.
publish 202601130000-m
sh 'echo waiting >/stub/agent-result'
update
dev test -d /var/lib/openwaters/releases/pending || fail "a release that could not be judged was not left on trial"
publish 202601140000-n
sh 'echo ok >/stub/agent-result; echo waiting >/run/openwaters/agent-state'
update
[ "$(version)" = 202601140000-n ] || fail "a later release did not replace one that could not be judged, the device is on $(version)"
[ "$(dev cat /var/lib/openwaters/releases/current/version)" = 202601140000-n ] || fail "the later release was not confirmed"
pass "a release that cannot be judged is replaced by a later one"

# A release that moves the address releases are found at to one that does not answer.
v15() { echo 'sed -i "s|^RELEASE_URL=.*|RELEASE_URL=http://127.0.0.1:9|" /test/agent.conf' >>apply.sh; }
publish 202601150000-o v15
update
sh "sed -i 's|^RELEASE_URL=.*|RELEASE_URL=http://host.docker.internal:$PORT|' /test/agent.conf"
[ "$(version)" = 202601140000-n ] || fail "a release that cannot find the next release was kept, the device is on $(version)"
dev grep -qx 202601150000-o /var/lib/openwaters/releases/failed || fail "a release that cannot find the next release was not set aside"
pass "a release that leaves the device unable to find a release is undone"

# A device that Open Waters could reach, and cannot under the release.
v16() { echo 'rm -f /var/lib/openwaters/tailscale.joined' >>apply.sh; }
publish 202601160000-p v16
sh 'touch /var/lib/openwaters/tailscale.joined; rm -f /stub/systemctl.calls'
update
[ "$(version)" = 202601140000-n ] || fail "a release that lost remote support was kept, the device is on $(version)"
dev grep -q '^stop openwaters-agent.service' /stub/systemctl.calls || fail "a run of the agent that was waiting was not stopped before the release was applied"
pass "a release under which the device leaves remote support is undone"

# A device set up before releases existed has no updater and no release to go back to.
publish 202601170000-q
sh 'rm -rf /var/lib/openwaters/releases /usr/local/sbin/openwaters-update /etc/systemd/system/openwaters-update.*; rm -f /stub/systemctl.calls'
docker cp "$WORK/build/bundle" "$NAME:/root/bundle" >/dev/null
dev bash /root/bundle/apply.sh 2>>"$WORK/update.log" || fail "apply.sh failed on a device with no updater"
dev test -x /usr/local/sbin/openwaters-update || fail "a device with no updater was not given one"
dev grep -qx 'enable --quiet openwaters-update.timer' /stub/systemctl.calls || fail "the updater's timer was not enabled"
[ "$(dev cat /var/lib/openwaters/releases/current/version)" = 202601170000-q ] || fail "the release was not kept as the one to go back to"
pass "apply.sh by hand gives a device with no updater one, and a release to go back to"

# logind that does not take a reload reads its settings at the next boot, so the release still installs.
sh 'touch /stub/reload-fail'
: >"$WORK/update.log"
dev bash /root/bundle/apply.sh 2>>"$WORK/update.log" || fail "apply.sh failed when logind did not read its settings again"
grep -q 'logind did not read its settings again' "$WORK/update.log" || fail "a failed reload of logind was not logged"
sh 'rm /stub/reload-fail'
pass "a release installs when logind does not read its settings again, and says so"

echo "all update tests passed"
