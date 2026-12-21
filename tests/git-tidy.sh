#!/usr/bin/env bash
# Tests for dot_local/bin/executable_git-tidy, against throwaway repos. Run with `mise run test:git`.
set -uo pipefail
. "$(dirname "$0")/git-lib.sh"

# A workmux that records its calls and does nothing, like the stand-in in the Claude container
mkdir "$TMP/bin"
printf '#!/bin/sh\necho "$*" >>"%s/workmux-calls"\n' "$TMP" >"$TMP/bin/workmux"
chmod +x "$TMP/bin/workmux"
PATH="$TMP/bin:$PATH"

tidy() { "$BIN/executable_git-tidy" "$@" >"$TMP/out" 2>&1 </dev/null; }
tidy_ok() { tidy "$@" || { cat "$TMP/out" >&2; fail "tidy failed"; }; }
has_branch() { git show-ref -q --verify "refs/heads/$1" || { cat "$TMP/out" >&2; fail "$1 is gone"; }; }
no_branch() { ! git show-ref -q --verify "refs/heads/$1" || { cat "$TMP/out" >&2; fail "$1 is still there"; }; }
# merge_remotely <branch> <merge arguments...>
merge_remotely() {
  local branch="$1"
  shift
  git push -q origin "$branch"
  (cd ../other && git pull -q && git fetch -q && git merge -q "$@" "origin/$branch" >/dev/null &&
    { git diff --cached --quiet || git commit -qm "squashed $branch"; } && git push -q)
}

test_every_merge_method() {
  git switch -qc squashed; commit s1; commit s1 second
  git switch -qc merged main; commit m
  git switch -qc rebased main; commit r1; commit r2
  git switch -qc open main; commit o
  git switch -q main
  merge_remotely squashed --squash
  merge_remotely merged --no-ff --no-edit
  git push -q origin rebased
  (cd ../other && git fetch -q && git cherry-pick origin/main..origin/rebased >/dev/null && git push -q)
  tidy_ok --yes
  no_branch squashed
  no_branch merged
  no_branch rebased
  has_branch open
  has_branch main
  output_has "restore with: git branch squashed "
}

test_squash_merged_then_trunk_changed_same_lines() {
  git switch -qc a; commit f one; commit f two
  git switch -q main
  merge_remotely a --squash
  advance_trunk f three
  tidy_ok --yes
  no_branch a
}

test_branches_without_commits_stay() {
  git switch -q --no-track -c fresh main
  git switch -q --no-track -c pulled main
  advance_trunk
  git pull -q origin main
  git switch -q --no-track -c rebased main
  git pull -q --rebase origin main
  git -c core.logAllRefUpdates=false branch no-reflog main
  git switch -q main
  tidy_ok --yes
  has_branch no-reflog
  has_branch fresh
  has_branch pulled
  has_branch rebased
  output_has "Nothing to tidy"
}

test_partly_merged_branch_stays() {
  git switch -qc a; commit a1
  merge_remotely a --squash
  commit a2
  git switch -q main
  tidy_ok --yes
  has_branch a
}

test_worktrees() {
  local b
  for b in clean untracked locked same; do
    git worktree add -q -b "$b" "../wt $b" main 2>/dev/null
    (cd "../wt $b" && commit "$b") && merge_remotely "$b" --squash
  done
  mkdir ../elsewhere
  git worktree add -q --detach "../elsewhere/wt same" main
  echo note >"../wt untracked/note"
  git worktree lock "../wt locked"
  : >"$TMP/workmux-calls"
  tidy_ok --yes
  no_branch clean
  no_branch same
  [ ! -e "../wt clean" ] && [ ! -e "../wt same" ] || fail "worktree left"
  [ -e "../elsewhere/wt same" ] || fail "removed the other worktree of the same name"
  has_branch untracked
  has_branch locked
  output_has "untracked: uncommitted or untracked files in"
  output_has "locked: its worktree is locked"
  [ "$(cat "$TMP/workmux-calls")" = "remove --force wt clean" ] || fail "workmux calls: $(cat "$TMP/workmux-calls")"
}

test_current_and_main_worktree_stay() {
  git switch -qc a; commit a
  merge_remotely a --squash
  tidy_ok --yes
  has_branch a
  output_has "a: you are on it"
  git worktree add -q --detach ../wt
  cd ../wt || exit 1
  tidy_ok --yes
  has_branch a
  output_has "a: checked out in the main worktree"
}

test_stack_survives_deleted_parents() {
  git switch -qc a; commit f one; commit f two
  git switch -qc b; commit f three; commit f four
  git switch -qc c; commit c
  git config branch.c.restackParent b
  merge_remotely a --squash
  merge_remotely b --squash 2>/dev/null || (cd ../other && git checkout -q origin/b -- f && git commit -qm "squashed b" && git push -q)
  tidy_ok --yes
  no_branch a
  has_branch c
  "$BIN/executable_git-tidy" --yes >/dev/null 2>&1
  no_branch b
  "$BIN/executable_git-restack" >"$TMP/out" 2>&1 || { cat "$TMP/out" >&2; fail "restack failed"; }
  commits origin/main..c c
  # The recorded base is outdated now and must not get in the way
  advance_trunk
  "$BIN/executable_git-restack" >"$TMP/out" 2>&1 || fail "second restack failed"
  commits origin/main..c c
}

test_asks_first() {
  git switch -qc a; commit a
  git switch -q main
  merge_remotely a --squash
  ! tidy || fail "deleted without a confirmation"
  has_branch a
  tidy_ok --dry-run
  has_branch a
  output_has "to delete"
}

run_tests
