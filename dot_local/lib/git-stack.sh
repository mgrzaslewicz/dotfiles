# Shared by the git-* commands in ~/.local/bin that work on stacks of branches (terms: GLOSSARY.md in the dotfiles
# repo). Sourced, with PROGRAM set to the command's name for error messages.
#
# Keep it compatible with bash 3.2 (macOS): no associative arrays, no mapfile.

die() {
  echo "$PROGRAM: $*" >&2
  exit 1
}

tip() { git rev-parse --verify --quiet "refs/heads/$1^{commit}"; }
is_ancestor() { git merge-base --is-ancestor "$1" "$2"; }

# Tips the branch reached by its own work. Entries where it only landed on another branch's commit (creation,
# fast-forward merge, reset, rebase of an empty branch) say nothing about which of the two is the parent.
own_tips() {
  local log
  log=$(git log -g --format='%H %gs' "refs/heads/$1" -- 2>/dev/null) || log=""
  if [ -z "$log" ]; then
    tip "$1"
    return
  fi
  BRANCH="$1" awk '
    function ends_with(s, suffix) { return substr(s, length(s) - length(suffix) + 1) == suffix }
    {
      sha = $1
      msg = substr($0, length(sha) + 2)
      # Created from its own remote branch: those commits are its own
      if (msg ~ /^branch: Created from / && !ends_with(msg, "/" ENVIRON["BRANCH"])) next
      if (msg ~ /^branch: Reset to / || msg ~ /^Branch: renamed / || msg ~ /^reset: moving to /) next
      if (msg ~ /^merge .*: Fast-forward$/) next
      if (msg ~ /^(rebase|pull)/ && ends_with(msg, " onto " sha)) next
      print sha
    }' <<<"$log"
}

owns() { own_tips "$1" | awk -v sha="$2" '$1 == sha { found = 1 } END { exit !found }'; }

# nearest_point <commits, newest first> <branch>: "<position> <sha>" of the branch's nearest tip among the commits
nearest_point() {
  { tip "$2"; own_tips "$2"; echo --; echo "$1"; } | awk '
    !listing && $1 == "--" { listing = 1; next }
    !listing { tips[$1] = 1; next }
    { position++ }
    !found && ($1 in tips) { print position, $1; found = 1 }'
}

# All of the branch's changes are in the trunk, whatever the merge method was
is_merged() {
  local tree base commits squashed
  # Merging it would not change the trunk
  if tree=$(git merge-tree --write-tree "$TRUNK" "$1" 2>/dev/null); then
    [ "$tree" != "$(git rev-parse "$TRUNK^{tree}")" ] || return 0
  fi
  # The trunk may have changed the same lines since. Look for the merged patches themselves:
  # one per commit (rebase merge), or all in one (squash merge)
  base=$(git merge-base "$TRUNK" "$1") || return 1
  if [ -z "$(git rev-list --merges "$TRUNK..$1")" ]; then
    commits=$(git cherry "$TRUNK" "$1")
    [ -z "$commits" ] || grep -q '^+' <<<"$commits" || return 0
  fi
  squashed=$(git commit-tree "$1^{tree}" -p "$base" -m squashed)
  [ "$(git cherry "$TRUNK" "$squashed")" = "- $squashed" ]
}

rebase_in_progress() {
  local git_dir
  git_dir=$(git -C "$1" rev-parse --absolute-git-dir)
  [ -d "$git_dir/rebase-merge" ] || [ -d "$git_dir/rebase-apply" ]
}

# Prints the worktree in which the branch is being rebased. Its HEAD is detached then, so git does not list the branch.
rebasing_worktree() {
  local line worktree git_dir
  while read -r line; do
    case "$line" in "worktree "*) worktree="${line#worktree }" ;; *) continue ;; esac
    git_dir=$(git -C "$worktree" rev-parse --absolute-git-dir 2>/dev/null) || continue
    if [ "$(cat "$git_dir/rebase-merge/head-name" "$git_dir/rebase-apply/head-name" 2>/dev/null)" = "refs/heads/$1" ]; then
      echo "$worktree"
      return
    fi
  done < <(git worktree list --porcelain)
}

# Sets TRUNK_BRANCH, TRUNK_REF and TRUNK_NAME (for messages): origin's default branch, else main or master,
# on origin if it is there. Clears FETCH when there is nothing to fetch.
find_trunk() {
  local origin_head ref
  TRUNK_NAME=""
  if git remote get-url origin >/dev/null 2>&1; then
    origin_head=$(git symbolic-ref --quiet refs/remotes/origin/HEAD || true)
    for ref in ${origin_head:+"$origin_head"} refs/remotes/origin/main refs/remotes/origin/master; do
      if git rev-parse --verify --quiet "$ref" >/dev/null; then
        TRUNK_BRANCH="${ref#refs/remotes/origin/}"
        TRUNK_NAME="origin/$TRUNK_BRANCH"
        TRUNK_REF="$ref"
        break
      fi
    done
  fi
  if [ -z "$TRUNK_NAME" ]; then
    FETCH=""
    for TRUNK_BRANCH in main master; do
      ! tip "$TRUNK_BRANCH" >/dev/null || { TRUNK_NAME="$TRUNK_BRANCH"; break; }
    done
    [ -n "$TRUNK_NAME" ] || die "no main or master branch found"
    TRUNK_REF="refs/heads/$TRUNK_BRANCH"
  fi
}

# Sets TRUNK to the trunk's commit, fetched first if FETCH is set
load_trunk() {
  if [ -n "$FETCH" ]; then
    git fetch --quiet origin "$TRUNK_BRANCH" || die "could not fetch $TRUNK_NAME (--no-fetch uses the last fetched one)"
  fi
  TRUNK=$(git rev-parse --verify "$TRUNK_REF^{commit}")
}
