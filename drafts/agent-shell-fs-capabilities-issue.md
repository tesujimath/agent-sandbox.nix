# Draft: issue for xenodium/agent-shell

Not filed. For Simon to review.

Checked on 2026-12-24 against upstream `f514d2b` (agent-shell 1.1.7):

- No existing issue or PR covers this. The 11 open issues are unrelated, and
  searches for the fs methods, `text-file-capabilities`, the path resolver
  and sandboxing found only devcontainer and resolver usability issues
  (#19, #85, #91, #573, #575, #836).
- The repo has no `SECURITY.md`, and private vulnerability reporting is off,
  so a public issue is the only channel.
- The issue template's first checkbox is "I agree to communicate with the
  author myself (not AI-generated)". This draft was written by Claude, so
  Simon needs to put it in their own words, or at least read it closely
  enough to stand behind it, before ticking that box.
- Still to fill in before filing:
  - Versions. Simon's Emacs runs agent-shell 0.78.2 (`164332b`) and acp.el
    0.15.2 (`242cef6`), and both are behind upstream. The template asks for
    the latest versions, so either update first, or say that the bug was
    confirmed by reading the code at `f514d2b`.
  - Steps to reproduce and ACP traffic, which the README asks for. A small
    fake agent that advertises nothing and sends `fs/read_text_file` would
    cover both.

---

**Title:** fs/read_text_file and fs/write_text_file are served even when text file capabilities are disabled

## Checklist

- [ ] *I agree to communicate with the author myself* (not AI-generated).
- [ ] I've read the README's [Filing issues](https://github.com/xenodium/agent-shell?tab=readme-ov-file#filing-issues) section.
- [ ] I'm running the latest versions (fill in below).
  - agent-shell version:
  - acp.el version:
  - ACP package (e.g. claude-agent-acp) version: n/a (the agent's own ACP support)
  - Agent CLI (e.g. claude, gemini) version:
- [ ] For requesting new agent support, I'm including a link to the ACP-capable agent or related ACP package.
- [ ] For issues, I'm including [ACP traffic](https://github.com/xenodium/agent-shell?tab=readme-ov-file#how-do-i-viewget-agent-client-protocol-traffic) (as per README).

### Summary

`agent-shell-text-file-capabilities` controls what agent-shell advertises in
`initialize`, but the handlers for `fs/read_text_file` and
`fs/write_text_file` don't check it. With the default
`agent-shell-path-resolver-function` (nil, so `identity`), an agent that
sends these requests anyway can read or write any file the Emacs process can,
with or without the capabilities.

### Details

At f514d2b:

- `initialize` advertises `readTextFile`/`writeTextFile` from
  `agent-shell-text-file-capabilities`
  ([agent-shell.el#L8488-L8489](https://github.com/xenodium/agent-shell/blob/f514d2b022195d5e9d8ab8d8f905ac5a9f4e8fb0/agent-shell.el#L8488-L8489)).
- `agent-shell--on-request` sends both methods to their handlers
  unconditionally
  ([#L4689-L4696](https://github.com/xenodium/agent-shell/blob/f514d2b022195d5e9d8ab8d8f905ac5a9f4e8fb0/agent-shell.el#L4689-L4696)).
- Both handlers take the path from the request and pass it through
  `agent-shell--resolve-path`
  ([read](https://github.com/xenodium/agent-shell/blob/f514d2b022195d5e9d8ab8d8f905ac5a9f4e8fb0/agent-shell.el#L4748-L4751),
  [write](https://github.com/xenodium/agent-shell/blob/f514d2b022195d5e9d8ab8d8f905ac5a9f4e8fb0/agent-shell.el#L4878-L4881)).
  With no resolver set, that's `identity`
  ([#L4934-L4936](https://github.com/xenodium/agent-shell/blob/f514d2b022195d5e9d8ab8d8f905ac5a9f4e8fb0/agent-shell.el#L4934-L4936)).
  The write handler also creates missing parent directories.

The only thing that refuses these requests when the capabilities are off is
`agent-shell-devcontainer-resolve-path`
([agent-shell-devcontainer.el#L45-L63](https://github.com/xenodium/agent-shell/blob/f514d2b022195d5e9d8ab8d8f905ac5a9f4e8fb0/agent-shell-devcontainer.el#L45-L63)).
That works for devcontainer users. But it means the protection described in
the README ("to prevent the agent running inside the container to access your
local file-system altogether ... disable the 'read/write text file' client
capabilities") depends on which resolver is in use, rather than on the
setting itself. It doesn't apply when:

- the container mounts the project at the same path as on the host, so
  `identity` is the correct resolver and none is set, or
- the user writes their own resolver.

### Why it matters

Running an agent in a container is usually about not trusting what runs
inside it. A well-behaved agent won't send requests for capabilities that
weren't advertised. But the client can't rely on that:

- the agent can be steered by prompt injection, and
- any process in the container running as the same user can write to the
  agent's stdout (for example through `/proc/<pid>/fd/1`), and so send JSON-RPC
  requests to agent-shell in the agent's name.

So turning off the capabilities is the obvious way to keep a containerised
agent out of the host filesystem, and at the moment it doesn't do that on its
own.

### Suggested fix

1. Record the capabilities actually advertised in `initialize` in the shell's
   state. If the agent sends `fs/read_text_file` or `fs/write_text_file` when
   the matching capability wasn't advertised, refuse it with the same -32601
   response that unhandled methods get. Checking the advertised value, rather
   than the variable when the request arrives, also covers users who set
   `agent-shell-text-file-capabilities` buffer-locally.
2. Separately, and maybe as an opt-in: when the capabilities are on, restrict
   paths to the working directory even with the default resolver, as the
   devcontainer resolver already does.

I'm happy to send a PR for (1) if that approach sounds right.

### Workaround

We use `:around` advice on `agent-shell--on-request` that refuses every
agent-to-client request from our containerised agents except
`session/request_permission`.
