# aiscast-receiver

The managed AIS receiver kit: a Raspberry Pi image that feeds [Open Waters AIS](https://openwaters.io/ais/) with no setup. Flash a card, plug in an SDR and power, give it Ethernet or tell it the Wi-Fi password from a phone, and the device creates its own station identity and starts feeding.

## Layout

- [rootfs/](rootfs/): files copied verbatim onto the image's root filesystem.
  - [openwaters-agent](rootfs/usr/local/sbin/openwaters-agent): the device software, run by a systemd timer. Each run makes sure the station key, the station token and the AIS-catcher container exist and match.
  - [agent.conf](rootfs/etc/openwaters/agent.conf): the aiscast URL and the pinned AIS-catcher image.
  - [openwaters-netwatch](rootfs/usr/local/sbin/openwaters-netwatch): starts the Wi-Fi setup access point when the device has no network.
  - [openwaters-status](rootfs/usr/local/sbin/openwaters-status): writes the status file the status page reads, once a minute.
  - [web-server](rootfs/usr/local/lib/openwaters/web-server) and [ui/](rootfs/usr/share/openwaters/ui/): the status page and the server for it on the local network.
  - [openwaters-start-over](rootfs/usr/local/sbin/openwaters-start-over): returns the device to Wi-Fi setup.
- [image/](image/): the rpi-image-gen configuration and build script for the golden image. [image/README.md](image/README.md) covers the build host.
- [test/](test/): the tests.
- [docs/flashing.md](docs/flashing.md): how to write the image to a card with Raspberry Pi Imager, for the people who receive a kit.

## How a device feeds

1. NetworkManager connection files, `*.nmconnection`, in the `openwaters` folder on the card's boot partition are installed for root only, loaded into NetworkManager and deleted from the card. A file NetworkManager refuses stays on the card and is tried again on the next run. This is how a device joins a Wi-Fi network it is told about ahead of time. Without one it needs Ethernet or [Wi-Fi setup](#wi-fi-setup).
2. A PEM Ed25519 private key at `openwaters/station.key` on the card's boot partition, if there is one, becomes the station key and is deleted from the card. Otherwise the device generates an Ed25519 key. The key lives at `/var/lib/openwaters/station.key`, readable by root only.
3. Once the clock has synced, the device signs a `POST /v1/keys` request to aiscast with that key and stores the station token it gets back. The station's ID is `ed25519:<public key>`.
4. The device pulls the AIS-catcher image named in `agent.conf`, pinned by digest, and runs it with a config that publishes NMEA to aiscast over `wssmqtt://` with the token as the MQTT password. AIS-catcher opens the first SDR it finds. Its web dashboard is on port 8100.

The agent runs again every two minutes. It replaces the AIS-catcher container when the image or its config changes, or when the container is neither running nor restarting, and it mints a new token when the stored one names another key.

A token that aiscast stops accepting, after its issuer key changes or the station is revoked, is not replaced: the agent checks that the token names its key, not that the server still takes it. Deleting `/var/lib/openwaters/station.token` makes the next run mint a new one.

## Wi-Fi setup

`openwaters-netwatch` watches NetworkManager. When the device has a Wi-Fi radio and has had no network for about three minutes, or about 45 seconds when no Wi-Fi network is saved, it runs [wifi-connect](https://github.com/balena-os/wifi-connect), which opens the access point `OpenWaters-<short ID>` with no password and a captive portal. The short ID is four characters from a hash of the station's public key. The portal shows the status page with a list of the networks in range; choosing one and giving its password makes the device join it. The list is made once, before the access point starts, and a hidden network cannot be joined this way. Only this page, reachable only on the access point, takes Wi-Fi settings. Anyone in range can use it: the access point has no password.

The access point closes when the device joins a network, or when a wired connection with a route out comes up, unless start over asked for it. It also closes after five minutes when nobody has opened the page, and after 30 minutes in any case, so the device can try its saved networks again; it comes back about a minute later if they still do not work. An outage at Open Waters never starts it: only having no network does.

wifi-connect deletes a network's saved connection before it tries a new password for it. The watcher keeps a copy of the saved Wi-Fi connections while the access point is up and puts back any whose network ends up with no saved connection, so a mistyped password does not lose one that worked.

## Status page

`http://openwaters.local` on the local network (`http://openwaters-2.local` for a second receiver on the same network) shows what the device is doing: its short ID and station, network and address, whether it reaches the internet and Open Waters, whether a radio receiver is working, how many messages AIS-catcher has heard, the Tailscale state and the image version. It links to the station on Open Waters and to AIS-catcher's dashboard. `openwaters-status` writes the readings to `/run/openwaters/ui/static/status.json` once a minute, after each agent run and when the network changes, and the same static page is served by wifi-connect on the setup access point.

The server runs as an unprivileged user and serves the page's files and one action, start over. It answers only requests addressed to an IP address or the device's own name, and accepts start over only with a header that a page on another site cannot send and, when the browser names the page the request came from, only from its own page. It passes the request on as a file that a root service picks up. Anyone on the local network can ask for it.

"Feeding Open Waters" on the page means AIS-catcher is running and Open Waters answers; the page does not know whether Open Waters accepts the station's token.

## Start over

Start over makes the device forget its saved Wi-Fi networks and open the setup access point. Wired connections and the Tailscale login stay. The station key stays too, so a box moved to a new network is still the same station. A connection file still on the card is installed again by the agent's next run.

```sh
sudo openwaters-start-over              # forget Wi-Fi
sudo openwaters-start-over --identity   # also become a new station
```

With `--identity`, or the checkbox on the status page, the station key, its token and the AIS-catcher container are removed as well, and the agent creates a new station. Start over stops a running agent first and holds the lock the agent runs under. The old station's history stays with the old station.

## Testing

```sh
AISCAST_SRC=~/code/aiscast test/e2e.sh
test/setup.sh
```

The test builds aiscast from that checkout and runs it locally with a throwaway issuer key. It runs the agent in a Debian Trixie container with a stub `docker`, then starts the pinned AIS-catcher image with a copy of the config the agent wrote, with a UDP input in place of a radio, and checks that the station shows up in aiscast's `/v1/stations`. It needs Go, Docker, `jq` and `shellcheck`-clean scripts:

```sh
shellcheck rootfs/usr/local/sbin/openwaters-* test/e2e.sh test/setup.sh test/stubs/* image/build.sh image/layer/openwaters-receiver.d/hooks/cleanup90-resolv-conf image/layer/openwaters-receiver.d/hooks/late/customize90-openwaters image/layer/openwaters-receiver.d/customize.overlay/usr/libexec/openwaters/expand-rootfs
```

`test/setup.sh` runs the status file, the status page's server, start over and one pass at a time of the setup watcher in the same container, with NetworkManager, Docker, systemd and wifi-connect replaced by stubs.

The tests run on macOS with Docker. They stub `nmcli`, so NetworkManager never reads a connection file. They do not cover wifi-connect and its access point, the page in a phone's captive portal browser, the systemd units, the agent's own `docker run` command, joining a Wi-Fi network, card files copied by the image build, an SDR, TLS to the production server, or the image booting on a Pi. Those are checked on hardware.

Comments explain why, not what, and docs describe the current state.
