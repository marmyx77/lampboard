#!/bin/bash
#
# Two fake Linux machines with `lampd`, for the app's UI tests against it
# (LampDNodeUITests): the node of Scripts/test-lampd.sh, published where the
# test Mac's simulators can reach it.
#
#   live   lampd's service running, a session that changes every few seconds,
#          and what the actions need (fixture.py actions): run `up` again before
#          a second run, since a Move ends a conversation's editor for good
#   files  lampd installed and its service stopped: `lampd v1-stdio` reads the
#          files itself and says `mode: files`
#
# On both, the phone's keys were authorised the way the owner of a machine does
# it (gesture 17): `lampd devices add --read … --action …`. The keys and the host
# key are made for the run, in a cache folder, and thrown away by `down`.
#
# Nothing of this machine is touched: each node is a container with its own
# home, its own tmux and its own sshd; only their ssh ports are published, on
# this machine's tailnet address (or LAMPBOARD_LAMPD_NODE_BIND), never on
# 0.0.0.0, and the real port 22 and 2222 are not used.
#
# USAGE
#   Apps/iOS/Scripts/lampd-node.sh up       build lampd, start both nodes, print the env
#                                           (LAMPBOARD_LAMPD_NODE_POCKET=1: with the project
#                                           pages' runs, caps and waiting work, fixture.py pocket)
#   Apps/iOS/Scripts/lampd-node.sh env      the variables build.sh passes to the UI tests
#   Apps/iOS/Scripts/lampd-node.sh status   the nodes, their lampd and their devices
#   Apps/iOS/Scripts/lampd-node.sh control  the Inbox's tests' own line to the live node (InboxNodeUITests):
#                                           runs in front; its address goes in LAMPBOARD_INBOX_CONTROL
#   Apps/iOS/Scripts/lampd-node.sh down     stop and remove both, forget the keys
#
# Then, from the repository root:
#   eval "$(Apps/iOS/Scripts/lampd-node.sh env)" && Apps/iOS/Scripts/build.sh --lampd-node-only
#
# EXIT CODES: 0 done, 1 failed, 3 no container engine here.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CACHE="${LAMPBOARD_LAMPD_NODE_CACHE:-$HOME/.cache/lampboard/lampd-ui-node}"
NODE_BASE="ubuntu:24.04@sha256:534baea6a22c03a63003dbc8dbe78fe34bc0d7e595d9a9dc9834884ff530eb55"
LIVE_PORT="${LAMPBOARD_LAMPD_NODE_LIVE_PORT:-42224}"
FILES_PORT="${LAMPBOARD_LAMPD_NODE_FILES_PORT:-42225}"
# Another pair beside these (another worktree's run): LAMPBOARD_LAMPD_NODE_PREFIX,
# with its own ports and LAMPBOARD_LAMPD_NODE_CACHE.
PREFIX="${LAMPBOARD_LAMPD_NODE_PREFIX:-lampboard-lampd-ui}"
case "$PREFIX" in lampboard-lampd-*) ;; *) echo "lampd-node: the prefix must start with lampboard-lampd-" >&2; exit 2 ;; esac
case "$PREFIX" in *[!a-z0-9-]*) echo "lampd-node: bad prefix $PREFIX" >&2; exit 2 ;; esac

failed() { echo "lampd-node: $1" >&2; exit 1; }
command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1 || { echo "lampd-node: no container engine here"; exit 3; }

for port in "$LIVE_PORT" "$FILES_PORT"; do
    case "$port" in 22|2222|31000|31001) failed "port $port is a real one: refused" ;; *[!0-9]*) failed "bad port $port" ;; esac
done

bind_address() {
    local bind="${LAMPBOARD_LAMPD_NODE_BIND:-}"
    [ -n "$bind" ] || bind="$(tailscale ip -4 2>/dev/null | head -1)"
    case "$bind" in ''|0.0.0.0|*[!0-9.]*) failed "no address to publish on (set LAMPBOARD_LAMPD_NODE_BIND)" ;; esac
    printf '%s' "$bind"
}

# A P-256 key: the raw private scalar in base64 (what the app takes) and the
# OpenSSH public line (what lampd devices add takes).
make_key() { # name
    openssl ecparam -name prime256v1 -genkey -noout -outform DER 2>/dev/null > "$CACHE/keys/$1.der" \
        || failed "the key $1 could not be made"
    # The same key for OpenSSH's own client, to look at a node by hand.
    openssl ec -inform DER -outform PEM -in "$CACHE/keys/$1.der" -out "$CACHE/keys/$1.pem" 2>/dev/null && chmod 600 "$CACHE/keys/$1.pem"
    python3 -c '
import base64, struct, sys
der = sys.stdin.buffer.read()
priv = der[der.index(b"\x04\x20") + 2:][:32]
point = der[der.index(b"\x03\x42\x00\x04") + 3:][:65]
assert len(priv) == 32 and len(point) == 65 and point[0] == 4
def s(b): return struct.pack(">I", len(b)) + b
blob = s(b"ecdsa-sha2-nistp256") + s(b"nistp256") + s(point)
print(base64.b64encode(priv).decode())
print("ecdsa-sha2-nistp256 " + base64.b64encode(blob).decode())
' < "$CACHE/keys/$1.der" > "$CACHE/keys/$1.both" || failed "the key $1 could not be made"
    sed -n 1p "$CACHE/keys/$1.both" > "$CACHE/keys/$1.raw"
    sed -n 2p "$CACHE/keys/$1.both" > "$CACHE/keys/$1.pub"
}

start_node() { # role port
    local role="$1" port="$2" bind
    bind="$(bind_address)"
    # The notifications' check (push-e2e.sh) names a relay of its own; without
    # one, lampd sends nothing, rather than to the public relay.
    docker run -d --init --rm --name "$PREFIX-$role" -p "$bind:$port:2222" -e RELAY="${LAMPBOARD_LAMPD_NODE_RELAY:-}" \
        -v "$CACHE/bin/lampd:/opt/lampd/lampd:ro" -v "$ROOT/Tests/NodeFixture:/opt/fixture-src:ro" \
        -v "$CACHE/keys:/keys:ro" "$IMAGE" bash -c '
            set -e
            useradd -m -s /bin/bash dev
            usermod -p "*" dev
            install -d -m 700 -o dev -g dev /home/dev/.ssh /home/dev/.lampd-fixture
            install -d -o dev -g dev /home/dev/.local/lib/lampd/0.1.0 /home/dev/.local/bin /home/dev/.config/lampd
            install -m 755 -o dev -g dev /opt/lampd/lampd /home/dev/.local/lib/lampd/0.1.0/lampd
            ln -s /home/dev/.local/lib/lampd/0.1.0/lampd /home/dev/.local/bin/lampd
            if [ -n "${RELAY:-}" ]; then
                echo "{\"name\": \"fake-node\", \"relay\": \"$RELAY\", \"registro\": true}" > /home/dev/.config/lampd/config.json
            else
                echo "{\"name\": \"fake-node\", \"notifications\": false, \"registro\": true}" > /home/dev/.config/lampd/config.json
            fi
            chown -R dev:dev /home/dev
            mkdir -p /opt/fixture && cp -r /opt/fixture-src/. /opt/fixture/
            # No systemd in a container: a systemd-run that starts the unit as a process
            # of its own session and a systemctl that looks at it and stops it, so that a
            # run of a role goes, is stopped and ends as on a machine (mock 8).
            cp /opt/fixture/systemctl /usr/bin/systemctl && chmod 755 /usr/bin/systemctl
            cp /opt/fixture/systemd-run /usr/bin/systemd-run && chmod 755 /usr/bin/systemd-run
            rm -f /etc/ssh/ssh_host_*
            install -m 600 /keys/host /etc/ssh/ssh_host_ed25519_key
            install -m 644 /keys/host.pub /etc/ssh/ssh_host_ed25519_key.pub
            mkdir -p /run/sshd
            printf "Port 2222\nHostKey /etc/ssh/ssh_host_ed25519_key\nSubsystem sftp /usr/lib/openssh/sftp-server\nPasswordAuthentication no\nKbdInteractiveAuthentication no\nPubkeyAuthentication yes\nPermitRootLogin no\nUsePAM no\nAllowUsers dev\nClientAliveInterval 15\nClientAliveCountMax 3\n" > /etc/ssh/sshd_config
            exec /usr/sbin/sshd -D -e
        ' > /dev/null || failed "the $role node did not start"
    for _ in $(seq 1 100); do
        docker exec "$PREFIX-$role" bash -c 'exec 3<>/dev/tcp/127.0.0.1/2222' 2>/dev/null && return 0
        sleep 0.2
    done
    failed "the $role node never listened"
}

as_dev() { # role command
    docker exec -u dev -e HOME=/home/dev -e PATH=/home/dev/.local/bin:/usr/local/bin:/usr/bin:/bin -w /home/dev \
        "$PREFIX-$1" bash -c "$2"
}

print_env() {
    [ -f "$CACHE/keys/read.raw" ] || failed "the nodes are not up"
    cat <<EOF
export LAMPBOARD_LAMPD_NODE_HOST='$(bind_address)'
export LAMPBOARD_LAMPD_NODE_LIVE_PORT='$LIVE_PORT'
export LAMPBOARD_LAMPD_NODE_FILES_PORT='$FILES_PORT'
export LAMPBOARD_LAMPD_NODE_USER='dev'
export LAMPBOARD_LAMPD_NODE_READ_KEY='$(cat "$CACHE/keys/read.raw")'
export LAMPBOARD_LAMPD_NODE_ACTION_KEY='$(cat "$CACHE/keys/action.raw")'
export LAMPBOARD_LAMPD_NODE_FINGERPRINT='$(ssh-keygen -lf "$CACHE/keys/host.pub" | awk '{print $2}')'
EOF
}

down() {
    docker rm -f "$PREFIX-live" "$PREFIX-files" >/dev/null 2>&1
    rm -rf "$CACHE/keys"
}

case "${1:-}" in
    up)
        down
        mkdir -p "$CACHE/bin" "$CACHE/keys"
        echo "▸ lampd, static" >&2
        "$ROOT/Scripts/lampd-build.sh" --out "$CACHE/bin" > "$CACHE/lampd-build.log" 2>&1 \
            || failed "lampd does not build (see $CACHE/lampd-build.log)"
        IMAGE="lampboard-nodelink-tmux:$(printf '%s' "$NODE_BASE openssh-server python3 procps tmux curl ca-certificates" | shasum | cut -c1-12)"
        if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
            echo "▸ the node's image" >&2
            docker build -q -t "$IMAGE" - > "$CACHE/image.log" 2>&1 <<EOF || failed "the node's image could not be made"
FROM $NODE_BASE
RUN apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
        openssh-server python3 procps tmux curl ca-certificates && rm -rf /var/lib/apt/lists/*
EOF
        fi
        make_key read
        make_key action
        ssh-keygen -q -t ed25519 -N "" -C fake-node -f "$CACHE/keys/host" || failed "no host key"
        chmod 644 "$CACHE/keys/host"   # read inside the container, installed there 0600
        for role in live files; do
            port="$LIVE_PORT"; [ "$role" = files ] && port="$FILES_PORT"
            echo "▸ the $role node, on $(bind_address):$port" >&2
            start_node "$role" "$port"
            as_dev "$role" "lampd devices add --id ui-phone --name 'UI phone' --read '$(cat "$CACHE/keys/read.pub")' --action '$(cat "$CACHE/keys/action.pub")'" >&2 \
                || failed "lampd devices add failed on the $role node"
            as_dev "$role" "python3 /opt/fixture/fixture.py frame 0 > /dev/null" || failed "the fixture did not play on the $role node"
        done
        # What the actions need (W3c): the sessions' folders, a project with files,
        # a fake `claude`, a message box, a conversation in VS Code for each device.
        as_dev live "python3 /opt/fixture/fixture.py actions" >&2 || failed "the actions' fixture did not play"
        # A team and its goal in the api project, for the project pages (mock 8).
        as_dev live "python3 /opt/fixture/fixture.py team" >&2 || failed "the team's fixture did not play"
        # The project pages against runs that really go (PocketNodeUITests): asked
        # for by LAMPBOARD_LAMPD_NODE_POCKET=1, since lampd then runs directors here.
        [ "${LAMPBOARD_LAMPD_NODE_POCKET:-}" = 1 ] && { as_dev live "python3 /opt/fixture/fixture.py pocket" >&2 || failed "the pocket fixture did not play"; }
        as_dev live "setsid nohup lampd serve >> /tmp/lampd.log 2>&1 < /dev/null &"
        for _ in $(seq 1 100); do as_dev live "lampd status > /dev/null 2>&1" && break; sleep 0.2; done
        as_dev live "lampd status" >&2 || failed "lampd never answered on the live node"
        [ "${LAMPBOARD_LAMPD_NODE_POCKET:-}" = 1 ] && { as_dev live "python3 /opt/fixture/fixture.py pocket-runs" >&2 || failed "the pocket runs did not go"; }
        # lampd ends a run after an hour: the runs going on are given again until the person ends them.
        [ "${LAMPBOARD_LAMPD_NODE_POCKET:-}" = 1 ] && as_dev live "setsid nohup python3 /opt/fixture/fixture.py pocket-keep >> /tmp/pocket-keep.log 2>&1 < /dev/null &"
        # The first session goes between working and idle every six seconds:
        # lampd sees it at its next look and the phone hears it as an event.
        as_dev live "setsid nohup bash -c 'while sleep 6; do python3 /opt/fixture/fixture.py flip > /dev/null; done' > /dev/null 2>&1 < /dev/null &"
        print_env
        ;;
    env) print_env ;;
    control)
        [ -f "$CACHE/keys/read.raw" ] || failed "the nodes are not up"
        exec python3 "$HERE/Scripts/inbox-control.py" "$(bind_address)" "${LAMPBOARD_INBOX_CONTROL_PORT:-42226}" "$PREFIX-live" "$CACHE/keys/control"
        ;;
    status)
        for role in live files; do
            echo "== $role"
            docker ps --filter "name=$PREFIX-$role" --format '{{.Names}} {{.Status}} {{.Ports}}'
            as_dev "$role" "lampd devices list; lampd status 2>&1 | head -3" 2>/dev/null
        done
        ;;
    down) down; echo "lampd-node: both nodes removed, keys forgotten" >&2 ;;
    *) sed -n '2,30p' "$0"; exit 2 ;;
esac
