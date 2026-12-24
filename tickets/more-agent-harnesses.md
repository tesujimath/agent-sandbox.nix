# Run Claude Code, Codex and Cursor in the sandbox over ACP

Status: open, parked. Raised 2026-12-24.

## Problem

The sandbox runs only dirge. Simon wants to use other coding agents from Emacs
agent-shell with the same protection. In order of priority, these are Claude
Code, OpenAI Codex and the Cursor CLI. This depends on dirge over ACP working
first, because these agents use the same launcher, Emacs guard and path
mapping.

## Proposal

- Build one image per agent, sharing base layers with the dirge image. Give
  each agent its own compose service and state volume.
- Give each agent its own proxy allowlist, so running one agent doesn't open
  another's hosts.
- Bake config into each image that turns off telemetry and auto-update, and
  that trusts the Zscaler roots.
- Run each agent in its own bypass-permissions mode, because the container is
  the boundary.
- Add an agent-shell config for each agent that goes through the sandbox
  launcher and the Emacs request guard.

## Research (2026-12-24, not yet tried in a container)

| | Claude Code | Codex | Cursor |
|---|---|---|---|
| nixpkgs | `claude-agent-acp` + `claude-code` (unfree) | `codex-acp` + `codex` | `cursor-cli` (unfree, binary) |
| Launch | `claude-agent-acp` | `codex-acp` | `cursor-agent --disable-auto-update acp` |
| Headless auth | `ANTHROPIC_API_KEY`, or `CLAUDE_CODE_OAUTH_TOKEN` from `claude setup-token` | `OPENAI_API_KEY`/`CODEX_API_KEY`, `codex login --device-auth`, or a custom provider in `config.toml` | `CURSOR_API_KEY` with `AGENT_CLI_CREDENTIAL_STORE=file` |
| State to persist | `~/.claude/`, `~/.claude.json` (or `CLAUDE_CONFIG_DIR`) | `CODEX_HOME` (`~/.codex`) | `~/.cursor/`, `~/.config/cursor/` |
| Required hosts | `api.anthropic.com`; `platform.claude.com` and `claude.ai` for OAuth refresh | `api.openai.com`; `auth.openai.com` and `chatgpt.com` for ChatGPT plans | `*.cursor.sh`, `*.cursorapi.com`, `*.cursor-cdn.com`, `api.cursor.com` |
| CA trust | `NODE_EXTRA_CA_CERTS` or the system bundle | `CODEX_CA_CERTIFICATE` or `SSL_CERT_FILE` | `NODE_EXTRA_CA_CERTS` |

Per-agent notes:

- **Claude Code.** Set `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1` and
  `DISABLE_TELEMETRY=1`. The nixpkgs wrapper already sets
  `DISABLE_AUTOUPDATER=1`. Run it as non-root. The adapter applies the
  project's `.claude/settings*.json` and hooks without asking. Inside the
  container that's acceptable, but it falls under RISKS.md risk 1.
- **Codex.** Its own Linux sandbox may fail in an unprivileged container. In
  that case use `sandbox_mode = "danger-full-access"`. Custom providers are
  honoured only in the user-level `config.toml`. Turn off analytics and the
  update check there.
- **Cursor.** It was rebranded as Grok Build on 2026-11-30. The CLI and its
  `acp` subcommand still ship, but this may move. HTTP/2 through Zscaler may
  need `{"network":{"useHttp1ForAgent":true}}` in `cli-config.json`. The
  auto-updater writes under `~/.local/share/cursor-agent` unless it's
  disabled.

## Open questions

- Which credential for each agent? Claude: an API key or Simon's
  subscription. Codex: OpenAI, ChatGPT or modelhub. Cursor: is it still wanted
  after the rebrand?
- In open-network mode, the agent can send these credentials anywhere. A
  Claude OAuth token gives full account access. Prefer keys that are
  dedicated to the sandbox and can be revoked.

## Acceptance criteria

- Each agent starts from agent-shell and from a terminal, against a project
  in the sandbox.
- Each agent reaches only its own allowlist, plus everything public in open
  mode.
- Its state survives restarts, in its own volume for each project.
- The smoke tests in `HANDOFF.md` pass for each image.
