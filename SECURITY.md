# Security

## What this project handles

`xingchi-proxy` forwards your prompts and your upstream API key to
`api.xingchiapi.com`. That upstream is a third-party relay over a shared pool of resold
subscription capacity — not an official OpenAI endpoint.

Consequences to accept before deploying:

- **The upstream sees every prompt and response** in plaintext at the TLS terminator.
  Treat it as untrusted. Do not send client data, credentials, private keys or regulated
  information through this proxy.
- **The upstream may change, rate-limit, substitute or drop models without notice.** The
  client gate (User-Agent) and the 100-message session cap are their rules, not ours.
- **Your key is a bearer credential.** Anyone with it can spend your balance. Keep it in
  `.env` (mode 0600) or your secrets manager; never commit it, never paste it in a chat
  or an issue.

## Hardening checklist

- Bind to `127.0.0.1` (the default). If you must expose it, put it behind an
  authenticating reverse proxy and a firewall; anyone who reaches the port can spend your
  upstream balance.
- Set `GATEWAY_API_KEY` when the proxy is reachable by anything other than your own
  processes, so callers must present a local bearer token.
- Keep `.env`, `keys.json`, `stats.jsonl` and `debug/` out of version control — they are
  already in `.gitignore`.
- Run as an unprivileged user (the provided unit is a systemd *user* unit).
- Rotate the upstream key in the xingchiapi dashboard if it ever leaks; update `.env` and
  restart the unit.
- Debug body dumps (`GATEWAY_DEBUG_DUMP=1`) write full request payloads to `debug/`. Do not
  enable them on a host that handles sensitive data, and delete the dumps afterwards.

## Reporting

This is a personal relay, not a hosted product. Open an issue in the repository for
security-relevant bugs; do not include live keys or customer data in the report.
