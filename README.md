# aiscast-receiver

The managed AIS receiver kit: a Raspberry Pi image that feeds [Open Waters AIS](https://openwaters.io/ais/) with no setup. Flash a card, plug in an SDR and power, and the device creates its own station identity and starts feeding.

## Layout

- [rootfs/](rootfs/): files copied verbatim onto the image's root filesystem.
  - [openwaters-agent](rootfs/usr/local/sbin/openwaters-agent): the device software, run by a systemd timer. Each run makes sure the station key, the station token and the AIS-catcher container exist and match.
  - [agent.conf](rootfs/etc/openwaters/agent.conf): the aiscast URL and the pinned AIS-catcher image.
- [image/](image/): the rpi-image-gen configuration and build script for the golden image. [image/README.md](image/README.md) covers the build host.
- [test/](test/): the end-to-end test.

## How a device feeds

1. A PEM Ed25519 private key at `openwaters/station.key` on the card's boot partition, if there is one, becomes the station key and is deleted from the card. Otherwise the device generates an Ed25519 key. The key lives at `/var/lib/openwaters/station.key`, readable by root only.
2. Once the clock has synced, the device signs a `POST /v1/keys` request to aiscast with that key and stores the station token it gets back. The station's ID is `ed25519:<public key>`.
3. The device pulls the AIS-catcher image named in `agent.conf`, pinned by digest, and runs it with a config that publishes NMEA to aiscast over `wssmqtt://` with the token as the MQTT password. AIS-catcher opens the first SDR it finds.

The agent runs again every two minutes and restarts AIS-catcher only when the image or its config changes.

## Testing

```sh
AISCAST_SRC=~/code/aiscast test/e2e.sh
```

The test builds aiscast from that checkout and runs it locally with a throwaway issuer key. It runs the agent in a Debian Trixie container with a stub `docker`, then starts the pinned AIS-catcher image with the config the agent wrote and a UDP input in place of a radio, and checks that the station shows up in aiscast's `/v1/stations`. It needs Go, Docker, `jq` and `shellcheck`-clean scripts:

```sh
shellcheck rootfs/usr/local/sbin/openwaters-agent test/e2e.sh test/stubs/*
```

The test does not cover an SDR, TLS to the production server, or the image booting on a Pi. Those are checked on hardware.

Comments explain why, not what, and docs describe the current state.
