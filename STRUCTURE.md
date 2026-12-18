# Структура проекта xraybox

```
xraybox/                корень проекта
├── xraybox             главный исполняемый скрипт (точка входа)
├── install.sh          установщик: Xray в bin/ + симлинк в PATH
├── README.md           описание и быстрый старт
├── STRUCTURE.md        этот файл
├── bin/
│   ├── xray            бинарник Xray (не в git)
│   └── .gitkeep
├── lib/                вся логика по модулям
│   ├── common.sh       утилиты, темы, state.json, подписки, список
│   ├── uri.sh          парсинг vless:// ссылок
│   ├── config.sh       генерация data/config.json для Xray
│   ├── outbound.jq     jq-шаблон одного outbound'а Xray
│   ├── servers.sh      серверы, подписки, переключение, пинг
│   ├── process.sh      запуск/остановка Xray, TUN, статус, doctor
│   └── tui.sh          всё меню и интерактивный интерфейс (gum)
└── data/               рабочее состояние (создаётся при запуске, не в git)
    ├── state.json      серверы, подписки, настройки (главный файл данных)
    ├── config.json     сгенерированный конфиг Xray
    ├── process.json    pid/время старта Xray
    ├── xray.pid        PID процесса
    ├── menu-pos.tsv    запомненные позиции курсора в меню
    ├── logs/           журнал Xray
    └── .lock и временные .ping.*/.spin.*
```

## Что где править

- **`xraybox`** — CLI-команды (`add`, `sub`, `use`, `ping`, `tun`, `settings`, `doctor`, `tui`…), справка `usage()`, разбор аргументов и список настроек. Сюда — если добавляешь новую команду или меняешь поведение CLI.
- **`lib/uri.sh`** — разбор `vless://` (uuid, host, port, transport, security, reality, sni и т.п.). Менять при поддержке новых параметров ключей.
- **`lib/servers.sh`** — запись серверов в state, импорт ключей/файлов, подписки (добавление, обновление, Clash YAML), удаление, `use_server`, TCP/HTTP пинг, авто-выбор быстрого.
- **`lib/config.sh`** + **`lib/outbound.jq`** — сборка `data/config.json` (inbounds, outbounds, routing, DNS, API, TUN). Если Xray не принимает конфиг или нужно новое поле протокола — сюда.
- **`lib/process.sh`** — `start_xray`/`stop_xray`/`restart`, проверка PID, TUN-маршруты, health-check, логи, `status`, `doctor`.
- **`lib/tui.sh`** — весь интерфейс: главное меню, меню «Серверы», выбор сервера (`tui_choose_server_prompt`), добавление/импорт ключей, live-вкладка, настройки, темы. Правки внешнего вида и меню — здесь.
- **`lib/common.sh`** — общий фундамент: темы/цвета (`load_theme`, `noctalia`), рисование рамок и отступов (`ui_*`, `visible_len`, `ui_pad_*`), `init_data` (создание/миграция state), `state_update`/`state_get`, `server_label` (строка сервера в списках), `list_servers` (таблица), `fetch_url` (скачивание подписок), `clash_to_uris`, утилиты (base64, sha1, время, порты).
- **`install.sh`** — скачивание Xray v26.11.9, проверка SHA-256, распаковка в `bin/`, симлинк `/usr/local/bin/xraybox`.

## Практические ориентиры

- Данные пользователя (серверы, настройки, подписки) — только `data/state.json`; руками его лучше не править, есть CLI/TUI.
- Тема `noctalia` читает палитру из `~/.config/opencode/themes/matugen.json` (в `common.sh`, `_theme_noctalia`).
- После правок в `lib/` проверяй `bash -n файл` и запускай `./xraybox doctor`; работающий Xray подхватит изменения конфига только после `./xraybox restart`.
- В `data/` могут оставаться временные `.ping.*` и `.spin.*` — их можно удалить, `xraybox` подчищает их при старте (`cleanup_stale_tmp`).
