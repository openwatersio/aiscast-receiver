# aiscast-receiver

The managed AIS receiver kit: a Raspberry Pi image that feeds [Open Waters AIS](https://openwaters.io/ais/) with no setup. Flash a card, plug in an SDR and power, give it Ethernet or tell it the Wi-Fi password from a phone, and the device creates its own station identity and starts feeding.

## Layout

- [rootfs/](rootfs/): the files Open Waters manages on a device, laid out as they sit on its root filesystem.
  - [openwaters-agent](rootfs/usr/local/sbin/openwaters-agent): run by a systemd timer. Each run makes sure the station key, the station token and the AIS-catcher container exist and match, and applies the settings.
  - [agent.conf](rootfs/etc/openwaters/agent.conf): the aiscast URL, the pinned AIS-catcher image and where releases are published.
  - [openwaters-settings](rootfs/usr/local/sbin/openwaters-settings): keeps the settings file.
  - [openwaters-update](rootfs/usr/local/sbin/openwaters-update): installs the latest release and undoes one that does not come up.
  - [openwaters-netwatch](rootfs/usr/local/sbin/openwaters-netwatch): starts the Wi-Fi setup access point when the device has no network.
  - [openwaters-status](rootfs/usr/local/sbin/openwaters-status): writes the status file the status page reads, once a minute.
  - [web-server](rootfs/usr/local/lib/openwaters/web-server) and [ui/](rootfs/usr/share/openwaters/ui/): the status and settings pages and the server for them on the local network.
  - [openwaters-wifi](rootfs/usr/local/sbin/openwaters-wifi): saves and joins a Wi-Fi network the settings page asks for.
  - [openwaters-networks](rootfs/usr/local/sbin/openwaters-networks): writes the list of Wi-Fi networks in range that the pages show.
  - [openwaters-reset](rootfs/usr/local/sbin/openwaters-reset): resets the device to Wi-Fi setup as a new station.
- [release/](release/): what turns `rootfs/` into a release. [apply.sh](release/apply.sh) installs one, [verify](release/verify) checks a device under it, and [build.sh](release/build.sh) builds the bundle.
- [bin/new-station](bin/new-station): makes a station key before its receiver exists.
- [image/](image/): the rpi-image-gen configuration and build script for the SD card image. [image/README.md](image/README.md) covers the build host.
- [test/](test/): the tests.
- [docs/flashing.md](docs/flashing.md): how to write the image to a card with Raspberry Pi Imager, for the people who receive a kit.

## How a device feeds

1. NetworkManager connection files, `*.nmconnection`, in the `openwaters` folder on the card's boot partition are installed for root only, loaded into NetworkManager and deleted from the card. A file NetworkManager refuses stays on the card and is tried again on the next run. This is how a device joins a Wi-Fi network it is told about ahead of time. Without one it needs Ethernet or [Wi-Fi setup](#wi-fi-setup).
2. A PEM Ed25519 private key at `openwaters/station.key` on the card's boot partition, if there is one, becomes the station key and is deleted from the card. Otherwise the device generates an Ed25519 key. The key lives at `/var/lib/openwaters/station.key`, readable by root only.
3. Once the clock has synced, the device signs a `POST /v1/keys` request to aiscast with that key and stores the station token it gets back. The station's ID is `ed25519:<public key>`.
4. The device pulls the AIS-catcher image named in `agent.conf`, pinned by digest, and runs it with a config that publishes NMEA to aiscast over `wssmqtt://` with the token as the MQTT password. AIS-catcher opens the first SDR it finds. A dAISy, which it cannot find by itself, is matched by its USB ID and set up as a serial input. Its web dashboard is on port 8100.

The agent runs again every two minutes. It replaces the AIS-catcher container when the image or its config changes, or when the container is neither running nor restarting, and it mints a new token when the stored one names another key.

A token that aiscast stops accepting, after its issuer key changes or the station is revoked, is not replaced: the agent checks that the token names its key, not that the server still takes it. Deleting `/var/lib/openwaters/station.token` makes the next run mint a new one.

## Wi-Fi setup

`openwaters-netwatch` watches NetworkManager. When the device has a Wi-Fi radio and has had no network for about three minutes, or about 45 seconds when no Wi-Fi network is saved, it runs [wifi-connect](https://github.com/balena-os/wifi-connect), which opens the access point `OpenWaters-<short ID>` with no password and a captive portal. The short ID is four characters from a hash of the station's public key. The portal shows the status page with a list of the networks in range; choosing one and giving its password makes the device join it. The page shows only Wi-Fi setup while the access point is up. Its list of networks refreshes from a scan the watcher repeats, and falls back to the list wifi-connect made before the access point started when the radio cannot scan as an access point. A hidden network cannot be joined this way. The page also asks for the country, which goes to a second server on port 8080, because wifi-connect takes only a network and its password. That server answers only clients on the access point. The country is saved as the `wifi_country` setting and set on the radio at once. The page asks wifi-connect to join when the published settings show the country, or after ten seconds. Anyone in range can use the page: the access point has no password.

The access point closes when the device joins a network, or when a wired connection with a route out comes up, unless a reset asked for it. It also closes after five minutes when nobody has opened the page, and after 30 minutes in any case, so the device can try its saved networks again; it comes back about a minute later if they still do not work. An outage at Open Waters never starts it: only having no network does.

wifi-connect deletes a network's saved connection before it tries a new password for it. The watcher keeps a copy of the saved Wi-Fi connections while the access point is up and puts back any whose network ends up with no saved connection, so a mistyped password does not lose one that worked.

## Status page

`http://openwaters.local` on the local network (`http://openwaters-2.local` for a second receiver on the same network) shows what the device is doing: its short ID and station, network and address, whether it reaches the internet and Open Waters, whether a radio receiver is working, how many messages AIS-catcher has heard and the version it runs. It links to the station on Open Waters, to AIS-catcher's dashboard and to the settings page, which also holds Wi-Fi, the [code Open Waters needs](#remote-support) to reach the device, and reset. `openwaters-status` writes the readings to `/run/openwaters/ui/static/status.json` once a minute, after each agent run and when the network changes, and the same static page is served by wifi-connect on the setup access point.

The server runs as an unprivileged user and serves the pages' files and four actions: saving settings, saving the Wi-Fi country, saving a Wi-Fi network and reset. It answers only requests addressed to an IP address or the device's own name, and accepts an action only with a header that a page on another site cannot send and, when the browser names the page the request came from, only from its own page. It passes each request on as a file that a root service picks up. Anyone on the local network can ask for any of them.

"Feeding Open Waters" on the page means AIS-catcher is running and Open Waters answers; the page does not know whether Open Waters accepts the station's token.

## Settings

The station's settings are one file on the device, `/var/lib/openwaters/settings.json`, readable by root only. A device with none feeds under its station ID with whatever receiver AIS-catcher finds. The agent applies the file on its next run:

- `name`: the station's name, sent to aiscast once in a signed token request. A name aiscast refuses is shown on the settings page with the reason and tried again only when the name changes.
- `wifi_country`: two letters, set with `raspi-config`, which also stores it for the next boot. Until it is set, the radio uses the channels and power allowed everywhere.
- `receiver`: `gain` (`"auto"` or 0 to 50 dB), `ppm` (frequency correction) and `bias_tee`, for an RTL-SDR. `config` takes AIS-catcher's own receiver settings instead, either the keys of one receiver, such as `{"input": "serialport", "serialport": {"port": "/dev/ttyACM0", "baudrate": 38400}}`, or a list for its `receiver` section. It replaces the three fields and the dAISy detection.
- `outputs`: up to eight more places to send the data, each `{"type": "udp" | "tcp", "host": "…", "port": 1234}`. They are added beside the Open Waters feed and cannot replace it.

There are three ways to change the file, and all go through `openwaters-settings`, which keeps the known settings with values of the right kind and drops everything else:

- The settings page at `http://openwaters.local/settings`. It is open to the local network, like the status page: anyone on the host's network can change the settings. Everything in the settings can be read by anyone on that network or on the setup access point, so put no password in a receiver configuration.
- A `settings.json` in the `openwaters` folder on the card's boot partition, which the agent installs and removes from the card. This is how a kit is named and given its Wi-Fi country before it ships.
- `sudo openwaters-settings --install FILE` at a shell.

After a change to the receiver settings or the outputs, the agent watches whether AIS-catcher stays up for a minute with its web server answering. If it has not by the third run after the change, and the receiver was working before the change, the device goes back to the settings that worked and the settings page says so. It tries the change again only when the settings change, and a release that pins another AIS-catcher image runs it with the settings that worked. If the receiver was not working before the change, the change stays, because the new settings may be what the receiver needs.

To know a station's ID before its receiver exists, run `bin/new-station`. It writes `station.key` and prints the station ID. Put `station.key` in the `openwaters` folder on the card's boot partition.

## Remote support

A device runs Tailscale and is not joined to any tailnet when it ships. The image holds no Tailscale key, SSH key or password. While it has not joined, Tailscale gives the device a login link, and the settings page shows the code that link ends in, without the link.

To reach a device:

1. Ask the host for the code under "Remote support" at the bottom of the settings page.
2. Open `https://login.tailscale.com/a/<code>` signed in as an admin of the Open Waters tailnet. The device joins as `openwaters-<short ID>`, and within two minutes the agent turns on Tailscale SSH and Tailscale's own updates.
3. In the Tailscale admin console, give the machine the tag `tag:receiver` and turn off its key expiry. Tagging a machine that has already joined does not turn expiry off.

The tailnet's policy lets admins use Tailscale SSH to `tag:receiver`.

The settings page is open to the local network, so anyone there can read the code and join the device to a tailnet of their own. That gives them nothing: Tailscale SSH is off until the agent finds the device in the tailnet named by `TAILNET` in `agent.conf`, and the agent logs the device out of any other tailnet on its next run. The one exception is a device that was joined when a release went on trial: it only turns SSH off until the release is confirmed or undone, because a release with a wrong tailnet name must not cost the device its login. The check compares the tailnet's name as Tailscale reports it.

## Updates

- Debian packages get security updates from unattended-upgrades. The kernel, firmware and bootloader packages are held.
- Tailscale updates itself once the device has joined a tailnet.
- Everything in this repository, and the AIS-catcher image pinned in `agent.conf`, comes in a release.

A release is built the way the [aiscast server is deployed](https://github.com/openwatersio/aiscast/tree/main/server/deploy): `rootfs/` mirrors the files on the device, and [apply.sh](release/apply.sh) converges a device to it. It installs any Debian package in [release/packages](release/packages) the device lacks, copies `rootfs/` into place, enables the units in [release/units](release/units), removes units of ours the release does not hold, and restarts what runs. The image build runs the same script on the root filesystem it is making. The server has its bundle pushed to it over SSH. A receiver pulls its own.

`openwaters-update` runs five minutes after boot and once a day:

1. It reads `version` from the latest release on GitHub and stops unless that is later than the version the device runs. A version starts with the time of its commit to the second and the number of commits that lead to it, as in `20260107093000.412-abc1234`, so a card flashed from a newer image keeps its own files and two commits made in the same second still have an order.
2. It downloads `openwaters-receiver.tar.gz`, checks it against the release's `.sha256` file, and unpacks it beside the release it runs.
3. It waits for the agent to finish, then runs the bundle's `apply.sh`. If a package cannot be installed, nothing else has changed, and the release is tried again the next day.
4. It runs the bundle's [verify](release/verify) every 30 seconds. A release judges itself: `verify` says whether the device is healthy under it. It checks that the units are enabled and none has failed, that the agent has finished a run, that a receiver which was working before the release is working on the image the release pins, and that the status and settings pages answer. It also checks that a device which was joined for remote support still is. It asks only the device, so an outage does not fail it, and it says "not yet" while the agent is pulling an image or waiting for aiscast. The updater adds one check of its own: the device must still find a release at the address the new `agent.conf` gives, so a release with a wrong address is undone and not left as the last one a device installs.
5. When `verify` passes, the release is confirmed and kept as the one to go back to. When it has failed twenty times, the updater runs the `apply.sh` of the last confirmed release, which puts that release's files and units back, and never installs the failed one again. A device that loses power partway picks up where it stopped after it boots: it finishes the install, the check, or going back. A release that cannot be judged, such as one whose image cannot be pulled, stays on trial until a later release replaces it.

A release replaces everything on the device but the updater and its units. Those go in once the release is confirmed and its updater has shown it can still find a release, so the code that undoes a release is never code that release brought.

Going back puts every file of the earlier release in place and removes units the failed one added. Other files the failed release added stay, and so does a package it installed.

To publish a release, run the [Release workflow](.github/workflows/release.yml) from `main`, with the "Run workflow" button on the repository's Actions page or with `gh workflow run release.yml`. It builds the bundle and the SD card image from the head of `main`, and [release/publish](release/publish) makes the GitHub release. The release's tag and title are the version, and it holds `version`, `openwaters-receiver.tar.gz` and its `.sha256`, and `openwaters-receiver-<version>.img.xz` and its `.sha256`.

The release is a draft, which no device can see, until GitHub holds every file. After the upload, `release/publish` compares the SHA-256 GitHub records for each file with the file that was built, and only then publishes. A run that fails removes its draft, so the release before it stays the latest, and the workflow can be run again. Nothing is published when [release/check-order](release/check-order) finds the version is not later than one already published, because no device on that release would install it. Such a release has to be made from a later commit. Pre-releases are not counted, because a device never follows one, so making a pre-release a full release later is not checked. A release made by hand on GitHub is not built or checked by anything. Published, it is the latest release and has no `version`, so no device finds a release, and `release/check-order` refuses every later release until it is deleted or made a draft.

Every device follows the latest release, so install the bundle on a test device first:

```sh
release/build.sh /tmp/release
scp -r /tmp/release/bundle pi@openwaters.local:bundle
ssh pi@openwaters.local sudo bash bundle/apply.sh
```

That needs a shell with `sudo`, which a `-dev` image or remote support gives. A device that has no updater gets the bundle's, and keeps the bundle as the release to go back to.

The checksum guards against a damaged download. What a device trusts is GitHub over TLS and whoever can publish a release in this repository.

## Wi-Fi from the settings page

The settings page shows the network the device is on and the networks in range, and takes another network's name and password. `openwaters-wifi` saves it as a NetworkManager connection. When the network is in range, the device joins it; if that fails, the new connection is removed and the device goes back to the network it was on, and the page says so. When the network is not in range, it stays saved and the device joins it when it is, which is how a receiver is prepared for a move. A connection saved before for the same network is replaced, and the other saved networks stay. A network that hides its name is found only while it is in range. The device keeps at most twelve saved networks. Networks that need a username are set up on the setup access point.

The Wi-Fi country sits in the same section and is saved by itself when chosen.

The password travels from the browser to the device over the local network without encryption, as it does on the setup access point.

## Reset

Reset, at the bottom of the settings page, makes the device forget its saved Wi-Fi networks, become a new station and open the setup access point. The station key, its token, the station's name and the AIS-catcher container are removed and a new key is made at once, before Wi-Fi is forgotten, so the page that asked can show the setup network's new name: it changes with the short ID. Wired connections, the other settings and remote support stay. The old station's history and name stay with the old station. A connection file still on the card is installed again by the agent's next run.

```sh
sudo openwaters-reset --identity   # what the page asks for
sudo openwaters-reset              # forget Wi-Fi and keep the station
```

It stops a running agent first and holds the lock the agent runs under.

## Testing

```sh
AISCAST_SRC=~/code/aiscast test/e2e.sh
AISCAST_SRC=~/code/aiscast test/settings.sh
test/setup.sh
test/wifi.sh
test/update.sh
```

`test/e2e.sh` builds aiscast from that checkout and runs it locally with a throwaway issuer key. It runs the agent in a Debian Trixie container with a stub `docker`, then starts the pinned AIS-catcher image with a copy of the config the agent wrote, with a UDP input in place of a radio, and checks that the station shows up in aiscast's `/v1/stations`.

`test/settings.sh` runs the agent against the same local aiscast and covers the settings file from the card and the settings page, the station name, the Wi-Fi country, receiver settings and outputs in AIS-catcher's config, going back from settings that do not come up, the Tailscale login and a reset.

`test/setup.sh` runs the status file, the pages' server, reset and one pass at a time of the setup watcher in the same container, with NetworkManager, Docker, systemd and wifi-connect replaced by stubs.

`test/wifi.sh` runs `openwaters-wifi`, `openwaters-networks` and the country request from the setup page in the same container: a network in range, a wrong password, a network out of range or hidden, the limit on saved networks, and the list of networks from NetworkManager and from the radio.

`test/update.sh` builds releases with `release/build.sh`, serves them from the machine running the test, and runs the updater in a container whose own root filesystem stands in for the device, with stubs for systemd, apt and Docker. It covers installing and confirming a release, undoing one whose check fails or under which a working receiver stops, a wrong checksum, a release that cannot be judged yet, packages, an older release, an updater that cannot find a release, the check that refuses to publish a release that is not later than the ones before it, and publishing a release, with `gh` stood in for.

The tests need Go, Docker, `jq` and `shellcheck`-clean scripts:

```sh
shellcheck rootfs/usr/local/sbin/openwaters-* release/*.sh release/verify release/check-order release/publish bin/new-station test/*.sh test/stubs/* image/build.sh image/layer/openwaters-receiver.d/hooks/cleanup90-resolv-conf image/layer/openwaters-receiver.d/hooks/late/customize90-openwaters image/layer/openwaters-receiver.d/customize.overlay/usr/libexec/openwaters/expand-rootfs
```

The tests run on macOS with Docker. They stub `nmcli`, so NetworkManager never reads a connection file. They do not cover wifi-connect and its access point, the pages in a phone's browser, the systemd units, the agent's own `docker run` command, joining a Wi-Fi network, card files copied by the image build, an SDR, TLS to the production server, the real Tailscale client, `raspi-config`, AIS-catcher's behavior under changed receiver settings, `apt` installing a package, a release downloaded from GitHub, or the image booting on a Pi. Those are checked on hardware.

Comments explain why, not what, and docs describe the current state.

## License

[AGPL-3.0](LICENSE).
