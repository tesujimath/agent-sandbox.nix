# Wrapped by writeShellApplication in flake.nix, which provides
# AGENT_IMAGE, PROXY_IMAGE, their tarballs, and COMPOSE_FILE.

profile=agent-sandbox
root="$(cd "${AGENT_SANDBOX_ROOT:-$HOME/vc/smartly}" && pwd -P)"
export DOCKER_HOST="unix://$HOME/.colima/$profile/docker.sock"

usage() {
  cat <<EOF
Usage:
  agent-sandbox run <project-dir> [dirge args...]   run dirge in the sandbox
  agent-sandbox shell <project-dir>                 bash in the sandbox instead of dirge
  agent-sandbox forget <project-dir>                delete the project's dirge memory volume
  agent-sandbox vm-start | vm-stop                  manage the dedicated Colima VM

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

project_args() {
  if [[ $# -lt 1 ]]; then
    usage >&2
    exit 2
  fi
  PROJECT_DIR="$(cd "$1" && pwd -P)"
  export PROJECT_DIR
  case "$PROJECT_DIR/" in
    "$root"/*) ;;
    *)
      echo "error: $PROJECT_DIR is not under $root, which is all the VM can see" >&2
      exit 1
      ;;
  esac
  if [[ ! -d "$PROJECT_DIR/.git" ]]; then
    echo "error: $PROJECT_DIR/.git is not a directory (worktrees and non-git dirs are unsupported)" >&2
    exit 1
  fi
  mkdir -p "$PROJECT_DIR/.git/hooks"
  name="$(basename "$PROJECT_DIR" | tr -c 'a-zA-Z0-9_-' '-' | tr '[:upper:]' '[:lower:]')"
  compose=(docker-compose -f "$COMPOSE_FILE" -p "agent-sandbox-${name%-}")
}

prepare() {
  vm_start
  load_image "$AGENT_IMAGE" "$AGENT_IMAGE_TARBALL"
  load_image "$PROXY_IMAGE" "$PROXY_IMAGE_TARBALL"
}

run_in_sandbox() {
  local status=0
  "${compose[@]}" run --rm "$@" || status=$?
  "${compose[@]}" down
  return "$status"
}

cmd="${1:-}"
shift || true
case "$cmd" in
  run)
    if [[ -z "${LOCALHOST_OMLX_APIKEY:-}${MODELHUB_QWEN_APIKEY:-}" ]]; then
      echo "error: set LOCALHOST_OMLX_APIKEY (oMLX, the default) or MODELHUB_QWEN_APIKEY (with --provider datacom-modelhub-local-slm)" >&2
      exit 1
    fi
    project_args "$@"
    shift
    prepare
    run_in_sandbox dirge "$@"
    ;;
  shell)
    project_args "$@"
    prepare
    run_in_sandbox --entrypoint bash dirge
    ;;
  forget)
    project_args "$@"
    "${compose[@]}" down --volumes
    ;;
  vm-start) vm_start ;;
  vm-stop) colima stop -p "$profile" ;;
  -h | --help | help) usage ;;
  *)
    usage >&2
    exit 2
    ;;
esac
