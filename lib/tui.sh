#!/usr/bin/env bash
# shellcheck shell=bash
# gum-based TUI.

TUI_ACTIVE=0
TUI_ALT=0

tui_enter_alt() {
    if [[ -t 1 && "${TERM:-}" != "dumb" ]]; then
        printf '\e[?1049h\e[?25h'
        TUI_ALT=1
    fi
}

tui_leave_alt() {
    if [[ "${TUI_ALT:-0}" == 1 ]]; then
        printf '\e[?1049l'
        TUI_ALT=0
    fi
}

tui_cleanup() {
    TUI_ACTIVE=0
    tui_leave_alt
    printf '\n'
    exit 0
}

tui_need_gum() {
    have gum || die "TUI требует gum. Установите gum или используйте CLI-команды."
    [[ -t 0 && -t 1 ]] || die "TUI запускается только в интерактивном терминале."
}

tui_clear() {
    if [[ "${TUI_ALT:-0}" == 1 ]]; then
        printf '\e[H\e[2J'
    elif [[ -t 1 ]]; then
        clear 2>/dev/null || true
    fi
}

# --- custom menu with cursor-position memory -------------------------------
# gum choose cannot set an initial cursor position, so menus are drawn
# ourselves on /dev/tty. Position is persisted per menu signature in
# $DATA_DIR/menu-pos.tsv so returning from a submenu restores the cursor.

MENU_ITEMS=()

_menu_pos_file() {
    printf '%s/menu-pos.tsv' "${DATA_DIR:-$HOME/.local/share/xraybox}"
}

_menu_pos_get() {
    local f
    f="$(_menu_pos_file)"
    [[ -f "$f" ]] || return 0
    awk -F'\t' -v k="$1" '$1==k {print $2; exit}' "$f"
}

_menu_pos_set() {
    local f k="$1" v="$2" tmp
    f="$(_menu_pos_file)"
    tmp="$f.tmp.$$"
    { [[ -f "$f" ]] && awk -F'\t' -v k="$k" '$1!=k' "$f"
      printf '%s\t%s\n' "$k" "$v"; } >"$tmp" 2>/dev/null && mv "$tmp" "$f"
    rm -f "$tmp"
}

tui_menu_paint() {
    # $1=header $2=start $3=view $4=idx ; items in MENU_ITEMS
    local header="$1" start="$2" view="$3" idx="$4"
    local w maxlen i line pad hint=""
    w="$(ui_width)"
    maxlen=$(( w - 6 )); (( maxlen < 8 )) && maxlen=8
    printf '\r\e[K  %s%s%s%s\n' "$C_ACCENT$C_BOLD" "$(ui_trunc "$header" $(( w - 2 )))" "$C_RESET" ""
    for (( i = start; i < start + view && i < ${#MENU_ITEMS[@]}; i++ )); do
        line="$(ui_trunc "${MENU_ITEMS[$i]}" "$maxlen")"
        if (( i == idx )); then
            pad=$(( w - 4 - $(visible_len "$line") ))
            (( pad < 0 )) && pad=0
            printf '\r\e[K\e[7m  %s%s%*s%s\e[0m\n' "$C_ACCENT" "$line" "$pad" "" "$C_RESET"
        else
            printf '\r\e[K    %s%s\n' "$line" "$C_RESET"
        fi
    done
    (( start > 0 )) && hint="${hint}↑${start} "
    (( start + view < ${#MENU_ITEMS[@]} )) && hint="${hint}↓$(( ${#MENU_ITEMS[@]} - start - view )) "
    printf '\r\e[K  %s%s%s%s\n' "$C_DIM" "$(ui_trunc "${hint}↑/↓ · j/k · Enter — выбрать · Esc/q — отмена" $(( w - 2 )))" "$C_RESET" ""
    printf '\e[J'
}

# drain queued input (key autorepeat backlog) so held keys stop after release
_menu_flush_input() {
    local _
    while IFS= read -rsn1 -t 0.01 _; do :; done
}

tui_menu() {
    local header="$1"; shift
    local -a items=("$@")
    (( ${#items[@]} > 0 )) || return 1

    if [[ ! -t 0 || ! -w /dev/tty ]]; then
        have gum && gum choose --header "$header" --height 18 --cursor "› " \
            --cursor.foreground "$C_ACCENT" \
            --header.foreground "$C_ACCENT" \
            --item.foreground "$THEME_TEXT" \
            --selected.foreground "$C_ACCENT" \
            --selected.background "$THEME_SEL_BG" \
            "${items[@]}" 2>/dev/null && return 0
        return 1
    fi

    local mkey idx
    mkey="$(printf '%s\n' "$header" "${items[@]}" | sha1sum | cut -c1-16)"
    idx="$(_menu_pos_get "$mkey")"
    [[ "$idx" =~ ^[0-9]+$ ]] || idx=0
    (( idx >= ${#items[@]} )) && idx=0

    MENU_ITEMS=("${items[@]}")

    local rows view start drawn=0 k k2 k3 k4 kc c j cand vis
    local n=${#items[@]}
    start=0

    local cols last_sig="" flush
    while true; do
        local sz; sz="$(ui_term_size)"
        rows="${sz%% *}"; cols="${sz##* }"
        [[ "$rows" =~ ^[0-9]+$ ]] || rows=24
        [[ "$cols" =~ ^[0-9]+$ ]] || cols=80
        (( rows < 12 )) && rows=12
        view=$(( rows - 9 ))
        (( view < 4 )) && view=4
        (( view > n )) && view=$n
        if (( idx < start )); then start=$idx; fi
        if (( idx >= start + view )); then start=$(( idx - view + 1 )); fi
        if (( start + view > n )); then start=$(( n - view )); (( start < 0 )) && start=0; fi

        local sig="$rows:$cols:$start:$view:$idx"
        if [[ "$sig" != "$last_sig" || $drawn -eq 0 ]]; then
            {
                (( drawn > 0 )) && printf '\e[%dA' "$drawn"
                tui_menu_paint "$header" "$start" "$view" "$idx"
            } > /dev/tty
            vis=$(( n - start )); (( vis > view )) && vis=$view
            drawn=$(( vis + 2 ))
            last_sig="$sig"
        fi

        flush=0
        IFS= read -rsn1 -d '' k || { _menu_pos_set "$mkey" "$idx"; printf '\e[%dA\r\e[J' "$drawn" > /dev/tty; return 1; }
        case "$k" in
            $'\e')
                IFS= read -rsn1 -t 0.05 k2 || k2=""
                if [[ "$k2" == "[" || "$k2" == "O" ]]; then
                    IFS= read -rsn1 -t 0.05 k3 || k3=""
                    if [[ "$k3" =~ ^[0-9]$ ]]; then
                        k4="$k3"
                        while IFS= read -rsn1 -t 0.02 k3 && [[ "$k3" != "~" ]]; do k4+="$k3"; done
                        k3="$k4~"
                    fi
                    case "$k3" in
                        A|k) (( idx = (idx - 1 + n) % n )); flush=1 ;;
                        B|j) (( idx = (idx + 1) % n )); flush=1 ;;
                        H|1~|7~|g) idx=0; flush=1 ;;
                        F|4~|8~|G) idx=$(( n - 1 )); flush=1 ;;
                        5~) (( idx = idx - view < 0 ? 0 : idx - view )); flush=1 ;;
                        6~) (( idx = idx + view >= n ? n - 1 : idx + view )); flush=1 ;;
                    esac
                else
                    # lone Esc or Esc+key -> cancel
                    _menu_pos_set "$mkey" "$idx"
                    printf '\e[%dA\r\e[J' "$drawn" > /dev/tty
                    return 1
                fi
                ;;
            $'\r'|$'\n')
                _menu_pos_set "$mkey" "$idx"
                printf '\e[%dA\r\e[J' "$drawn" > /dev/tty
                printf '%s\n' "${items[$idx]}"
                return 0
                ;;
            q|Q)
                _menu_pos_set "$mkey" "$idx"
                printf '\e[%dA\r\e[J' "$drawn" > /dev/tty
                return 1
                ;;
            j|$'\x0e') (( idx = (idx + 1) % n )); flush=1 ;;
            k|$'\x10') (( idx = (idx - 1 + n) % n )); flush=1 ;;
            g) idx=0; flush=1 ;;
            G) idx=$(( n - 1 )); flush=1 ;;
            *)
                # type-ahead on printable ASCII: jump to next matching item
                kc=$(printf '%d' "'$k" 2>/dev/null || echo 0)
                if (( kc >= 32 && kc <= 126 )); then
                    c="${k,,}"
                    for (( j = 1; j <= n; j++ )); do
                        cand=$(( (idx + j) % n ))
                        if [[ "${items[$cand]^^}" == "$c"* ]]; then
                            idx=$cand; flush=1; break
                        fi
                    done
                fi
                ;;
        esac
        (( flush )) && _menu_flush_input
    done
}

tui_header() {
    local state_line active tun mixed api n subs uptime active_name w
    n="$(server_count)"
    subs="$(jq -r '.subscriptions | length' "$STATE_FILE" 2>/dev/null || echo 0)"
    active="$(active_id)"
    mixed="$(setting_get mixed_port)"; [[ -n "$mixed" ]] || mixed=12080
    api="$(setting_get api_port)"; [[ -n "$api" ]] || api=10085
    tun="$(setting_get tun)"
    if [[ "$tun" == "true" ]]; then
        tun="${C_GREEN}${ICON_DOT} TUN ON${C_RESET}"
    else
        tun="${C_DIM}${ICON_RING} TUN OFF${C_RESET}"
    fi
    if is_running; then
        uptime="$(process_uptime 2>/dev/null || echo '—')"
        state_line="${C_GREEN}${ICON_DOT} запущен${C_RESET} (PID $(read_pid), uptime $uptime)"
    else
        state_line="${C_DIM}${ICON_RING} остановлен${C_RESET}"
    fi
    active_name="—"
    if [[ -n "$active" ]]; then
        active_name="$(jq -r --arg id "$active" '.servers[]|select(.id==$id)|.name' "$STATE_FILE" 2>/dev/null | head -n1)"
        [[ -n "$active_name" ]] || active_name="—"
    fi
    w="$(ui_width)"
    ui_box_top "xraybox $VERSION" "$w"
    ui_box_row "Xray: $state_line   $tun" "$w"
    ui_box_row "Активный: ${C_ACCENT}${active_name}${C_RESET}" "$w"
    ui_box_row "Серверов: $n   Подписок: $subs" "$w"
    ui_box_row "Прокси: 127.0.0.1:$mixed   API: 127.0.0.1:$api" "$w"
    ui_box_row "${C_DIM}↑/↓ выбор · Enter ОК · Esc назад${C_RESET}" "$w"
    ui_box_bottom "$w"
}

tui_pause() {
    [[ -t 0 ]] || return 0
    printf '\n%s' "${C_DIM}Enter — продолжить...${C_RESET}"
    read -r _ || true
}

tui_choose_server_prompt() {
    # Список сортирован по пингу, выбор возвращается по id сервера.
    local header="$1"
    local -a labels=()
    local -A id_by_label=()
    local id idx mark name transport security host port ping_ms ping_str label selection

    while IFS=$'\x1f' read -r id idx mark name transport security host port ping_ms; do
        [[ -n "$id" ]] || continue
        if [[ ! "$ping_ms" =~ ^-?[0-9]+$ ]]; then
            ping_str="—"
        elif (( ping_ms <= 0 )); then
            ping_str="✗"
        else
            ping_str="${ping_ms} ms"
        fi
        printf -v label '%s. [%s] %s · %s · %s/%s · %s:%s' \
            "$idx" "$mark" "$name" "$ping_str" \
            "$transport" "$security" "$host" "$port"
        labels+=("$label")
        id_by_label["$label"]="$id"
    done < <(jq -r '
        def pingnum:
            (.ping // null) as $p
            | if ($p | type) == "number" then $p
              elif ($p | type) == "string" then ($p | tonumber? // null)
              else null end;
        (.settings.active // "") as $active
        | .servers
        | to_entries
        | map({idx: (.key + 1), srv: .value})
        | sort_by(.srv |
            pingnum as $p
            | if $p == null then [1, 0]
              elif $p > 0 then [0, $p]
              else [2, 0] end)
        | .[]
        | [
            .srv.id,
            (.idx | tostring),
            (if .srv.id == $active then "●" else " " end),
            (.srv.name // ""),
            (.srv.transport // "tcp"),
            (.srv.security // "none"),
            (.srv.host // ""),
            (.srv.port // 0 | tostring),
            (.srv.ping // "" | tostring)
          ] | join("\u001f")
    ' "$STATE_FILE" 2>/dev/null)

    if (( ${#labels[@]} == 0 )); then
        ui_warn "Серверов нет. Сначала добавьте ключ." >&2
        return 1
    fi
    labels+=("← Назад")

    selection="$(gum filter \
        --header "$header · введите для поиска, Enter — ОК, Esc — назад" \
        --placeholder "Поиск сервера…" \
        --prompt "› " \
        --indicator "${ICON_PLAY} " \
        --height 22 \
        --indicator.foreground "$THEME_ACCENT" \
        --header.foreground "$THEME_ACCENT" \
        --text.foreground "$THEME_TEXT" \
        --cursor-text.foreground "$THEME_ACCENT" \
        --match.foreground "$THEME_ACCENT" \
        --prompt.foreground "$THEME_ACCENT" \
        --placeholder.foreground "$THEME_DIM" \
        "${labels[@]}")" || return 1

    [[ -n "$selection" && "$selection" != "← Назад" ]] || return 1
    id="${id_by_label[$selection]:-}"
    [[ -n "$id" ]] || return 1
    printf '%s' "$id"
}

tui_maybe_start_xray() {
    if ! is_running; then
        if gum confirm --affirmative "Запустить" --negative "Позже" "Xray не запущен. Запустить сейчас?"; then
            (start_xray) || true
        fi
    fi
}

tui_pick_server() {
    local have_pings
    have_pings="$(jq '[.servers[] | select((.ping // null) != null)] | length' "$STATE_FILE" 2>/dev/null)"
    if [[ "${have_pings:-0}" == "0" ]]; then
        tui_clear
        ui_spin_run "Проверяю TCP-пинг…" ping_all_servers tcp quiet || true
    fi

    local idx
    idx="$(tui_choose_server_prompt "Выберите сервер (сортировка по пингу)")" || return 0
    if ! (use_server "$idx"); then
        tui_pause
        return 0
    fi
    tui_maybe_start_xray
    tui_pause
}

tui_ping_all() {
    tui_clear
    ui_spin_run "Проверяю TCP-пинг всех серверов…" ping_all_servers tcp || true
    tui_pause
}

tui_ping_active_http() {
    tui_clear
    local id
    id="$(active_id)"
    if [[ -z "$id" ]]; then
        ui_warn "Активный сервер не выбран."
    elif ! is_running; then
        ui_warn "Для реальной проверки через туннель сначала запустите Xray."
    else
        ui_spin_run "Проверяю через туннель…" ping_server_http "$id" || true
    fi
    tui_pause
}

tui_auto_fastest() {
    tui_clear
    if ! ui_spin_run "Ищу самый быстрый сервер…" auto_select_fastest; then
        tui_pause
        return 0
    fi
    tui_maybe_start_xray
    tui_pause
}

tui_remove_server() {
    local idx srv
    idx="$(tui_choose_server_prompt "Удалить сервер")" || return 0
    srv="$(resolve_server "$idx" 2>/dev/null)" || return 0
    if ! gum confirm --affirmative "Удалить" --negative "Отмена" \
        "Удалить «$(jq -r '.name' <<<"$srv")»?"; then
        return 0
    fi
    (remove_server "$idx") || true
    if [[ "$(server_count)" == "0" ]] && is_running; then
        if gum confirm --affirmative "Остановить" --negative "Оставить" "Серверов не осталось. Остановить Xray?"; then
            (stop_xray) || true
        fi
    fi
    tui_pause
}

tui_rename_server() {
    local idx srv newname
    idx="$(tui_choose_server_prompt "Переименовать сервер")" || return 0
    srv="$(resolve_server "$idx" 2>/dev/null)" || return 0
    newname="$(gum input --header "Новое имя" --value "$(jq -r '.name' <<<"$srv")" --width 70)" || return 0
    [[ -n "$(trim "$newname")" ]] || return 0
    (rename_server "$idx" "$newname") || true
    tui_pause
}

# gum draws its UI on stderr: never redirect it, or the prompt is invisible.
# Exit 1 = user cancelled (Esc); anything else = real failure, report it.
_gum_failed() {
    local rc="$1" what="$2"
    (( rc == 1 )) && return 0
    ui_err "Не удалось открыть «$what» (gum, код $rc). Проверьте терминал и версию gum."
    tui_pause
    return 1
}

_gum_text_width() {
    local w
    w="$(ui_width)"
    (( w - 4 < 20 )) && w=24 || w=$(( w - 4 ))
    printf '%s' "$w"
}

tui_add_key() {
    local text rc w
    w="$(_gum_text_width)"
    tui_clear
    # gum write submits on Enter; Alt+Enter / Ctrl+J insert a newline.
    text="$(gum write --header "Вставьте vless:// ключ(и). Enter — сохранить · Alt+Enter — новая строка · Esc — отмена" \
        --placeholder "vless://…" --height 8 --width "$w")"
    rc=$?
    if (( rc != 0 )); then
        _gum_failed "$rc" "ввод ключа" || true
        return 0
    fi
    [[ -n "$(trim "$text")" ]] || return 0
    (import_uri_text "$text" manual) || true
    tui_pause
}

tui_import_file() {
    local how path rc w
    how="$(tui_menu "Импорт ключей" \
        "Проводник — выбрать файл" \
        "Ввести путь к файлу" \
        "Назад")" || return 0
    tui_clear
    case "$how" in
        "Проводник — выбрать файл")
            path="$(gum file --file --all --height 15 --header "Файл с vless:// ключами или base64-подпиской (Esc — отмена)" "$HOME")"
            rc=$?
            (( rc == 0 )) || { _gum_failed "$rc" "проводник" || true; return 0; }
            ;;
        "Ввести путь к файлу")
            w="$(_gum_text_width)"
            path="$(gum input --header "Путь к файлу с ключами (Enter — ОК, Esc — отмена)" \
                --placeholder "~/keys.txt или /path/to/sub.txt" --width "$w")"
            rc=$?
            (( rc == 0 )) || { _gum_failed "$rc" "ввод пути" || true; return 0; }
            path="$(trim "$path")"
            [[ "$path" == "~"* ]] && path="${path/#\~/$HOME}"
            ;;
        *) return 0 ;;
    esac
    [[ -n "$path" ]] || return 0
    if [[ ! -f "$path" || ! -r "$path" ]]; then
        ui_err "Файл не найден или недоступен: $path"
        tui_pause
        return 0
    fi
    if [[ ! -s "$path" ]]; then
        ui_err "Файл пуст: $path"
        tui_pause
        return 0
    fi
    (add_from_file "$path" manual) || true
    tui_pause
}

tui_live() {
    local refresh=2 ping_every=5 tick=0 key
    while [[ "${TUI_ACTIVE:-0}" == 1 ]]; do
        tui_clear
        tui_header
        printf '\n'
        ui_box_top "Live монитор" "$(ui_width)"
        ui_box_row "${C_DIM}обновление каждые ${refresh}с · пинг каждые ${ping_every}с · q/Esc — назад${C_RESET}" "$(ui_width)"
        printf '\n'
        list_servers
        ui_box_bottom "$(ui_width)"
        if (( tick % ping_every == 0 )); then
            (ping_all_servers tcp quiet) >/dev/null 2>&1 &
        fi
        tick=$((tick + 1))
        # wait refresh seconds; q/Esc/Enter exits back to the menu
        IFS= read -rsn1 -t "$refresh" key || true
        case "$key" in q|Q|$'\e'|$'\r'|$'\n') TUI_ACTIVE=0 ;; esac
    done
}

tui_server_menu() {
    while true; do
        tui_clear
        tui_header
        local choice
        if ! choice="$(tui_menu "Серверы" \
            "Live монитор" \
            "Выбрать / переключить сервер" \
            "Автоматически выбрать самый быстрый" \
            "Проверить пинг всех (TCP)" \
            "Проверить активный сервер через Xray (HTTP)" \
            "Добавить ключ" \
            "Импорт из файла" \
            "Подписки" \
            "Удалить сервер" \
            "Переименовать сервер" \
            "Назад")"; then
            return 0
        fi
        case "$choice" in
            "Live монитор") tui_live ;;
            "Выбрать / переключить сервер") tui_pick_server ;;
            "Автоматически выбрать самый быстрый") tui_auto_fastest ;;
            "Проверить пинг всех (TCP)") tui_ping_all ;;
            "Проверить активный сервер через Xray (HTTP)") tui_ping_active_http ;;
            "Добавить ключ") tui_add_key ;;
            "Импорт из файла") tui_import_file ;;
            "Подписки") tui_subscriptions ;;
            "Удалить сервер") tui_remove_server ;;
            "Переименовать сервер") tui_rename_server ;;
            "Назад") return 0 ;;
        esac
    done
}

tui_subscriptions() {
    local choice
    while true; do
        tui_clear
        tui_header
        if ! choice="$(tui_menu "Подписки" \
            "Список подписок" \
            "Добавить подписку" \
            "Обновить все" \
            "Обновить одну" \
            "Удалить подписку" \
            "Назад")"; then
            return 0
        fi
        case "$choice" in
            "Список подписок")
                tui_clear
                (subscription_list)
                tui_pause
                ;;
            "Добавить подписку")
                local url name
                url="$(gum input --header "URL подписки" --placeholder "https://…" --width 90)" || continue
                [[ -n "$(trim "$url")" ]] || continue
                name="$(gum input --header "Имя (пусто — авто)" --width 50)" || true
                tui_clear
                ui_spin_run "Загружаю подписку…" subscription_add "$(trim "$url")" "$(trim "$name")" || true
                tui_pause
                ;;
            "Обновить все")
                tui_clear
                ui_spin_run "Обновляю подписки…" subscription_update_all || true
                tui_pause
                ;;
            "Обновить одну")
                local n labels=() selection idx sub_name
                n="$(jq -r '.subscriptions|length' "$STATE_FILE")"
                if (( n == 0 )); then
                    ui_warn "Подписок нет"
                    tui_pause
                    continue
                fi
                while IFS=$'\t' read -r idx sub_name; do
                    labels+=("$idx — $sub_name")
                done < <(jq -r '.subscriptions[] | [.id, .name] | @tsv' "$STATE_FILE")
                labels+=("← Назад")
                if ! selection="$(tui_menu "Обновить подписку" "${labels[@]}")"; then
                    continue
                fi
                [[ "$selection" != "← Назад" ]] || continue
                idx="${selection%% — *}"
                tui_clear
                ui_spin_run "Обновляю подписку…" subscription_update_one "$idx" || true
                tui_pause
                ;;
            "Удалить подписку")
                local n labels=() selection idx sub_name
                n="$(jq -r '.subscriptions|length' "$STATE_FILE")"
                if (( n == 0 )); then
                    ui_warn "Подписок нет"
                    tui_pause
                    continue
                fi
                while IFS=$'\t' read -r idx sub_name; do
                    labels+=("$idx — $sub_name")
                done < <(jq -r '.subscriptions[] | [.id, .name] | @tsv' "$STATE_FILE")
                labels+=("← Назад")
                if ! selection="$(tui_menu "Удалить подписку" "${labels[@]}")"; then
                    continue
                fi
                [[ "$selection" != "← Назад" ]] || continue
                idx="${selection%% — *}"
                if gum confirm --affirmative "Удалить" --negative "Отмена" "Удалить подписку $idx? Серверы останутся."; then
                    (subscription_remove "$idx") || true
                fi
                tui_pause
                ;;
            "Назад") return 0 ;;
        esac
    done
}

tui_tun() {
    local tun
    tun="$(setting_get tun)"; [[ "$tun" == "true" ]] || tun=false
    if [[ "$tun" == "true" ]]; then
        if ! gum confirm --affirmative "Выключить" --negative "Оставить" "TUN сейчас включён. Выключить?"; then
            return 0
        fi
        state_update '.settings.tun = false' || { ui_err "Не удалось сохранить"; return 0; }
        if is_running; then
            if gum confirm --affirmative "Перезапустить" --negative "Позже" "Для применения TUN нужен перезапуск Xray. Сделать сейчас?"; then
                (restart_xray) || true
            fi
        else
            (tun_cleanup_routes) || true
            ui_ok "TUN выключен"
        fi
    else
        ui_warn "TUN в Xray требует root/sudo и меняет системный default route."
        if ! gum confirm --affirmative "Включить" --negative "Отмена" "Включить TUN?"; then
            return 0
        fi
        state_update '.settings.tun = true' || { ui_err "Не удалось сохранить"; return 0; }
        if ! (ensure_sudo); then
            state_update '.settings.tun = false' || true
            ui_err "Без root TUN включить нельзя."
            tui_pause
            return 0
        fi
        if is_running; then
            if gum confirm --affirmative "Перезапустить" --negative "Позже" "Перезапустить Xray с TUN сейчас?"; then
                (restart_xray) || true
            fi
        fi
    fi
    tui_pause
}

tui_settings() {
    while true; do
        tui_clear
        tui_header
        local choice
        if ! choice="$(tui_menu "Настройки" \
            "Mixed-порт" \
            "API-порт" \
            "Уровень логов" \
            "Разрешить LAN" \
            "TUN: имя / MTU / gateway" \
            "Домены напрямую" \
            "Прокси для подписок" \
            "Автообновление подписок (ч)" \
            "Тема оформления" \
            "Nerd Font иконки" \
            "Назад")"; then
            return 0
        fi
        local val old changed=false other old_settings out
        old_settings="$(jq -c '.settings' "$STATE_FILE" 2>/dev/null)"
        [[ -n "$old_settings" ]] || old_settings='{}'
        case "$choice" in
            "Mixed-порт")
                old="$(setting_get mixed_port)"
                other="$(setting_get api_port)"
                val="$(gum input --header "Mixed HTTP/SOCKS порт" --value "$old" --width 20)" || continue
                val="$(trim "$val")"
                is_uint "$val" && (( val > 0 && val < 65536 )) || { ui_err "Некорректный порт"; tui_pause; continue; }
                [[ "$val" != "$other" ]] || { ui_err "Порт совпадает с API-портом"; tui_pause; continue; }
                if is_running && [[ "$val" != "$old" ]] && port_open 127.0.0.1 "$val"; then
                    ui_err "Порт $val уже занят"; tui_pause; continue
                fi
                state_update '.settings.mixed_port = $v' --argjson v "$val" && changed=true
                ;;
            "API-порт")
                old="$(setting_get api_port)"
                other="$(setting_get mixed_port)"
                val="$(gum input --header "Xray API порт" --value "$old" --width 20)" || continue
                val="$(trim "$val")"
                is_uint "$val" && (( val > 0 && val < 65536 )) || { ui_err "Некорректный порт"; tui_pause; continue; }
                [[ "$val" != "$other" ]] || { ui_err "Порт совпадает с Mixed-портом"; tui_pause; continue; }
                if is_running && [[ "$val" != "$old" ]] && port_open 127.0.0.1 "$val"; then
                    ui_err "Порт $val уже занят"; tui_pause; continue
                fi
                state_update '.settings.api_port = $v' --argjson v "$val" && changed=true
                ;;
            "Уровень логов")
                old="$(setting_get log_level)"
                val="$( tui_menu "Уровень логов" debug info warning error none )" || continue
                state_update '.settings.log_level = $v' --arg v "$val" && changed=true
                ;;
            "Разрешить LAN")
                old="$(setting_get allow_lan)"
                if gum confirm --affirmative "Да" --negative "Нет" "Слушать mixed-прокси на 0.0.0.0? (сейчас $old)"; then
                    state_update '.settings.allow_lan = true' && changed=true
                else
                    state_update '.settings.allow_lan = false' && changed=true
                fi
                ;;
            "TUN: имя / MTU / gateway")
                local name mtu gw metric
                name="$(setting_get tun_name)"; mtu="$(setting_get tun_mtu)"
                gw="$(setting_get tun_gateway)"; metric="$(setting_get tun_metric)"
                name="$(gum input --header "Имя TUN-интерфейса (до 15 симв.)" --value "$name" --width 30)" || continue
                name="$(trim "$name")"
                [[ "$name" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]{0,14}$ ]] || { ui_err "Имя TUN: до 15 символов [A-Za-z0-9_.-]"; tui_pause; continue; }
                mtu="$(gum input --header "MTU (576..65535)" --value "$mtu" --width 12)" || continue
                mtu="$(trim "$mtu")"
                is_uint "$mtu" && (( mtu >= 576 && mtu <= 65535 )) || { ui_err "MTU должен быть 576..65535"; tui_pause; continue; }
                gw="$(gum input --header "Gateway CIDR (IPv4)" --value "$gw" --width 30)" || continue
                gw="$(trim "$gw")"
                [[ "$gw" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/[0-9]+$ ]] && is_ipv4_cidr "$gw" || { ui_err "Нужен IPv4 CIDR, например 172.19.0.1/30"; tui_pause; continue; }
                metric="$(gum input --header "Metric default route" --value "$metric" --width 12)" || continue
                metric="$(trim "$metric")"
                is_uint "$metric" || { ui_err "Metric должен быть числом"; tui_pause; continue; }
                state_update '.settings.tun_name=$n | .settings.tun_mtu=$m | .settings.tun_gateway=$g | .settings.tun_metric=$x' \
                    --arg n "$name" --argjson m "$mtu" --arg g "$gw" --argjson x "$metric" && changed=true
                ;;
            "Домены напрямую")
                old="$(jq -r '.settings.direct_domains | join(", ")' "$STATE_FILE")"
                val="$(gum input --header "Домены через direct (через запятую)" --value "$old" --width 90)" || continue
                local arr
                arr="$(jq -cn --arg s "$val" '$s | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length>0))')"
                state_update '.settings.direct_domains = $a' --argjson a "$arr" && changed=true
                ;;
            "Прокси для подписок")
                old="$(setting_get sub_proxy)"; [[ -n "$old" ]] || old=auto
                val="$( tui_menu "Режим загрузки подписок (сейчас $old)" \
                    "auto — напрямую, через свой Xray, затем временный Xray" \
                    "direct — только напрямую" \
                    "own — только через запущенный Xray" \
                    "tmp — только через временный Xray" \
                    "env — через переменные окружения" )" || continue
                val="${val%% *}"
                case "$val" in auto|direct|own|tmp|env) ;; *) continue ;; esac
                state_update '.settings.sub_proxy = $v' --arg v "$val" && changed=true
                ;;
            "Автообновление подписок (ч)")
                old="$(setting_get update_interval)"; [[ -n "$old" ]] || old=0
                val="$(gum input --header "Интервал автообновления подписок, часов (0 — выкл)" --value "$old" --width 12)" || continue
                val="$(trim "$val")"
                is_uint "$val" && (( val <= 8760 )) || { ui_err "Нужно целое 0..8760"; tui_pause; continue; }
                state_update '.settings.update_interval = $v' --argjson v "$val" && changed=true
                ;;
            "Тема оформления")
                old="$(setting_get theme)"; [[ -n "$old" ]] || old=catppuccin
                val="$( tui_menu "Тема (сейчас $old)" \
                    "catppuccin — мягкая пастель" \
                    "tokyo — неоновая синева" \
                    "gruvbox — тёплая ретро" \
                    "noctalia — цвета из обоев Noctalia" )" || continue
                val="${val%% *}"
                case "$val" in catppuccin|tokyo|gruvbox|noctalia) ;; *) continue ;; esac
                state_update '.settings.theme = $v' --arg v "$val" && changed=true
                load_theme "$val"
                ;;
            "Nerd Font иконки")
                old="$(setting_get nerd_fonts)"; [[ "$old" == "true" ]] && old="вкл" || old="выкл"
                if gum confirm --affirmative "Вкл" --negative "Выкл" "Использовать Nerd Font иконки? (сейчас $old)"; then
                    state_update '.settings.nerd_fonts = true' && changed=true
                else
                    state_update '.settings.nerd_fonts = false' && changed=true
                fi
                load_theme
                ;;
            "Назад") return 0 ;;
        esac
        if [[ "$changed" == true ]]; then
            if out="$(generate_config quiet 2>&1)"; then
                ui_ok "Настройки сохранены"
            else
                # Never leave state.json with settings that Xray rejects.
                state_update '.settings = $s' --argjson s "$old_settings" >/dev/null 2>&1 || true
                load_theme
                generate_config quiet >/dev/null 2>&1 || true
                ui_err "Конфиг не прошёл проверку — изменения отменены"
                printf '%s\n' "$out" | tail -n 5 >&2
            fi
            if is_running; then
                if gum confirm --affirmative "Перезапустить" --negative "Позже" "Перезапустить Xray для применения?"; then
                    (restart_xray) || true
                fi
            fi
        fi
        tui_pause
    done
}

tui_status() {
    tui_clear
    (status_xray) || true
    msg ""
    (api_status) 2>/dev/null || true
    msg ""
    (config_summary) || true
    tui_pause
}

tui_log() {
    tui_clear
    if [[ -f "$XRAY_LOG" ]]; then
        local content
        content="$(show_log 300)"
        if have gum && [[ -t 1 ]]; then
            printf '%s\n' "$content" | gum pager --height 25 || true
        else
            printf '%s\n' "$content"
        fi
    else
        ui_warn "Журнал пока пуст"
    fi
    tui_pause
}

tui_config() {
    tui_clear
    (config_summary) || true
    msg ""
    ui_warn "Ниже — конфиг без UUID/ключей."
    local content
    content="$(config_redacted)"
    if have gum && [[ -t 1 ]]; then
        printf '%s\n' "$content" | gum pager --height 25 || true
    else
        printf '%s\n' "$content" | head -n 100
    fi
    tui_pause
}

tui_doctor() {
    tui_clear
    ui_spin_run "Диагностика…" doctor || true
    tui_pause
}

tui_main() {
    tui_need_gum
    init_data
    require_runtime
    load_theme
    TUI_ACTIVE=1
    tui_enter_alt
    trap 'tui_cleanup' INT TERM
    trap 'tui_leave_alt' EXIT
    subscriptions_auto_update_bg
    while true; do
        tui_clear
        tui_header
        local choice
        if ! choice="$(tui_menu "Главное меню" \
            "Серверы / переключить" \
            "Запустить Xray" \
            "Остановить Xray" \
            "Перезапустить Xray" \
            "Добавить ключ" \
            "Импорт из файла" \
            "Подписки" \
            "TUN вкл/выкл" \
            "Настройки" \
            "Статус" \
            "Журнал" \
            "Конфиг" \
            "Диагностика" \
            "Выход")"; then
            TUI_ACTIVE=0
            exit 0
        fi
        case "$choice" in
            "Серверы / переключить") tui_server_menu ;;
            "Запустить Xray")
                tui_clear
                if is_running; then ui_info "Xray уже запущен"; else (start_xray) || true; fi
                tui_pause
                ;;
            "Остановить Xray")
                if is_running; then
                    if gum confirm --affirmative "Остановить" --negative "Отмена" "Остановить Xray?"; then
                        (stop_xray) || true
                    fi
                else
                    ui_info "Xray уже остановлен"
                fi
                tui_pause
                ;;
            "Перезапустить Xray")
                if gum confirm --affirmative "Перезапустить" --negative "Отмена" "Перезапустить Xray?"; then
                    tui_clear
                    (restart_xray) || true
                    tui_pause
                fi
                ;;
            "Добавить ключ") tui_add_key ;;
            "Импорт из файла") tui_import_file ;;
            "Подписки") tui_subscriptions ;;
            "TUN вкл/выкл") tui_tun ;;
            "Настройки") tui_settings ;;
            "Статус") tui_status ;;
            "Журнал") tui_log ;;
            "Конфиг") tui_config ;;
            "Диагностика") tui_doctor ;;
            "Выход") TUI_ACTIVE=0; exit 0 ;;
        esac
    done
}
