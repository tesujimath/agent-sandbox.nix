# Make the VM's mounted roots configuration, and detect drift

Status: open. Raised 2026-12-24.

## Background

The Docker daemon runs in the Colima VM, so bind-mount sources are resolved
in the VM's filesystem. The only Mac paths the VM has are the ones Colima
mounts at VM start: today `~/vc/smartly`, writable (`vm_start` in
`agent-sandbox.sh`). A bind mount of any other path silently becomes an empty
directory, which is why `check_repo` rejects repos outside `$root`.

So there are two layers:

- the container mounts (project, `--with`, `--with-rw`) are what the agent
  sees;
- the VM mount (the root) is what a container escape sees.

## Security implications of widening the root

An escape gets root in the VM, with write access to the whole mount. Even
with today's root, that means planting `.git/hooks`, `.git/config`, `.envrc`
or `.dir-locals.el` in any repo under `~/vc/smartly`, which gets code run on
the Mac the next time Simon uses git, direnv or Emacs there. See
`risk-6-escape-wording.md`.

Widening to `~` would add direct access to `~/.ssh`, `~/.aws`, tokens in
`~/.config`, shell rc files, `~/home.nix` (code runs at the next switch)
and browser profiles under `~/Library`. That turns "an escape compromises
Smartly work" into "an escape compromises Simon's identity". **Never mount
`~`, or any tree that contains dotfiles or credentials.**

## Alternatives rejected

- **Per-run VM mounts.** Lima can't add mounts to a running VM. Changing them
  means a restart, which takes tens of seconds and kills concurrent sessions.
- **One VM per session.** This gives the strongest separation (and is already
  mentioned in `RISKS.md`), but costs VM startup time and memory on every
  launch. Worth keeping in mind; not now.

## Bug: root drift

The launcher reads `AGENT_SANDBOX_ROOT` on every run, but the root is applied
to the VM only when it's created or started, and then persists in
`~/.colima/agent-sandbox/colima.yaml`. If the variable changes while the VM
is running, or after the VM was created, `check_repo` approves paths the VM
can't see, and the mounts come up empty.

## Proposal

- Replace `AGENT_SANDBOX_ROOT` with a list of roots, set through a Home
  Manager option such as `agent-sandbox.roots` (default
  `[ "~/vc/smartly" ]`), baked into the wrapper by the module. Colima
  takes several `--mount` flags.
- Have the launcher read the VM's actual mounts (from `colima.yaml`, or
  `colima list --json` if that shows them). Validate repos against those, and
  refuse with "restart the VM with `agent-sandbox vm-stop`" if they differ
  from the configured roots.
- Document in `README.md` and `RISKS.md` that each root widens what an escape
  reaches by exactly that tree.

## Acceptance criteria

- Two roots configured in `~/home.nix`, and repos under either can be
  mounted.
- Changing the roots without restarting the VM gives a clear error, not
  empty mounts.
- Repos outside every root are still rejected.
- Smoke tests and an ACP session re-run.
