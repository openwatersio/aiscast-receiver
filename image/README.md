# Receiver image

This directory builds the Open Waters receiver's SD card image: Raspberry Pi OS Lite style Debian Trixie for arm64, built with [rpi-image-gen](https://github.com/raspberrypi/rpi-image-gen). One image boots on both the Raspberry Pi 4 and the Pi 5.

## Build

```sh
image/build.sh
```

The image lands in `/Volumes/Work/aiscast-receiver-build/out/` as `openwaters-receiver-<commit time>.<commit count>-<commit>[-dirty][-dev][-card-<name>-<hash>].img.xz`, where the first part is the version of the [release](../README.md#updates) the image holds and `-dirty` marks a build with uncommitted changes under `rootfs/` or `release/`, with a `.sha256` file next to it. Flash it with Raspberry Pi Imager ("Use custom") or `xz -dc <file> | sudo dd of=/dev/<disk> bs=4M`.

`build.sh` runs on the Mac and re-executes itself inside an OrbStack Linux machine, because rpi-image-gen supports only Debian Bookworm or Trixie arm64 build hosts. It also runs directly on such a host. Inside the machine it clones rpi-image-gen into `/srv/openwaters-build/rpi-image-gen`, checks out the commit pinned in `build.sh`, installs rpi-image-gen's host dependencies once per pinned commit, and builds in `/srv/openwaters-build/work`. The work tree lives on the machine's own disk because the build runs in a rootless podman user namespace that needs a native Linux filesystem, and it persists between builds because it holds host tools rpi-image-gen compiles on first use. On first run `build.sh` also gives the build user a subordinate UID/GID range (`/etc/subuid`, `/etc/subgid`), which OrbStack does not create and the user namespace needs.

Environment variables:

- `OPENWATERS_DEV_SSH_PUBKEY` installs a public key (a file path or the key text) in `/home/pi/.ssh/authorized_keys` and gives `pi` passwordless sudo, so a test device is reachable over SSH. It is for development only, and the output file name gets a `-dev` suffix. Without it the image has no password and no SSH key for any account.
- `OPENWATERS_CARD_DIR` names a directory of card customization files, `*.nmconnection`, `station.key` and `settings.json`, to put in the `openwaters` folder on the boot partition, as if they had been copied onto a flashed card. The directory may hold nothing else. The output file name gets `-card-<directory name>-<hash of its path>` and the file is readable only by its owner. Such an image holds one card's Wi-Fi password or station key, so it is for that card only, and the uncompressed copy in the build host's work tree holds the same secrets until the next build replaces it.
- `OPENWATERS_OUT_DIR` changes the output directory. Set it when building directly on a Debian host, where the default does not exist.
- `OPENWATERS_BUILD_MACHINE` names a different OrbStack machine (default `receiver-build`).
- `OPENWATERS_STATE_DIR` changes where the build host keeps the rpi-image-gen clone and work tree (default `/srv/openwaters-build`).

Builds that share a work tree run one at a time: a second `build.sh` waits for the first. `build.sh` first runs [release/build.sh](../release/build.sh), and installs the bundle it makes. The build stops if a unit named in `release/units` is missing, if the image lacks a package named in `release/packages`, or if the development key is not a public key.

## Build host

On an Apple Silicon Mac with OrbStack installed, create the build machine once:

```sh
orb create -a arm64 --cpus 4 --memory 6G --disk 64G debian:trixie receiver-build
```

The machine needs passwordless sudo (the OrbStack default), network access for the Debian, Raspberry Pi, Docker and Tailscale apt repositories, and about 10 GB of free disk. The first build takes about 15 minutes while rpi-image-gen installs dependencies and compiles its host tools; later builds take about 3 minutes.

## Builds on GitHub

[image.yml](../.github/workflows/image.yml) builds the image on a GitHub arm64 runner, in a Debian Trixie container. CI runs it for every pull request and every push to `main` and keeps the image for three days as the `image` artifact of the run, so a pull request's image can be flashed and tried. The [Release workflow](../README.md#updates) runs it to build the image a release carries. The image holds the bundle built earlier in the same run. The host tools rpi-image-gen compiles are cached under the pinned commit.

## What the image contains

- Raspberry Pi OS Trixie packages from the Debian and Raspberry Pi archives, with the v8 kernel (Pi 4) and the 2712 kernel (Pi 5). Pi 5 firmware boots `kernel_2712.img` when present, and the root filesystem uses 4K ext4 blocks that both kernels mount.
- NetworkManager with wpa_supplicant, avahi-daemon, systemd-timesyncd, OpenSSH (public key login only), Docker Engine from Docker's apt repository, Tailscale from Tailscale's apt repository (installed, not logged in), unattended-upgrades, curl, jq, openssl, usbutils, iw, python3 and dnsmasq-base.
- The release bundle, installed by its own `apply.sh`: the repository's `rootfs/` directory, [wifi-connect](https://github.com/balena-os/wifi-connect) at `/usr/local/sbin/wifi-connect` from the release pinned in `release/build.sh` with its license at `/usr/share/doc/wifi-connect/LICENSE`, the users in `sysusers.d`, the enabled units named in `release/units`, and `/etc/openwaters/version`. File modes and symlinks are kept, ownership becomes root, and directories that already exist in the image keep their own modes.
- A copy of the bundle at `/var/lib/openwaters/releases/current`, the release the updater goes back to when a later one does not come up.
- Hostname `openwaters` and timezone UTC. The `pi` user exists with a locked password, an empty `authorized_keys` and no sudo rights; root is locked. SSH host keys are generated on first boot. The `sudo` package stays installed because Raspberry Pi's `raspinfo` depends on it.
- An empty `/etc/resolv.conf`, which NetworkManager fills once it has a connection.
- `openwaters-expand-rootfs.service`, which grows the root partition and filesystem to fill the card. It runs on every boot and changes nothing once the partition and filesystem fill the card.
- Kernel, boot firmware, EEPROM and wireless firmware packages (`linux-image-*`, `raspi-firmware`, `rpi-eeprom`, `firmware-brcm80211`, `bluez-firmware`) held with `apt-mark hold`, so unattended-upgrades never changes them. They change only when someone updates them on purpose.

## Layout

- `build.sh` is the entry point.
- `config/openwaters.yaml` is the rpi-image-gen config: device and image layers, hostname, partition sizes and SSH policy.
- `layer/openwaters-base.yaml` is the base suite, the built-in `trixie-minbase` with NetworkManager in place of systemd-networkd and iwd.
- `layer/openwaters-receiver.yaml` adds the receiver's packages, the Tailscale repository and the services above. Its `openwaters-receiver.d/` directory holds the Tailscale apt source, the root expansion service (`customize.overlay/`), the late customize hook that installs the release bundle and holds packages (`hooks/late/`), and the cleanup hook that empties `/etc/resolv.conf` (`hooks/`).

rpi-image-gen's own documentation is in its repository, or run `./rpi-image-gen docs` in the clone.
