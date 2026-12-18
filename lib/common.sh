#!/usr/bin/env bash
# shellcheck shell=bash
# Shared utilities for xraybox. Sourced by the main script.

APP="xraybox"
VERSION="2.0.0"
STATE_VERSION=2

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT_DIR="$SCRIPT_DIR"
DATA_DIR="${XRAYBOX_HOME:-$ROOT_DIR/data}"
STATE_FILE="$DATA_DIR/state.json"
CONFIG_FILE="$DATA_DIR/config.json"
PID_FILE="$DATA_DIR/xray.pid"
PROC_FILE="$DATA_DIR/process.json"
LOG_DIR="$DATA_DIR/logs"
XRAY_LOG="$LOG_DIR/xray.log"
LOCK_FILE="$DATA_DIR/.lock"
TUN_STATE_FILE="$DATA_DIR/tun-routes.json"

# Xray is fully self-contained: only the copy inside xraybox/bin is used.
XRAY_BIN="$ROOT_DIR/bin/xray"

# Populated by resolve_xray.
XRAY_VERSION=""

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------

if [[ -t 1 ]]; then
    C_RED=$'\033[31m'; C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'
    C_BLUE=$'\033[34m'; C_MAGENTA=$'\033[35m'; C_CYAN=$'\033[36m'
    C_DIM=$'\033[2m'; C_BOLD=$'\033[1m'; C_RESET=$'\033[0m'
else
    C_RED=""; C_GREEN=""; C_YELLOW=""; C_BLUE=""; C_MAGENTA=""
    C_CYAN=""; C_DIM=""; C_BOLD=""; C_RESET=""
fi
C_ACCENT="${C_MAGENTA}"
C_BORDER="${C_DIM}"

# ---------------------------------------------------------------------------
# Theme / UI look
# ---------------------------------------------------------------------------

THEME_NAME="catppuccin"
THEME_ACCENT=183 THEME_TEXT=252 THEME_DIM=245 THEME_SEL_BG=237
THEME_SUCCESS=114 THEME_WARN=221 THEME_ERR=203 THEME_INFO=111
ICON_OK="✓" ICON_FAIL="✗" ICON_DOT="●" ICON_RING="○" ICON_PLAY="▶"
THEME_LOADED=0

# spec -> SGR foreground: "183" (256 palette) or "#rrggbb" (truecolor)
_xb_paint() {
    local spec="$1"
    if [[ "$spec" =~ ^#[0-9a-fA-F]{6}$ ]]; then
        printf '\033[38;2;%d;%d;%dm' "$((16#${spec:1:2}))" "$((16#${spec:3:2}))" "$((16#${spec:5:2}))"
    elif [[ "$spec" =~ ^[0-9]+$ ]]; then
        printf '\033[38;5;%sm' "$spec"
    else
        printf '\033[0m'
    fi
}

# Noctalia wallpaper palette -> THEME_* specs (hex). rc 1 if unavailable.
_theme_noctalia() {
    local m="${XDG_CONFIG_HOME:-$HOME/.config}/opencode/themes/matugen.json"
    [[ -r "$m" ]] || return 1
    have jq || return 1
    local get
    get() { jq -r --arg k "$1" '.defs[$k] // empty' "$m" 2>/dev/null; }
    local primary secondary tertiary surface on_surface onsv error outline
    primary="$(get primary)";      [[ "$primary" =~ ^#[0-9a-fA-F]{6}$ ]] || return 1
    secondary="$(get secondary)";  [[ "$secondary" =~ ^# ]] || secondary="$primary"
    tertiary="$(get tertiary)";    [[ "$tertiary" =~ ^# ]] || tertiary="$secondary"
    surface="$(get surface)";      [[ "$surface" =~ ^# ]] || surface="#000000"
    on_surface="$(get on_surface)"; [[ "$on_surface" =~ ^# ]] || on_surface="#e2e2e2"
    onsv="$(get on_surface_variant)"; [[ "$onsv" =~ ^# ]] || onsv="$on_surface"
    error="$(get error)";          [[ "$error" =~ ^# ]] || error="#ffb4ab"
    outline="$(get outline)";      [[ "$outline" =~ ^# ]] || outline="$onsv"
    THEME_ACCENT="$primary";  THEME_TEXT="$on_surface"; THEME_DIM="$onsv"
    THEME_SEL_BG="$surface";   THEME_BORDER="$outline"
    THEME_SUCCESS="$secondary"; THEME_WARN="$tertiary"; THEME_ERR="$error"; THEME_INFO="$primary"
    return 0
}

load_theme() {
    local t="${1:-}" nerd
    if [[ -z "$t" ]]; then t="$(setting_get theme 2>/dev/null)"; fi
    [[ -n "$t" ]] || t=catppuccin
    THEME_NAME="$t"
    THEME_BORDER=""
    if [[ "$t" == "noctalia" ]]; then
        if _theme_noctalia; then
            THEME_NAME=noctalia
        else
            warn "Тема noctalia: не найдена палитра Noctalia — используется catppuccin"
            t=catppuccin
        fi
    fi
    case "$t" in
        noctalia)
            : # THEME_* уже заданы _theme_noctalia
            ;;
        tokyo)
            THEME_ACCENT=141; THEME_TEXT=252; THEME_DIM=245; THEME_SEL_BG=237; THEME_BORDER=141
            THEME_SUCCESS=114; THEME_WARN=221; THEME_ERR=203; THEME_INFO=75
            ;;
        gruvbox)
            THEME_ACCENT=214; THEME_TEXT=223; THEME_DIM=245; THEME_SEL_BG=237; THEME_BORDER=214
            THEME_SUCCESS=142; THEME_WARN=214; THEME_ERR=167; THEME_INFO=109
            ;;
        catppuccin|*)
            THEME_ACCENT=183; THEME_TEXT=252; THEME_DIM=245; THEME_SEL_BG=237; THEME_BORDER=183
            THEME_SUCCESS=114; THEME_WARN=221; THEME_ERR=203; THEME_INFO=111
            ;;
    esac
    [[ -z "$THEME_BORDER" ]] && THEME_BORDER="$THEME_ACCENT"
    nerd="$(setting_get nerd_fonts 2>/dev/null)"
    if [[ "$nerd" == "true" ]]; then
        ICON_OK=$'\uf00c'; ICON_FAIL=$'\uf00d'; ICON_DOT=$'\uf111'
        ICON_RING=$'\uf10c'; ICON_PLAY=$'\uf04b'
    else
        ICON_OK="✓"; ICON_FAIL="✗"; ICON_DOT="●"; ICON_RING="○"; ICON_PLAY="▶"
    fi
    if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]; then
        C_RED="$(_xb_paint "$THEME_ERR")"
        C_GREEN="$(_xb_paint "$THEME_SUCCESS")"
        C_YELLOW="$(_xb_paint "$THEME_WARN")"
        C_BLUE="$(_xb_paint "$THEME_INFO")"
        C_CYAN="$(_xb_paint "$THEME_INFO")"
        C_MAGENTA="$(_xb_paint "$THEME_ACCENT")"
        C_DIM="$(_xb_paint "$THEME_DIM")"
        C_BOLD=$'\033[1m'
        C_RESET=$'\033[0m'
        C_ACCENT="$C_MAGENTA"
        C_BORDER="$(_xb_paint "$THEME_BORDER")"
    elif [[ -n "${NO_COLOR:-}" || "${TERM:-}" == "dumb" ]]; then
        C_RED=""; C_GREEN=""; C_YELLOW=""; C_BLUE=""; C_MAGENTA=""
        C_CYAN=""; C_DIM=""; C_BOLD=""; C_RESET=""; C_ACCENT=""; C_BORDER=""
    fi
    THEME_LOADED=1
}

# terminal rows/cols from winsize (stdin or /dev/tty); works inside $()
ui_term_size() {
    local sz
    sz="$(stty size 2>/dev/null </dev/tty)" || sz="$(stty size 2>/dev/null)"
    if [[ "$sz" =~ ^([0-9]+)\ +([0-9]+)$ ]]; then
        printf '%s %s' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
    else
        printf '24 80'
    fi
}

ui_width() {
    local w=80 sz
    sz="$(ui_term_size)"
    w="${sz##* }"
    [[ "$w" =~ ^[0-9]+$ ]] || w=80
    (( w < 30 )) && w=30
    (( w > 110 )) && w=110
    printf '%s' "$w"
}

strip_ansi() {
    printf '%s' "$1" | sed -E $'s/\x1b\\[[0-9;?]*[a-zA-Z]//g'
}

visible_len() {
    local s n
    s="$(strip_ansi "$1")"
    n="$(printf '%s' "$s" | wc -L 2>/dev/null | tr -d ' ')"
    [[ "$n" =~ ^[0-9]+$ ]] || n=${#s}
    # glibc wcwidth counts text-presentation emoji + VS16 (e.g. ♾️) as 1,
    # while terminals draw them 2 cells wide.
    if [[ "$s" == *$'\uFE0F'* ]]; then
        local i len ch w
        len=${#s}
        for ((i = 0; i < len - 1; i++)); do
            [[ "${s:i+1:1}" == $'\uFE0F' ]] || continue
            ch="${s:i:1}"
            w="$(printf '%s' "$ch" | wc -L 2>/dev/null | tr -d ' ')"
            [[ "$w" == "1" ]] && n=$((n + 1))
        done
    fi
    printf '%s' "$n"
}

ui_repeat() {
    local n="${1:-0}" ch="${2:-─}" out="" i
    (( n > 0 )) || return 0
    for ((i = 0; i < n; i++)); do out+="$ch"; done
    printf '%s' "$out"
}

ui_pad_right() {
    local s="$1" width="$2" ch="${3:- }" len pad
    len="$(visible_len "$s")"
    pad=$(( width - len ))
    (( pad < 0 )) && pad=0
    printf '%s%s' "$s" "$(ui_repeat "$pad" "$ch")"
}

ui_pad_left() {
    local s="$1" width="$2" ch="${3:- }" len pad
    len="$(visible_len "$s")"
    pad=$(( width - len ))
    (( pad < 0 )) && pad=0
    printf '%s%s' "$(ui_repeat "$pad" "$ch")" "$s"
}

ui_trunc() {
    local s="$1" max="$2"
    while [[ -n "$s" ]] && (( $(visible_len "$s") > max )); do
        s="${s%?}"
    done
    printf '%s' "$s"
}

ui_box_top() {
    local title="${1:-}" w="${2:-$(ui_width)}" t fill
    t=""
    [[ -n "$title" ]] && t="─ $title "
    fill=$(( w - 2 - $(visible_len "$t") ))
    (( fill < 0 )) && fill=0
    printf '%s╭%s%s╮%s\n' "$C_BORDER" "$t" "$(ui_repeat "$fill" '─')" "$C_RESET"
}

ui_box_bottom() {
    local w="${1:-$(ui_width)}"
    printf '%s╰%s╯%s\n' "$C_BORDER" "$(ui_repeat $((w - 2)) '─')" "$C_RESET"
}

ui_box_row() {
    local text="${1:-}"
    local w="${2:-$(ui_width)}"
    local inner=$((w - 4))
    printf '%s│%s %s %s│%s\n' "$C_BORDER" "$C_RESET" \
        "$(ui_pad_right "$(ui_trunc "$text" "$inner")" "$inner")" "$C_BORDER" "$C_RESET"
}

ping_bar() {
    # ping_bar <ms> -> colored bar + latency (or placeholder)
    local ms="$1" width=10 filled cells col bar
    if [[ ! "$ms" =~ ^-?[0-9]+$ ]]; then
        printf '%s—%s' "$C_DIM" "$C_RESET"
        return 0
    fi
    if (( ms <= 0 )); then
        printf '%s%s нет ответа%s' "$C_RED" "$ICON_FAIL" "$C_RESET"
        return 0
    fi
    if (( ms <= 60 )); then col="$C_GREEN"
    elif (( ms <= 200 )); then col="$C_YELLOW"
    else col="$C_RED"; fi
    filled=$(( 100 - ms / 5 ))
    (( filled < 1 )) && filled=1
    (( filled > 100 )) && filled=100
    cells=$(( filled * width / 100 ))
    bar="$(ui_repeat "$cells" '█')$(ui_repeat $((width - cells)) '░')"
    printf '%s%s%s %4s ms' "$col" "$bar" "$C_RESET" "$ms"
}

ui_badge() {
    # ui_badge <text> <color>
    printf '%s%s%s' "${2:-$C_ACCENT}" "$1" "$C_RESET"
}

ui_spin_run() {
    # ui_spin_run <title> <command...>
    # Runs a non-interactive command behind a spinner; prints its output at the end.
    local title="$1"
    shift
    if ! have gum || [[ ! -t 1 ]]; then
        ( "$@" )
        return $?
    fi
    local out rc spin
    out="$(mktemp "${DATA_DIR:-${TMPDIR:-/tmp}}/.spin.XXXXXX")" || { "$@"; return $?; }
    tmp_register "$out"
    gum spin --spinner dot --title "$title" \
        --spinner.foreground "$THEME_ACCENT" --title.foreground "$THEME_TEXT" \
        -- sleep 600 </dev/null >/dev/tty 2>&1 &
    spin=$!
    ( "$@" ) >"$out" 2>&1
    rc=$?
    kill "$spin" 2>/dev/null || true
    wait "$spin" 2>/dev/null || true
    cat "$out"
    rm -f "$out"; tmp_unregister "$out"
    return "$rc"
}

msg()  { printf '%s\n' "$*"; }
info() { printf '%s %s\n' "${C_BLUE}→${C_RESET}" "$*"; }
ok()   { printf '%s %s\n' "${C_GREEN}✓${C_RESET}" "$*"; }
warn() { printf '%s %s\n' "${C_YELLOW}!${C_RESET}" "$*" >&2; }
err()  { printf '%s %s\n' "${C_RED}✗${C_RESET}" "$*" >&2; }
die()  { err "$*"; exit 1; }

have() { command -v "$1" >/dev/null 2>&1; }

require_cmd() {
    local c
    for c in "$@"; do
        have "$c" || die "Не найдена команда: $c"
    done
}

pause() {
    [[ -t 0 ]] || return 0
    printf '\n%s' "${C_DIM}Enter — продолжить...${C_RESET}"
    read -r _ || true
}

confirm() {
    local prompt="${1:-Продолжить?}"
    if [[ -t 0 ]] && have gum; then
        gum confirm --affirmative "Да" --negative "Нет" "$prompt"
        return $?
    fi
    [[ -t 0 ]] || return 1
    local answer
    read -r -p "$prompt [y/N] " answer || return 1
    [[ "$answer" =~ ^[YyДд]$ ]]
}

# UI helpers (gum if available)
ui_title() {
    if have gum && [[ -t 1 ]]; then
        gum style --bold --foreground 212 "$*"
    else
        printf '%s\n' "$*"
    fi
}

ui_ok() {
    if have gum && [[ -t 1 ]]; then
        gum style --foreground 42 "✓ $*"
    else
        ok "$*"
    fi
}

ui_warn() {
    if have gum && [[ -t 1 ]]; then
        gum style --foreground 214 "! $*"
    else
        warn "$*"
    fi
}

ui_err() {
    if have gum && [[ -t 1 ]]; then
        gum style --foreground 196 "✗ $*"
    else
        err "$*"
    fi
}

ui_info() {
    if have gum && [[ -t 1 ]]; then
        gum style --foreground 39 "→ $*"
    else
        info "$*"
    fi
}

# ---------------------------------------------------------------------------
# Small utilities
# ---------------------------------------------------------------------------

trim() {
    local s="$*"
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    printf '%s' "$s"
}

sanitize_text() {
    # Remove control bytes (including newlines/tabs/ESC) from untrusted names
    # so a malicious subscription cannot break the TUI or inject escapes.
    printf '%s' "$1" | tr '\000-\037\177' ' ' | sed 's/  */ /g'
}

json_escape() {
    jq -Rn --arg s "$1" '$s'
}

sha1() {
    printf '%s' "$1" | sha1sum | cut -d' ' -f1
}

url_decode() {
    local v="$1"
    # jq's @urid handles %XX; '+' is a literal plus in URI queries.
    jq -rn --arg v "$v" '$v | @urid' 2>/dev/null
}

b64_decode() {
    local s="$1" pad
    s="${s//-/+}"
    s="${s//_//}"
    s="$(printf '%s' "$s" | tr -d '\r\n[:space:]')"
    pad=$(( (4 - ${#s} % 4) % 4 ))
    if (( pad > 0 )); then
        s+="$(printf '%*s' "$pad" '' | tr ' ' '=')"
    fi
    printf '%s' "$s" | base64 -d 2>/dev/null
}

human_duration() {
    local secs=${1:-0}
    local d=$((secs / 86400))
    local h=$(((secs % 86400) / 3600))
    local m=$(((secs % 3600) / 60))
    local s=$((secs % 60))
    if (( d > 0 )); then printf '%dд %dч %dм' "$d" "$h" "$m"
    elif (( h > 0 )); then printf '%dч %dм' "$h" "$m"
    elif (( m > 0 )); then printf '%dм %dс' "$m" "$s"
    else printf '%dс' "$s"
    fi
}

human_ts() {
    local ts=${1:-0}
    (( ts > 0 )) || { printf '—'; return; }
    date -d "@$ts" '+%Y-%m-%d %H:%M' 2>/dev/null || printf '%s' "$ts"
}

is_uint() { [[ "$1" =~ ^[0-9]+$ ]]; }

is_ipv4_cidr() {
    local cidr="$1" ip prefix a b c d
    [[ "$cidr" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}/[0-9]{1,2}$ ]] || return 1
    ip="${cidr%/*}"
    prefix="${cidr##*/}"
    (( prefix <= 32 )) || return 1
    IFS=. read -r a b c d <<<"$ip"
    local o
    for o in "$a" "$b" "$c" "$d"; do
        is_uint "$o" && (( o <= 255 )) || return 1
    done
    return 0
}

is_root() { (( EUID == 0 )); }

port_open() {
    local host="$1" port="$2"
    (exec 3<>"/dev/tcp/$host/$port") 2>/dev/null
}

wait_port() {
    local host="$1" port="$2" timeout="${3:-10}" i
    for ((i = 0; i < timeout * 10; i++)); do
        port_open "$host" "$port" && return 0
        sleep 0.1
    done
    return 1
}

wait_interface() {
    local name="$1" timeout="${2:-10}" i
    for ((i = 0; i < timeout * 10; i++)); do
        # /sys/class/net can be stale inside a fresh network namespace, so
        # fall back to `ip link` when available.
        if [[ -d "/sys/class/net/$name" ]]; then
            return 0
        fi
        if have ip && ip link show dev "$name" >/dev/null 2>&1; then
            return 0
        fi
        sleep 0.1
    done
    return 1
}

default_iface() {
    have ip || return 1
    ip -4 route show default 2>/dev/null \
        | awk '{for (i=1;i<=NF;i++) if ($i=="dev") {print $(i+1); exit}}'
}

mask_url() {
    local url="$1" rest host
    rest="${url#*://}"
    host="${rest%%/*}"
    if [[ "$rest" == */* ]]; then
        printf '%s://%s/…' "${url%%://*}" "$host"
    else
        printf '%s://%s' "${url%%://*}" "$host"
    fi
}

# ---------------------------------------------------------------------------
# Dependencies / paths
# ---------------------------------------------------------------------------

resolve_xray() {
    if [[ -x "$XRAY_BIN" ]]; then
        return 0
    fi
    die "Бинарник xray не найден в папке bin/. Скопируйте его туда вручную"
}

xray_version() {
    if [[ -z "$XRAY_VERSION" ]]; then
        resolve_xray
        XRAY_VERSION="$("$XRAY_BIN" version 2>/dev/null | head -n1)"
    fi
    printf '%s' "$XRAY_VERSION"
}

require_runtime() {
    require_cmd jq curl base64 sha1sum flock timeout
    resolve_xray
}

init_data() {
    mkdir -p "$DATA_DIR" "$LOG_DIR" || die "Не удалось создать $DATA_DIR"
    chmod 700 "$DATA_DIR" "$LOG_DIR" 2>/dev/null || true
    if [[ ! -f "$STATE_FILE" ]]; then
        local tmp
        tmp="$(mktemp "$DATA_DIR/.state-init.XXXXXX")" || die "mktemp failed"
        jq -n '{
            version: 2,
            servers: [],
            subscriptions: [],
            settings: {
                active: "",
                mixed_port: 12080,
                api_port: 10085,
                log_level: "warning",
                allow_lan: false,
                direct_domains: [],
                tun: false,
                tun_name: "xraybox0",
                tun_mtu: 1500,
                tun_gateway: "172.19.0.1/30",
                tun_metric: 1,
                sub_proxy: "auto",
                update_interval: 0,
                last_good_server: "",
                theme: "catppuccin",
                nerd_fonts: false
            }
        }' >"$tmp" || { rm -f "$tmp"; die "jq failed"; }
        chmod 600 "$tmp"
        mv -f "$tmp" "$STATE_FILE"
    fi
    chmod 600 "$STATE_FILE" 2>/dev/null || true
    if ! jq -e '.version == 2 and (.servers|type=="array") and (.settings|type=="object")' \
        "$STATE_FILE" >/dev/null 2>&1; then
        die "Повреждён state.json: $STATE_FILE"
    fi
    # Backfill settings added in newer versions without touching user values.
    # Written directly (not via state_update) to avoid recursing into init_data.
    if ! jq -e '.settings | has("sub_proxy") and has("update_interval") and has("last_good_server") and has("theme") and has("nerd_fonts")' \
        "$STATE_FILE" >/dev/null 2>&1; then
        local btmp
        btmp="$(mktemp "$DATA_DIR/.state.XXXXXX")" || return 0
        if jq '
            .settings.sub_proxy = (.settings.sub_proxy // "auto") |
            .settings.update_interval = (.settings.update_interval // 0) |
            .settings.last_good_server = (.settings.last_good_server // "") |
            .settings.theme = (.settings.theme // "catppuccin") |
            .settings.nerd_fonts = (.settings.nerd_fonts // false)
        ' "$STATE_FILE" >"$btmp" 2>/dev/null; then
            chmod 600 "$btmp"
            mv -f "$btmp" "$STATE_FILE" 2>/dev/null || rm -f "$btmp"
        else
            rm -f "$btmp"
        fi
    fi
}

# ---------------------------------------------------------------------------
# Temporary path bookkeeping
# ---------------------------------------------------------------------------

XB_TMP_PATHS=()

tmp_register() { XB_TMP_PATHS+=("$1"); }

tmp_unregister() {
    local p keep=() i
    for i in "${!XB_TMP_PATHS[@]}"; do
        [[ "${XB_TMP_PATHS[$i]}" == "$1" ]] || keep+=("${XB_TMP_PATHS[$i]}")
    done
    XB_TMP_PATHS=("${keep[@]}")
}

cleanup_tmp() {
    local p
    for p in "${XB_TMP_PATHS[@]:-}"; do
        [[ -n "$p" ]] && rm -rf -- "$p" 2>/dev/null || true
    done
    XB_TMP_PATHS=()
    if declare -F tmp_xray_stop >/dev/null 2>&1; then
        tmp_xray_stop 2>/dev/null || true
    fi
}

cleanup_stale_tmp() {
    [[ -d "$DATA_DIR" ]] || return 0
    find "$DATA_DIR" -maxdepth 1 \
        \( -name '.ping.*' -o -name '.curl.*' -o -name '.fetch.*' -o -name '.gen.*' \
           -o -name '.ado.*' -o -name '.config-test.*' -o -name '.tun-doctor.*' \
           -o -name '.tmp-xray.*' -o -name '.state-init.*' -o -name '.state.*' -o -name '.spin.*' \) \
        -mmin +1440 -exec rm -rf -- {} + 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# State access
# ---------------------------------------------------------------------------

state_update() {
    # state_update '<jq filter>' [jq options...]
    local filter="$1"
    shift
    init_data
    local tmp
    exec 9>"$LOCK_FILE" || return 1
    flock -x -w 15 9 || { exec 9>&-; return 1; }
    tmp="$(mktemp "$DATA_DIR/.state.XXXXXX")" || { exec 9>&-; return 1; }
    if jq "$@" "$filter" "$STATE_FILE" >"$tmp"; then
        chmod 600 "$tmp"
        mv -f "$tmp" "$STATE_FILE"
        exec 9>&-
        return 0
    fi
    rm -f "$tmp"
    exec 9>&-
    return 1
}

state_write() {
    # state_write '<json>'
    init_data
    local json="$1" tmp
    exec 9>"$LOCK_FILE" || return 1
    flock -x -w 15 9 || { exec 9>&-; return 1; }
    tmp="$(mktemp "$DATA_DIR/.state.XXXXXX")" || { exec 9>&-; return 1; }
    if printf '%s\n' "$json" | jq -e . >"$tmp"; then
        chmod 600 "$tmp"
        mv -f "$tmp" "$STATE_FILE"
        exec 9>&-
        return 0
    fi
    rm -f "$tmp"
    exec 9>&-
    return 1
}

state_get() { jq -r "$1" "$STATE_FILE" 2>/dev/null; }

setting_get() {
    jq -r --arg k "$1" '.settings[$k] // empty' "$STATE_FILE" 2>/dev/null
}

server_count() { jq -r '.servers | length' "$STATE_FILE" 2>/dev/null; }

active_id() { jq -r '.settings.active // ""' "$STATE_FILE" 2>/dev/null; }

active_server() {
    local id
    id="$(active_id)"
    [[ -n "$id" ]] || return 1
    jq -c --arg id "$id" '.servers[] | select(.id == $id)' "$STATE_FILE" 2>/dev/null
}

server_by_id() {
    jq -c --arg id "$1" '.servers[] | select(.id == $id)' "$STATE_FILE" 2>/dev/null
}

server_ids() {
    jq -r '.servers[].id' "$STATE_FILE" 2>/dev/null
}

server_tags() {
    jq -c '[.servers[].id | "srv_" + .]' "$STATE_FILE" 2>/dev/null
}

server_label() {
    # server_label '<server json>' [index] [active-id]
    local srv="$1" idx="${2:-}" active="${3:-}"
    local name transport security host port ping_ms ping_str mark=" "
    name="$(jq -r '.name' <<<"$srv")"
    transport="$(jq -r '.transport // "tcp"' <<<"$srv")"
    security="$(jq -r '.security // "none"' <<<"$srv")"
    host="$(jq -r '.host' <<<"$srv")"
    port="$(jq -r '.port' <<<"$srv")"
    ping_ms="$(jq -r '.ping // empty' <<<"$srv")"

    if [[ -n "$active" && "$(jq -r '.id' <<<"$srv")" == "$active" ]]; then
        mark="●"
    fi

    if [[ ! "$ping_ms" =~ ^-?[0-9]+$ ]]; then
        ping_str="—"
    elif (( ping_ms <= 0 )); then
        ping_str="✗"
    else
        ping_str="${ping_ms} ms"
    fi

    local prefix="" namew="${4:-36}" padch=$'\u00a0'
    [[ -n "$idx" ]] && prefix="$(printf '%2s. ' "$idx")"
    # Pad by display width: printf counts bytes, and Cyrillic/flags/emoji
    # made the ping column drift from row to row.
    # Use NBSP for padding: gum filter rewrites runs of >=16 ASCII spaces
    # into tabs/cursor moves, which breaks the column in the terminal.
    printf '%s[%s] %s %s  %-16s  %s:%s' \
        "$prefix" "$mark" "$(ui_pad_right "$(ui_trunc "$name" "$namew")" "$namew" "$padch")" \
        "$(ui_pad_left "$ping_str" 9 "$padch")" "[$transport/$security]" "$host" "$port"
}

servers_sorted() {
    # Prints {"idx": <1-based index in state>, "srv": {...}} in ping order:
    # reachable servers first (fastest to slowest), then not-yet-checked,
    # then unreachable (ping == 0).
    jq -c '
        def pingnum:
            (.ping // null) as $p
            | if ($p | type) == "number" then $p
              elif ($p | type) == "string" then ($p | tonumber? // null)
              else null end;
        .servers
        | to_entries
        | map({idx: (.key + 1), srv: .value})
        | sort_by(.srv |
            pingnum as $p
            | if $p == null then [1, 0]
              elif $p > 0 then [0, $p]
              else [2, 0] end)
        | .[]
    ' "$STATE_FILE" 2>/dev/null
}

resolve_server() {
    # Prints server JSON. Returns 1 if not found, 2 if ambiguous.
    local sel="$1" n match
    n="$(server_count)"
    (( n > 0 )) || return 1
    if [[ "$sel" =~ ^[0-9]+$ ]]; then
        (( sel >= 1 && sel <= n )) || return 1
        jq -c --argjson i "$((sel - 1))" '.servers[$i]' "$STATE_FILE"
        return 0
    fi
    match="$(jq -c --arg s "$sel" '
        [.servers[] | select(.id == $s)] | if length == 1 then .[0] else empty end
    ' "$STATE_FILE")"
    if [[ -n "$match" ]]; then printf '%s\n' "$match"; return 0; fi
    match="$(jq -c --arg s "$sel" '
        [.servers[] | select(.id | startswith($s))] |
        if length == 1 then .[0] else empty end
    ' "$STATE_FILE")"
    if [[ -n "$match" ]]; then printf '%s\n' "$match"; return 0; fi
    local id_matches
    id_matches="$(jq -r --arg s "$sel" '[.servers[] | select(.id | startswith($s))] | length' "$STATE_FILE" 2>/dev/null)"
    [[ "$id_matches" =~ ^[0-9]+$ ]] && (( id_matches > 1 )) && return 2
    match="$(jq -c --arg s "$sel" '
        [.servers[] | select(.name == $s)] |
        if length == 1 then .[0] else empty end
    ' "$STATE_FILE")"
    if [[ -n "$match" ]]; then printf '%s\n' "$match"; return 0; fi
    local lower="${sel,,}"
    # Bash case folding understands Unicode (unlike jq's ascii_downcase), so
    # Cyrillic server names can be matched in any case.
    local ids count
    ids="$(jq -r '.servers[] | [.id, .name] | @tsv' "$STATE_FILE" | while IFS=$'\t' read -r id name; do
        [[ "${name,,}" == *"$lower"* ]] && printf '%s\n' "$id"
    done)"
    count="$(printf '%s\n' "$ids" | grep -c . || true)"
    if (( count == 1 )); then
        server_by_id "$ids"
        return 0
    fi
    (( count > 1 )) && return 2
    return 1
}

resolve_server_or_die() {
    local srv rc
    srv="$(resolve_server "$1")"; rc=$?
    if (( rc == 0 )); then printf '%s\n' "$srv"; return 0; fi
    if (( rc == 2 )); then
        err "Несколько серверов подходят под «$1». Уточните имя или используйте номер."
    else
        err "Сервер не найден: $1"
    fi
    return 1
}

list_servers() {
    local n active i srv w namew pingw=18 trw=14 addrw avail
    n="$(server_count)"
    active="$(active_id)"
    if (( n == 0 )); then
        msg "Серверов пока нет. Добавьте ключ: $APP add 'vless://...'"
        return 0
    fi
    w="$(ui_width)"
    if (( w >= 100 )); then
        namew=36
        addrw=$(( w - 16 - namew - pingw - trw ))
        (( addrw > 28 )) && addrw=28
    else
        addrw=12
        namew=$(( w - 16 - addrw - pingw - trw ))
        (( namew < 14 )) && namew=14
    fi
    avail="$addrw"
    printf '%s  #  ст %s  %s  %s  %s%s\n' "${C_BOLD}${C_DIM}" \
        "$(ui_pad_right "ИМЯ" "$namew")" \
        "$(ui_pad_right "ПИНГ" "$pingw")" \
        "$(ui_pad_right "ТРАНСПОРТ" "$trw")" "АДРЕС" "${C_RESET}"
    while IFS=$'\t' read -r i srv; do
        [[ -n "$srv" ]] || continue
        local name transport security host port ping mark pingstr trcol trstr addr
        name="$(jq -r '.name' <<<"$srv")"
        transport="$(jq -r '.transport // "tcp"' <<<"$srv")"
        security="$(jq -r '.security // "none"' <<<"$srv")"
        host="$(jq -r '.host' <<<"$srv")"
        port="$(jq -r '.port' <<<"$srv")"
        ping="$(jq -r '.ping // empty' <<<"$srv")"
        if [[ -n "$active" && "$(jq -r '.id' <<<"$srv")" == "$active" ]]; then
            mark="${C_ACCENT}${ICON_PLAY}${C_RESET}"
        else
            mark=" "
        fi
        pingstr="$(ping_bar "$ping")"
        case "$security" in
            reality) trcol="$C_MAGENTA" ;;
            tls) trcol="$C_CYAN" ;;
            *) trcol="$C_DIM" ;;
        esac
        trstr="${trcol}[${transport}/${security}]${C_RESET}"
        addr="${host}:${port}"
        printf ' %2s. %s  %s  %s  %s  %s\n' "$i" "$mark" \
            "$(ui_pad_right "$(ui_trunc "$name" "$namew")" "$namew")" \
            "$(ui_pad_right "$pingstr" "$pingw")" \
            "$(ui_pad_right "$trstr" "$trw")" \
            "$(ui_trunc "$addr" "$avail")"
    done < <(servers_sorted | jq -r '[.idx, (.srv | tojson)] | @tsv')
    printf '%s%s активный · %s нет ответа на TCP-пинге · — пинг ещё не проверялся%s\n' \
        "$C_DIM" "$ICON_PLAY" "$ICON_FAIL" "$C_RESET"
}

# ---------------------------------------------------------------------------
# Network / subscriptions
# ---------------------------------------------------------------------------

FETCH_DETAIL=""

_curl_fetch() {
    # _curl_fetch <url> <outfile> [extra curl args...]
    local url="$1" out="$2"
    shift 2
    local errfile code rc
    errfile="$(mktemp "$DATA_DIR/.curl.XXXXXX")" || { FETCH_DETAIL="mktemp failed"; return 1; }
    tmp_register "$errfile"
    code="$(curl -fsSL --compressed --connect-timeout 8 --max-time "${XRAYBOX_SUB_TIMEOUT:-20}" \
        --max-filesize 5242880 --user-agent "$APP/$VERSION" \
        -o "$out" -w '%{http_code}' "$@" "$url" 2>"$errfile")"
    rc=$?
    if (( rc != 0 )); then
        FETCH_DETAIL="curl rc=$rc: $(tr '\n' ' ' <"$errfile" | cut -c1-200)"
        rm -f "$errfile"; tmp_unregister "$errfile"
        return 1
    fi
    FETCH_DETAIL=""
    rm -f "$errfile"; tmp_unregister "$errfile"
    return 0
}

# Downloads a subscription without depending on the caller's environment.
# Modes (settings.sub_proxy): auto | direct | own | tmp | env
#   direct — plain connection, proxy env vars ignored (--noproxy '*')
#   own    — through the running xraybox mixed inbound
#   tmp    — through a short-lived Xray process with the last working server
#   env    — whatever proxy variables the environment provides (opt-in)
# auto tries direct -> own -> tmp and never touches env proxies.
fetch_url() {
    local url="$1" mode tmp_out
    mode="$(setting_get sub_proxy 2>/dev/null)"
    [[ -n "$mode" ]] || mode=auto
    local -a attempts
    case "$mode" in
        direct) attempts=(direct) ;;
        own) attempts=(own) ;;
        tmp) attempts=(tmp) ;;
        env) attempts=(env) ;;
        *) attempts=(direct own tmp) ;;
    esac

    tmp_out="$(mktemp "$DATA_DIR/.fetch.XXXXXX")" || { err "Не удалось создать временный файл"; return 1; }
    tmp_register "$tmp_out"

    local -a details=()
    local a ok=false mp
    for a in "${attempts[@]}"; do
        case "$a" in
            direct)
                if _curl_fetch "$url" "$tmp_out" --noproxy '*'; then ok=true
                else details+=("direct: $FETCH_DETAIL"); fi
                ;;
            own)
                if is_running; then
                    mp="$(setting_get mixed_port)"; [[ -n "$mp" ]] || mp=12080
                    if _curl_fetch "$url" "$tmp_out" --proxy "socks5h://127.0.0.1:$mp"; then ok=true
                    else details+=("own:$mp: $FETCH_DETAIL"); fi
                else
                    details+=("own: Xray не запущен")
                fi
                ;;
            tmp)
                if is_running; then
                    details+=("tmp: Xray уже запущен")
                elif tmp_xray_start; then
                    if _curl_fetch "$url" "$tmp_out" --proxy "socks5h://127.0.0.1:$XB_TMP_PORT"; then ok=true
                    else details+=("tmp:$XB_TMP_PORT: $FETCH_DETAIL"); fi
                    tmp_xray_stop
                else
                    details+=("tmp: ${XB_TMP_ERROR:-не удалось временно запустить Xray}")
                fi
                ;;
            env)
                if _curl_fetch "$url" "$tmp_out"; then ok=true
                else details+=("env: $FETCH_DETAIL"); fi
                ;;
        esac
        [[ "$ok" == true ]] && break
    done

    if [[ "$ok" == true ]]; then
        cat "$tmp_out"
        rm -f "$tmp_out"; tmp_unregister "$tmp_out"
        return 0
    fi
    rm -f "$tmp_out"; tmp_unregister "$tmp_out"
    err "Не удалось скачать подписку $(mask_url "$url")"
    local d
    for d in "${details[@]}"; do printf '  • %s\n' "$d" >&2; done
    return 1
}

decode_subscription() {
    # Reads raw subscription; prints URI lines. Returns:
    #   1 undecodable, 2 Clash YAML
    local raw="$1" dec
    if grep -q 'vless://' <<<"$raw"; then
        printf '%s\n' "$raw"
        return 0
    fi
    if grep -qiE '^[[:space:]]*proxies:' <<<"$raw"; then
        return 2
    fi
    dec="$(b64_decode "$raw")"
    if [[ -n "$dec" ]] && grep -q 'vless://' <<<"$dec"; then
        printf '%s\n' "$dec"
        return 0
    fi
    if [[ -n "$dec" ]] && grep -qiE '^[[:space:]]*proxies:' <<<"$dec"; then
        return 2
    fi
    return 1
}

clash_to_uris() {
    # Converts Clash YAML (raw or base64) to vless:// URIs. Returns 1 on error.
    # Prints converted URIs to stdout; warnings about unsupported types go to stderr.
    local raw="$1" decoded="$1" src
    src="$raw"
    if ! grep -qiE '^[[:space:]]*proxies:' <<<"$raw"; then
        decoded="$(b64_decode "$raw")"
        if [[ -n "$decoded" ]] && grep -qiE '^[[:space:]]*proxies:' <<<"$decoded"; then
            src="$decoded"
        fi
    fi
    if ! have python3; then
        err "Clash YAML: нужен python3 (с модулем yaml) для разбора подписки"
        return 1
    fi
    local out rc
    out="$(python3 -c '
import sys, urllib.parse
try:
    import yaml
except Exception:
    sys.stderr.write("no-pyyaml\n"); sys.exit(3)
raw = sys.stdin.read()
try:
    doc = yaml.safe_load(raw)
except Exception as e:
    sys.stderr.write("yaml: %s\n" % e); sys.exit(4)
proxies = doc.get("proxies") if isinstance(doc, dict) else None
if not isinstance(proxies, list):
    sys.stderr.write("no proxies list\n"); sys.exit(5)
skipped = 0
for p in proxies:
    if not isinstance(p, dict): continue
    typ = str(p.get("type", "")).lower()
    if typ != "vless":
        skipped += 1; continue
    try:
        q = {}
        net = str(p.get("network", "tcp") or "tcp").lower()
        if net == "raw": net = "tcp"
        q["type"] = net
        reality = p.get("reality-opts") if isinstance(p.get("reality-opts"), dict) else {}
        tls = bool(p.get("tls")) or bool(reality)
        if reality:
            q["security"] = "reality"
            if reality.get("public-key"): q["pbk"] = str(reality["public-key"])
            if reality.get("short-id") is not None: q["sid"] = str(reality["short-id"])
        elif tls:
            q["security"] = "tls"
        else:
            q["security"] = "none"
        if p.get("servername"): q["sni"] = str(p["servername"])
        elif p.get("sni"): q["sni"] = str(p["sni"])
        if p.get("client-fingerprint"): q["fp"] = str(p["client-fingerprint"])
        if p.get("flow"): q["flow"] = str(p["flow"])
        alpn = p.get("alpn")
        if isinstance(alpn, list) and alpn: q["alpn"] = ",".join(map(str, alpn))
        ws = p.get("ws-opts") if isinstance(p.get("ws-opts"), dict) else {}
        if net in ("ws", "httpupgrade") and ws:
            if ws.get("path"): q["path"] = str(ws["path"])
            h = ws.get("headers")
            if isinstance(h, dict):
                host = h.get("Host") or h.get("host")
                if host: q["host"] = str(host)
        grpc = p.get("grpc-opts") if isinstance(p.get("grpc-opts"), dict) else {}
        if net == "grpc" and grpc:
            if grpc.get("grpc-service-name"): q["serviceName"] = str(grpc["grpc-service-name"])
        xh = p.get("xhttp-opts") if isinstance(p.get("xhttp-opts"), dict) else {}
        if net == "xhttp" and xh:
            if xh.get("path"): q["path"] = str(xh["path"])
            if xh.get("mode"): q["mode"] = str(xh["mode"])
        if net == "xhttp" and not q.get("mode"): q["mode"] = "auto"
        query = urllib.parse.urlencode(q, quote_via=urllib.parse.quote)
        name = urllib.parse.quote(str(p.get("name", "")), safe="")
        print("vless://%s@%s:%s?%s#%s" % (p.get("uuid", ""), p.get("server", ""), p.get("port", 443), query, name))
    except Exception as e:
        sys.stderr.write("proxy: %s\n" % e); skipped += 1
if skipped:
    sys.stderr.write("skipped %d non-vless/invalid proxies\n" % skipped)
' <<<"$src" 2>/tmp/xraybox-clash-err.$$)"; rc=$?
    local werr=""
    [[ -f "/tmp/xraybox-clash-err.$$" ]] && werr="$(tr '\n' ' ' <"/tmp/xraybox-clash-err.$$" | cut -c1-300)"
    rm -f "/tmp/xraybox-clash-err.$$"
    if (( rc != 0 )); then
        err "Не удалось разобрать Clash YAML${werr:+: $werr}"
        return 1
    fi
    [[ -n "$werr" ]] && warn "Clash YAML: $werr"
    [[ -n "$out" ]] || { err "В Clash YAML не найдено VLESS-прокси"; return 1; }
    printf '%s\n' "$out"
    return 0
}

# ---------------------------------------------------------------------------
# Misc
# ---------------------------------------------------------------------------

rotate_log() {
    [[ -f "$XRAY_LOG" ]] || return 0
    local size
    size="$(stat -c %s "$XRAY_LOG" 2>/dev/null || echo 0)"
    if (( size > 5242880 )); then
        mv -f "$XRAY_LOG" "$XRAY_LOG.1" 2>/dev/null || true
        chmod 600 "$XRAY_LOG.1" 2>/dev/null || true
    fi
}

json_type() { jq -r "type" <<<"$1" 2>/dev/null; }

# Prints a short error line from a command log.
last_error_line() {
    local file="$1"
    [[ -f "$file" ]] || { printf 'нет файла'; return; }
    grep -E 'Failed|failed|error|Error|FATAL|panic' "$file" | tail -n 1 | cut -c1-400
}
