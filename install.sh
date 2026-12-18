#!/usr/bin/env bash
# xraybox installer:
#   1. downloads the pinned Xray core release, verifies SHA-256, puts it in bin/
#   2. links `xraybox` into a directory on PATH (default /usr/local/bin)
# Temporary files are removed on exit. Re-running is safe.
set -euo pipefail

XRAY_VERSION="${XRAY_VERSION:-v26.11.9}"
ASSET="Xray-linux-64.zip"
XRAY_BASE_URL="${XRAY_BASE_URL:-https://github.com/XTLS/Xray-core/releases/download/${XRAY_VERSION}}"
LINK_PATH="/usr/local/bin/xraybox"

PROJECT="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd)"

DO_XRAY=true
DO_LINK=true
UNINSTALL=false

usage() {
    cat <<EOF
Использование: ./install.sh [опции]

  (без опций)      скачать Xray ${XRAY_VERSION} в bin/ и создать симлинк xraybox
  --no-xray        не трогать bin/xray
  --no-link        не создавать симлинк
  --link PATH      путь симлинка (по умолчанию ${LINK_PATH})
  --uninstall      удалить симлинк (bin/xray не трогается)
  -h, --help       эта справка

Переменные: XRAY_VERSION, XRAY_BASE_URL (зеркало релиза).
EOF
}

log()  { printf '==> %s\n' "$*"; }
die()  { printf 'ошибка: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

while (( $# > 0 )); do
    case "$1" in
        --no-xray) DO_XRAY=false; shift ;;
        --no-link) DO_LINK=false; shift ;;
        --link)
            [[ -n "${2:-}" ]] || die "--link требует путь"
            LINK_PATH="$2"; shift 2 ;;
        --uninstall) UNINSTALL=true; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "неизвестная опция: $1 (см. --help)" ;;
    esac
done

# Runs a command as root only when the target directory is not writable.
as_root_if_needed() {
    local dir="$1"; shift
    if [[ -w "$dir" ]]; then
        "$@"
    else
        log "нужны права на $dir — запрашиваю sudo"
        sudo "$@"
    fi
}

install_xray() {
    have curl || die "нужна команда curl"
    have sha256sum || die "нужна команда sha256sum"
    have unzip || have python3 || die "нужен unzip или python3"

    local tmp
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/xraybox-install.XXXXXX")"
    # shellcheck disable=SC2064
    trap "rm -rf -- '$tmp'" EXIT

    log "скачиваю Xray ${XRAY_VERSION}"
    curl -fL --retry 2 --connect-timeout 15 -o "$tmp/$ASSET" "$XRAY_BASE_URL/$ASSET" \
        || die "не удалось скачать $ASSET"
    curl -fL --retry 2 --connect-timeout 15 -o "$tmp/$ASSET.dgst" "$XRAY_BASE_URL/$ASSET.dgst" \
        || die "не удалось скачать $ASSET.dgst"

    log "проверяю SHA-256"
    local expected actual
    expected="$(grep -i '^SHA2-256=' "$tmp/$ASSET.dgst" | grep -oE '[0-9a-fA-F]{64}' | head -n1 | tr 'A-F' 'a-f')"
    [[ -n "$expected" ]] || die "в .dgst нет SHA2-256"
    actual="$(sha256sum "$tmp/$ASSET" | cut -d' ' -f1)"
    [[ "$actual" == "$expected" ]] || die "контрольная сумма не совпала (ожидалась $expected, получено $actual)"

    log "распаковываю"
    mkdir -p "$tmp/x"
    if have unzip; then
        unzip -q "$tmp/$ASSET" -d "$tmp/x"
    else
        python3 -m zipfile -e "$tmp/$ASSET" "$tmp/x"
    fi
    [[ -f "$tmp/x/xray" ]] || die "в архиве нет xray"
    chmod 755 "$tmp/x/xray"

    # Check the new binary runs before it replaces the working one.
    local ver
    ver="$("$tmp/x/xray" version 2>/dev/null | head -n1 || true)"
    [[ -n "$ver" ]] || die "скачанный xray не запускается — bin/xray не изменён"

    local bin="$PROJECT/bin"
    mkdir -p "$bin"
    # Write beside the target and rename: a running xray keeps its old inode.
    install -m 755 "$tmp/x/xray" "$bin/xray.new"
    mv -f "$bin/xray.new" "$bin/xray"
    local dat
    for dat in geoip.dat geosite.dat; do
        if [[ -f "$tmp/x/$dat" ]]; then install -m 644 "$tmp/x/$dat" "$bin/$dat"; fi
    done
    log "установлен: $ver → $bin/xray"
    trap - EXIT
    rm -rf -- "$tmp"
}

link_path_for() { printf '%s' "$LINK_PATH"; }

install_link() {
    local src="$PROJECT/xraybox" target dir
    target="$(link_path_for)"
    dir="$(dirname -- "$target")"
    [[ -x "$src" ]] || die "нет исполняемого $src"

    if [[ -e "$target" && ! -L "$target" ]]; then
        die "$target уже существует и это не симлинк — удалите его или укажите --link"
    fi
    if [[ -L "$target" && "$(readlink -f -- "$target")" == "$src" ]]; then
        log "симлинк уже стоит: $target"
        return 0
    fi
    if [[ ! -d "$dir" ]]; then
        mkdir -p -- "$dir" 2>/dev/null || { log "нужны права на создание $dir — запрашиваю sudo"; sudo mkdir -p -- "$dir"; }
    fi
    as_root_if_needed "$dir" ln -sfn -- "$src" "$target"
    log "симлинк: $target → $src"
    case ":$PATH:" in
        *":$dir:"*) ;;
        *) log "внимание: $dir нет в PATH" ;;
    esac
}

uninstall_link() {
    local target src
    target="$(link_path_for)"
    src="$PROJECT/xraybox"
    if [[ -L "$target" && "$(readlink -f -- "$target")" == "$src" ]]; then
        as_root_if_needed "$(dirname -- "$target")" rm -f -- "$target"
        log "симлинк удалён: $target"
    else
        log "симлинка xraybox здесь нет: $target"
    fi
}

if [[ "$UNINSTALL" == true ]]; then
    uninstall_link
    exit 0
fi

if [[ "$DO_XRAY" == true ]]; then install_xray; fi
if [[ "$DO_LINK" == true ]]; then install_link; fi
log "готово"
