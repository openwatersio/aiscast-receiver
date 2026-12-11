#!/usr/bin/env bash
# Converges a receiver to this release: installs the packages it needs, copies rootfs/ into place, enables its
# units and restarts what runs. Idempotent, and the one way files get onto a device: the image build runs it
# on the root filesystem it is making, and a running device runs it to update itself.
#
#   apply.sh                 update the device this runs on
#   apply.sh --all           also replace the updater, which a release replaces only once it is confirmed
#   apply.sh --root DIR      converge the root filesystem at DIR, as the image build does
#
# Exits 75 when a package could not be installed. Nothing else has been touched then, and the release can be
# tried again later.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
root=/
all=
while [ $# -gt 0 ]; do
  case $1 in
  --root) root=${2:?--root needs a directory}; shift ;;
  --all) all=1 ;;
  *) echo "usage: apply.sh [--root DIR] [--all]" >&2; exit 2 ;;
  esac
  shift
done
root=${root%/}

log() { echo "apply.sh: $*" >&2; }
live() { [ -z "$root" ]; }
in_root() {
  if live; then "$@"; else chroot "$root" "$@"; fi
}
list() { grep -v -e '^#' -e '^$' "$HERE/$1"; }

if [ "$(id -u)" != 0 ]; then
  log "must run as root"
  exit 1
fi

# Packages come first, so a release that cannot get one changes nothing. Only missing packages are installed,
# from the sources the device already has, and none is removed or upgraded: Debian's own updates do that.
missing=()
while read -r package; do
  # shellcheck disable=SC2016 # dpkg-query expands the field, not the shell
  [ "$(in_root dpkg-query -W -f '${db:Status-Status}' "$package" 2>/dev/null)" = installed ] || missing+=("$package")
done < <(list packages)
if [ ${#missing[@]} -gt 0 ]; then
  if ! live; then
    log "the image has no ${missing[*]}: add it to the image layer's packages"
    exit 1
  fi
  log "installing ${missing[*]}"
  if ! apt-get update -q >&2 || ! DEBIAN_FRONTEND=noninteractive apt-get install -y -q --no-install-recommends "${missing[@]}" >&2; then
    log "could not install ${missing[*]}"
    exit 75
  fi
fi

RUN_DIR=/run/openwaters
STATE_DIR=/var/lib/openwaters
# A device with no updater has nothing to hold back for, and gets this release's.
if [ ! -e "$root/usr/local/sbin/openwaters-update" ]; then
  all=1
fi
if live; then
  # A run of the agent that is waiting for the lock the updater holds would go on as the old release's
  # agent and be taken for this one's.
  systemctl stop openwaters-agent.service 2>/dev/null || true
fi
if live && [ -z "$all" ]; then
  # What verify compares the device against: whether a receiver was working before this release.
  # Recorded once: a run that finishes an install a power cut stopped would see the device as this release
  # left it.
  if [ ! -e "$HERE/before" ]; then
    # Whether Open Waters could reach the device.
    [ ! -e "$STATE_DIR/tailscale.joined" ] || touch "$HERE/before-joined"
    docker inspect --format '{{.State.Status}}' ais-catcher >"$HERE/before.new" 2>/dev/null || echo missing >"$HERE/before.new"
    mv "$HERE/before.new" "$HERE/before"
    sync
  fi
  # A result left by the agent of the release before says nothing about this one.
  rm -f "$RUN_DIR/agent-state"
fi

# The updater is what puts the last release back when this one does not come up, so this release's copy
# stays out until the release has been confirmed.
updater=(usr/local/sbin/openwaters-update etc/systemd/system/openwaters-update.service etc/systemd/system/openwaters-update.timer)
excludes=()
if [ -z "$all" ]; then
  for f in "${updater[@]}"; do excludes+=("--exclude=./$f"); done
fi
# tar keeps modes and symlinks exactly, and replaces a file by removing it first, so a script that is
# running keeps the copy it started from. Ownership is forced to root because the owner in the bundle means
# nothing on the device. --keep-directory-symlink stops a directory in rootfs/ from replacing Debian's
# merged-/usr symlinks (/lib, /bin, /sbin).
tar -C "$HERE/rootfs" --owner=0 --group=0 --numeric-owner "${excludes[@]}" -cf - . |
  tar -C "$root/" --keep-directory-symlink --no-overwrite-dir -xpf -

# rootfs/ brings sysusers.d entries, and systemd creates their users only at boot.
# It warns about every entry another file already made, so only a failure is shown.
in_root systemd-sysusers 2>/dev/null || in_root systemd-sysusers

install -D -m 644 "$HERE/version" "$root/etc/openwaters/version"

# A unit named in `units` and missing is a broken release: without the agent or the setup watcher the device
# cannot feed or be set up.
while read -r unit; do
  if [ ! -e "$root/etc/systemd/system/$unit" ]; then
    log "$unit is not in the release"
    exit 1
  fi
  in_root systemctl enable --quiet "$unit"
done < <(list units)

# A unit of ours that this release does not hold was left by another release. It is stopped and removed, so
# going back to this release leaves nothing of the other running.
for path in "$root"/etc/systemd/system/openwaters-*; do
  [ -f "$path" ] || continue
  unit=$(basename "$path")
  [ -e "$HERE/rootfs/etc/systemd/system/$unit" ] && continue
  if live; then systemctl disable --quiet --now "$unit" 2>/dev/null || true; else in_root systemctl disable --quiet "$unit" 2>/dev/null || true; fi
  rm -f "$path"
  log "removed $unit, which is not in this release"
done

# A device that holds no confirmed release keeps this one as the release to go back to. That is a device
# set up by hand: an image is built with its release in place.
if live && [ ! -e "$STATE_DIR/releases/current" ] && [ "$HERE" != "$STATE_DIR/releases/pending" ]; then
  install -d -m 700 "$STATE_DIR" "$STATE_DIR/releases"
  # Copied under another name first, so a power cut never leaves half a release to go back to.
  rm -rf "$STATE_DIR/releases/current.new"
  cp -R "$HERE" "$STATE_DIR/releases/current.new"
  chown -R 0:0 "$STATE_DIR/releases/current.new"
  sync
  mv "$STATE_DIR/releases/current.new" "$STATE_DIR/releases/current"
fi

sync

live || exit 0

systemctl daemon-reload
# logind reads its settings when it starts or is told to read them again, and restarting it ends sessions.
systemctl reload systemd-logind.service || log "logind did not read its settings again, and reads them at the next boot"
while read -r unit; do
  case $unit in
  openwaters-update.*) [ -n "$all" ] || continue ;;
  esac
  case $unit in
  *.service)
    # The setup access point is up: restarting the watcher would close it on the person using it, and the
    # status page's server is stopped on purpose while it is up. The server starts as this release's when
    # setup ends, and the agent restarts the watcher then.
    if [ -e "$RUN_DIR/setup" ]; then
      touch "$RUN_DIR/restart-netwatch"
      continue
    fi
    ;;
  esac
  systemctl restart --no-block "$unit" || true
done < <(list units)
# The agent runs from a timer, so the new one is started here and not left for its next turn.
systemctl start --no-block openwaters-agent.service || true
log "applied release $(cat "$HERE/version")"
