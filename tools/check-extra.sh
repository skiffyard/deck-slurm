#!/usr/bin/env bash
# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
#
# The deck's own check: run the deck against real Slurm clusters
# (tools/slurm-gate.j) in throwaway single-node containers, through both
# backends: inside the container on the login node, and from here over ssh.
#
# Optional: it runs only with SLURM_GATE=1, a working Docker, and `ssh`,
# `ssh-keygen` and `ssh-keyscan` on PATH, and skips otherwise, so CI passes
# without it. The gate program runs on the local interpreter ($JENNIFER,
# default `jennifer`) and, for the local backend, on the same binary mounted
# into the container (it must be statically linked). Needs tools/vendor-deps.sh
# first. The clusters:
#
#   24.11 + slurmdbd  Debian trixie, MariaDB 10.11 in a second container (the
#                     packaged MariaDB 11.8 fails slurmdbd's start-up check)
#   24.11, no accounting
#   22.05 + slurmdbd  Debian bookworm, only with SLURM_GATE_PRIVILEGED=1: its
#                     slurmd needs a writable cgroup tree (--privileged)
#
# SLURM_GATE_SLOW=1 adds a job that runs into its time limit (about 90 s per
# cluster).
#
# Usage: SLURM_GATE=1 tools/check-extra.sh
set -euo pipefail
cd "$(dirname "$0")/.."

JENNIFER="${JENNIFER:-jennifer}"
slow="no"
[[ "${SLURM_GATE_SLOW:-}" == 1 ]] && slow="yes"

if [[ "${SLURM_GATE:-}" != 1 ]]; then
    echo "slurm gate: skipped (set SLURM_GATE=1 to run it against Slurm containers)"
    exit 0
fi
if ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
    echo "slurm gate: skipped (no working docker)"
    exit 0
fi
for p in ssh ssh-keygen ssh-keyscan; do
    if ! command -v "$p" >/dev/null 2>&1; then
        echo "slurm gate: skipped (no $p on PATH)"
        exit 0
    fi
done
[[ -f vendor/deckyard/ssh/ssh.j ]] || { echo "slurm gate: run tools/vendor-deps.sh first" >&2; exit 1; }
binary="$(command -v "$JENNIFER")"

work="$(mktemp -d)"
tag="$$"
net="jennifer-slurm-gate-$tag"
cleanup() {
    docker rm -f "slurm-gate-db-$tag" "slurm-gate-a-$tag" "slurm-gate-n-$tag" "slurm-gate-o-$tag" \
        >/dev/null 2>&1 || true
    docker network rm "$net" >/dev/null 2>&1 || true
    rm -rf "$work"
}
trap cleanup EXIT

docker build -q -t jennifer-deck-slurm:trixie tools/gate >/dev/null
ssh-keygen -q -t ed25519 -N '' -C gate -f "$work/key"
mkdir "$work/keys"
cp "$work/key.pub" "$work/keys/authorized_keys"
chmod 755 "$work/keys"
chmod 644 "$work/keys/authorized_keys"
docker network create "$net" >/dev/null

# run NAME ACCOUNTING VERSION IMAGE [docker run options...]
run_cluster() {
    local name="$1" accounting="$2" version="$3" image="$4"
    shift 4
    docker run -d --name "$name" --hostname slurm --network "$net" -p 127.0.0.1::22 \
        -e ACCOUNTING="$accounting" -v "$work/keys:/keys:ro" -v "$PWD:/deck:ro" \
        -v "$binary:/usr/local/bin/jennifer:ro" "$@" "$image" >/dev/null
    for _ in $(seq 1 240); do
        if docker logs "$name" 2>&1 | grep -q '^READY$'; then
            break
        fi
        if [[ "$(docker inspect -f '{{.State.Running}}' "$name")" != true ]]; then
            docker logs "$name" 2>&1 | tail -20 >&2
            echo "slurm gate: $name did not start" >&2
            return 1
        fi
        sleep 0.5
    done
    local port
    port="$(docker port "$name" 22/tcp | head -1 | sed 's/.*://')"
    ssh-keyscan -p "$port" 127.0.0.1 2>/dev/null > "$work/known_hosts"
    cat > "$work/config" <<CONF
Host *
    IdentityFile $work/key
    IdentitiesOnly yes
    IdentityAgent none
    UserKnownHostsFile $work/known_hosts
    GlobalKnownHostsFile /dev/null
    ConnectTimeout 10
CONF
    echo "--- $name: $(docker exec "$name" sbatch --version), accounting $accounting"
    docker exec "$name" su ada -c \
        "cd /tmp && jennifer run /deck/tools/slurm-gate.j local $version $accounting $slow"
    "$JENNIFER" run tools/slurm-gate.j ssh "$version" "$accounting" "$slow" "$port" "$work/config"
}

echo "slurm gate: $("$JENNIFER" version), $(ssh -V 2>&1)"
docker run -d --name "slurm-gate-db-$tag" --network "$net" --network-alias db \
    -e MARIADB_ROOT_PASSWORD=gate -e MARIADB_USER=slurm -e MARIADB_PASSWORD=slurm \
    -e MARIADB_DATABASE=slurm_acct_db mariadb:10.11 >/dev/null
run_cluster "slurm-gate-a-$tag" yes 24.11 jennifer-deck-slurm:trixie -e DB_HOST=db
docker rm -f "slurm-gate-a-$tag" >/dev/null
run_cluster "slurm-gate-n-$tag" no 24.11 jennifer-deck-slurm:trixie
docker rm -f "slurm-gate-n-$tag" >/dev/null
if [[ "${SLURM_GATE_PRIVILEGED:-}" == 1 ]]; then
    docker build -q --build-arg BASE=debian:bookworm -t jennifer-deck-slurm:bookworm tools/gate >/dev/null
    run_cluster "slurm-gate-o-$tag" yes 22.05 jennifer-deck-slurm:bookworm --privileged --cgroupns=private
else
    echo "--- Slurm 22.05: skipped (set SLURM_GATE_PRIVILEGED=1; its slurmd needs --privileged)"
fi
echo "slurm gate: passed"
