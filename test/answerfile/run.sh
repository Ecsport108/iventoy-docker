#!/usr/bin/env bash
# Checks shared/answerfile-build against a synthetic Schneegans-like answer file.
#   bash test/answerfile/run.sh      (needs xmlstarlet)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); repo=$(cd "$here/../.." && pwd)
ab="$repo/shared/answerfile-build"; in="$here/schneegans-like.xml"
w=$(mktemp -d); trap 'rm -rf "$w"' EXIT
fail(){ echo "FAIL: $*" >&2; exit 1; }
N='-N u=urn:schemas-microsoft-com:unattend'
pe(){ xmlstarlet sel -T $N -t -m '//u:settings[@pass="windowsPE"]//u:RunSynchronousCommand' -v 'u:Order' -o '|' -v 'u:Path' -n "$1"; }
fl(){ xmlstarlet sel -T $N -t -m '//u:FirstLogonCommands/u:SynchronousCommand' -v 'u:Order' -o '|' -v 'u:CommandLine' -n "$1"; }

cmd='powershell.exe -NoProfile -File "C:\Windows\Setup\Scripts\stage.ps1" -Include "A & <B>"'
res=$("$ab" --guard-pe-call --block-wpbt --first-logon "$cmd" "$in" "$w/out/served.xml")
[ "$res" = "changed pe-guard wpbt first-logon" ] || fail "status: $res"
xmlstarlet val -q -w "$w/out/served.xml" || fail "output is not well-formed XML"

# windowsPE: orders 1..6 in sequence; the two WPBT commands sit just before the reboot line;
# the pe.cmd call is guarded.
mapfile -t p < <(pe "$w/out/served.xml")
[ "${#p[@]}" = 6 ] || fail "expected 6 windowsPE commands, got ${#p[@]}"
for i in 0 1 2 3 4 5; do [ "${p[i]%%|*}" = $((i + 1)) ] || fail "windowsPE order ${p[i]%%|*} at position $((i + 1))"; done
[[ "${p[2]}" == *'Blocking software installs pushed by the firmware'* ]] || fail "WPBT message not 3rd"
[[ "${p[3]}" == *'DisableWpbtExecution /t REG_DWORD /d 1'* ]] || fail "WPBT registry line not 4th"
[[ "${p[4]}" == *'echo:wpeutil.exe reboot'* ]] || fail "reboot line not 5th"
[[ "${p[5]}" == *'if exist X:\vtoy-img (X:\pe.cmd)'* ]] || fail "pe.cmd call not guarded"

# FirstLogon: our command first (text round-trips through XML escaping), then the file's own.
mapfile -t f < <(fl "$w/out/served.xml")
[ "${f[0]}" = "1|$cmd" ] || fail "first FirstLogon command: ${f[0]}"
[ "${f[1]}" = "2|cmd.exe /c echo enroll" ] && [ "${f[2]}" = "3|cmd.exe /c echo restart" ] || fail "file's own FirstLogon commands not shifted"

# Unchanged on a second run (timestamp kept).
t=$(stat -c %Y "$w/out/served.xml"); sleep 1
res=$("$ab" --guard-pe-call --block-wpbt --first-logon "$cmd" "$in" "$w/out/served.xml")
[ "$res" = "unchanged pe-guard wpbt first-logon" ] && [ "$(stat -c %Y "$w/out/served.xml")" = "$t" ] || fail "second run: $res"

# Nothing to do -> 3; a file with two pe.cmd calls -> 1 and no copy.
rc=0; "$ab" --first-logon "$cmd" "$here/run.sh" "$w/none.xml" 2>/dev/null || rc=$?
[ "$rc" = 3 ] && [ ! -e "$w/none.xml" ] || fail "nothing-to-do exit $rc"
awk '{print} index($0, "\"X:\\pe.cmd\"") {print}' "$in" > "$w/two.xml"
rc=0; "$ab" --guard-pe-call "$w/two.xml" "$w/two-out.xml" 2>/dev/null || rc=$?
[ "$rc" = 1 ] && [ ! -e "$w/two-out.xml" ] || fail "layout-error exit $rc"
echo "answerfile-build: all checks passed"
