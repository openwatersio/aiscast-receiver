# The device's OS, so the agent is tested against Trixie's openssl, curl and jq.
FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl jq openssl python3 && rm -rf /var/lib/apt/lists/*
