#!/bin/bash
# theirs-old.sh <follow.json> <out dir>: the test files of the cases that are new or changed in what we took, as they are at `to`,
# run on their OWN code at `from`. A case that passes there is no news: their code did that already when we took it.
set -uo pipefail
J=$1 OUT=$2 N=${JUDGE_NAME:-upstream-judge-old} H=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$OUT"; chmod 777 "$OUT"
read -r A B < <(python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d.get("from") or d["A"],d.get("to") or d["B"])' "$J")
python3 -c 'import json,sys;print("\n".join(sorted({f["path"] for f in json.load(open(sys.argv[1]))["findings"] if f["kind"]=="case" and f["stand"]=="taken" and f["class"] in ("new case","expectation changed")})))' "$J" > "$OUT/files.txt"
docker rm -f "$N" >/dev/null 2>&1
docker run -d --init --name "$N" --network none --memory 7g --cpus 5 -v "$OUT:/out" --entrypoint sleep "${JUDGE_IMAGE:?an image of their code}" infinity >/dev/null || exit 3
trap 'docker rm -f "$N" >/dev/null 2>&1' EXIT
"$H/tree.sh" "$A" "$N" "$OUT" || exit 3
# with what those tests lean on, as it is at `to`: helpers and fixtures, never a module of the product
git -C "$JUDGE_MIRROR" ls-tree -r --name-only "$B" -- server packages ui cli tests | grep -E '(^|/)(__tests__|__fixtures__|test-fixtures|fixtures|helpers|test-support|tests)/|[-.]fixtures?\.tsx?$' | grep -vE '\.test\.tsx?$|/node_modules/' > "$OUT/helpers.txt"
xargs -a "$OUT/helpers.txt" -n 800 sh -c 'git -C "$JUDGE_MIRROR" archive "$0" "$@" | docker exec -i '"$N"' tar -xi -C /app' "$B"
xargs -a "$OUT/files.txt" git -C "$JUDGE_MIRROR" archive "$B" | docker exec -i "$N" tar -xi -C /app
docker exec "$N" sh -c 'cd /app && node scripts/ensure-plugin-build-deps.mjs >/tmp/build.log 2>&1'
n=0
while read -r f; do
  [ -n "$f" ] || continue; n=$((n+1))
  docker exec "$N" sh -c "cd /app && timeout -k 5 ${LIMIT:-240} npx vitest run '$f' --reporter=json --outputFile=/out/r$n.json >/out/r$n.log 2>&1; chmod 666 /out/r$n.* 2>/dev/null" < /dev/null
  echo "$n $f"
done < "$OUT/files.txt"
