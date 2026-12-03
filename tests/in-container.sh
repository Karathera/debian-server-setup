#!/usr/bin/env bash
# tests/in-container.sh: runs tests/run.sh inside a throwaway Debian 13 container, as root and as an
# unprivileged user, so the root-only paths (apply, remove, lock, ownership) get tested without
# touching this machine. The container has no network and is deleted afterwards.
# Needs Docker and the debian:trixie image (docker pull debian:trixie).
set -euo pipefail

REPO=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
IMAGE=${IMAGE:-debian:trixie}

# The repo is mounted read-only and copied to a root-owned /opt, as the README's install steps do.
docker run --rm --network none -v "$REPO:/src:ro" "$IMAGE" bash -euc '
    cp -r /src /opt/debian-server-setup
    cd /opt/debian-server-setup
    printf "== as root (in the container) ==\n"
    ./tests/run.sh
    printf "\n== as nobody (in the container) ==\n"
    setpriv --reuid=nobody --regid=nogroup --clear-groups ./tests/run.sh
'
