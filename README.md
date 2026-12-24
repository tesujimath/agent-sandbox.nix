# agent-sandbox.nix

Run the [dirge](https://dirge-code.github.io/) coding agent inside a Docker
container on a dedicated Colima VM, with:

- access only to the one project directory you give it
- no route to the internet except through a proxy that allows only the hosts
  in [allowlist.txt](allowlist.txt), plus oMLX on the Mac's port 8000
- no access to the Mac's home directory, Keychain, SSH agent or credentials

Inside the container, dirge runs in `yolo` permission mode. The sandbox is
the security boundary, so anything the agent does in there is accepted. See
[RISKS.md](RISKS.md) for what that boundary does and doesn't cover.

Yolo mode ignores all deny rules, including any in a project's own
`.dirge/config.json`. dirge warns at startup that it is ignoring 6 deny rules.
These are its built-in denies for `rm -rf /`, `dd`, `mkfs` and the like.
They're redundant in the container, because the agent has no capabilities
and no devices to damage.

## Installing

The flake's Home Manager module puts `agent-sandbox` on the PATH:

```nix
# flake inputs; not following nixpkgs keeps the images as built and tested here
agent-sandbox.url = "github:tesujimath/agent-sandbox.nix";

# Home Manager modules
inputs.agent-sandbox.homeManagerModules.default

# Home Manager config
agent-sandbox.enable = true;
```

Or run it without installing, with
`nix run github:tesujimath/agent-sandbox.nix -- <command> ...`.

## Usage

```sh
export LOCALHOST_OMLX_APIKEY=...
agent-sandbox run ~/vc/smartly/SomeProject
```

The default model is the one oMLX serves on the Mac at `127.0.0.1:8000`. To
use modelhub instead, set `MODELHUB_QWEN_APIKEY` and add
`--provider datacom-modelhub-local-slm` after the project.

| Command | What it does |
|---|---|
| `run [options] <project> [dirge args]` | Run dirge's TUI in the sandbox on `<project>` |
| `acp [options] <project> [dirge args]` | Run dirge as an ACP agent on stdio, for an editor such as Emacs agent-shell |
| `shell [options] <project>` | Open bash in the sandbox instead, e.g. to check what the agent can see |
| `forget <project>` | Delete the project's dirge data volume, which holds dirge's global memory |
| `vm-start`, `vm-stop` | Start or stop the `agent-sandbox` Colima VM |

| Option | What it does |
|---|---|
| `--open` | Allow the whole public internet; see below |
| `--with <repo>` | Also mount another repo, read-only. Repeatable |
| `--with-rw <repo>` | Also mount another repo, writable. Repeatable |

Extra repos have to pass the same checks as the project, and are mounted at
their Mac paths too. In writable ones, `.git/hooks` and `.git/config` are
still read-only. dirge's working directory and memory volume belong to the
project.

`--open` gives the agent the whole public internet on ports 80 and 443, and
turns on dirge's `websearch` and `webfetch` tools. The Mac, the VM and private
networks stay unreachable. See [RISKS.md](RISKS.md) for what this gives up.

The project is mounted in the container at the same path as on the Mac, so
paths in the agent's output work in your editor. Each run gets its own proxy
and network, so several sessions can share a project.

The first `run` creates the Colima VM and loads the images. After that, a run
only reloads the images when the flake's outputs change.

Projects must be ordinary git clones, not worktrees, under `~/vc/smartly`.
That directory is the only thing the VM mounts. To use a different directory,
set `AGENT_SANDBOX_ROOT`. Changing the mount of an existing VM requires
`colima delete -p agent-sandbox` first.

## Layout

| Path | Purpose |
|---|---|
| `flake.nix` | Builds the images for `aarch64-linux` and the `agent-sandbox` launcher for the Mac |
| `nix/images.nix` | The dirge image (with its baked-in dirge config and git config) and the Squid proxy image |
| `allowlist.txt` | Hosts the proxy lets through. Edit it and rerun; the images rebuild |
| `compose.yml` | The two containers and the internal network |
| `agent-sandbox.sh` | The launcher script |

The dirge config is baked into the image at `/etc/dirge/config.json`. It
points at oMLX on the Mac, with Datacom modelhub as a second provider. It
turns off the default Exa MCP server and, unless `--open` is given, the web
tools. It also sets `yolo` mode. A project's own `.dirge/config.json` is merged on
top of it.

The image trusts the Zscaler corporate roots taken from
`devtools-infra.nix`.

## Using it from Emacs agent-shell

agent-shell can start `agent-sandbox acp <project>` as a custom agent. Ask
for extra repos when you start the session, not from config inside the
project, because the agent can write there. Over
ACP, stdout carries only JSON-RPC, and the launcher's own output goes to
stderr.

agent-shell answers an agent's `fs/read_text_file` and `fs/write_text_file`
requests for any path on the Mac. It does this even when it advertises those
capabilities as off. dirge never sends them, but anything running in the
container can write to dirge's stdout. The Emacs config for the sandboxed
agent therefore has to refuse every agent-to-client request except
`session/request_permission`. A sandbox is only as strong as that guard.

dirge's ACP mode doesn't support resuming a session after the process exits.
It denies any tool call that would need approval, so it relies on `yolo`
mode.

When Emacs closes a session it kills the launcher outright. The launcher
can't clean up after itself, so the next launch removes any proxy and network
left behind.

## Requirements

- An `aarch64-linux` Nix builder, e.g. nix-darwin's `nix.linux-builder`.
- Colima. The launcher brings its own `colima`, `docker` and `docker-compose`.

## How the network restriction works

The agent container sits only on `sandbox`, a Docker network with
`internal: true`. That network has no gateway, so the agent has no route to
the internet, the Mac or the LAN, and gets no external DNS. The Squid
container is on both `sandbox` and an ordinary bridge network. It accepts
`CONNECT` to port 443 for hosts in the allowlist, and plain HTTP to
`host.lima.internal:8000`, which Colima maps to oMLX on the Mac's loopback. It
answers 403 to everything else, including other ports on the Mac.

With `--open`, the proxy uses its second config instead. That config allows
any host on ports 80 and 443 (`CONNECT` on 443 only), unless the host resolves
to a loopback, private, link-local, CGNAT or multicast address. Squid checks
every address a name resolves to, so a public name pointing at a private
address is refused too. oMLX is reachable the same way as before.

`HTTPS_PROXY` is set so that dirge, git and curl use the proxy. Setting it
doesn't enforce anything on its own: a program that ignores it simply can't
connect.
