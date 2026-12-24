# Wrapped by writeShellApplication in flake.nix, which provides
# AGENT_IMAGE, PROXY_IMAGE, their tarballs, and COMPOSE_FILE.

# Without this, a failed check inside $(...) wouldn't stop the launcher.
shopt -s inherit_errexit

profile=agent-sandbox
root="$(cd "${AGENT_SANDBOX_ROOT:-$HOME/vc/smartly}" && pwd -P)"
export DOCKER_HOST="unix://$HOME/.colima/$profile/docker.sock"

usage() {
  cat <<EOF
Usage:
  agent-sandbox run [options] <project-dir> [dirge args...]   run dirge in the sandbox
  agent-sandbox acp [options] <project-dir> [dirge args...]   dirge as an ACP agent on stdio, for editors
  agent-sandbox shell [options] <project-dir>                 bash in the sandbox instead of dirge
  agent-sandbox forget <project-dir>                delete the project's dirge memory volume
  agent-sandbox vm-start | vm-stop                  manage the dedicated Colima VM

Options:
  --open           allow any public host on ports 80 and 443, and turn on
                   dirge's web tools; the Mac and private networks stay
                   unreachable
  --with <dir>     also mount another repo, read-only (repeatable)
  --with-rw <dir>  also mount another repo, writable (repeatable)

Projects must be git clones (not worktrees) under $root.
The VM mounts only that directory; override with AGENT_SANDBOX_ROOT.
EOF
}

vm_start() {
  if colima status -p "$profile" >/dev/null 2>&1; then
    return
  fi
  # Narrow mount: an escape from a container lands in this VM, so it should
  # see nothing beyond the projects the agent works on.
  colima start -p "$profile" --activate=false \
    --vm-type vz --mount-type virtiofs --mount "$root:w" \
    --cpu 4 --memory 8 --disk 60
}

load_image() {
  local image="$1" tarball="$2"
  if ! docker image inspect "$image" >/dev/null 2>&1; then
    docker load <"$tarball"
  fi
}

# Prints the canonical path of repo $1, or exits if it can't be mounted.
check_repo() {
  local dir
  dir="$(cd "$1" && pwd -P)"
  case "$dir/" in
    "$root"/*) ;;
    *)
      echo "error: $dir is not under $root, which is all the VM can see" >&2
      exit 1
      ;;
  esac
  if [[ ! -d "$dir/.git" ]]; then
    echo "error: $dir/.git is not a directory (worktrees and non-git dirs are unsupported)" >&2
    exit 1
  fi
  # Paths go into generated YAML as double-quoted strings.
  if [[ "$dir" == *[\"\\]* || "$dir" == *$'\n'* ]]; then
    echo "error: $dir contains a quote, backslash or newline" >&2
    exit 1
  fi
  echo "$dir"
}

project_args() {
  if [[ $# -lt 1 ]]; then
    usage >&2
    exit 2
  fi
  PROJECT_DIR="$(check_repo "$1")"
  export PROJECT_DIR
  mkdir -p "$PROJECT_DIR/.git/hooks"
  name="$(basename "$PROJECT_DIR" | tr -c 'a-zA-Z0-9_-' '-' | tr '[:upper:]' '[:lower:]')"
  name="${name%-}"
  DIRGE_DATA_VOLUME="agent-sandbox-${name}_dirge-data"
  export DIRGE_DATA_VOLUME
  # One compose project per run, so concurrent sessions on the same project
  # each get their own proxy and network.
  compose=(docker-compose -f "$COMPOSE_FILE" -p "agent-sandbox-${name}-$$")
  extra_mounts
}

check_extra() {
  local dir
  dir="$(check_repo "$1")"
  if [[ "$dir" == "$PROJECT_DIR" ]]; then
    echo "error: $dir is the project itself" >&2
    exit 1
  fi
  echo "$dir"
}

bind_mount() {
  printf '      - {type: bind, source: "%s", target: "%s", read_only: %s}\n' "$1" "$1" "$2"
}

# Compose files can't loop, so the extra repos go in a generated override.
extra_mounts() {
  local dir
  if [[ ${#extra_ro[@]} -eq 0 && ${#extra_rw[@]} -eq 0 ]]; then
    return
  fi
  override="$(mktemp "${TMPDIR:-/tmp}/agent-sandbox-compose.XXXXXX")"
  trap 'rm -f "$override"' EXIT
  {
    printf 'services:\n  dirge:\n    volumes:\n'
    for dir in "${extra_ro[@]}"; do
      dir="$(check_extra "$dir")"
      bind_mount "$dir" true
    done
    for dir in "${extra_rw[@]}"; do
      dir="$(check_extra "$dir")"
      mkdir -p "$dir/.git/hooks"
      bind_mount "$dir" false
      # As for the project: these would run on the Mac.
      bind_mount "$dir/.git/hooks" true
      bind_mount "$dir/.git/config" true
    done
  } >"$override"
  compose+=(-f "$override")
}

# Editors kill the launcher with SIGKILL, so its EXIT trap never tears down
# the run. Each run's compose project ends in the launcher's PID; take down
# any whose launcher has gone.
reap_orphans() {
  local project
  for project in $(docker ps -a --filter label=com.docker.compose.project \
    --format '{{.Label "com.docker.compose.project"}}' | sort -u); do
    [[ $project =~ ^agent-sandbox-.+-([0-9]+)$ ]] || continue
    ps -p "${BASH_REMATCH[1]}" >/dev/null && continue
    docker-compose -f "$COMPOSE_FILE" -p "$project" down
  done
}

prepare() {
  vm_start
  load_image "$AGENT_IMAGE" "$AGENT_IMAGE_TARBALL"
  load_image "$PROXY_IMAGE" "$PROXY_IMAGE_TARBALL"
  if ! docker volume inspect "$DIRGE_DATA_VOLUME" >/dev/null 2>&1; then
    docker volume create "$DIRGE_DATA_VOLUME" >/dev/null
  fi
  reap_orphans
}

run_in_sandbox() {
  trap '"${compose[@]}" down >&2; rm -f "$override"' EXIT
  "${compose[@]}" run --rm "$@"
}

require_api_key() {
  if [[ -z "${LOCALHOST_OMLX_APIKEY:-}${MODELHUB_QWEN_APIKEY:-}" ]]; then
    echo "error: set LOCALHOST_OMLX_APIKEY (oMLX, the default) or MODELHUB_QWEN_APIKEY (with --provider datacom-modelhub-local-slm)" >&2
    exit 1
  fi
}

cmd="${1:-}"
shift || true
export PROXY_POLICY=allowlist WEB_TOOLS=0
extra_ro=()
extra_rw=()
override=
while [[ $# -gt 0 ]]; do
  case "$1" in
    --open)
      PROXY_POLICY=open
      WEB_TOOLS=1
      shift
      ;;
    --with)
      extra_ro+=("${2:?--with needs a directory}")
      shift 2
      ;;
    --with-rw)
      extra_rw+=("${2:?--with-rw needs a directory}")
      shift 2
      ;;
    *) break ;;
  esac
done
case "$cmd" in
  run)
    require_api_key
    project_args "$@"
    shift
    prepare
    run_in_sandbox dirge "$@"
    ;;
  acp)
    require_api_key
    project_args "$@"
    shift
    # stdout is the ACP channel, so everything else goes to stderr.
    prepare >&2
    run_in_sandbox -T dirge --acp "$@"
    ;;
  shell)
    project_args "$@"
    prepare
    run_in_sandbox --entrypoint bash dirge
    ;;
  forget)
    project_args "$@"
    docker volume rm "$DIRGE_DATA_VOLUME"
    ;;
  vm-start) vm_start ;;
  vm-stop) colima stop -p "$profile" ;;
  -h | --help | help) usage ;;
  *)
    usage >&2
    exit 2
    ;;
esac
