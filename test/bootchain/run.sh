#!/usr/bin/env bash
# Checks the network-boot chain inside the built image: wimguardium-proxydhcp and dnsmasq's TFTP,
# their log read by wimguardium-watch exactly as the entrypoint wires them, and simulated devices
# (test/proxydhcp/client.pl) in a second network namespace:
#   install  WDS start, boot manager, \boot\bcd, WinPE with 16 blocks per ack (content checked)
#   refuse   downloads WDS's program, then nothing -> refusal, fallback list (AUTO_FALLBACK=true)
#   stall    WDS's program hands on, the boot manager asks for nothing -> direct-boot list
# then the next boot of each listed device, and the lists' expiry.
# Run as root in the image, with rights to make network namespaces:
#   docker run --rm --privileged --entrypoint bash -v "$PWD:/src:ro" IMAGE /src/test/bootchain/run.sh
set -euo pipefail
client="$(cd "$(dirname "$0")" && pwd)/../proxydhcp/client.pl"
srv=bc-srv cli=bc-cli
work=$(mktemp -d)
tftp=/config/serve/tftp
cleanup(){
  pkill -x dnsmasq 2>/dev/null || true; pkill -f /usr/local/bin/wimguardium-proxydhcp 2>/dev/null || true
  ip netns del $srv 2>/dev/null || true; ip netns del $cli 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT

ip netns add $srv; ip netns add $cli
ip link add bct0 type veth peer name bct1
ip link set bct0 netns $srv; ip link set bct1 netns $cli
ip -n $srv addr add 10.99.0.1/24 dev bct0; ip -n $srv link set bct0 up; ip -n $srv link set lo up
for n in 10 11 12; do ip -n $cli addr add 10.99.0.$n/24 dev bct1; done
ip -n $cli link set bct1 up; ip -n $cli link set lo up
ip -n $cli route add default dev bct1; ip -n $srv route add default dev bct0

# Stand-ins for the served files (the content is irrelevant to the chain, only checked).
mkdir -p "$tftp/boot" "$tftp/sources" /config/boot-fallback /config/boot-direct
for f in bootmgfw.efi bootmgfw-fallback.efi wdsmgfw.efi wdsmgfw-fallback.efi boot/bcd; do
  head -c 40000 /dev/urandom > "$tftp/$f"; done
head -c 3000000 /dev/urandom > "$tftp/sources/boot.wim"
chmod -R a+rX /config
echo "2023 2011" > /config/serve/.eras
winpe=$(md5sum "$tftp/sources/boot.wim" | cut -d' ' -f1)
cat > "$work/dnsmasq.conf" <<EOF
port=0
interface=bct0
bind-dynamic
enable-tftp
tftp-root=$tftp
tftp-lowercase
EOF

export AUTO_FALLBACK=true PXE_LOG=summary
( ip netns exec $srv bash -c '{ /usr/local/bin/wimguardium-proxydhcp 10.99.0.1 '"$tftp"' &
    dnsmasq --keep-in-foreground --log-facility=- --conf-file='"$work"'/dnsmasq.conf; } 2>&1 \
    | /usr/local/bin/wimguardium-watch' ) > "$work/log" 2>&1 &
sleep 2

fail=0
ok(){ echo "ok    $1"; }
bad(){ echo "FAIL  $1"; fail=1; }
device(){  # device NAME EXPECTED MAC IP MODE
  local got; got=$(ip netns exec $cli perl "$client" "$3" 7 "$4" "$5" 2>&1 || true)
  if [ "$got" = "$2" ]; then ok "$1"; else bad "$1: expected '$2', got '$got'"; fi
}
logged(){  # logged NAME TEXT: the watcher wrote a line containing TEXT
  if grep -qF -- "$2" "$work/log"; then ok "$1"; else bad "$1: no line with '$2'"; fi
}
unlogged(){
  if grep -qF -- "$2" "$work/log"; then bad "$1: unexpected line with '$2'"; else ok "$1"; fi
}

device "install: WDS start, WinPE in windows of 16" "offer ack wdsmgfw.efi handoff bootmgfw.efi winpe $winpe" 52:54:00:00:00:10 10.99.0.10 install
device "refuse: WDS's program only"                 "offer ack wdsmgfw.efi"                          52:54:00:00:00:11 10.99.0.11 refuse
device "stall: handoff and boot manager only"       "offer ack wdsmgfw.efi handoff bootmgfw.efi"     52:54:00:00:00:12 10.99.0.12 stall
echo "      (waiting out the watcher's 30-second grace time)"
sleep 36

logged   "install: the offer says WDS start"   "52:54:00:00:00:10: network boot, offered the 2023 boot manager (WDS start, fast WinPE download)"
logged   "install: accepted by Secure Boot"    "10.99.0.10: boot manager accepted by Secure Boot and running"
logged   "install: WinPE downloaded"           "10.99.0.10: WinPE downloaded"
unlogged "install: no refusal or stall"        "10.99.0.10 ("
logged   "refuse: reported as a refusal"       "10.99.0.11 (52:54:00:00:00:11): Secure Boot refused the 2023 boot manager"
[ -f /config/boot-fallback/52-54-00-00-00-11 ] && ok "refuse: on the fallback list" || bad "refuse: not on the fallback list"
logged   "stall: reported as a WDS stall"      "10.99.0.12 (52:54:00:00:00:12): WDS's network boot program started the boot manager, which asked for nothing more"
unlogged "stall: not reported as a refusal"    "10.99.0.12 (52:54:00:00:00:12): Secure Boot refused"
[ -f /config/boot-direct/52-54-00-00-00-12 ] && ok "stall: on the direct-boot list" || bad "stall: not on the direct-boot list"
[ -f /config/boot-fallback/52-54-00-00-00-12 ] && bad "stall: put on the fallback list" || ok "stall: not on the fallback list"

device "refused device boots the fallback pair" "offer ack wdsmgfw-fallback.efi handoff bootmgfw-fallback.efi" 52:54:00:00:00:11 10.99.0.11 ""
device "stalled device boots the boot manager directly" "offer ack bootmgfw.efi" 52:54:00:00:00:12 10.99.0.12 ""
sleep 1
logged   "the direct start is reported"        "52:54:00:00:00:12: network boot, offered the 2023 boot manager (direct start: its WDS start stalled before)"

touch -d '40 days ago' /config/boot-fallback/52-54-00-00-00-11 /config/boot-direct/52-54-00-00-00-12
FALLBACK_EXPIRY_DAYS=30 /usr/local/bin/wimguardium-entrypoint --expire 2> "$work/expire"
[ -z "$(ls -A /config/boot-fallback /config/boot-direct | grep -v ':$' | grep -v '^$' || true)" ] \
  && ok "old list entries expire" || bad "old list entries were kept"
grep -q 'boot-direct entry expired: 52-54-00-00-00-12' "$work/expire" && ok "the expiry is logged" || bad "the expiry is not logged"

echo "--- watcher log"; cat "$work/log"
exit $fail
