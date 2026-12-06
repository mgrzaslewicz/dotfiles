# Container Environment

Running in containerized environment.

## Available Tools

- **mise**: Runtime version manager for language toolchains
  - Install runtimes: `mise use <tool>@<version>`
  - List versions: `mise ls-remote <tool>`
  - Examples: `mise use node@20`, `mise use python@3.11`
- **apt-get**: update and install, try to use it for anything not available to install with `mise`
- **docker** (real Docker Engine) and **podman**: both work for pull, build, run and compose. This container runs `--privileged` inside a dedicated VM, which is the isolation boundary.
  - `docker`, `docker compose`, `docker buildx`: talk to the `dockerd` in this container (`/var/run/docker.sock`; log in `/var/log/dockerd.log`). Testcontainers and Docker SDKs work with their defaults.
  - `podman`, `podman-compose`: rootless as claude-user, with a real subuid range, so images with several uids and `USER` switching behave normally.
  - The two engines have separate image stores: an image built with `podman` isn't visible to `docker`, and the other way round.
  - Both stores persist across container restarts (VM-side volumes). Prune what you no longer need: `docker system prune`, `podman system prune`.
  - Public registries only (docker.io, ghcr.io, quay.io, etc.): no private registry credentials are configured.
  - Published ports (`-p 8080:80`) are reachable from inside this container (`localhost:8080`), not from the user's host.
- **git over SSH**: not available here (no ssh-agent and no `~/.ssh` in the VM). Use `https://github.com/...` remotes, which work through `gh`.

- **gh**: GitHub CLI, authenticated via `GH_TOKEN`, loaded from the host's `~/.claude-toolbox.env`. Also wired as git's credential helper, so `git` over `https://github.com/...` works too. If `GH_TOKEN` is unset, the host file is missing it — don't try `gh auth login` here; tell the user to add `GH_TOKEN=...` to `~/.claude-toolbox.env` on the host and restart the container.

## Missing tools in the container

- Don't just accept a tool is missing
- Use `mise registry` to discover what can be installed, use `apt-get` as a fallback

## Constraints

- **No sudo access**: Only available for `apt-get update` and `apt-get install <package>`
- Use mise for language runtimes instead of system package manager

