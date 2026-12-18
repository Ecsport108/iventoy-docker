#!/usr/bin/env bash
# Checks wimguardium-proxydhcp end to end over a virtual cable between two network namespaces:
# a 64-bit UEFI DISCOVER gets an offer, the port-4011 REQUEST gets the right boot file (the
# default, then the fallback once the device is on the list), a legacy-BIOS request gets
# nothing, and with WDS's network boot program served it comes first and is handed on, except
# for devices on the direct-boot list.
# Needs root (namespaces) and perl. Usage: sudo bash test/proxydhcp/run.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
responder="$here/../../wimguardium/wimguardium-proxydhcp"
client="$here/client.pl"
work=$(mktemp -d)
chmod 0755 "$work"   # the responder reads it after dropping to nobody
srv=pxtest-srv cli=pxtest-cli
cleanup(){
  [ -n "${rpid:-}" ] && kill "$rpid" 2>/dev/null || true
  ip netns del $srv 2>/dev/null || true; ip netns del $cli 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT

ip netns add $srv; ip netns add $cli
ip link add pxt0 type veth peer name pxt1
ip link set pxt0 netns $srv; ip link set pxt1 netns $cli
ip -n $srv addr add 10.99.0.1/24 dev pxt0; ip -n $srv link set pxt0 up; ip -n $srv link set lo up
ip -n $cli addr add 10.99.0.2/24 dev pxt1; ip -n $cli link set pxt1 up; ip -n $cli link set lo up
# Broadcasts to 255.255.255.255 leave by the default route.
ip -n $cli route add default dev pxt1; ip -n $srv route add default dev pxt0

mkdir -p "$work/tftp" "$work/fallback" "$work/direct"
touch "$work/tftp/bootmgfw.efi" "$work/tftp/bootmgfw-fallback.efi"
# The responder reads its lists from /config/boot-fallback and /config/boot-direct; point it at test folders.
sed -e "s#'/config/boot-fallback'#'$work/fallback'#" -e "s#'/config/boot-direct'#'$work/direct'#" "$responder" > "$work/responder"
ip netns exec $srv perl "$work/responder" 10.99.0.1 "$work/tftp" > "$work/log" 2>&1 &
rpid=$!
sleep 1

fail=0
user=$(ps -o uid= -p "$rpid" 2>/dev/null | tr -d " ")
[ "$user" = 65534 ] && echo "ok    the responder runs as nobody (65534) after binding" || { echo "FAIL  the responder runs as uid '$user', not 65534"; fail=1; }
check(){  # check NAME EXPECTED ARGS...
  local name=$1 want=$2; shift 2
  local got; got=$(ip netns exec $cli perl "$client" "$@" 2>&1 || true)
  if [ "$got" = "$want" ]; then echo "ok    $name"; else echo "FAIL  $name: expected '$want', got '$got'"; fail=1; fi
}
check "UEFI x64 gets the default boot manager" "offer ack bootmgfw.efi" 52:54:00:00:00:01 7
check "UEFI x64 (arch 9) is answered too"      "offer ack bootmgfw.efi" 52:54:00:00:00:02 9
echo "52:54:00:00:00:01,set:fallback" > "$work/fallback/52-54-00-00-00-01"
check "a listed device gets the fallback"      "offer ack bootmgfw-fallback.efi" 52:54:00:00:00:01 7
check "legacy BIOS gets no answer"             "no offer" 52:54:00:00:00:03 0
grep -q '^proxydhcp skip 52:54:00:00:00:03 legacy-BIOS$' "$work/log" \
  && echo "ok    legacy BIOS is logged" || { echo "FAIL  legacy BIOS not logged"; fail=1; }
# With WDS's network boot program served, it comes first and is handed on to the boot manager.
touch "$work/tftp/wdsmgfw.efi" "$work/tftp/wdsmgfw-fallback.efi"
check "WDS start: its program, then the boot manager" "offer ack wdsmgfw.efi handoff bootmgfw.efi" 52:54:00:00:00:02 7
check "WDS start for a listed device: the fallback pair" "offer ack wdsmgfw-fallback.efi handoff bootmgfw-fallback.efi" 52:54:00:00:00:01 7
grep -q '^proxydhcp handoff 52:54:00:00:00:02 10.99.0.2 bootmgfw.efi$' "$work/log" \
  && echo "ok    the handoff is logged" || { echo "FAIL  handoff not logged"; fail=1; }
# A device whose WDS start stalled gets the boot manager straight away.
echo "52:54:00:00:00:02" > "$work/direct/52-54-00-00-00-02"
echo "52:54:00:00:00:01" > "$work/direct/52-54-00-00-00-01"
check "direct-boot list: the boot manager first"   "offer ack bootmgfw.efi" 52:54:00:00:00:02 7
check "direct-boot list with fallback: its pair"   "offer ack bootmgfw-fallback.efi" 52:54:00:00:00:01 7
check "an unlisted device still starts through WDS" "offer ack wdsmgfw.efi handoff bootmgfw.efi" 52:54:00:00:00:04 7
echo "--- responder log"; cat "$work/log"
exit $fail
