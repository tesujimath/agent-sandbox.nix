# Slim the proxy image

Status: open, deferred. Raised 2026-12-24.

## Problem

The proxy image is 194 MB (`docker image inspect`). `docker images` shows
401 MB, because the Colima VM uses containerd's image store, which counts
both the compressed and the unpacked layers.

Nearly all of it is nixpkgs' squid closure (181 MB). nixpkgs builds squid with
every auth, external ACL and logging helper in `libexec/`. Those helpers pull in
perl (57 MB), openldap, krb5, PAM, cyrus-sasl, Berkeley DB 4.8 and 5.3, and
several `-dev` outputs. Our `squid.conf` in `nix/images.nix` uses none of them.

Disk space barely matters for a local image. The stronger reason to do this
is attack surface. The proxy is the only container on a real network, so it
should carry as little unused code as possible.

## Proposal

Override squid in `nix/images.nix` so that it builds without the helpers and
their dependencies. For example, use `overrideAttrs` to pass
`--disable-auth`, `--disable-external-acl-helpers`,
`--disable-url-rewrite-helpers`, `--disable-storeid-rewrite-helpers` and
`--without-*` flags, and remove the unneeded `buildInputs`. Then check
the closure with `nix path-info -rsSh`.

## Acceptance criteria

- The proxy closure no longer contains perl, openldap, krb5, linux-pam,
  cyrus-sasl, db or any `-dev` outputs.
- The image is well under 100 MB by `docker image inspect`. This estimate is
  untested.
- The smoke tests in `HANDOFF.md` ("End-to-end checks passed") still pass.

## Considerations

- squid has to be rebuilt from source on the Linux builder, because the
  override won't be in cache.nixos.org. Until the team binary cache exists,
  everyone else using this repo will rebuild it too.
- Some helpers may be built unconditionally or be needed at runtime
  (`unlinkd`, `log_file_daemon`). Keep anything squid starts with our config.
- The squid version follows nixpkgs, so a later nixpkgs bump can break the
  override.
