#!/bin/bash
# tree.sh <commit> <container> <scratch>: makes the container's /app the tree of <commit>. Its package files stay the image's, as its
# installed modules. JUDGE_MIRROR: a bare mirror, read only. JUDGE_IMAGE_COMMIT: the commit the image was built at.
set -euo pipefail
M=${JUDGE_MIRROR:?a bare mirror} C=$1 N=$2 OUT=$3 AT=${JUDGE_IMAGE_COMMIT:?the commit of the image}
P='(^|/)(package\.json|pnpm-lock\.yaml)$'
git -C "$M" diff --name-only --diff-filter=A --no-renames "$C" "$AT" -- server packages ui cli skills tests | { grep -vE "$P" || true; } > "$OUT/gone.txt"
git -C "$M" diff --name-only --diff-filter=MD --no-renames "$C" "$AT" -- server packages ui cli skills tests | { grep -vE "$P" || true; } > "$OUT/old.txt"
docker cp -q "$OUT/gone.txt" "$N":/tmp/gone.txt
docker exec "$N" sh -c 'cd /app && tr "\n" "\0" < /tmp/gone.txt | xargs -0 -r rm -f'
[ ! -s "$OUT/old.txt" ] || xargs -a "$OUT/old.txt" git -C "$M" archive "$C" | docker exec -i "$N" tar -xi -C /app
