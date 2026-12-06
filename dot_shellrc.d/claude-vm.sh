
# claude-vm-toolbox: the claude toolbox (.containers/claude/Dockerfile.vm) run
# --privileged in its own rootful podman machine, so the agent can run Docker
# and podman containers inside it (real dockerd + rootless podman). Separate
# from claude-toolbox (claude.sh), which stays rootless with limited nested
# podman. ~/.local/bin/claude-vm is the non-interactive counterpart (like
# ~/.local/bin/claude for claude-toolbox): keep the two in sync.
#
# The VM is the isolation boundary: the agent is root in it. So the VM mounts
# only the host dirs listed here, not all of $HOME (podman machine's
# default), and $PWD must be under one of them. Changing the list needs a
# re-init: claude-vm-toolbox-destroy, then claude-vm-toolbox-init.
CLAUDE_VM_MACHINE="claude-vm"
CLAUDE_VM_CONNECTION="${CLAUDE_VM_MACHINE}-root"
CLAUDE_VM_MOUNTS=("${HOME}/repos")
# Host dir for the workmux relay spool. Mounted into the VM too, because the
# relay's usual parent (~/.cache or $XDG_RUNTIME_DIR) isn't.
CLAUDE_VM_RELAY_PARENT="${HOME}/.cache/claude-vm"
CLAUDE_VM_CPUS=6
CLAUDE_VM_MACHINE_MEMORY_MIB=12288
CLAUDE_VM_DISK_GIB=100
# Container cap in the VM. Nested docker/podman containers count against it.
CLAUDE_VM_MEMORY_MIB=10240
CLAUDE_VM_IMAGE="claude-toolbox-vm:latest"
# Volumes live in the VM, separate from claude-toolbox's: Claude config/auth
# and extra tools start fresh here. dockerd's and nested podman's storage are
# volumes on the VM disk: they persist across sessions, and overlay can't
# nest on the container's own overlay root.
CLAUDE_VM_VOLUME="claude-toolbox-config"
CLAUDE_VM_VOLUME_JSON="claude-toolbox-config-json"
CLAUDE_VM_VOLUME_MISE="claude-toolbox-mise"
CLAUDE_VM_VOLUME_DOCKER="claude-toolbox-docker"
CLAUDE_VM_VOLUME_CONTAINERS="claude-toolbox-containers"

# Starts the VM if it exists but isn't running. Fails if it doesn't exist.
_claude_vm_ensure_running() {
  local state
  state="$(podman machine inspect --format '{{.State}}' "$CLAUDE_VM_MACHINE" 2>/dev/null)" || {
    echo "claude-vm: no podman machine '$CLAUDE_VM_MACHINE'; create it with claude-vm-toolbox-init" >&2
    return 1
  }
  if [ "$state" != "running" ]; then
    podman machine start "$CLAUDE_VM_MACHINE"
  fi
}

_claude_vm_check_memory() {
  local vm_bytes need_bytes
  vm_bytes="$(podman --connection "$CLAUDE_VM_CONNECTION" info --format '{{.Host.MemTotal}}' 2>/dev/null)" || return 0
  need_bytes=$(( CLAUDE_VM_MEMORY_MIB * 1024 * 1024 ))
  if [ -n "$vm_bytes" ] && [ "$vm_bytes" -lt "$need_bytes" ]; then
    printf 'claude-vm-toolbox: VM has %d MiB but the container asks for %d MiB, so it is capped at the VM size.\n' \
      "$(( vm_bytes / 1024 / 1024 ))" "$CLAUDE_VM_MEMORY_MIB" >&2
    printf '  fix: podman machine stop %s && podman machine set --memory %d %s && podman machine start %s\n' \
      "$CLAUDE_VM_MACHINE" "$(( CLAUDE_VM_MEMORY_MIB + 2048 ))" "$CLAUDE_VM_MACHINE" "$CLAUDE_VM_MACHINE" >&2
  fi
}

claude-vm-toolbox() {
  _claude_vm_ensure_running || return
  DOTFILES_DIR="${HOME}/.local/share/chezmoi"
  local -a PODMAN_VM
  PODMAN_VM=(podman --connection "$CLAUDE_VM_CONNECTION")
  if ! "${PODMAN_VM[@]}" image inspect "$CLAUDE_VM_IMAGE" >/dev/null 2>&1; then
    "${PODMAN_VM[@]}" build \
      -t "$CLAUDE_VM_IMAGE" \
      -f "$DOTFILES_DIR/.containers/claude/Dockerfile.vm" \
      --build-arg USER_ID="$(id -u)" \
      --build-arg GROUP_ID="$(id -g)" \
      "$DOTFILES_DIR/.containers/claude" || return
  fi
  local vol
  for vol in "$CLAUDE_VM_VOLUME" "$CLAUDE_VM_VOLUME_JSON" "$CLAUDE_VM_VOLUME_MISE" \
             "$CLAUDE_VM_VOLUME_DOCKER" "$CLAUDE_VM_VOLUME_CONTAINERS"; do
    "${PODMAN_VM[@]}" volume create "$vol" >/dev/null 2>&1 || true
  done
  _claude_vm_check_memory

  # Git identity, linked-worktree mount and worktree-prune guard: same as
  # claude-toolbox (see claude.sh for the reasoning).
  local -a GIT_ENV_ARGS WORKTREE_MOUNT_ARGS
  local git_name git_email git_dir git_common_dir
  git_name="$(git -C "$PWD" config --get user.name 2>/dev/null || true)"
  git_email="$(git -C "$PWD" config --get user.email 2>/dev/null || true)"
  if [ -n "$git_name" ]; then
    GIT_ENV_ARGS+=(--env "GIT_AUTHOR_NAME=$git_name" --env "GIT_COMMITTER_NAME=$git_name")
  fi
  if [ -n "$git_email" ]; then
    GIT_ENV_ARGS+=(--env "GIT_AUTHOR_EMAIL=$git_email" --env "GIT_COMMITTER_EMAIL=$git_email")
  fi
  git_dir="$(git -C "$PWD" rev-parse --path-format=absolute --git-dir 2>/dev/null || true)"
  git_common_dir="$(git -C "$PWD" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  if [ -n "$git_common_dir" ] && [ "$git_common_dir" != "$git_dir" ]; then
    WORKTREE_MOUNT_ARGS+=(-v "${git_common_dir}:${git_common_dir}:rw")
  fi
  GIT_ENV_ARGS+=(--env GIT_CONFIG_COUNT=1 --env GIT_CONFIG_KEY_0=gc.worktreePruneExpire --env GIT_CONFIG_VALUE_0=never)

  # No SSH: the VM mounts only CLAUDE_VM_MOUNTS, so neither the ssh-agent
  # socket nor ~/.ssh is visible there, and a bind mount whose source is
  # missing in the VM fails the whole container start. git uses https via gh
  # (GH_TOKEN) instead.

  # Container env from the host-side file, as in claude-toolbox. podman reads
  # it client-side, so it needs no VM mount.
  local -a ENV_FILE_ARGS
  if [ -f "${HOME}/.claude-toolbox.env" ]; then
    ENV_FILE_ARGS+=(--env-file "${HOME}/.claude-toolbox.env")
  fi

  # workmux status relay: same as claude-toolbox (see claude.sh), with the
  # spool under CLAUDE_VM_RELAY_PARENT so the VM can mount it.
  local -a WORKMUX_RELAY_ARGS
  RELAY_DIR=""
  if [ -n "${TMUX_PANE:-}" ] && command -v workmux >/dev/null 2>&1; then
    mkdir -p "$CLAUDE_VM_RELAY_PARENT"
    RELAY_DIR="$(mktemp -d "${CLAUDE_VM_RELAY_PARENT}/claude-workmux-relay.XXXXXX")"
    SHELL_PID=$$
    ( (
      # Unmatched glob: zsh errors by default, bash passes it through literally.
      if [ -n "${ZSH_VERSION:-}" ]; then setopt null_glob; fi
      while [ -d "$RELAY_DIR" ] && kill -0 "$SHELL_PID" 2>/dev/null; do
        for evt in "$RELAY_DIR"/*.evt; do
          [ -f "$evt" ] || continue
          { IFS= read -r relay_args; IFS= read -r relay_payload; } < "$evt" || true
          rm -f "$evt"
          # Allowlist doubling as word-splitting: zsh doesn't split an
          # unquoted $var, so each allowed string maps to explicit args.
          case "$relay_args" in
            "register-agent") set -- register-agent ;;
            "set-window-status working") set -- set-window-status working ;;
            "set-window-status waiting") set -- set-window-status waiting ;;
            "set-window-status done") set -- set-window-status "done" ;;
            "set-window-status clear") set -- set-window-status clear ;;
            *) continue ;;
          esac
          printf '%s' "$relay_payload" | base64 -d 2>/dev/null | workmux "$@" || true
        done
        sleep 0.2
      done
      rm -rf "$RELAY_DIR"
    ) </dev/null >/dev/null 2>&1 & )
    WORKMUX_RELAY_ARGS+=(-v "${RELAY_DIR}:/home/claude-user/.workmux-relay:rw" --env WORKMUX_RELAY_DIR=/home/claude-user/.workmux-relay)
  fi

  # --privileged: dockerd and nested podman need all capabilities and
  # devices, a writable /proc/sys and cgroupfs. That makes the agent root in
  # the VM, the accepted boundary here (see CLAUDE_VM_MOUNTS).
  # No --userns=keep-id: the container keeps the VM's full uid range, which
  # nested rootless podman's subuid mapping needs. Files written to $PWD
  # still land as the host user, via the VM's virtiofs mount.
  #
  # ARGV0=claude: lets workmux recognize the pane as a Claude agent, as in
  # claude-toolbox.
  local podman_status=0
  (exec -a claude "${PODMAN_VM[@]}" run \
    -it \
    --rm \
    --privileged \
    -v "${PWD}:${PWD}:rw" \
    -v "${CLAUDE_VM_VOLUME}:/home/claude-user/.claude:rw" \
    -v "${CLAUDE_VM_VOLUME_JSON}:/home/claude-user/.claude-json-dir:rw" \
    -v "${CLAUDE_VM_VOLUME_MISE}:/opt/mise:rw" \
    -v "${CLAUDE_VM_VOLUME_DOCKER}:/var/lib/docker:rw" \
    -v "${CLAUDE_VM_VOLUME_CONTAINERS}:/home/claude-user/.local/share/containers:rw" \
    "${WORKTREE_MOUNT_ARGS[@]}" \
    "${GIT_ENV_ARGS[@]}" \
    "${ENV_FILE_ARGS[@]}" \
    "${WORKMUX_RELAY_ARGS[@]}" \
    --workdir "$PWD" \
    --env TERM="${TERM:-xterm-256color}" \
    --memory "${CLAUDE_VM_MEMORY_MIB}m" \
    "$CLAUDE_VM_IMAGE") || podman_status=$?
  if [ -n "$RELAY_DIR" ]; then rm -rf "$RELAY_DIR"; fi
  return "$podman_status"
}

# Creates and starts the dedicated rootful VM. Mounts only CLAUDE_VM_MOUNTS
# and the relay dir, not podman machine's default of all of $HOME.
# On macOS, podman runs only one machine at a time: stop the default one
# first (podman machine stop) if it is running.
claude-vm-toolbox-init() {
  local -a mount_args
  local m
  mkdir -p "$CLAUDE_VM_RELAY_PARENT"
  for m in "${CLAUDE_VM_MOUNTS[@]}" "$CLAUDE_VM_RELAY_PARENT"; do
    mount_args+=(--volume "${m}:${m}")
  done
  podman machine init "$CLAUDE_VM_MACHINE" \
    --rootful \
    --cpus "$CLAUDE_VM_CPUS" \
    --memory "$CLAUDE_VM_MACHINE_MEMORY_MIB" \
    --disk-size "$CLAUDE_VM_DISK_GIB" \
    "${mount_args[@]}" \
    --now
}

# Rebuilds the image. Volumes (Claude config, tools, docker/podman storage)
# are kept.
claude-vm-toolbox-new() {
  _claude_vm_ensure_running || return
  podman --connection "$CLAUDE_VM_CONNECTION" image rm "$CLAUDE_VM_IMAGE"
  claude-vm-toolbox
}

# Attaches a shell to an already-running claude-vm-toolbox container, as
# claude-toolbox-enter does for claude-toolbox. The shell is claude-user,
# like Claude itself (the image's default user is root, see Dockerfile.vm).
claude-vm-toolbox-enter() {
  local containers container
  containers="$(podman --connection "$CLAUDE_VM_CONNECTION" ps --filter "ancestor=$CLAUDE_VM_IMAGE" --format '{{.ID}} {{.Names}} {{.Status}}' 2>/dev/null)"
  if [ -z "$containers" ]; then
    echo "No running claude-vm-toolbox container found." >&2
    return 1
  fi
  if [ "$(echo "$containers" | wc -l)" -gt 1 ] && command -v fzf >/dev/null 2>&1; then
    container="$(echo "$containers" | fzf --prompt="claude-vm-toolbox container> " | awk '{print $1}')"
    [ -n "$container" ] || return 1
  else
    container="$(echo "$containers" | head -n1 | awk '{print $1}')"
  fi
  podman --connection "$CLAUDE_VM_CONNECTION" exec -it --user claude-user "$container" bash
}

# Deletes the VM and everything in it: image, Claude config/auth, installed
# tools, docker/podman storage. Host files are untouched.
claude-vm-toolbox-destroy() {
  podman machine rm "$CLAUDE_VM_MACHINE"
}
