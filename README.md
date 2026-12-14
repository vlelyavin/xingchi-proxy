# xingchi-proxy

[README на русском](README.ru.md)

A local, OpenAI-compatible relay for `api.xingchiapi.com` — a third-party pool that resells
Codex-subscription capacity. The upstream speaks **only** the OpenAI Responses API
(`/v1/chat/completions` is disabled), accepts only a narrow list of coding-client
User-Agents, and works only with `stream: true`. This proxy hides those quirks behind a
normal `/v1/chat/completions` endpoint so Hermes, DeepSeek Harness, OpenCode, Cursor-style
tools and plain curl can use your quota.

## What it does

- `POST /v1/chat/completions` — full OpenAI shape, streaming and non-streaming, translated
  to `POST /v1/responses` upstream and back (SSE, tools, `tool_choice`, `image_url`,
  `reasoning_effort`, `response_format`, usage mapping).
- `POST /v1/responses` — passthrough for clients that already speak Responses.
- `GET /v1/models`, `GET /healthz`, `GET /admin` (usage dashboard), plus a JSONL usage
  ledger on disk.
- Sends the User-Agent the upstream gate expects (`codex_cli_rs/0.150.0` by default) and
  always streams upstream, so callers may use either stream mode.
- Folds old agent history so the upstream 100-message session limit does not kill long
  runs; repairs orphan tool calls; retries a request once when the upstream reports a
  session turn limit.
- Optional multi-key routing: `/<slug>/v1/...` round-robins a key pool with failover and
  cooldown on `429`/`401`, manageable live through `/admin`.
- Zero third-party dependencies: Python 3.10+ standard library only.

## What it is not

- Not an official xingchiapi or OpenAI product, not affiliated with either.
- Not a hosted service — it runs locally with **your** key.
- Not a credential distributor: no keys, tokens or private data in the repo.
- Not a guarantee. The upstream is a shared pool of resold subscriptions: expect occasional
  `400 upstream_error`, `402 budget pool exhausted`, `503 no channel`, and model-id
  changes every few days.

## Straight talk about the upstream

- The catalog is volatile. On 2026-11-29 it served `gpt-6.1-sol`; on 2026-12-03 morning
  `gpt-6-astra` and by the same afternoon `gpt-6.1-sol` again; on 2026-12-14 only
  `gpt-6.3-astra`. Always check `GET /v1/models` before pinning a model id.
- The client gate is enforced by User-Agent. Accepted: Codex CLI >= 0.150, Codex
  Desktop/TUI/VSCode, OpenCode >= 2.0, DeepSeek Harness, ZCode, Cursor, Kilo/Cline/Roo,
  Trae, GitHub Copilot, Grok CLI. Anything else (including older Codex builds) gets
  `403 client_not_allowed`. Keep `XINGCHI_USER_AGENT` current.
- Non-stream `POST /v1/responses` currently returns `400 upstream_error`; the proxy always
  streams upstream and aggregates for `stream: false` callers.
- The upstream injects ~18k tokens of Codex instructions per request and caps a session at
  100 messages; the history-folding logic compensates for both.
- The relay sees your prompts. Do not send client secrets or private data through it.
- Roughly 15-20% of requests flake at the upstream (`upstream_error`,
  `STREAM_INCOMPLETE`/EOF). The proxy retries where it safely can, but unattended long runs
  should use a fallback provider.

## Requirements

- Python 3.10+ (standard library only, no venv needed).
- An API key from `xingchiapi.com` (dashboard → keys) with a balance in the GPT group.
- Linux or macOS. Windows works through WSL.
- Optional: an HTTP/SOCKS egress proxy for a stable exit IP (recommended — the upstream
  account is easier to keep healthy from one IP).

## Install

```bash
git clone https://github.com/vlelyavin/xingchi-proxy.git
cd xingchi-proxy
./install.sh            # interactive: asks for API key, port, bind address, optional egress
```

`install.sh` writes `.env` (mode 0600), installs a systemd **user** unit, starts it and
runs a health check. Manual install:

```bash
cp .env.example .env
$EDITOR .env            # set XINGCHI_API_KEY (and XINGCHI_USER_AGENT if upstream moved)
python3 gateway.py      # listens on 127.0.0.1:8789 by default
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

## Configuration

Everything is environment variables (see `.env.example`):

| Variable | Default | Purpose |
|---|---|---|
| `XINGCHI_API_KEY` | — | Upstream key (single-key mode) |
| `XINGCHI_BASE_URL` | `https://api.xingchiapi.com` | Upstream base URL |
| `XINGCHI_USER_AGENT` | `codex_cli_rs/0.150.0` | Client identity the upstream gate checks |
| `GATEWAY_HOST` / `GATEWAY_PORT` | `127.0.0.1` / `8789` | Listen address |
| `GATEWAY_API_KEY` | empty | If set, clients must send `Authorization: Bearer <this>` |
| `GATEWAY_UPSTREAM_TIMEOUT` | `300` | Upstream read timeout, seconds |
| `GATEWAY_MAX_INPUT_ITEMS` | `90` | History items before folding kicks in (upstream cap 100) |
| `GATEWAY_INPUT_COMPACT_MODE` | `fold` | `fold`, `drop` or `off` |
| `GATEWAY_MAX_REQUEST_BODY` | `16777216` | Request body cap, bytes |
| `GATEWAY_PROMPT_CACHE_KEY` | `true` | Send a stable cache key upstream |
| `GATEWAY_ADMIN_TOKEN` | empty | Enables `/admin` and live key management |
| `GATEWAY_KEYS_FILE` | `keys.json` | Multi-key pool file |
| `GATEWAY_STATS_FILE` | `stats.jsonl` | Usage ledger |

Egress proxy: standard `http_proxy` / `https_proxy` / `all_proxy` environment variables are
honoured for upstream calls.

### Multi-key mode

Create `keys.json` next to the project:

```json
{"groups": {"gpt": ["sk-key-one", "sk-key-two"]}}
```

Then call `http://127.0.0.1:8789/gpt/v1/chat/completions`. Keys rotate round-robin;
`429`/`401` put a key on cooldown for `GATEWAY_KEY_COOLDOWN_SECONDS` and the request fails
over to the next one. `403` is passed through unchanged (it usually means the client gate,
not the key).

## Wire the clients

Hermes Agent (`~/.hermes/config.yaml`, `custom_providers`):

```yaml
- name: xingchi
  base_url: http://127.0.0.1:8789/v1
  api_mode: chat_completions   # codex_responses also works through the proxy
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
  apiKeyEnv: DSH_XINGCHI_KEY     # any dummy value; the proxy owns the real key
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

Plain curl:

```bash
curl -sN http://127.0.0.1:8789/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"gpt-6.3-astra","messages":[{"role":"user","content":"hi"}],"stream":true}'
```

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `403 client_not_allowed` | `XINGCHI_USER_AGENT` is older than the gate | Set `codex_cli_rs/0.150.0` or newer |
| `400 chat_completions_disabled` | You called upstream directly, not the proxy | Point the client at the proxy |
| `400 upstream_error` on one request | Upstream flake / no free channel | Retry; the proxy already retries once |
| `402 Budget pool quota has been exhausted` | Shared upstream pool is empty | Wait, or use another key group |
| `404` on a model id | Catalog changed | `curl /v1/models`, update the client model id |
| Stream ends with `STREAM_INCOMPLETE` | Upstream EOF mid-answer | Retry; long runs need a fallback provider |

## Tests

```bash
python3 -m unittest discover -t . -s tests
```

78 tests, no network required.

## License

MIT. Based on [Lyravein/xingchi-gateway](https://github.com/Lyravein/xingchi-gateway)
(MIT, Copyright (c) 2026 Lyravein); this repository adds packaging, documentation and
updated upstream defaults. See `LICENSE`.
