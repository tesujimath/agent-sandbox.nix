# Correct RISKS.md about container escapes

Status: open. Raised 2026-12-24. Small, documentation only.

## Problem

`RISKS.md` risk 6, and the "Container escape reaching your files" row near
the top, say an escape lands in the VM, which sees only `~/vc/smartly`, and
that reaching the Mac needs a second Virtualization.framework escape.

That understates it. The VM mounts `~/vc/smartly` writable, so an escape can
plant `.git/hooks`, `.git/config`, `.envrc` or `.dir-locals.el` in *any*
repo there, not just the agent's project. Those run code on the Mac, as
Simon, the next time Simon uses git, direnv or Emacs in that repo. The
read-only `.git/hooks` and `.git/config` mounts protect only against the
agent inside the container, not against an escape.

## Proposal

Reword risk 6 and the summary row to say that an escape gets:

- write access to every repo under the VM's root, and from there, delayed
  code execution on the Mac through planted hooks and editor or direnv files;
- the VM's Docker daemon and its unrestricted network access, as now.

A second Virtualization.framework escape is needed only for *immediate*
access to the rest of the Mac. Mention the per-session VM as the mitigation,
and link `configurable-vm-roots.md` for why the root must stay narrow.

## Acceptance criteria

- `RISKS.md` no longer implies that an escape is contained to the VM.
