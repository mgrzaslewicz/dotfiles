#!/usr/bin/env bash
# Tests for dot_local/bin/executable_git-restack, against throwaway repos. Run with `mise run test:git-restack`.
set -uo pipefail

RESTACK="$(cd "$(dirname "$0")/.." && pwd)/dot_local/bin/executable_git-restack"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL="$TMP/gitconfig" GIT_CONFIG_NOSYSTEM=1 GIT_EDITOR=true
git config --global user.name test
git config --global user.email test@example.com
git config --global init.defaultBranch main
git config --global advice.detachedHead false

fail() { echo "  $*" >&2; exit 1; }
# commit <file> [content]
commit() { echo "${2:-$1}" >"$1"; git add "$1"; git commit -qm "$1"; }
restack() { "$RESTACK" "$@" >"$TMP/out" 2>&1; }
restack_ok() { restack "$@" || { cat "$TMP/out" >&2; fail "restack failed"; }; }
restack_fails() { ! restack "$@" || { cat "$TMP/out" >&2; fail "restack should have failed"; }; }
output_has() { grep -qF -- "$1" "$TMP/out" || { cat "$TMP/out" >&2; fail "output lacks: $1"; }; }
output_lacks() { ! grep -qF -- "$1" "$TMP/out" || { cat "$TMP/out" >&2; fail "output has: $1"; }; }
# commits <range> <subject...>: exactly these commits, oldest first
commits() {
  local range="$1" actual
  shift
  actual=$(git log --reverse --format=%s "$range" | paste -sd' ' -)
  [ "$actual" = "$*" ] || fail "$range: expected '$*', got '$actual'"
}
on_branch() { [ "$(git branch --show-current)" = "$1" ] || fail "expected to be on $1, on '$(git branch --show-current)'"; }
# Moves origin/main without touching the clone's main
advance_trunk() { (cd ../other && git pull -q && commit "${1:-m2}" "${2:-}" && git push -q); }
# stack <branch...>: each with one commit named after it, on top of the previous one
stack() { local b; for b in "$@"; do git switch -qc "$b"; commit "$b"; done; }

new_repo() {
  git init -q --bare origin.git
  git clone -q origin.git other 2>/dev/null
  (cd other && commit m1 && git push -q)
  git clone -q origin.git repo
  cd repo || exit 1
}

test_chain_of_three() {
  stack a b c
  advance_trunk
  restack_ok
  commits origin/main..a a
  commits a..b b
  commits b..c c
  commits main m1
  on_branch c
  before=$(git rev-parse a b c)
  restack_ok
  [ "$before" = "$(git rev-parse a b c)" ] || fail "second run changed something"
}

test_long_chain_and_single_branch() {
  stack b1 b2 b3 b4 b5 b6 b7
  advance_trunk
  restack_ok
  commits origin/main..b7 b1 b2 b3 b4 b5 b6 b7
  commits b3..b4 b4
  git switch -q --no-track -c single origin/main
  commit s
  advance_trunk m3
  restack_ok
  commits origin/main..single s
}

test_amended_and_extended_parents() {
  stack a b c
  git switch -q a
  echo changed >a
  git commit -qa --amend -m a-amended
  git switch -q b
  commit b-more
  git switch -q c
  restack_ok
  commits origin/main..a a-amended
  commits a..b b b-more
  commits b..c c
}

test_branches_above_and_siblings_stay() {
  stack a b
  git switch -qc sibling
  commit s
  git switch -q b
  stack c
  before=$(git rev-parse c sibling)
  git switch -q b
  advance_trunk
  restack_ok
  commits a..b b
  [ "$before" = "$(git rev-parse c sibling)" ] || fail "moved a branch outside of the stack"
  output_has "still on the old commits: c sibling"
  # The sibling was created at b's tip, which is part of c, and still must not be taken for c's parent
  git switch -q c
  restack_ok
  commits b..c c
  output_lacks "sibling: "
}

test_conflict_then_rerun() {
  stack a b c
  advance_trunk b other
  restack_fails
  output_has "stopped at b"
  output_has "git switch c"
  commits origin/main..a a
  restack_fails
  output_has "a rebase is in progress"
  echo resolved >b
  git add b
  git rebase --continue >/dev/null 2>&1
  git switch -q c
  restack_ok
  commits origin/main..a a
  commits a..b b
  commits b..c c
  [ "$(cat b)" = resolved ] || fail "lost the resolution"
}

test_branch_in_another_worktree() {
  stack a b c
  git worktree add -q "../wt with space" b
  advance_trunk
  echo dirty >"../wt with space/b"
  before=$(git rev-parse a b c)
  restack_fails
  output_has "uncommitted changes in"
  [ "$before" = "$(git rev-parse a b c)" ] || fail "changed something before refusing"
  git -C "../wt with space" checkout -q -- .
  restack_ok
  commits a..b b
  commits b..c c
  on_branch c
  [ "$(git -C "../wt with space" branch --show-current)" = b ] || fail "worktree left its branch"
  [ -f "../wt with space/m2" ] || fail "worktree files not updated"
}

test_conflict_in_another_worktree() {
  stack a b c
  git worktree add -q ../wt b
  advance_trunk b other
  restack_fails
  output_has "/wt' rebase --continue"
  on_branch c
  restack_fails
  output_has "b is being rebased in"
  echo resolved >../wt/b
  git -C ../wt add b
  git -C ../wt rebase --continue >/dev/null 2>&1
  restack_ok
  commits a..b b
  commits b..c c
}

test_dirty_worktree_refused() {
  stack a b
  advance_trunk
  echo dirty >b
  before=$(git rev-parse a b)
  restack_fails
  output_has "uncommitted changes"
  [ "$before" = "$(git rev-parse a b)" ] || fail "changed something"
}

test_squash_merged_parent_skipped() {
  git switch -qc a
  commit a1
  commit a1 second
  stack b c
  git push -q origin a
  (cd ../other && git fetch -q && git merge -q --squash origin/a >/dev/null && git commit -qm squashed && git push -q)
  before=$(git rev-parse a)
  restack_ok
  output_has "a is already merged into origin/main"
  commits origin/main..b b
  commits b..c c
  [ "$before" = "$(git rev-parse a)" ] || fail "moved the merged branch"
}

test_configured_parent() {
  stack a b
  git switch -q a
  git switch -qc c
  commit c
  git config branch.c.restackParent b
  restack_ok
  commits b..c c
  git config branch.c.restackParent main
  git config branch.b.restackParent gone
  restack_ok
  git config branch.c.restackParent b
  restack_fails
  output_has "'gone' of b does not exist"
  git config branch.b.restackParent c
  restack_fails
  output_has "cycle"
}

test_ambiguous_parent_refused() {
  git switch -qc a
  commit a1
  commit a2
  git branch x HEAD~1
  git branch y HEAD~1
  restack_fails
  output_has "cannot tell the parent of a"
  git config branch.a.restackParent x
  git branch -qD y
  restack_ok
  commits x..a a2
}

test_empty_branch_on_top() {
  stack a b
  git switch -qc c
  advance_trunk
  restack_ok
  commits a..b b
  commits b..c
  advance_trunk m3
  restack_ok
  commits origin/main..b a b
  commits b..c
  git switch -q b
  advance_trunk m4
  restack_ok
  output_lacks "c: "
}

test_fresh_clone() {
  stack a b c
  git push -q origin a b c
  git clone -q ../origin.git ../clone
  cd ../clone || exit 1
  git switch -q a; git switch -q b; git switch -q c
  advance_trunk
  restack_ok
  commits origin/main..a a
  commits a..b b
  commits b..c c
  output_has "git push --force-with-lease origin a b c"
}

test_dry_run() {
  stack a b
  advance_trunk
  before=$(git rev-parse a b)
  restack_ok --dry-run
  output_has "b: rebase onto a"
  [ "$before" = "$(git rev-parse a b)" ] || fail "changed something"
}

test_local_master_without_remote() {
  git init -q -b master ../local
  cd ../local || exit 1
  commit m1
  stack a b
  git switch -q master
  commit m2
  git switch -q b
  restack_ok
  commits master..a a
  commits a..b b
  git switch -q master
  restack_fails
  output_has "is the trunk"
}

failed=0
for t in $(compgen -A function test_); do
  mkdir "$TMP/$t"
  if (cd "$TMP/$t" && new_repo && "$t"); then echo "ok   $t"; else echo "FAIL $t"; failed=1; fi
done
exit $failed
