# xraybox

Лёгкий менеджер [Xray](https://github.com/XTLS/Xray-core) для Linux: терминальный (CLI + TUI), без Electron и без тяжёлых GUI-клиентов.

## Зачем

Обычные VPN-клиенты с графическим интерфейсом часто занимают сотни мегабайт оперативки, хотя по сути просто запускают Xray и показывают список серверов. На слабой машине это заметно.

xraybox делает то же самое, но минимально:

- **Xray — единственный процесс в памяти.** Сам xraybox — это bash-скрипт, он не висит в фоне.
- **Переключение серверов на лету** через Xray API, без перезапуска.
- **Подписки** (base64-список и Clash YAML) с автообновлением.
- **Работает без внешних прокси.** Подписки обновляются напрямую, через себя или через временный Xray — переменные окружения не нужны.

## Что умеет

- Импорт ключей `vless://` (XHTTP, REALITY, TLS, WS, gRPC, TCP) — по одному, из файла или из подписки.
- Подписки: добавление, обновление всех/одной, синхронизация (пропавшие с сервера ключи удаляются, только после успешной загрузки).
- Список серверов с TCP-пингом и реальной проверкой через туннель.
- Автовыбор самого быстрого сервера.
- TUN-режим (опционально, нужен root/sudo).
- Диагностика: `xraybox doctor`.
- TUI на `gum` с темами (catppuccin, tokyo, gruvbox, noctalia — цвета из обоев через Noctalia).

## Требования

- Linux
- `bash`, `jq`, `curl`, `base64`, `sha1sum`, `flock`, `timeout`
- Бинарник Xray в `bin/xray` (ставится `./install.sh`, в git не хранится)
- Опционально: `gum` (для TUI), `python3` с `PyYAML` (для Clash-подписок), `ip`/`ss` (для TUN и диагностики)

## Быстрый старт

```bash
# 1. установка: Xray v26.11.9 в bin/ (с проверкой SHA-256) и симлинк xraybox в /usr/local/bin
./install.sh

# 2. добавить ключ или подписку
xraybox add 'vless://...'
xraybox sub add 'https://provider.example/sub' --name мой

# 3. запустить
xraybox start
xraybox list
xraybox use 3

# 4. или открыть TUI
xraybox
```

Опции установщика: `--no-xray` (не качать ядро), `--no-link` (без симлинка), `--link PATH` (свой путь симлинка), `--uninstall` (удалить симлинк). Версию Xray можно сменить переменной `XRAY_VERSION`.

Прокси после запуска: `127.0.0.1:12080` (mixed HTTP/SOCKS), API: `127.0.0.1:10085`. Порты меняются через `xraybox settings set`.

## Основные команды

| Команда | Что делает |
|---|---|
| `xraybox add 'vless://…'` | добавить ключ |
| `xraybox sub add URL` / `sub update` | подписка |
| `xraybox list` | список серверов |
| `xraybox use N` | переключить сервер (`--force` — без проверки доступности) |
| `xraybox fastest` | выбрать самый быстрый |
| `xraybox start` / `stop` / `restart` / `status` | управление Xray |
| `xraybox tun on` / `off` | TUN-режим |
| `xraybox settings show` / `set KEY VALUE` | настройки |
| `xraybox doctor [--subs]` | диагностика |

Полный список — `xraybox help`.

## Где что лежит

- `xraybox` — точка входа (CLI)
- `lib/` — модули: парсинг ключей (`uri.sh`), конфиг Xray (`config.sh`), серверы и подписки (`servers.sh`), процесс (`process.sh`), TUI (`tui.sh`), общее (`common.sh`)
- `data/` — состояние и логи (`state.json` с секретами, chmod 600; в git не попадает)
- `tests/` — тесты: `bash tests/run.sh`

## Ограничения

- Только Linux и только Xray (VLESS). Shadowsocks, Trojan и VMess как outbound не поддерживаются.
- Зарегистрированные в Clash подписки разбираются только для `vless`-прокси.
- TUI требует `gum` и интерактивного терминала; CLI работает без него.

## Лицензия

Личный проект, без гарантий. Xray — под своей лицензией.
