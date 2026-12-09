#!/usr/bin/env bash
# Smoke test: start the image with the same restrictions the Unraid template
# uses (no capabilities, no-new-privileges), on an isolated Docker network, and
# check that the web UI and every PXE service come up in ProxyNet mode.
#
#   test/smoke.sh <image> <path-to-official-archive> <path-to-bootable-iso>
#
# The archive is pre-seeded into the download cache because the isolated
# network has no internet; the entrypoint still verifies its SHA-256.
set -Eeuo pipefail

image=$1 archive=$2 iso=$3
name=iventoy-smoke
net=iventoy-smoke
work=$(mktemp -d)
fail() { echo "SMOKE TEST FAILED: $*"; docker logs "$name" 2>&1 | tail -n 60 || true; exit 1; }
cleanup() {
  docker stop -t 5 "$name" >/dev/null 2>&1 || true
  docker container prune -f --filter "label=iventoy-smoke=1" >/dev/null 2>&1 || true
  docker network rm "$net" >/dev/null 2>&1 || true
}
trap cleanup EXIT

mkdir -p "$work/config/cache" "$work/iso"
cp "$archive" "$work/config/cache/"
cp "$iso" "$work/iso/"
# Like an Unraid share: world-writable folders, world-readable files. The
# container has no capabilities, so it can't override stricter permissions.
chmod -R a+rwX "$work"

docker network create --internal "$net" >/dev/null
docker run -d --name "$name" --label iventoy-smoke=1 --network "$net" \
  --cap-drop ALL --security-opt no-new-privileges \
  --sysctl net.ipv4.ip_unprivileged_port_start=0 \
  -v "$work/config:/config" -v "$work/iso:/iso:ro" \
  "$image" >/dev/null

ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$name")
api() { curl -fsS --max-time 10 -H 'Content-Type: application/json' -d "$1" "http://$ip:26000/iventoy/json"; }

echo "Waiting for the web UI on $ip:26000"
for _ in $(seq 1 60); do
  curl -fsS -o /dev/null --max-time 3 "http://$ip:26000/" && break
  [ "$(docker inspect -f '{{.State.Running}}' "$name")" = true ] || fail "container exited"
  sleep 2
done
curl -fsS -o /dev/null --max-time 3 "http://$ip:26000/" || fail "web UI did not answer"

echo "Starting PXE in ProxyNet mode"
api '{"method":"set_dhcp_mode","dhcp_mode":4}' | grep -q success || fail "set_dhcp_mode"
api "{\"method\":\"start_server\",\"ip\":\"$ip\",\"mask\":\"255.255.0.0\",\"gw\":\"${ip%.*}.1\",\"pool_begin\":\"${ip%.*}.100\",\"pool_end\":\"${ip%.*}.110\",\"dns_server\":\"${ip%.*}.1\"}" \
  | grep -q success || fail "start_server"
for _ in $(seq 1 30); do
  api '{"method":"query_status"}' | grep -q '"running"' && break
  sleep 1
done
api '{"method":"query_status"}' | grep -q '"running"' || fail "PXE service not running"

# Listening ports, read from /proc inside the container (state 0A = TCP LISTEN, 07 = UDP)
listening=$(docker exec "$name" sh -c 'cat /proc/net/tcp /proc/net/udp' \
  | awk 'NR>1 && ($4=="0A" || $4=="07") {split($2,a,":"); print a[2]}' \
  | while read -r hex; do printf '%d\n' "0x$hex"; done | sort -nu | tr '\n' ' ')
echo "Listening: $listening"
for p in 67 69 4011 16000 26000 10809; do
  [[ " $listening " == *" $p "* ]] || fail "port $p is not listening"
done

# The iVentoy process must hold no capabilities and be unable to gain any
status=$(docker exec "$name" sh -c 'cat /proc/$(cat /var/run/iventoy.pid)/status')
grep -Eq '^CapEff:\s+0+$' <<<"$status" || fail "iVentoy has effective capabilities"
grep -Eq '^NoNewPrivs:\s+1$' <<<"$status" || fail "no-new-privileges is not set"

# Graceful stop
docker stop -t 30 "$name" >/dev/null
code=$(docker inspect -f '{{.State.ExitCode}}' "$name")
[ "$code" = 0 ] || fail "container exited with code $code on stop"

echo "SMOKE TEST PASSED"
