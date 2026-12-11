#!/usr/bin/env bash
# Builds a release bundle: rootfs/ with wifi-connect added, apply.sh, verify, the unit and package lists and
# the version. The image build installs the bundle's directory, and a device downloads the archive.
#
#   release/build.sh [output directory]
#
# Writes bundle/, openwaters-receiver.tar.gz, openwaters-receiver.tar.gz.sha256 and version to the output
# directory. The last three are the files a GitHub release carries.
#
# Environment:
#   OPENWATERS_VERSION        The version, in place of one made from the commit.
#   OPENWATERS_CACHE_DIR      Where the pinned downloads are kept (default: cache/ in the output directory).
#   OPENWATERS_WIFI_CONNECT   "skip" leaves wifi-connect out, for tests that never start the setup access point.
set -euo pipefail

# wifi-connect is not packaged for Debian, so the release binary is pinned by checksum. Its Apache license
# asks for a copy of the license to go with it, and the release archive holds only the binary.
WIFI_CONNECT_URL=https://github.com/balena-os/wifi-connect/releases/download/v4.11.91/wifi-connect-aarch64-unknown-linux-gnu.tar.gz
WIFI_CONNECT_SHA256=91bcfba711c4f38fd59e47f19912de6c00964de3b34b3212e19ba76c37b07449
WIFI_CONNECT_LICENSE_URL=https://raw.githubusercontent.com/balena-os/wifi-connect/v4.11.91/LICENSE
WIFI_CONNECT_LICENSE_SHA256=39445b459f86621683f9731fb6a7d070819dc379840e8ef52f62bb1c68942291

HERE=$(cd "$(dirname "$0")" && pwd)
REPO_DIR=$(dirname "$HERE")
OUT=${1:-$PWD}
CACHE=${OPENWATERS_CACHE_DIR:-$OUT/cache}

sha256() { (sha256sum "$1" 2>/dev/null || shasum -a 256 "$1") | cut -d' ' -f1; }

# The version is the time of the commit to the second, the number of commits that lead to it, then the commit:
# 20260107093000.412-abc1234. A later commit on main has a later time, or the same time and a higher count,
# which is how a device knows a release is newer than what it runs. The time is in UTC so every build of a
# commit gets the same version.
version=${OPENWATERS_VERSION:-}
if [ -z "$version" ]; then
  git -C "$REPO_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "build.sh: $REPO_DIR is not a git checkout. Set OPENWATERS_VERSION" >&2; exit 1; }
  if [ "$(git -C "$REPO_DIR" rev-parse --is-shallow-repository)" != false ]; then
    echo "build.sh: the version counts the commits, and this clone does not hold them all. Fetch the full history or set OPENWATERS_VERSION" >&2
    exit 1
  fi
  version=$(TZ=UTC git -C "$REPO_DIR" log -1 --format=%cd --date=format-local:%Y%m%d%H%M%S).$(git -C "$REPO_DIR" rev-list --count HEAD)-$(git -C "$REPO_DIR" rev-parse --short HEAD)
  # The bundle is made from the working tree, so the version says when it holds more than the commit.
  if [ -n "$(git -C "$REPO_DIR" status --porcelain -- rootfs release)" ]; then
    version=$version-dirty
  fi
fi
[[ $version =~ ^[0-9]{8,14}([.-][A-Za-z0-9._-]*)?$ ]] || { echo "build.sh: $version is not a version a device can compare" >&2; exit 1; }

# Fetches a pinned file once and keeps it beside the output, so a rebuild needs no network.
pinned() {
  local url=$1 sum=$2 file=$CACHE/$2
  mkdir -p "$CACHE"
  if [ ! -f "$file" ] || [ "$(sha256 "$file")" != "$sum" ]; then
    curl -fsSL --retry 3 -o "$file.partial" "$url"
    [ "$(sha256 "$file.partial")" = "$sum" ] || { echo "build.sh: $url does not have the pinned checksum" >&2; exit 1; }
    mv "$file.partial" "$file"
  fi
  echo "$file"
}

mkdir -p "$OUT"
bundle=$OUT/bundle
rm -rf "$bundle"
mkdir -p "$bundle/rootfs"
# macOS tar adds its own metadata entries unless told not to.
export COPYFILE_DISABLE=1
tar -C "$REPO_DIR/rootfs" --exclude=.gitkeep --exclude=.DS_Store -cf - . | tar -C "$bundle/rootfs" -xpf -
install -m 755 "$HERE/apply.sh" "$HERE/verify" "$bundle/"
install -m 644 "$HERE/units" "$HERE/packages" "$bundle/"
echo "$version" >"$bundle/version"
# The license goes wherever the software does.
mkdir -p "$bundle/rootfs/usr/share/doc/openwaters"
install -m 644 "$REPO_DIR/LICENSE" "$bundle/rootfs/usr/share/doc/openwaters/LICENSE"

if [ "${OPENWATERS_WIFI_CONNECT:-}" != skip ]; then
  archive=$(pinned "$WIFI_CONNECT_URL" "$WIFI_CONNECT_SHA256")
  license=$(pinned "$WIFI_CONNECT_LICENSE_URL" "$WIFI_CONNECT_LICENSE_SHA256")
  tmp=$(mktemp -d)
  tar -C "$tmp" -xzf "$archive" wifi-connect
  # Without install's -D, which macOS spells another way.
  mkdir -p "$bundle/rootfs/usr/local/sbin" "$bundle/rootfs/usr/share/doc/wifi-connect"
  install -m 755 "$tmp/wifi-connect" "$bundle/rootfs/usr/local/sbin/wifi-connect"
  rm -rf "$tmp"
  install -m 644 "$license" "$bundle/rootfs/usr/share/doc/wifi-connect/LICENSE"
fi

for f in apply.sh verify; do
  bash -n "$bundle/$f"
done
while read -r unit; do
  [ -f "$bundle/rootfs/etc/systemd/system/$unit" ] || { echo "build.sh: release/units names $unit, which rootfs/ does not hold" >&2; exit 1; }
done < <(grep -v -e '^#' -e '^$' "$bundle/units")

tar -C "$bundle" -czf "$OUT/openwaters-receiver.tar.gz" .
echo "$(sha256 "$OUT/openwaters-receiver.tar.gz")  openwaters-receiver.tar.gz" >"$OUT/openwaters-receiver.tar.gz.sha256"
echo "$version" >"$OUT/version"
echo "build.sh: built release $version in $OUT" >&2
