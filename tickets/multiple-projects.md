# Mount several projects in one sandbox session

Status: done 2026-12-24. Extra repos are read-only by default (`--with`),
or writable per repo (`--with-rw`). In Emacs, `C-u M-x
tesujimath/agent-shell-dirge-sandbox-start-agent` prompts for them.

## Problem

The sandbox mounts one project. Several repos under `~/vc/smartly` belong
together, and Simon wants an agent to be able to inspect them in the same
session.

## Proposal

- The launcher takes one primary project, which becomes the agent's working
  directory, plus any number of extra projects:
  `agent-sandbox run <project> --with <other> --with <other> ...`.
- Mount each project at its Mac path, as with the primary project.
- Apply the same protections to every mounted repo: `.git/hooks` and
  `.git/config` read-only, and the same checks that it's a git clone under
  the sandbox root.
- Decide whether extra projects are mounted read-only by default, with an
  option to make them writable. Read-only is safer for "inspect", but some
  tasks need changes across repos.
- Because compose files can't loop, have the launcher generate a compose
  override file with the extra volumes.
- Keep dirge's state volume keyed by the primary project.

## Considerations

- Every extra repo widens what the agent can read and send through allowed
  hosts (RISKS.md risk 2) and write (risk 1).
- ACP sessions from Emacs send one `cwd`, so the primary project is the
  agent-shell buffer's project. Extra projects need another way in for
  agent-shell, for example a per-project or per-buffer variable that the
  launcher command reads.

## Acceptance criteria

- The agent can read files in every mounted project at their Mac paths.
- Writes to read-only extra projects fail.
- None of the mounted repos' `.git/hooks` or `.git/config` can be written.
