#!/bin/bash
# record.sh <commit> <out dir> <judged.json>…: the test files of the pure cases `watch.mjs judge` found (more than one list may be given)
# that call a module of modules.json, as they are at <commit>, in the image of their code (JUDGE_IMAGE) with no network, every call of
# those modules written down in <out dir>/calls.jsonl.
set -uo pipefail
TO=$1 OUT=$2; shift 2; N=${JUDGE_NAME:-upstream-judge-rec} H=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$OUT"; chmod 777 "$OUT"; rm -f "$OUT/calls.jsonl"; cp "$H/record.mjs" "$H/modules.json" "$OUT/"; node "$H/tests.mjs" "$H/modules.json" "$@" > "$OUT/tests.txt" || exit 2; [ -s "$OUT/tests.txt" ] || { echo "no pure case calls one of the modules"; exit 0; }
docker rm -f "$N" >/dev/null 2>&1
docker run -d --init --name "$N" --network none --memory 7g --cpus 5 -v "$OUT:/out" --entrypoint sleep "${JUDGE_IMAGE:?an image of their code}" infinity >/dev/null || exit 3
trap 'docker rm -f "$N" >/dev/null 2>&1' EXIT
"$H/tree.sh" "$TO" "$N" "$OUT" || exit 3
docker exec "$N" sh -c 'cd /app && node scripts/ensure-plugin-build-deps.mjs >/tmp/build.log 2>&1; node /out/record.mjs /out/modules.json'
docker exec -e JUDGE_REC=/out/calls.jsonl "$N" sh -c "cd /app && xargs -a /out/tests.txt timeout -k 5 ${LIMIT:-900} npx vitest run --reporter=json --outputFile=/out/result.json > /out/vitest.log 2>&1; chmod 666 /out/*.json* /out/*.log 2>/dev/null" </dev/null
wc -l "$OUT/tests.txt" "$OUT/calls.jsonl"
