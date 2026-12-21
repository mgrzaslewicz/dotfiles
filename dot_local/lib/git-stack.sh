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
worktree_of() { git for-each-ref --format='%(worktreepath)' "refs/heads/$1"; }
work_branches() { git for-each-ref --format='%(refname:lstrip=2)' refs/heads/ | grep -vxF -e main -e master -e "$TRUNK_BRANCH" || true; }

require_clean() {
  [ -z "$(git -C "$1" status --porcelain --untracked-files=no)" ] || die "uncommitted changes in $1, commit them first"
}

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
  # git land merged exactly this commit
  [ "$(git config --get "branch.${1#refs/heads/}.landed" || true)" != "$(git rev-parse "$1")" ] || return 0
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

# The branch only points at a trunk commit. It was not merged, work on it has not started yet.
is_empty() {
  is_ancestor "refs/heads/$1" "$TRUNK" || return 1
  owns "$1" "$(tip "$1")" || return 0
  # Without a reflog there is no telling, so do not take it for merged
  case "$(git log -g -1 --format=%gs "refs/heads/$1" -- 2>/dev/null)" in "" | pull*": Fast-forward") return 0 ;; esac
  return 1
}

# Every branch's current and own tips, as "tip <branch> <sha>" and "own <branch> <sha>" lines. Read once, as
# find_parent compares a branch with all others: call this again after moving branches.
load_tips() {
  local branch
  ALL_TIPS=$(
    git for-each-ref --format='tip %(refname:lstrip=2) %(objectname)' refs/heads/
    while read -r branch; do
      own_tips "$branch" | sed "s|^|own $branch |"
    done < <(git for-each-ref --format='%(refname:lstrip=2)' refs/heads/)
  )
}

# find_parent <branch>: sets PARENT (empty for the trunk) and BASE, the commit the branch's own commits start after
find_parent() {
  local branch="$1" branch_tip commits configured point found
  branch_tip=$(tip "$branch")
  commits=$(git rev-list --topo-order "$TRUNK..$branch_tip")
  PARENT=""
  BASE=$(git merge-base "$TRUNK" "$branch_tip") || die "$branch and $TRUNK_NAME have no common history"

  configured=$(git config --get "branch.$branch.restackParent" || true)
  if [ -n "$configured" ]; then
    [ "$configured" != "$TRUNK_BRANCH" ] || return 0
    [ "$configured" != "$branch" ] || die "branch.$branch.restackParent points at the branch itself"
    tip "$configured" >/dev/null || die "parent '$configured' of $branch does not exist, fix or remove it:
  git config --unset branch.$branch.restackParent"
    PARENT="$configured"
    point=$(nearest_point "$commits" "$configured")
    if [ -n "$point" ]; then
      BASE="${point#* }"
    else
      BASE=$(git merge-base "refs/heads/$configured" "$branch_tip") || die "$branch and $configured have no common history"
    fi
    return 0
  fi

  [ -n "$commits" ] || return 0
  [ -n "${ALL_TIPS:-}" ] || load_tips
  # Prints the commit and the branches it is a tip of, for the nearest commit that has any
  found=$({
    git for-each-ref --contains "$branch_tip" --format='above %(refname:lstrip=2)' refs/heads/
    echo "$ALL_TIPS"
    sed 's/^/commit /' <<<"$commits"
  } | BRANCH="$branch" TRUNK_BRANCH="$TRUNK_BRANCH" awk '
    function is_candidate(name) {
      if (name == branch || name == ENVIRON["TRUNK_BRANCH"]) return 0
      if (!(name in above)) return 1
      # It sits above, unless it is at the same commit and only it made that commit: then this branch is still empty
      return tips[name] == tips[branch] && ((name, tips[branch]) in own) && !((branch, tips[branch]) in own)
    }
    BEGIN { branch = ENVIRON["BRANCH"] }
    $1 == "above" { above[$2] = 1 }
    $1 == "tip" { tips[$2] = $3 }
    $1 == "own" { own[$2, $3] = 1 }
    ($1 == "tip" || $1 == "own") && !(($2, $3) in seen) { seen[$2, $3] = 1; at[$3] = at[$3] " " $2 }
    $1 == "commit" && !done && ($2 in at) {
      count = split(at[$2], names, " ")
      owners = others = ""
      for (i = 1; i <= count; i++) {
        if (!is_candidate(names[i])) continue
        if ((names[i], $2) in own) owners = owners " " names[i]
        else others = others " " names[i]
      }
      if (owners != "" || others != "") { print $2 (owners != "" ? owners : others); done = 1 }
    }')
  [ -n "$found" ] || return 0
  BASE="${found%% *}"
  PARENT="${found#* }"
  case "$PARENT" in *" "*) die "cannot tell the parent of $branch, it could be any of: $PARENT
Set it with: git config branch.$branch.restackParent <parent>" ;; esac
}

# Like find_parent, but a parent merged into the trunk does not count. MERGED_PARENT is its name.
find_open_parent() {
  local base
  find_parent "$1"
  MERGED_PARENT=""
  if [ -n "$PARENT" ] && is_merged "refs/heads/$PARENT"; then
    MERGED_PARENT="$PARENT"
    PARENT=""
  fi
  [ -z "$PARENT" ] || return 0
  # Left by git tidy when it deleted the merged parent. Outdated, and ignored, once the branch was rebased.
  base=$(git config --get "branch.$1.restackBase" || true)
  if [ -n "$base" ] && is_ancestor "$BASE" "$base" 2>/dev/null && is_ancestor "$base" "refs/heads/$1"; then
    BASE="$base"
  fi
}

# Checks that the current branch can be part of a stack, sets HERE and CURRENT, and loads the trunk
enter_stack() {
  HERE=$(git rev-parse --show-toplevel) || exit 1
  cd "$HERE"
  ! rebase_in_progress "$HERE" || die "a rebase is in progress, finish it (git rebase --continue) or abort it first"
  CURRENT=$(git symbolic-ref --quiet HEAD) || die "not on a branch"
  CURRENT="${CURRENT#refs/heads/}"
  tip "$CURRENT" >/dev/null || die "$CURRENT has no commits yet"
  find_trunk
  [ "$CURRENT" != "$TRUNK_BRANCH" ] || die "$CURRENT is the trunk, check out a branch of the stack"
  load_trunk
}

# Sets STACK, PARENTS and BASES for the current branch, bottom first: parallel arrays, an empty parent is the trunk
load_stack() {
  local branch="$CURRENT" seen=$'\n'
  STACK=()
  PARENTS=()
  BASES=()
  while [ -n "$branch" ]; do
    case "$seen" in *$'\n'"$branch"$'\n'*) die "the parents form a cycle at $branch, check: git config --get-regexp 'restackparent'" ;; esac
    seen="$seen$branch"$'\n'
    find_open_parent "$branch"
    [ -z "$MERGED_PARENT" ] || echo "$MERGED_PARENT is already merged into $TRUNK_NAME, skipping it."
    STACK=("$branch" ${STACK[@]+"${STACK[@]}"})
    PARENTS=("$PARENT" ${PARENTS[@]+"${PARENTS[@]}"})
    BASES=("$BASE" ${BASES[@]+"${BASES[@]}"})
    branch="$PARENT"
  done
}

# jq function for gh's --jq: the verdict on a statusCheckRollup, one of failing, running, passed, none
CHECKS_JQ='def checks:
  if length == 0 then "none"
  elif any(.[]; (.conclusion // .state // "") | IN("FAILURE", "ERROR", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE")) then "failing"
  elif any(.[]; (.status // "COMPLETED") != "COMPLETED" or ((.state // "") | IN("PENDING", "EXPECTED"))) then "running"
  else "passed" end;'
