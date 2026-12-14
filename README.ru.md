# xingchi-proxy

[README in English](README.md)

Локальный OpenAI-совместимый релей для `api.xingchiapi.com` — стороннего пула, который
перепродаёт ёмкость Codex-подписок. Апстрим говорит **только** на OpenAI Responses API
(`/v1/chat/completions` отключён), принимает узкий список User-Agent'ов «официальных»
кодинг-клиентов и работает только со `stream: true`. Этот прокси прячет эти особенности
за обычным эндпоинтом `/v1/chat/completions`, чтобы Hermes, DeepSeek Harness, OpenCode,
Cursor-подобные инструменты и curl могли тратить твою квоту.

## Что делает

- `POST /v1/chat/completions` — полный OpenAI-формат, стрим и не-стрим, перевод в
  `POST /v1/responses` и обратно (SSE, tools, `tool_choice`, `image_url`,
  `reasoning_effort`, `response_format`, маппинг usage).
- `POST /v1/responses` — пасстhrough для клиентов, которые уже умеют Responses.
- `GET /v1/models`, `GET /healthz`, `GET /admin` (дашборд расхода) и JSONL-журнал usage
  на диске.
- Шлёт апстриму User-Agent, который тот ожидает (`codex_cli_rs/0.150.0` по умолчанию),
  и всегда стримит вверх, поэтому клиент может использовать любой режим.
- Складывает старую историю агента, чтобы лимит в 100 сообщений не убивал длинные
  прогоны; чинит осиротевшие tool-вызовы; один раз ретраит запрос при лимите сессии.
- Опциональный мульти-ключевой режим: `/<slug>/v1/...` крутит пул ключей по кругу с
  failover и кулдауном на `429`/`401`, управление живьём через `/admin`.
- Ноль сторонних зависимостей: только стандартная библиотека Python 3.10+.

## Чего это не делает

- Это не официальный продукт xingchiapi или OpenAI, никакой связи с ними.
- Это не хостинг — работает локально с **твоим** ключом.
- Это не раздача ключей: в репозитории нет ни ключей, ни токенов, ни приватных данных.
- Это не гарантия. Апстрим — общий пул перепроданных подписок: жди периодических
  `400 upstream_error`, `402 budget pool exhausted`, `503 no channel` и смены model id
  раз в несколько дней.

## Честно про апстрим

- Каталог плавает. 29.11.2026 был `gpt-6.1-sol`; 03.12 утром `gpt-6-astra`, днём снова
  `gpt-6.1-sol`; 14.12 — только `gpt-6.3-astra`. Перед тем как фиксировать model id,
  смотри `GET /v1/models`.
- Клиентский гейт по User-Agent. Пускают: Codex CLI >= 0.150, Codex Desktop/TUI/VSCode,
  OpenCode >= 2.0, DeepSeek Harness, ZCode, Cursor, Kilo/Cline/Roo, Trae, GitHub Copilot,
  Grok CLI. Всё остальное (включая старые Codex) получает `403 client_not_allowed`.
  Держи `XINGCHI_USER_AGENT` актуальным.
- Не-стрим `POST /v1/responses` сейчас отдаёт `400 upstream_error`; прокси всегда стримит
  вверх и собирает ответ для `stream: false`.
- Апстрим вставляет ~18k токенов Codex-инструкций на запрос и ограничивает сессию 100
  сообщениями; именно под это сделана складывающая история.
- Релей видит твои промпты. Не гоняй через него клиентские секреты и приватные данные.
- Примерно 15-20% запросов флейкуют на апстриме (`upstream_error`,
  `STREAM_INCOMPLETE`/EOF). Прокси ретраит там, где это безопасно, но для длинных
  unattended-прогонов нужен фолбэк-провайдер.

## Требования

- Python 3.10+ (только стандартная библиотека, venv не нужен).
- API-ключ с `xingchiapi.com` (дашборд → keys) и балансом в GPT-группе.
- Linux или macOS. Windows — через WSL.
- Опционально: HTTP/SOCKS-прокси для стабильного выходного IP (рекомендуется: аккаунт
  живёт спокойнее, когда ходит с одного адреса).

## Установка

```bash
git clone https://github.com/vlelyavin/xingchi-proxy.git
cd xingchi-proxy
./install.sh            # спросит API-ключ, порт, адрес и опциональный egress
```

`install.sh` создаёт `.env` (права 0600), ставит systemd **user**-юнит, запускает сервис
и делает health-check. Вручную:

```bash
cp .env.example .env
$EDITOR .env            # вписать XINGCHI_API_KEY (и XINGCHI_USER_AGENT, если гейт сдвинулся)
python3 gateway.py      # слушает 127.0.0.1:8789 по умолчанию
curl -s http://127.0.0.1:8789/healthz
```

### systemd (user)

```bash
mkdir -p ~/.config/systemd/user
sed "s|@REPO@|$PWD|g" systemd/xingchi-proxy.service.in > ~/.config/systemd/user/xingchi-proxy.service
systemctl --user daemon-reload
systemctl --user enable --now xingchi-proxy
journalctl --user -u xingchi-proxy -f
```

## Конфигурация

Всё через переменные окружения (см. `.env.example`):

| Переменная | По умолчанию | Назначение |
|---|---|---|
| `XINGCHI_API_KEY` | — | Ключ апстрима (режим одного ключа) |
| `XINGCHI_BASE_URL` | `https://api.xingchiapi.com` | Базовый URL апстрима |
| `XINGCHI_USER_AGENT` | `codex_cli_rs/0.150.0` | Кем представляется прокси перед гейтом |
| `GATEWAY_HOST` / `GATEWAY_PORT` | `127.0.0.1` / `8789` | Адрес и порт |
| `GATEWAY_API_KEY` | пусто | Если задан, клиент обязан прислать `Authorization: Bearer <это>` |
| `GATEWAY_UPSTREAM_TIMEOUT` | `300` | Таймаут чтения апстрима, сек |
| `GATEWAY_MAX_INPUT_ITEMS` | `90` | Порог сворачивания истории (лимит апстрима 100) |
| `GATEWAY_INPUT_COMPACT_MODE` | `fold` | `fold`, `drop` или `off` |
| `GATEWAY_MAX_REQUEST_BODY` | `16777216` | Лимит тела запроса, байт |
| `GATEWAY_PROMPT_CACHE_KEY` | `true` | Слать стабильный cache key вверх |
| `GATEWAY_ADMIN_TOKEN` | пусто | Включает `/admin` и управление ключами |
| `GATEWAY_KEYS_FILE` | `keys.json` | Файл пула ключей |
| `GATEWAY_STATS_FILE` | `stats.jsonl` | Журнал расхода |

Egress: стандартные `http_proxy` / `https_proxy` / `all_proxy` учитываются для запросов
вверх.

### Мульти-ключевой режим

Создай `keys.json` рядом с проектом:

```json
{"groups": {"gpt": ["sk-key-one", "sk-key-two"]}}
```

И вызывай `http://127.0.0.1:8789/gpt/v1/chat/completions`. Ключи идут по кругу;
`429`/`401` отправляют ключ в кулдаун на `GATEWAY_KEY_COOLDOWN_SECONDS`, запрос уходит на
следующий. `403` отдаётся как есть (это обычно клиентский гейт, а не ключ).

## Подключение клиентов

Hermes Agent (`~/.hermes/config.yaml`, `custom_providers`):

```yaml
- name: xingchi
  base_url: http://127.0.0.1:8789/v1
  api_mode: chat_completions   # codex_responses через прокси тоже работает
  api_key: local-xingchi-forwarder
  discover_models: false
  model: gpt-6.3-astra
  models:
    gpt-6.3-astra:
      context_length: 131072
```

DeepSeek Harness (`~/.dsh/profiles/<name>/cordis.patch.yml`):

```yaml
xingchi:
  apiKeyEnv: DSH_XINGCHI_KEY     # любое значение-заглушка; настоящий ключ у прокси
  api: openai-completions
  baseURL: http://127.0.0.1:8789/v1
  models:
    - id: gpt-6.3-astra
      name: GPT-6.3 Astra (xingchi)
      contextWindow: 131072
      maxTokens: 65536
      reasoningEfforts: { "off": none, low: low, medium: medium, high: high, xhigh: xhigh, max: max }
      compat: { supportsReasoningEffort: true, supportsUsageInStreaming: true }
```

Просто curl:

```bash
curl -sN http://127.0.0.1:8789/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"gpt-6.3-astra","messages":[{"role":"user","content":"привет"}],"stream":true}'
```

## Диагностика

| Симптом | Причина | Что делать |
|---|---|---|
| `403 client_not_allowed` | `XINGCHI_USER_AGENT` старее гейта | Поставить `codex_cli_rs/0.150.0` или новее |
| `400 chat_completions_disabled` | Запрос ушёл в апстрим мимо прокси | Направить клиент на прокси |
| `400 upstream_error` на один запрос | Флейк апстрима / нет свободного канала | Повторить; прокси уже ретраит один раз |
| `402 Budget pool quota has been exhausted` | Общий пул апстрима пуст | Подождать или взять другую группу ключей |
| `404` на model id | Каталог сменился | `curl /v1/models`, обновить id в клиенте |
| Стрим обрывается `STREAM_INCOMPLETE` | EOF апстрима посередине ответа | Повторить; длинным прогонам нужен фолбэк |

## Тесты

```bash
python3 -m unittest discover -t . -s tests
```

78 тестов, сеть не нужна.

## Лицензия

MIT. Основано на [Lyravein/xingchi-gateway](https://github.com/Lyravein/xingchi-gateway)
(MIT, Copyright (c) 2026 Lyravein); здесь добавлены упаковка, документация и обновлённые
дефолты апстрима. См. `LICENSE`.
