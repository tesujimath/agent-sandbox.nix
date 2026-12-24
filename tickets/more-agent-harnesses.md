# Run Claude Code, Codex and Cursor in the sandbox over ACP

Status: open, parked. Raised 2026-12-24. Claude Code is next, with a plan
below.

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

## Claude Code plan (agreed 2026-12-24, not started)

Simon wants Claude Code only with Anthropic models, using their **Claude
subscription**, not an API key. dirge stays on oMLX and modelhub; don't add
an Anthropic provider to dirge.

Later, Claude Code and dirge should be able to invoke each other as tools.
That's out of scope here, but it may need both in one container, so don't
design anything that rules that out. For now they stay separate: their own
images, proxies, allowlists and credentials.

### Simon's steps

1. Run `claude setup-token` on the Mac.
2. Store the token in the Keychain, and export it as `CLAUDE_CODE_OAUTH_TOKEN`
   through Home Manager, the same way as `LOCALHOST_OMLX_APIKEY`. Emacs then
   gets it from exec-path-from-shell. Offer to draft the `~/home.nix` change,
   but ask first: it's Simon's repo.

### Build

- **Image `agent-sandbox-claude`** in `nix/images.nix`:
  - Share the base tool list with the dirge image.
  - Include nixpkgs `claude-code` (2.1.347; unfree, so allow just that
    package) and `claude-agent-acp` (0.117.0, Apache-2.0).
  - Run as UID 1000.
  - `claude-code` is a native binary. Its wrapper already sets
    `DISABLE_AUTOUPDATER=1` and defaults `CLAUDE_CODE_CERT_STORE=system`, so
    the image's `cacert`, with the Zscaler roots, is used.
  - nixpkgs wraps `claude-agent-acp` with `CLAUDE_CODE_EXECUTABLE` pointing at
    nixpkgs' `claude`. The adapter needs Claude Code 2.1.328 or newer.
  - The adapter is a Node program, so set `NODE_EXTRA_CA_CERTS` too.
- **Image environment:**
  - `CLAUDE_CONFIG_DIR=/home/agent/.claude`, on a volume kept per project.
    With this set, `.claude.json` (onboarding state) lives there too.
  - `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1`, `DISABLE_TELEMETRY=1`,
    `DISABLE_ERROR_REPORTING=1`, and
    `CLAUDE_CODE_DISABLE_OFFICIAL_MARKETPLACE_AUTOINSTALL=1`.
- **`/etc/claude-code/managed-settings.json`** (highest precedence):
  - `permissions.defaultMode: "bypassPermissions"` and
    `skipDangerousModePermissionPrompt: true`.
  - Bypass can't come from project settings, only from user or managed
    settings.
- **Web tools:** Claude's WebSearch runs on Anthropic's servers, so it works
  even in allowlist mode, through `api.anthropic.com`. To match dirge, deny
  `WebSearch` and `WebFetch` unless `--open` is given.
  - Managed settings are baked into the image, so the mode needs a runtime
    switch. The plan: make the managed settings file a symlink into `/tmp`,
    and have an entrypoint script write the allowlist or open variant there,
    depending on `WEB_TOOLS`.
  - This is a convenience, not a boundary. The agent can rewrite it, and
    anything with the token can call the API directly.
- **Proxy:** replace `allowlist.txt` with one allowlist per agent, and
  generate one squid config per agent and policy.
  - dirge: modelhub, plus oMLX by name (as now).
  - claude: `api.anthropic.com` only, without oMLX. Add
    `platform.claude.com` only if testing shows it's needed. The docs say
    first-run setup checks that it's reachable, and it handles OAuth refresh
    for `/login` credentials. Whether a setup-token session needs it isn't
    documented.
  - `--open`: the current rule for both. Only dirge's variant allows oMLX.
- **compose:**
  - Add a `claude` service, sharing the hardening with `dirge` through a YAML
    anchor.
  - Use one generic data-volume variable, so the file doesn't need both
    agents' volume names set.
  - Pass `CLAUDE_CODE_OAUTH_TOKEN` into the `claude` service only.
- **Launcher:**
  - Add `--agent dirge|claude` (default `dirge`, so nothing existing changes).
  - `run` starts `claude`, `acp` starts `claude-agent-acp`, and `shell` and
    `forget` work per agent.
  - The volume is `agent-sandbox-<name>_claude-data`.
  - Require `CLAUDE_CODE_OAUTH_TOKEN` for claude, and only oMLX or modelhub
    keys for dirge.
- **Emacs** (`init-ai-agent-shell-sandbox.el`):
  - Generalise the make-agent-config and start functions over the agent.
  - Add "Claude (sandbox)" and "Claude (sandbox, open)" with identifiers
    `claude-sandbox` and `claude-sandbox-open` in
    `tesujimath/agent-sandbox-identifiers`.
- **Docs:** README usage. In `RISKS.md`, add the token in the container:
  - With `--open`, the token could be sent anywhere.
  - The docs don't say whether a setup-token is limited to inference.
  - The token is revocable.

### What the research found

From the Claude Code docs and the adapter's source at v0.117.0. Nothing here
has been tried in a container yet.

- **setup-token:**
  - It's valid for one year and is used through `CLAUDE_CODE_OAUTH_TOKEN`.
  - It doesn't refresh: when it expires, generate a new one.
  - Its scopes aren't documented.
  - `--bare` mode ignores it.
- **Terms:** they allow "an end user signing in to the unmodified Claude Code
  binary with their own Claude subscription", and forbid third-party
  developers from offering claude.ai login. ACP adapters aren't named. The
  adapter drives the unmodified binary for Simon's own use, which Simon
  accepted.
- **Proxy and CA:** Claude Code honours `HTTPS_PROXY`, but not SOCKS. If
  Zscaler mangles compressed request bodies, set
  `CLAUDE_CODE_GZIP_REQUEST_BODIES=0`.
- **Onboarding:**
  - The workspace trust dialog appears only in the interactive TUI. To
    pre-accept it, set `projects["<path>"].hasTrustDialogAccepted` in
    `.claude.json`.
  - It isn't documented whether the token alone skips the first-run login and
    theme screens. Check this in the TUI; it may need a seeded `.claude.json`.
- **Adapter requests to the client:**
  - It sends `session/request_permission`, which can still arrive under
    bypass for safety checks. An error reply denies that one tool call, and
    the session carries on.
  - It sends `elicitation/create` only if the client advertises elicitation,
    and `mcp/message` only for client-supplied `acp` MCP servers.
  - It never calls `fs/*` or `terminal/*`.
- **Adapter notifications:** it sends `_auth/status_update`,
  `quota/status_update` and others. agent-shell may show these as
  "Unhandled".
- **Adapter authentication:**
  - `authMethods` is empty unless the client advertises terminal auth, so it
    never starts a login.
  - It runs `claude auth status --json` at startup and on each prompt.
- **Adapter settings:**
  - It loads user, project and local settings, plus managed settings at
    `/etc/claude-code/managed-settings.json`.
  - It honours `CLAUDE_CONFIG_DIR`.
  - The project's `.claude/settings.json` hooks and `.mcp.json` servers apply
    inside the container. That's acceptable (risk 1).
- **Adapter sessions:**
  - `cwd` must be absolute and must exist. The Mac-path mount covers this.
  - It supports `session/load` and resume. Transcripts are in
    `$CLAUDE_CONFIG_DIR/projects`.
  - It supports `session/set_config_option` with `model`, but not
    `session/set_model`.
- **Adapter bypass mode:**
  - It's offered when not running as root, unless settings disable it.
  - It's chosen at startup from `permissions.defaultMode` in user or managed
    settings.

### Testing

- Smoke tests from `HANDOFF.md` against the claude proxy policy:
  - Anthropic is reachable.
  - oMLX, example.com and private addresses are refused.
- An ACP session through the real launcher with `/tmp/acp-test/client.py` (or
  a rewrite, if it's gone). This needs the token in the environment. Read it
  from the Keychain without printing it.
- Check that WebSearch is refused without `--open` and works with it.
- Simon tests the TUI (`run`), which needs a TTY, and the Emacs agents.

## Open questions

- Which credential for each agent? Claude: Simon's subscription, through
  `claude setup-token` (decided). Codex: OpenAI, ChatGPT or modelhub. Cursor:
  is it still wanted after the rebrand?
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
