#!/usr/bin/env bash
# Checks both Office configuration checks -- office-config-check (container log) and the stage
# script's Get-OfficeXmlProblems (device, before setup runs) -- against the files in cases/:
# pass-* must pass, fail-* must fail, other-* are not Office files; both must agree.
#   bash test/office/run.sh      (needs xmlstarlet, jq, and pwsh or $PWSH)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); repo=$(cd "$here/../.." && pwd)
export OFFICE_RULES="$repo/shared/software/iventoy-software.json"
PWSH=${PWSH:-pwsh}
bad=0
mapfile -t cases < <(ls "$here"/cases/*.xml)
declare -A ps
while IFS=$'\t' read -r n v why; do ps[$n]="$v"; [ -z "$why" ] || echo "     ps  $n: $why"; done \
  < <("$PWSH" -NoProfile -ExecutionPolicy Bypass -File "$here/check.ps1" "$repo/shared/software/iventoy-software.ps1" "$OFFICE_RULES" "${cases[@]}" | tr -d '\r')
for f in "${cases[@]}"; do
  n=$(basename "$f"); want=${n%%-*}
  out=$(bash "$repo/shared/software/office-config-check" "$f")
  if grep -q '^ERROR:' <<<"$out"; then sh=fail; elif [ -n "$out" ]; then sh=pass; else sh=other; fi
  [ "$sh" = fail ] && sed -n '1s/^/     sh  /p' <<<"$out"
  if [ "$sh" = "$want" ] && [ "${ps[$n]:-}" = "$want" ]; then echo "ok   $n ($want)"
  else echo "FAIL $n: expected $want, container check $sh, device check ${ps[$n]:-none}"; bad=1; fi
done
[ "$bad" = 0 ] && echo "all ${#cases[@]} cases agree"
exit "$bad"
