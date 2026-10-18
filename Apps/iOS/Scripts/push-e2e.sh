#!/bin/bash
#
# W4's notifications from a fake node to the simulators, end to end except for
# Apple's own servers (which only a real device token reaches: the day of the
# notifications on the real phone).
#
#   lampd (fake node, its service running)
#     → the relay's own code, here (relay/scripts/local-relay.mjs: APNs replaced
#       by a recorder, secrets made for the run)
#     → `xcrun simctl push` on the test Mac, for each push the recorder kept
#     → the app: the challenge earns the capability, `push.register` reaches
#       lampd, the Notification Service Extension opens the alert's envelope
#
# PushNodeUITests drives the app; this keeps the relay and the pump running
# beside it, and makes a session amber on the node once the phone is away
# (presence lapses 45 s after the app's last beat), for each simulator in turn.
#
#   Apps/iOS/Scripts/push-e2e.sh            everything, then down
#   Apps/iOS/Scripts/push-e2e.sh --keep     leave the node and the relay up
#
# Runs on the Linux machine with docker (the node) and node 22 (the relay), with
# ssh to the test Mac (LAMPBOARD_IOS_HOST). Nothing real is touched: the node is
# a container, the relay listens on this machine's tailnet address only, its
# dump (tokens and envelopes, as APNs would get them) lives in a 0700 folder
# removed at the end. The last line is the verdict.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CACHE="${LAMPBOARD_PUSH_E2E_CACHE:-$HOME/.cache/lampboard/push-e2e}"
PORT="${LAMPBOARD_PUSH_E2E_PORT:-18090}"
KEEP=0
[ "${1:-}" = "--keep" ] && KEEP=1
[ -f "$ROOT/.env.machines" ] && . "$ROOT/.env.machines"
HOST="${LAMPBOARD_IOS_HOST:?set LAMPBOARD_IOS_HOST (user@host of the test Mac)}"
BUNDLE="com.lampboard.ios"

failed() { echo "push-e2e: $1"; echo "RESULT: FAIL"; exit 1; }
bounded() { local seconds=$1; shift; perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$seconds" "$@"; }

command -v node >/dev/null || { echo "push-e2e: no node here"; echo "RESULT: CANNOT-CHECK"; exit 2; }
BIND="$(tailscale ip -4 2>/dev/null | head -1)"
case "$BIND" in ''|*[!0-9.]*) failed "no tailnet address to listen on" ;; esac

rm -rf "$CACHE"
mkdir -p "$CACHE" && chmod 700 "$CACHE"
DUMP="$CACHE/dump"
RELAY_URL="https://$BIND:$PORT"
# A token of the right shape, made for the run: the app is told to use it, and
# the pump delivers whatever the recorder kept, so it never reaches Apple.
TOKEN="$(openssl rand -hex 32)"

cleanup() {
    [ -f "$CACHE/pump.pid" ] && kill "$(cat "$CACHE/pump.pid")" 2>/dev/null
    docker logs lampboard-push-e2e-relay > "$CACHE/relay.log" 2>&1
    if [ "$KEEP" = 0 ]; then
        docker rm -f lampboard-push-e2e-relay >/dev/null 2>&1
        "$HERE/Scripts/lampd-node.sh" down >/dev/null 2>&1
        rm -rf "$DUMP"
    fi
}
trap cleanup EXIT

# The relay runs in a container beside the nodes: a node reaches it on the
# containers' own network (this machine's firewall keeps containers off its own
# addresses), the simulators on this machine's tailnet address, over https with
# a certificate made for the run whose authority the pump adds to each
# simulator's keychain (App Transport Security wants https; the app is not
# loosened for a check).
IMAGE="$(docker images --format '{{.Repository}}:{{.Tag}}' lampboard-linux-gate | head -1)"
[ -n "$IMAGE" ] || { echo "push-e2e: no lampboard-linux-gate image (Scripts/test-linux.sh makes it)"; echo "RESULT: CANNOT-CHECK"; exit 2; }
CERTS="$CACHE/certs"
mkdir -p "$CERTS" "$DUMP" && chmod 700 "$DUMP"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1 -subj "/CN=LampBoard check CA" \
    -keyout "$CERTS/ca.key" -out "$CERTS/ca.pem" >/dev/null 2>&1 || failed "no authority"
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=$BIND" \
    -keyout "$CERTS/server.key" -out "$CERTS/server.csr" >/dev/null 2>&1 || failed "no server key"
printf 'subjectAltName=IP:%s\nextendedKeyUsage=serverAuth\n' "$BIND" > "$CERTS/ext"
openssl x509 -req -in "$CERTS/server.csr" -CA "$CERTS/ca.pem" -CAkey "$CERTS/ca.key" -CAcreateserial -days 1 \
    -extfile "$CERTS/ext" -out "$CERTS/server.pem" >/dev/null 2>&1 || failed "no server certificate"
chmod 644 "$CERTS"/server.key   # read by the container's user, which is this one
RELAY_NAME="lampboard-push-e2e-relay"
docker rm -f "$RELAY_NAME" >/dev/null 2>&1
echo "== the relay's code, in a container ($RELAY_URL for the simulators)"
docker run -d --rm --name "$RELAY_NAME" --user "$(id -u):$(id -g)" -p "$BIND:$PORT:8443" \
    -v "$ROOT/relay:/relay:ro" -v "$DUMP:/dump" -v "$CERTS:/certs:ro" "$IMAGE" \
    sh -c 'ip=$(hostname -i | cut -d" " -f1); exec node /relay/scripts/local-relay.mjs --listen "http://$ip:8080" --listen "https://$ip:8443" --cert /certs/server.pem --key /certs/server.key --dump /dump' \
    > /dev/null || failed "the relay's container did not start"
RELAY_IP="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$RELAY_NAME")"
case "$RELAY_IP" in ''|*[!0-9.]*) failed "the relay's container has no address" ;; esac
NODE_RELAY="http://$RELAY_IP:8080"
for _ in $(seq 1 50); do curl -fsS --cacert "$CERTS/ca.pem" "$RELAY_URL/health" >/dev/null 2>&1 && break; sleep 0.2; done
curl -fsS --cacert "$CERTS/ca.pem" "$RELAY_URL/health" >/dev/null || failed "the local relay did not answer over https"

echo "== the fake nodes, the live one sending to it"
NODE_ENV="$CACHE/node.env"
LAMPBOARD_LAMPD_NODE_RELAY="$NODE_RELAY" bounded 1200 "$HERE/Scripts/lampd-node.sh" up > "$NODE_ENV" 2> "$CACHE/node.log" \
    || { tail -5 "$CACHE/node.log"; failed "the nodes did not come up"; }
. "$NODE_ENV"
NODE="${LAMPBOARD_LAMPD_NODE_PREFIX:-lampboard-lampd-ui}-live"
as_dev() { docker exec -u dev -e HOME=/home/dev -e PATH=/home/dev/.local/bin:/usr/bin:/bin -w /home/dev "$NODE" bash -c "$1"; }

# The pump: every push the recorder keeps goes to every simulator of the run;
# every challenge starts a turn of the node's amber, a while later.
pump() {
    local seen=0 file kind udids seeded="" tick=0
    while true; do
        # Each simulator of the run trusts the run's authority, once.
        tick=$((tick + 1))
        if [ $((tick % 5)) = 1 ]; then
            for udid in $(bounded 30 ssh -o BatchMode=yes "$HOST" "xcrun simctl list devices booted | grep -E 'lbprobe-app-(iphone|ipad)' | grep -oE '[0-9A-F-]{36}'" 2>/dev/null); do
                case " $seeded " in *" $udid "*) continue ;; esac
                bounded 30 ssh -o BatchMode=yes "$HOST" "cat > /tmp/lbprobe-ca.pem && xcrun simctl keychain $udid add-root-cert /tmp/lbprobe-ca.pem; rm -f /tmp/lbprobe-ca.pem" \
                    < "$CERTS/ca.pem" >> "$CACHE/pump.log" 2>&1 && seeded="$seeded $udid" && echo "$(date +%T) trusted on $udid" >> "$CACHE/pump.log"
            done
        fi
        for file in $(ls "$DUMP" 2>/dev/null | sort); do
            n="${file%.json}"; n=$((10#$n))
            [ "$n" -le "$seen" ] && continue
            seen="$n"
            kind="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); p=d["payload"]; print("challenge" if "challenge" in p.get("lb",{}) else d["headers"].get("apns-push-type","?"))' "$DUMP/$file")"
            echo "$(date +%T) push $n: $kind" >> "$CACHE/pump.log"
            # simctl delivers only what a person sees (UNErrorDomain 1401 for a
            # silent push): the counts and the Live Activity stay in the dump,
            # and the relay's challenge goes as a visible push the app reads
            # the same way.
            if [ "$kind" = liveactivity ] || [ "$kind" = background ]; then continue; fi
            udids="$(bounded 30 ssh -o BatchMode=yes "$HOST" "xcrun simctl list devices booted | grep -E 'lbprobe-app-(iphone|ipad)' | grep -oE '[0-9A-F-]{36}'")"
            for udid in $udids; do
                python3 -c 'import json,sys
p = json.load(open(sys.argv[1]))["payload"]
if "challenge" in p.get("lb", {}):
    p["aps"] = {"alert": {"title": "LampBoard check", "body": "relay challenge"}}
print(json.dumps(p))' "$DUMP/$file" \
                    | bounded 30 ssh -o BatchMode=yes "$HOST" "cat > /tmp/lbprobe-push.json && xcrun simctl push $udid $BUNDLE /tmp/lbprobe-push.json; rm -f /tmp/lbprobe-push.json" \
                    >> "$CACHE/pump.log" 2>&1
            done
            if [ "$kind" = challenge ]; then
                # The phone is registering: once it has gone home and its
                # presence has lapsed, a session waits for it.
                ( sleep 100; as_dev "python3 /opt/fixture/fixture.py ask 1" >> "$CACHE/pump.log" 2>&1
                  sleep 70; as_dev "python3 /opt/fixture/fixture.py ask 1 off" >> "$CACHE/pump.log" 2>&1 ) &
            fi
            if [ "$kind" = alert ]; then
                sleep 4
                for udid in $udids; do
                    bounded 30 ssh -o BatchMode=yes "$HOST" \
                        "c=\$(xcrun simctl get_app_container $udid $BUNDLE group.com.lampboard.ios 2>/dev/null) && cat \"\$c/push-log.json\" 2>/dev/null" \
                        > "$CACHE/push-log-$udid.json" 2>/dev/null
                done
            fi
        done
        sleep 1
    done
}
pump &
echo $! > "$CACHE/pump.pid"

echo "== the app, on the simulators"
export LAMPBOARD_PUSH_RELAY="$RELAY_URL" LAMPBOARD_PUSH_TOKEN="$TOKEN"
bounded 5400 "$HERE/Scripts/build.sh" --only LampBoardMobileUITests/PushNodeUITests > "$CACHE/ui.log" 2>&1
grep -E "passed|failed|error: -\[" "$CACHE/ui.log" | grep -vE "^check-" | tail -8

echo "== what crossed"
echo "  pushes the relay's code would have sent APNs: $(grep -c ' push ' "$CACHE/pump.log" 2>/dev/null || echo 0)"
grep -oE 'push [0-9]+: [a-z]+' "$CACHE/pump.log" | awk '{print $3}' | sort | uniq -c | sed 's/^/   /'
echo "  lampd on the node:"
as_dev "grep -E 'push:' /tmp/lampd.log | sed 's/^/    /' | tail -12" 2>/dev/null
for log in "$CACHE"/push-log-*.json; do
    [ -s "$log" ] || continue
    echo "  the extension's log on $(basename "$log" .json | sed 's/push-log-//' | cut -c1-8):"
    python3 -c 'import json,sys
for e in json.load(open(sys.argv[1]))[-4:]:
    print("    %s %s %s badge=%s quiet=%s" % (e["verdict"], e["category"] or "-", e["level"], e.get("badge"), e["quiet"]))' "$log"
done

if grep -q "RESULT: PASS" "$CACHE/ui.log"; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; exit 1; fi
