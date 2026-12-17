#!/usr/bin/env bash
# Тесты разбора URI/подписок и независимой загрузки подписок.
set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TESTS_DIR="$ROOT/tests"
FIX="$TESTS_DIR/fixtures"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/xraybox-tests.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
export XRAYBOX_HOME="$WORK/data"
mkdir -p "$XRAYBOX_HOME"

# shellcheck source=lib/common.sh
source "$ROOT/lib/common.sh"
# shellcheck source=lib/uri.sh
source "$ROOT/lib/uri.sh"
# shellcheck source=lib/config.sh
source "$ROOT/lib/config.sh"
# shellcheck source=lib/servers.sh
source "$ROOT/lib/servers.sh"
# shellcheck source=lib/process.sh
source "$ROOT/lib/process.sh"

PASS=0; FAIL=0
t_ok()   { PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
t_fail() { FAIL=$((FAIL+1)); printf '  FAIL %s\n' "$1"; }
check()  { # check <desc> <actual> <expected>
    if [[ "$2" == "$3" ]]; then t_ok "$1"; else t_fail "$1 (got: $2, want: $3)"; fi
}
check_contains() {
    if [[ "$2" == *"$3"* ]]; then t_ok "$1"; else t_fail "$1 (missing: $3 in: $2)"; fi
}
check_rc() { # check_rc <desc> <expected-rc> <actual-rc>
    if [[ "$2" == "$3" ]]; then t_ok "$1"; else t_fail "$1 (rc $3, want $2)"; fi
}

echo "== URI parsing =="
line1="$(head -n1 "$FIX/sub.txt")"
line2="$(sed -n 2p "$FIX/sub.txt")"
srv1="$(parse_vless "$line1" test 2>/dev/null)"
check_rc "ws key parses" 0 $?
check "ws name" "$(jq -r .name <<<"$srv1")" "WS Example"
check "ws transport" "$(jq -r .transport <<<"$srv1")" "ws"
check "ws security" "$(jq -r .security <<<"$srv1")" "tls"
check "ws path" "$(jq -r .path <<<"$srv1")" "/ws"
check "ws host header" "$(jq -r .host_header <<<"$srv1")" "cdn.example.com"
srv2="$(parse_vless "$line2" test 2>/dev/null)"
check_rc "reality key parses" 0 $?
check "reality security" "$(jq -r .security <<<"$srv2")" "reality"
check "reality sid" "$(jq -r .short_id <<<"$srv2")" "abcd"
check "reality sni" "$(jq -r .sni <<<"$srv2")" "www.example.org"
srvbad="$(parse_vless "vless://bad%20uuid@x:443#bad" test 2>/dev/null)"
check_rc "invalid uuid rejected" 1 $?

echo "== Subscription decoding =="
dec="$(decode_subscription "$(cat "$FIX/sub.b64")")"
check_rc "base64 decoded" 0 $?
check "base64 has 2 lines" "$(grep -c '^vless://' <<<"$dec")" "2"
dec="$(decode_subscription "$(cat "$FIX/sub.txt")")"
check_rc "plain decoded" 0 $?
check "plain has 2 lines" "$(grep -c '^vless://' <<<"$dec")" "2"

echo "== Clash YAML =="
uris="$(clash_to_uris "$(cat "$FIX/clash.yaml")" 2>/dev/null)"
check_rc "clash converted" 0 $?
check "clash vless count" "$(grep -c '^vless://' <<<"$uris")" "2"
check_contains "clash reality security" "$uris" "security=reality"
check_contains "clash pbk" "$uris" "pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
check_contains "clash flow" "$uris" "flow=xtls-rprx-vision"
check_contains "clash ws path" "$uris" "path=%2Fws"
check_contains "clash ws host" "$uris" "host=cdn.example.com"
clash_srv="$(parse_vless "$(sed -n 2p <<<"$uris")" test 2>/dev/null)"
check_rc "converted clash URI parses" 0 $?

echo "== fetch_url independence from proxy env =="
# A dead proxy in the environment must NOT break direct fetching.
unset no_proxy NO_PROXY
export http_proxy="http://127.0.0.1:1" https_proxy="http://127.0.0.1:1" \
       HTTP_PROXY="http://127.0.0.1:1" HTTPS_PROXY="http://127.0.0.1:1" \
       all_proxy="socks5://127.0.0.1:1" ALL_PROXY="socks5://127.0.0.1:1"
port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
( cd "$FIX" && exec python3 -m http.server "$port" --bind 127.0.0.1 ) >/dev/null 2>&1 &
srv_pid=$!
trap 'kill "$srv_pid" 2>/dev/null || true; rm -rf "$WORK"' EXIT
for _ in $(seq 1 50); do
    port_open 127.0.0.1 "$port" && break
    sleep 0.1
done
init_data
url="http://127.0.0.1:$port/sub.txt"
out="$(XRAYBOX_SUB_TIMEOUT=5 fetch_url "$url" 2>/dev/null)"
check_rc "fetch_url direct ignores dead env proxy" 0 $?
check_contains "fetch_url returns body" "$out" "vless://"
state_update '.settings.sub_proxy = "env"' >/dev/null
if fetch_url "$url" >/dev/null 2>&1; then
    t_fail "env mode with dead proxy should fail"
else
    t_ok "env mode with dead proxy fails (direct is what saved auto)"
fi
state_update '.settings.sub_proxy = "auto"' >/dev/null

echo "== use_server pre-check =="
init_data
state_write "$(jq -n '{
    version: 2,
    servers: [{
        id: "deadbeef0001", name: "Unreachable", protocol: "vless",
        host: "127.0.0.1", port: 1, uuid: "11111111-2222-3333-4444-555555555555",
        transport: "tcp", security: "none", source: "manual"
    }],
    subscriptions: [],
    settings: {
        active: "", mixed_port: 12080, api_port: 10085, log_level: "warning",
        allow_lan: false, direct_domains: [], tun: false, tun_name: "xraybox0",
        tun_mtu: 1500, tun_gateway: "172.19.0.1/30", tun_metric: 1,
        sub_proxy: "auto", update_interval: 0, last_good_server: ""
    }
}')"
out="$(use_server 1 2>&1)"; rc=$?
check_rc "use without --force rejects unreachable" 1 $rc
check_contains "error hints --force" "$out" "--force"
check "active stays empty" "$(active_id)" ""
out="$(use_server 1 --force 2>&1)"; rc=$?
check_rc "use --force accepts unreachable" 0 $rc
check "active updated" "$(active_id)" "deadbeef0001"

echo "== Settings validation =="
# sub_proxy and update_interval are backfilled/present in fresh state
check "default sub_proxy" "$(setting_get sub_proxy)" "auto"
check "default update_interval" "$(setting_get update_interval)" "0"

echo
printf 'PASS: %d  FAIL: %d\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
