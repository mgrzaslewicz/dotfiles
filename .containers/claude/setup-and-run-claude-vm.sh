#!/bin/bash
# Entry point of the VM variant image (Dockerfile.vm). Runs as root: starts
# Docker Engine, then drops to claude-user and hands over to the shared
# setup-and-run-claude.sh. Args are forwarded to it (and from it to claude).
set -euo pipefail

# cgroup v2 nesting, as in moby's official dind entrypoint (hack/dind).
# dockerd can only create child cgroups under a cgroup that has no processes
# of its own, so move everything in the root of this container's cgroup
# namespace into an "init" leaf, then delegate all controllers to children.
# Needs a private cgroupns + writable cgroupfs, i.e. `--privileged` on
# cgroup v2 (podman's default there).
if [ -f /sys/fs/cgroup/cgroup.controllers ]; then
    mkdir -p /sys/fs/cgroup/init
    xargs -rn1 < /sys/fs/cgroup/cgroup.procs > /sys/fs/cgroup/init/cgroup.procs 2>/dev/null || :
    sed -e 's/ / +/g' -e 's/^/+/' < /sys/fs/cgroup/cgroup.controllers \
        > /sys/fs/cgroup/cgroup.subtree_control 2>/dev/null || :
fi

# dockerd's storage (/var/lib/docker) is a volume, see claude-vm-toolbox
# (dot_shellrc.d/claude-vm.sh).
# Best-effort: a dockerd that fails to come up must not block Claude itself;
# its log says why.
dockerd > /var/log/dockerd.log 2>&1 &
for _ in $(seq 1 30); do
    [ -S /var/run/docker.sock ] && break
    sleep 1
done
if [ ! -S /var/run/docker.sock ]; then
    echo "claude-vm: dockerd did not start within 30s, see /var/log/dockerd.log" >&2
fi

# Drop to claude-user. setpriv (util-linux) switching from uid 0 to a
# non-zero uid clears the effective/permitted capabilities, so Claude runs
# unprivileged. --init-groups picks up the docker group. The environment
# (HOME, PATH, MISE_*) and working directory are kept.
exec setpriv --reuid=claude-user --regid=claude-user --init-groups \
    /bin/bash /home/claude-user/setup-and-run-claude.sh "$@"
