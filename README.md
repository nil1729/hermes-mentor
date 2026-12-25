# hermes-mentor

A 24/7 personal AI mentor that runs on [Railway](https://railway.com) and talks to you via Telegram. It doesn't just answer questions — it proactively sends you learning content, project ideas, and challenges on a schedule.

Built on [Hermes Agent](https://hermes-agent.nousresearch.com/) with a headless browser for live web research.

## What it does

- **Morning brief** (8 AM daily) — browses GitHub repos you're tracking, finds interesting issues/PRs, suggests a concept to study
- **Deep dive** (2 PM daily) — one deep technical concept with code references and a mini-experiment to try
- **Weekend challenge** (Friday 8 PM) — a buildable side project spec with real repo links, verified via browser
- **On-demand chat** — message the bot anytime on Telegram for mentorship, code review, architecture discussions

The agent has a headless Chrome browser, so it can actually visit GitHub, read docs, verify links, and find real issues — not just hallucinate them.

## Architecture

```mermaid
flowchart TB
  subgraph railway["Railway (always-on)"]
    subgraph hermes["Hermes Agent"]
      LLM[LLM Provider]
      TG[Telegram Gateway]
      CRON[Cron Scheduler]
      BROWSER[Headless Chrome]
      SOUL[SOUL.md — identity]
      MEM[MEMORY.md — knowledge]
    end
    VOL[(Volume: /opt/data)]
  end

  subgraph external["External"]
    USER[You on Telegram]
    GH[GitHub / Web]
    PROVIDER[Claude / OpenRouter / Bedrock]
  end

  USER <-->|chat| TG
  CRON -->|scheduled prompts| LLM
  LLM -->|API calls| PROVIDER
  LLM -->|browse| BROWSER
  BROWSER -->|scrape & research| GH
  TG -->|messages| LLM
  hermes --- VOL
  SOUL -.->|persona| LLM
  MEM -.->|context| LLM
```

## Optional Omnigent control plane

Add [Omnigent](https://omnigent.ai/) alongside Hermes when you need a web UI, agent session history, workflows, and scheduled automations. The Railway service is only the coordinator: a separate connected host runs coding agents, tests, project credentials, and browsers.

### Railway setup

1. Add PostgreSQL and a new service using a pinned `ghcr.io/omnigent-ai/omnigent-server` release.
2. Mount a volume at `/data` and configure the service using [`omnigent.env.example`](omnigent.env.example).
3. Set `DATABASE_URL` manually; adding PostgreSQL does not wire it automatically.
4. Add the `/health` health check and generate an authenticated public domain for the UI and remote hosts. Keep PostgreSQL private.
5. Pre-seed a one-time admin password, deploy, and verify the health check and login.

Railway services can reach Omnigent over its private endpoint. External hosts connect outward with HTTPS/WebSocket, so no inbound worker ports are needed. Hermes integration is not configured by this documentation-only change.

## Prerequisites

- [Railway](https://railway.com) account (free tier works for testing)
- [Telegram](https://telegram.org) account
- One of these LLM providers:
  - AWS Bedrock (Claude via AWS)
  - Anthropic API key
  - OpenRouter API key
  - Any OpenAI-compatible endpoint

## Setup

### 1. Create Telegram bot

1. Open Telegram, message [@BotFather](https://t.me/BotFather)
2. Send `/newbot`, pick a name and username
3. Copy the bot token (looks like `7123456789:AAHxyz...`)
4. Message your new bot, then visit `https://api.telegram.org/bot<YOUR_TOKEN>/getUpdates` to find your `chat_id`

### 2. Configure files

```bash
# Copy example files
cp .env.example .env
cp config.yaml.example config.yaml
cp SOUL.md.example SOUL.md
cp MEMORY.md.example MEMORY.md
```

Edit `.env` with your credentials:

```bash
# Pick your LLM provider
ANTHROPIC_API_KEY=sk-ant-...       # Option A: Anthropic directly
# AWS_ACCESS_KEY_ID=...            # Option B: Bedrock
# AWS_SECRET_ACCESS_KEY=...
# AWS_REGION=us-west-2
# OPENROUTER_API_KEY=...           # Option C: OpenRouter

# Telegram
TELEGRAM_BOT_TOKEN=your_bot_token
TELEGRAM_CHAT_ID=your_chat_id
TELEGRAM_ALLOWED_USERS=your_chat_id
```

Edit `config.yaml` — set your model and provider:

```yaml
model:
  default: "anthropic/claude-sonnet-4.6"
  provider: "anthropic"
```

Edit `SOUL.md` — this is the most important file. It defines who the agent thinks you are and how it should mentor you. Be specific about your interests, goals, and what level of explanation you need.

Edit `MEMORY.md` — seed it with your current projects and focus areas.

### 3. Test locally

```bash
docker compose up --build
```

Message your bot on Telegram. If it responds, you're good.

### Run tests without filling `/opt/data`

Hermes sets `TMPDIR` to `/opt/data/cache/scratch`, so test databases, browser
downloads, and package caches can fill the small Railway volume. Use
`scripts/ephemeral-test` to run a test command in a disposable copy of any Git
worktree instead:

```bash
# From the repository you want to test
ephemeral-test -- uv run pytest
ephemeral-test -- pnpm test
```

The deployed image installs the command as `/usr/local/bin/ephemeral-test`.
Before rebuilding the image, use `scripts/ephemeral-test` from the
`hermes-mentor` checkout, or use that script's full path.

The wrapper:

- Copies tracked files and untracked, non-ignored source files into
  `/tmp/hermes-e2e`.
- Puts temporary files and uv, pip, npm, pnpm, Playwright, and Node compile
  caches in the same temporary run directory.
- Runs the command and returns its exit status.
- Deletes the run directory whether the command passes or fails.

Your source worktree is not changed. Git metadata and ignored files, including
`.env`, `node_modules`, and `.venv`, are not copied. Install dependencies inside
the disposable worktree as part of the test command, for example:

```bash
ephemeral-test -- \
  sh -c 'uv sync --frozen && uv run pytest'
```

Pass test credentials through the command's environment explicitly; do not make
them tracked source files. The copied worktree has no `.git` directory, so tests
that call Git need a different setup.

Use `--keep` to retain the directory for debugging. The wrapper prints its path.
Use `--root DIR` or `EPHEMERAL_TEST_ROOT` to choose another temporary parent.
Everything there is disposable and can disappear when the container restarts.

### 4. Deploy to Railway

```bash
# Install Railway CLI
npm install -g @railway/cli

# Login
railway login

# Create project
railway init

# Link to service
railway link

# Add persistent volume
railway volume add --mount-path /opt/data

# Set environment variables
railway variable set \
  ANTHROPIC_API_KEY="your-key" \
  TELEGRAM_BOT_TOKEN="your-token" \
  TELEGRAM_CHAT_ID="your-chat-id" \
  TELEGRAM_ALLOWED_USERS="your-chat-id"

# Deploy
railway up -d
```

Your bot should come online within 3-5 minutes (image build + Chrome download).

### 5. Verify

- Message the bot on Telegram — it should respond
- Check logs: `railway service logs`
- Cron jobs will fire at the configured times (see `entrypoint.sh`)

## Maintenance mode (run `hermes sessions optimize-storage`)

`state.db` grows with every session and its search index is large. Shrinking it
(`hermes sessions optimize-storage`, `hermes sessions optimize`) rewrites the
SQLite file, so Hermes refuses to run while the gateway, dashboard or cron holds
it open. Normally the container starts the gateway, so there is never a moment
when nothing holds the DB. `HERMES_MAINTENANCE` boots the same image and volume
**without** the gateway, so you can get a shell and run it.

```bash
# 1. Check headroom first: the rewrite needs temporary space roughly the size of state.db
railway ssh -- df -h /opt/data        # or check the volume in the dashboard

# 2. Boot in maintenance mode (Telegram bot, cron and dashboard are OFF from here)
railway variable set HERMES_MAINTENANCE=1
railway up -d                          # or: railway service restart

# 3. Confirm nothing is holding the DB, then run the maintenance
railway ssh
  $ ps aux | grep -E "hermes|gateway"   # no gateway / dashboard process
  $ hermes sessions optimize-storage --yes
  $ hermes sessions stats               # DB size afterwards

# 4. Back to normal: unset the variable and redeploy (the persisted run intent is untouched)
railway variable delete HERMES_MAINTENANCE
railway up -d
```

What it does and does not change:

- `scripts/start.sh` is the container CMD. Without the variable it is exactly the
  old `hermes gateway run`; with it, it keeps the container alive with `sleep infinity`.
- The boot hook marks the `gateway-default` s6 slot `down` and unsets `HERMES_DASHBOARD`
  for that boot, because the base image would otherwise autostart the gateway from the
  `running` intent stored on the volume even with a different CMD.
- Nothing on the volume is rewritten: the next normal boot starts the gateway as before.
- The bot is offline for the whole window. Keep it short, and do not leave the variable set.

## File structure

```
hermes-mentor/
├── Dockerfile              # Ubuntu + Hermes + boto3 + Chrome
├── entrypoint.sh           # Creates cron jobs on first boot, starts gateway
├── config.yaml.example     # Template: model, provider, personality
├── SOUL.md.example         # Template: agent identity and mentorship style
├── MEMORY.md.example       # Template: persistent context seed
├── .env.example            # Template: credentials
├── scripts/railway-agent   # Runs the Railway CLI with the agent's token (optional)
├── scripts/ephemeral-test  # Runs tests in a disposable worktree under /tmp
├── docker-compose.yml      # Local testing
├── .gitignore              # Blocks all personal/secret files
│
├── config.yaml             # (gitignored) Your actual config
├── SOUL.md                 # (gitignored) Your actual persona
├── MEMORY.md               # (gitignored) Your actual memory seed
├── .env                    # (gitignored) Your actual credentials
└── refresh-creds.sh        # (gitignored) Your credential rotation script
```

## Customization

### Changing the schedule

Edit `entrypoint.sh` — cron expressions use standard format. Times are in the timezone set in `config.yaml`.

```bash
# Examples:
"0 8 * * *"      # 8 AM daily
"0 14 * * *"     # 2 PM daily
"0 20 * * 5"     # 8 PM every Friday
"every 6h"       # Every 6 hours
```

To pick up schedule changes, delete the volume and redeploy (crons are created on first boot):

```bash
railway volume delete
railway volume add --mount-path /opt/data
railway up -d
```

### Changing the persona

Edit `SOUL.md` and redeploy. The entrypoint always copies the latest `SOUL.md` from the image into the volume on startup.

`MEMORY.md` is different — it's only copied on first boot. After that, the agent updates it itself. To reset memory, delete the volume.

### Using a different model

Edit `config.yaml`:

```yaml
# Anthropic direct
model:
  default: "anthropic/claude-sonnet-4.6"
  provider: "anthropic"

# AWS Bedrock
model:
  default: "global.anthropic.claude-opus-4-6-v1"
  provider: "bedrock"
  region: "us-west-2"

# OpenRouter (access to many models)
model:
  default: "anthropic/claude-sonnet-4.6"
  provider: "openrouter"

# Local (Ollama)
model:
  default: "llama3"
  provider: "ollama"
```

### Notion MCP (optional)

Lets the agent search, read and create Notion pages, e.g. to file deep dives that need offline exploration.

1. Create an internal integration at <https://www.notion.so/profile/integrations> and copy its token.
2. Create a parent page (e.g. "Mentorship Vault"), open its `•••` menu → **Connections** → add the integration. The agent can only see pages you share this way.
3. Set the token on Railway and redeploy (the hook only runs at container start):

```bash
railway variable set NOTION_TOKEN="ntn_..."
railway up -d      # or: railway service restart
```

On boot, `cont-init.d/03-hermes-mentor-setup` appends a `notion` entry to `config.yaml` that runs `@notionhq/notion-mcp-server` over stdio. The token is only referenced as `${NOTION_TOKEN}`, so it is never written to the repo or the volume. With `NOTION_TOKEN` unset nothing is added. If your `config.yaml` already has its own `mcp_servers:` block, the hook skips injection and logs a warning — add the entry yourself:

```yaml
mcp_servers:
  notion:
    command: "npx"
    args: ["-y", "@notionhq/notion-mcp-server@2.6.1"]
    env:
      NOTION_TOKEN: "${NOTION_TOKEN}"
    connect_timeout: 120
```

Tools show up as `mcp_notion_*`. Check `railway service logs` for `Notion MCP server added to config.yaml`.

### Railway access for the agent (optional)

Lets the agent look at and deploy a **different** Railway project from chat, the same way `GITHUB_TOKEN` lets it use GitHub: logs, status, redeploys, `railway up`, `railway config plan` and `apply`.

1. In the other project, open the project settings, **Tokens**, and create a **project token** for the environment the agent may touch. A project token is scoped to one environment of one project. It cannot see this agent's own project.
2. Set it as a variable on this service (never in chat) and restart, because the hook only runs at container start:

```bash
railway variable set AGENT_RAILWAY_TOKEN="<project token>"
railway service restart
```

On boot the hook writes `~/.railway/agent.env` (mode 600). The agent runs the CLI through `railway-agent`, which reads that file, drops this service's own `RAILWAY_*` variables, and runs `railway`:

```bash
railway-agent status
railway-agent logs --service lumiq
railway-agent redeploy --service lumiq
```

To take the access away, delete the variable and restart: the hook removes the file when neither variable is set.

`AGENT_RAILWAY_API_TOKEN` (an account or workspace token) also works, and reaches every project in the account, including this one. Use it only when a project token cannot do the job.

The CLI itself is not part of the image. If `railway-agent` says it is missing, run `npm install -g @railway/cli --allow-scripts=@railway/cli` once: newer npm blocks the install script that downloads the binary unless you allow it.

### Bifrost LLM gateway (optional, extra provider)

Adds a [Bifrost](https://github.com/maximhq/bifrost) gateway as a second, named provider. The main model (`model.provider`, e.g. direct Bedrock) is **not changed**; the gateway is only used when you pick it.

1. In Bifrost, create a virtual key that allows the providers/models you want (Virtual Keys → Add).
2. Set these on Railway and redeploy (the hook only runs at container start):

```bash
railway variable set BIFROST_BASE_URL="https://<your-bifrost-host>"   # /v1 is appended if missing
railway variable set BIFROST_API_KEY="sk-bf-..."                       # the virtual key
railway variable set BIFROST_DEFAULT_MODEL="bedrock/<alias-or-profile-id>"   # optional
railway variable set BIFROST_MODELS="bedrock/<id-1>,bedrock/<id-2>,bedrock/<id-3>"   # optional, see below
railway up -d      # or: railway service restart
```

On boot the hook appends a `providers.bifrost` entry (OpenAI-compatible `chat_completions`) to `config.yaml`. The virtual key is only referenced by name (`key_env: BIFROST_API_KEY`), never written to the repo or volume. With `BIFROST_BASE_URL` unset nothing is added. If your `config.yaml` already has its own `providers:` block, the hook skips injection and logs a warning; add the entry yourself:

```yaml
providers:
  bifrost:
    api: "https://<your-bifrost-host>/v1"
    key_env: BIFROST_API_KEY
    transport: chat_completions
    default_model: "bedrock/<alias-or-profile-id>"
    extra_headers:
      x-bf-lh-app: "hermes-mentor"   # shows up as a log label in Bifrost
```

Use it in a chat with `/model custom:bifrost:bedrock/<alias-or-profile-id>`; switch back with `/model` to your normal provider. Check `railway service logs` for `Bifrost provider added to config.yaml`.

Notes:
- **`/model` shows only one model?** Hermes lists a custom endpoint by probing `GET /models` with a ~1.5s budget (5s for the full picker), and falls back to just `default_model` if the probe is slow or fails. Bifrost's list can be slower than that. Set `BIFROST_MODELS` (comma-separated) to pin the list and skip the probe (`discover_models: false`). The virtual key must still allow each model.
- Model names are `<bifrost-provider>/<model>`, as Bifrost routes on that prefix.
- Plain `chat_completions` through a gateway sends no Anthropic `cache_control` markers. For Claude via Bifrost, enable `prompt_cache.auto_inject` on that provider in Bifrost, otherwise long system prompts are re-billed in full each turn.

### Web dashboard (optional)

Browser UI for sessions, logs, analytics, cron jobs, skills, MCP and config. It runs **in the same container** as the gateway: the base image already supervises it under s6 (`docker/s6-rc.d/dashboard`) and starts `hermes dashboard --host 0.0.0.0 --port ${HERMES_DASHBOARD_PORT:-9119}` only when `HERMES_DASHBOARD` is truthy. This repo adds no process; the boot hook only logs a preflight so a bad config is visible in `railway service logs`.

Set on Railway and redeploy:

```bash
railway variable set HERMES_DASHBOARD=1
railway variable set HERMES_DASHBOARD_BASIC_AUTH_USERNAME="admin"
railway variable set HERMES_DASHBOARD_BASIC_AUTH_PASSWORD="<strong password>"
railway variable set HERMES_DASHBOARD_BASIC_AUTH_SECRET="$(openssl rand -base64 32)"   # stable, so logins survive restarts
# optional: HERMES_DASHBOARD_PORT (default 9119)
```

Then expose the dashboard port in Railway (generate a domain / map the target port to `HERMES_DASHBOARD_PORT`). Port mapping is not done by this repo.

- A non-loopback dashboard **refuses to start without an auth provider** (fail closed): set the username + password (or `HERMES_DASHBOARD_BASIC_AUTH_PASSWORD_HASH`) or `HERMES_DASHBOARD_OAUTH_CLIENT_ID`. `HERMES_DASHBOARD_INSECURE` is ignored by the image.
- Check the gate is on: `curl -s https://<domain>/api/status | jq '.auth_required, .auth_providers'` should print `true` and `["basic"]`.
- **Security:** the dashboard reads/writes `.env` (API keys) and has a terminal Chat tab. Upstream says the username/password provider is for trusted networks and not for direct public-internet exposure; prefer a VPN/Tailscale or Railway private networking in front of it, and use a long random password.
- Unset `HERMES_DASHBOARD` and redeploy to turn it off; the s6 slot reports down.
- The dashboard's token/cost analytics are a local lower bound and hidden by default; for LLM spend use the Bifrost Logs tab.

### Credential rotation (for SSO/temporary creds)

If your provider uses temporary credentials (e.g., AWS SSO), create a `refresh-creds.sh` script:

```bash
#!/bin/bash
railway variable set \
  AWS_ACCESS_KEY_ID="..." \
  AWS_SECRET_ACCESS_KEY="..." \
  AWS_SESSION_TOKEN="..."
railway service restart
```

Run it daily (or whenever creds expire).

## How persistence works

Railway volume at `/opt/data` stores:
- **Sessions** — chat history across conversations
- **MEMORY.md** — agent-managed, grows over time
- **Cron jobs** — survive restarts
- **SOUL.md** — copied from image on every deploy (so edits take effect)

Data survives deploys and restarts. Only deleted if you delete the volume.

## Troubleshooting

| Problem | Fix |
|---------|-----|
| Bot doesn't respond | Check `railway service logs` — likely expired credentials |
| Cron messages not delivered | Verify `TELEGRAM_CHAT_ID` is set correctly in env vars |
| Build fails on Chrome | Ensure you're building for `linux/amd64` (Railway default) |
| "Credentials expired" error | Run your `refresh-creds.sh` or update env vars on Railway |
| Want to reset all state | Delete and recreate the volume |

## Credits

- [Hermes Agent](https://hermes-agent.nousresearch.com/) by Nous Research
- [agent-browser](https://www.npmjs.com/package/agent-browser) for headless Chrome
- [Railway](https://railway.com) for deployment
