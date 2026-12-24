# Pick extra repos in Emacs with a directory picker

Status: open. Raised 2026-12-24. The code is in `~/.emacs.d`, not this repo.

## Problem

`tesujimath/agent-shell-dirge-sandbox-start-agent` in
`~/.emacs.d/lisp/init-ai-agent-shell-sandbox.el` offers extra repos by
listing the git repos under `tesujimath/agent-sandbox-root`, which is
hard-coded to `~/vc/smartly`. That duplicates the launcher's root, which in
turn is the Colima VM's mount (see `configurable-vm-roots.md`). Emacs
shouldn't need to know where repos live; the launcher already validates
every path.

## Proposal

Replace the `completing-read-multiple` over repo names with a directory
picker loop:

- The first default directory is the **project's parent**, because extra repos
  are nearly always siblings of the project. Simon first suggested `~`, and
  agreed to the parent pending a decision; it's a one-line difference.
- After each pick, the default becomes the picked repo's parent, so
  siblings need no browsing and another tree is reached only once.
- RET on the default directory itself, without picking a repo, ends the loop.
- The loop runs once for read-only repos and once for writable ones. The
  writable loop starts where the read-only one left off.
- Emacs checks only the cheap local things: the pick has a `.git` directory,
  isn't the project, and isn't already picked. Being under the VM's mounted
  root is left to the launcher.
- Remove `tesujimath/agent-sandbox-root` and `tesujimath/agent-sandbox-repos`.
  Nothing else uses them.

Keep the existing rule that extra repos are prompted for, never read from the
project, because the agent can write to the project.

## Open question

In `acp` mode, a launcher rejection, such as a repo that isn't under the
root, reaches the user as the agent failing to start. Check how that looks
in agent-shell. If it's too obscure, add an `agent-sandbox check <repo>...`
subcommand that runs the launcher's existing `check_repo`, and call it from
Emacs before starting. The root then stays known only to the launcher.

## Acceptance criteria

- No hard-coded path in `init-ai-agent-shell-sandbox.el`.
- Picking two siblings of the project needs no browsing.
- Picking a non-git directory, the project, or a duplicate is refused in the
  minibuffer.
- Picking a repo outside the VM's root fails with an understandable message.
