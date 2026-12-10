#!/usr/bin/env bash
# Builds the Open Waters receiver image with rpi-image-gen.
#
# On macOS this re-runs itself inside the OrbStack machine, because
# rpi-image-gen supports only Debian Bookworm/Trixie arm64 hosts. The machine
# mounts the Mac filesystem at the same paths, so the repo and the output
# directory are reachable from both sides.
#
# Environment:
#   OPENWATERS_DEV_SSH_PUBKEY  Development only. A public key file, or the key
#                              itself, installed for user "pi" with
#                              passwordless sudo. The output file name gets a
#                              -dev suffix.
#   OPENWATERS_CARD_DIR        A directory of card customization files
#                              (*.nmconnection, station.key) to put in the
#                              openwaters folder on the boot partition, as
#                              if copied onto a flashed card. The output
#                              file name gets -card-<directory name>-<hash>, and
#                              the file is readable only by its owner,
#                              because the image holds that card's secrets.
#   OPENWATERS_OUT_DIR         Output directory
#                              (default /Volumes/Work/aiscast-receiver-build/out)
#   OPENWATERS_BUILD_MACHINE   OrbStack machine name (default receiver-build)
#   OPENWATERS_STATE_DIR       Directory on the build host for the
#                              rpi-image-gen clone and work tree
#                              (default /srv/openwaters-build)
set -euo pipefail

# rpi-image-gen changes often; builds use this exact commit.
RPI_IMAGE_GEN_REPO=https://github.com/raspberrypi/rpi-image-gen.git
RPI_IMAGE_GEN_COMMIT=42fffb0a430a182052f0a5a56bdba02f5d0d6b88

MACHINE=${OPENWATERS_BUILD_MACHINE:-receiver-build}
OUT_DIR=${OPENWATERS_OUT_DIR:-/Volumes/Work/aiscast-receiver-build/out}

IMAGE_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_DIR=$(dirname "$IMAGE_DIR")

# The image layer treats the overlay as optional, but an image without the
# agent boots and never feeds, so this build refuses to make one.
for f in usr/local/sbin/openwaters-agent etc/openwaters/agent.conf \
  etc/systemd/system/openwaters-agent.service etc/systemd/system/openwaters-agent.timer; do
  if [ ! -f "$REPO_DIR/rootfs/$f" ]; then
    echo "build.sh: rootfs/$f is missing" >&2
    exit 1
  fi
done

# A key given as a path is read here, before the working directory changes.
# Anything that is not a public key stops the build: a development image
# with passwordless sudo and no usable key helps nobody.
dev_key=${OPENWATERS_DEV_SSH_PUBKEY:-}
if [ -n "$dev_key" ]; then
  if [ -f "$dev_key" ]; then
    dev_key=$(cat "$dev_key")
  fi
  # One line that ssh-keygen can parse as a key. A pattern alone accepts
  # text that looks like a key and can never log in.
  if [[ $dev_key == *$'\n'* ]] || ! [[ $dev_key =~ ^(ssh|ecdsa|sk)-[A-Za-z0-9@.-]+\ [A-Za-z0-9+/]{40,}=*(\ .*)?$ ]] ||
    ! printf '%s\n' "$dev_key" | ssh-keygen -l -f - >/dev/null 2>&1; then
    echo "build.sh: OPENWATERS_DEV_SSH_PUBKEY is neither a public key nor a file holding one" >&2
    exit 1
  fi
fi

# The date and commit that name the image. Read once, on the machine the
# build was started from and before rootfs/ is copied, so the name describes
# the tree that went into the image. The build machine sees the checkout
# through a shared mount, where git can report changes that are not there.
version=${OPENWATERS_IMAGE_VERSION:-}
if [ -z "$version" ]; then
  version=$(date -u +%Y%m%d)
  if rev=$(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null); then
    version=$version-$rev
    # rootfs/ is copied from the working tree, so the name says when the
    # image holds more than the commit.
    if [ -n "$(git -C "$REPO_DIR" status --porcelain)" ]; then
      version=$version-dirty
    fi
  fi
fi

card_dir=${OPENWATERS_CARD_DIR:-}
if [ -n "$card_dir" ]; then
  if [ ! -d "$card_dir" ]; then
    echo "build.sh: OPENWATERS_CARD_DIR is not a directory" >&2
    exit 1
  fi
  # The physical path, because the copy inside the build does not follow a
  # directory that is a symbolic link.
  card_dir=$(cd "$card_dir" && pwd -P)
  # Only these names are read on the device, so anything else is a mistake,
  # such as a hidden extension or a file in a subfolder.
  card_files=0
  for f in "$card_dir"/* "$card_dir"/.[!.]*; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    case $(basename "$f") in
    .DS_Store) ;;
    .*)
      echo "build.sh: $f is hidden, and the device would not read it" >&2
      exit 1
      ;;
    *.nmconnection | station.key)
      if [ ! -f "$f" ] || [ -L "$f" ] || [ ! -r "$f" ]; then
        echo "build.sh: $f is not a readable regular file" >&2
        exit 1
      fi
      card_files=$((card_files + 1))
      ;;
    *)
      echo "build.sh: $f is not a *.nmconnection file or station.key" >&2
      exit 1
      ;;
    esac
  done
  if [ "$card_files" = 0 ]; then
    echo "build.sh: OPENWATERS_CARD_DIR holds no *.nmconnection file or station.key" >&2
    exit 1
  fi
fi

if [ "$(uname -s)" = Darwin ]; then
  orb=$(command -v orb || echo /opt/homebrew/bin/orb)
  exec "$orb" -m "$MACHINE" env \
    OPENWATERS_DEV_SSH_PUBKEY="$dev_key" \
    OPENWATERS_OUT_DIR="$OUT_DIR" \
    OPENWATERS_IMAGE_VERSION="$version" \
    OPENWATERS_CARD_DIR="$card_dir" \
    ${OPENWATERS_STATE_DIR:+OPENWATERS_STATE_DIR="$OPENWATERS_STATE_DIR"} \
    bash "$IMAGE_DIR/build.sh" "$@"
fi

if [ "$(uname -m)" != aarch64 ] || ! grep -qE '^VERSION_CODENAME=(bookworm|trixie)$' /etc/os-release; then
  echo "build.sh: needs a Debian Bookworm or Trixie arm64 host (or macOS with OrbStack)" >&2
  exit 1
fi

# rpi-image-gen looks for mkfs tools on PATH, and a non-login shell started
# by orb leaves the sbin directories off it.
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# Kept on the machine's own disk: rpi-image-gen builds the rootfs inside a
# user namespace, which needs a native Linux filesystem rather than the
# shared Mac mount. Not under $HOME, because apt inside the build needs
# every directory above its key directory to be world-searchable.
STATE_DIR=${OPENWATERS_STATE_DIR:-/srv/openwaters-build}
RIG_DIR=$STATE_DIR/rpi-image-gen
WORK_DIR=$STATE_DIR/work

if [ ! -d "$STATE_DIR" ]; then
  sudo install -d -m 0755 -o "$(id -u)" -g "$(id -g)" "$STATE_DIR"
fi

# Builds share the work tree, and the image is picked out of it after
# rpi-image-gen finishes. One build at a time keeps a development build's
# image, with its SSH key, from being published under a release name.
# Commands that can leave a process behind, as rootless podman does, run
# with the lock's descriptor closed so the lock ends with this script.
exec 9>"$STATE_DIR/.lock"
if ! flock --nonblock 9; then
  echo "build.sh: waiting for another build to finish" >&2
  flock 9
fi

if ! command -v git >/dev/null; then
  sudo apt-get update -q
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q git
fi

if [ ! -d "$RIG_DIR/.git" ]; then
  git clone --quiet "$RPI_IMAGE_GEN_REPO" "$RIG_DIR"
fi
if ! git -C "$RIG_DIR" cat-file -e "$RPI_IMAGE_GEN_COMMIT^{commit}" 2>/dev/null; then
  git -C "$RIG_DIR" fetch --quiet origin
fi
git -C "$RIG_DIR" -c advice.detachedHead=false checkout --quiet "$RPI_IMAGE_GEN_COMMIT"

# Host dependencies follow the pinned commit's install_deps.sh, so rerun it
# whenever the pin moves.
deps_stamp=$STATE_DIR/.deps-$RPI_IMAGE_GEN_COMMIT
if [ ! -e "$deps_stamp" ]; then
  (cd "$RIG_DIR" && sudo DEBIAN_FRONTEND=noninteractive ./install_deps.sh) 9>&-
  touch "$deps_stamp"
fi

# The rootless podman namespace rpi-image-gen builds in maps package file
# owners (root, shadow, ...) through the user's subordinate ID range.
# OrbStack creates its default user without one.
if ! grep -q "^$(id -un):" /etc/subuid 2>/dev/null || ! grep -q "^$(id -un):" /etc/subgid 2>/dev/null; then
  sudo usermod --add-subuids 100000-165535 --add-subgids 100000-165535 "$(id -un)"
  podman system migrate 9>&-
fi

overrides=("IGconf_openwaters_rootfs=$REPO_DIR/rootfs" "IGconf_openwaters_version=$version")
suffix=
if [ -n "$dev_key" ]; then
  echo "build.sh: development build, installing an SSH key for user pi" >&2
  overrides+=(
    "IGconf_ssh_pubkey_user1=$dev_key"
    "IGconf_device_user1sudo=nopasswd"
  )
  suffix=-dev
fi

if [ -n "$card_dir" ]; then
  echo "build.sh: putting the files in $card_dir on the card" >&2
  overrides+=("IGconf_openwaters_card=$card_dir")
  # Named after the directory, with a hash of its full path so that two
  # cards kept in directories of the same name never share an image name.
  suffix=$suffix-card-$(basename "$card_dir" | tr -c 'A-Za-z0-9._\n-' '_')-$(printf %s "$card_dir" | sha256sum | cut -c1-6)
fi

# The work tree persists between builds because it holds the host tools
# rpi-image-gen compiles on first use; bdebstrap rebuilds the root
# filesystem from scratch on every run.
mkdir -p "$WORK_DIR"

(cd "$RIG_DIR" && ./rpi-image-gen build \
  -S "$IMAGE_DIR" \
  -c openwaters.yaml \
  -B "$WORK_DIR" \
  -- "${overrides[@]}") 9>&-

# shellcheck disable=SC2012
img=$(ls -t "$WORK_DIR"/image-openwaters-receiver-*/openwaters-receiver.img 2>/dev/null | head -n 1 || true)
if [ -z "$img" ]; then
  echo "build.sh: no image found under $WORK_DIR" >&2
  exit 1
fi

name=openwaters-receiver-$version$suffix.img.xz

mkdir -p "$OUT_DIR"
rm -f "$OUT_DIR/$name.partial"
# An image with card files holds a Wi-Fi password or a station key, so it is
# never readable by others, even while it is being written.
if [ -n "$card_dir" ]; then
  (umask 077 && xz -T4 -6 -c "$img" > "$OUT_DIR/$name.partial")
else
  xz -T4 -6 -c "$img" > "$OUT_DIR/$name.partial"
fi
mv "$OUT_DIR/$name.partial" "$OUT_DIR/$name"
(cd "$OUT_DIR" && sha256sum "$name" > "$name.sha256")

echo "build.sh: wrote $OUT_DIR/$name"
