# Risks

This assumes the realistic threat: the agent is steered by prompt injection,
for example through a file in the repo, or makes a destructive mistake. Inside
the container, anything goes, including Janet plugins, MCP servers and
arbitrary shell commands. What matters is what can get out.

## Mitigated

| Risk | Mitigation |
|---|---|
| Reading files outside the project (home directory, `~/.ssh`, `~/.aws`, other repos) | The container mounts only the project directory, plus any repos you add with `--with` (read-only) or `--with-rw`. The VM mounts only `~/vc/smartly`. |
| macOS Keychain, SSH agent, browser sessions | The agent runs in a Linux VM with no route to them and nothing forwarded. |
| Credentials in agent config dirs (`~/.claude`, `~/.codex`, `~/.config/dirge`) | Not mounted. The dirge config is baked into the image, and dirge's state lives in a Docker volume. |
| Sending data to arbitrary hosts | The internal network has no route out. The proxy allows only `allowlist.txt` on port 443, and oMLX on the Mac. With `--open` this no longer holds; see risk 9. |
| DNS exfiltration | The internal network can't resolve external names. Only the proxy does DNS. |
| Reaching the Mac, the LAN or corporate services | The internal network has no gateway. The proxy's allowlist excludes them, except oMLX on the Mac's port 8000, and only by the name `host.lima.internal`. With `--open`, the proxy refuses any host that resolves to a loopback, private, link-local or CGNAT address, which also covers Zscaler Private Access apps. |
| An editor acting on the Mac for the agent over ACP | The agent-shell config refuses all agent-to-client requests except permission prompts. See risk 10. |
| Git hooks that run on the Mac | `.git/hooks` is mounted read-only. |
| `.git/config` settings that run commands on the Mac (`core.fsmonitor`, `core.hooksPath`, `core.sshCommand`, filter drivers, aliases) | `.git/config` is mounted read-only. |
| Root inside the container, adding capabilities, setuid | Runs as UID 1000, with `cap_drop: ALL` and `no-new-privileges`. |
| Changing its own tools | `/nix/store` in the image is owned by root. There's no package manager. |
| One project's injected memory affecting another project | dirge's global memory is in a separate Docker volume for each project. |
| Container escape reaching your files | The escape lands in the `agent-sandbox` VM, which sees only `~/vc/smartly`. It doesn't see your home directory. |
| Fork bombs, runaway memory | `pids_limit`, `mem_limit` and `cpus` in `compose.yml`. |
| Unpinned agent versions | dirge, nixpkgs and the CA source are pinned in `flake.lock`. `nix flake update dirge` gives a diff of exactly what you're trusting. |

## Remaining, and what could be done

### 1. Files in the project that run on the Mac later (highest risk)

This applies to every writable repo: the project and any added with
`--with-rw`.

The agent can write anything in the project, and some of it runs outside the
sandbox:

- **`flake.nix` and `.envrc` with nix-direnv.** direnv asks you to re-allow a
  changed `.envrc`, but a changed `flake.nix` is re-evaluated without asking.
  A `shellHook` added by the agent runs on the Mac the next time you `cd` in.
- Build and test entry points you run on the Mac: `Makefile`,
  `package.json` scripts, `*.csproj` build targets, test files.
- Editor and tool config: `.dir-locals.el` (Emacs applies it to the
  agent-shell buffer too), `.vscode/tasks.json` and `.vscode/settings.json`,
  `.claude/settings.json` hooks and `.mcp.json`, and `.dirge/` if you ever run
  dirge outside the sandbox.
- `.github/workflows/`: if pushed, they run in CI with CI's secrets.

What you can do:

- Review `git diff` (and `git status` for untracked files) before your shell,
  editor or build touches the project. Look closely at changes to the files
  above.
- For untrusted work, let the agent work on a separate clone under
  `~/vc/smartly` that your shell doesn't auto-load, and bring changes back with
  `git fetch` from that clone. This means only reviewed commits reach your
  real checkout.
- Turn off direnv's automatic loading for that clone, or don't `direnv allow`
  it.

### 2. Data the agent can read can leave through allowed hosts

Anything in the project, including `.env` files, secrets in git history and
test fixtures, goes to the model provider (oMLX or modelhub) as part of normal operation. Every other
allowlisted host is another way out: even a GET to a public host can carry
data in its URL.

What you can do:

- Keep secrets out of projects you open in the sandbox.
- Keep `allowlist.txt` short. Prefer registries and mirrors that only serve
  content over hosts that accept user content, such as GitHub, gists and
  pastebins.
- For full visibility, enable Squid TLS bumping so the proxy can log request
  bodies. This means giving the agent a proxy CA to trust. It's a significant
  extra step.

### 3. Damage to the project

The agent can delete files, make commits and rewrite history. It can't push,
because there are no credentials and GitHub isn't allowlisted.

What you can do: commit or push before starting a session, or use the
separate-clone workflow above.

### 4. The model API keys

The oMLX and modelhub keys are in the container's environment, so the agent
can read them. Because only the allowlisted hosts are reachable, the only
places it can use them are oMLX and modelhub themselves. The agent can also
call any oMLX endpoint on port 8000, not just chat completions, e.g. to load
or unload models if oMLX allows that with the same key.

What you can do: use a key that only the sandbox uses, so it can be revoked
on its own, with a spending limit if modelhub supports one.

### 5. The project's own dirge config

A project's `.dirge/config.json` and `.dirge/plugins/` are merged on top of
the baked-in config, and the agent can write them. Inside the sandbox, the
proxy still limits what they can do. They matter only if you run dirge on the
Mac against that project. That's covered by risk 1.

### 6. Container or VM escape

These are unlikely, but possible through a kernel or runc bug. An escape to
the VM gets:

- write access to all of `~/vc/smartly`
- the VM's Docker daemon
- the VM's unrestricted network access

Getting from the VM onto the Mac needs a second, Virtualization.framework
escape.

What you can do:

- Keep Colima and its VM image updated (`colima delete` and `colima start`
  recreate it).
- Point `AGENT_SANDBOX_ROOT` at a smaller directory, such as one that holds
  only scratch clones.
- Use one VM per project if you want the strongest separation.

### 7. Dependency installs and builds that need the network

Package registries aren't allowlisted, so `npm install`, `dotnet restore`,
`cargo build` and similar fail. This is a usability cost rather than a risk.
Adding a registry to the allowlist is reasonable, but it brings in
supply-chain risk: packages the agent installs run code in the sandbox.
That's acceptable by design, but those packages may also end up in files you
later run on the Mac (risk 1).

### 8. Pinned but unaudited components

dirge is built from source at the locked revision, without review. Squid and
the rest of the image come from nixpkgs.

What you can do: read the dirge changelog or diff before running
`nix flake update dirge`.

### 9. `--open` lets data leave to any public host

With `--open`, anything the agent can read can be sent to any public host:
the project, its git history, and the model API keys in the container's
environment. The oMLX key is useless off the Mac. The modelhub key, if set,
would work from anywhere. The protections for the Mac itself are unchanged.

Web content is also a much larger source of prompt injection than the
project alone.

What you can do:

- Use `--open` only for projects you'd be happy to see published.
- Leave `MODELHUB_QWEN_APIKEY` unset for `--open` runs that use oMLX.

### 10. The ACP client is outside the sandbox

Over ACP, the agent sends requests to the editor, which runs on the Mac.
agent-shell serves `fs/read_text_file` and `fs/write_text_file` for any Mac
path, even when it has advertised those capabilities as off. Saving through
Emacs also runs your save hooks and formatters. dirge doesn't send these
requests, but any process in the container can write to dirge's stdout. The
sandbox therefore depends on the Emacs config refusing them.

What you can do: keep that guard as an allowlist, so a new kind of request in
a future agent-shell version is refused by default. Have the sandboxed agent
refuse to start if the guard isn't in place.
