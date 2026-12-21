#!/usr/bin/env bash
# Tests for dot_local/bin/executable_git-clash, against throwaway repos. Run with `mise run test:git`.
set -uo pipefail
. "$(dirname "$0")/git-lib.sh"

clash() { "$BIN/executable_git-clash" "$@" >"$TMP/out" 2>&1; }
clash_ok() { clash "$@" || { cat "$TMP/out" >&2; fail "expected no clash"; }; }
clash_found() {
  local code=0
  clash "$@" || code=$?
  [ "$code" = 1 ] || { cat "$TMP/out" >&2; fail "expected exit code 1, got $code"; }
}
# branch <name> <file> <content> [start]: a branch with one commit
branch() { git switch -q --no-track -c "$1" "${4:-main}"; commit "$2" "$3"; }

test_no_clash() {
  branch a f1 x
  branch b f2 x
  clash_ok
  output_has "No clashes"
}

test_pair_and_files() {
  branch a f1 one
  echo one >"with space"; git add .; git commit -qm more
  branch b f1 two
  echo two >"with space"; git add .; git commit -qm more
  branch c f3 x
  before=$(git for-each-ref; git status --porcelain)
  clash_found
  output_has "a x b"
  output_has "    f1"
  output_has "    with space"
  output_lacks "c x"
  output_lacks "x c"
  [ "$before" = "$(git for-each-ref; git status --porcelain)" ] || fail "changed something"
}

test_clash_with_trunk() {
  branch a f mine
  advance_trunk f theirs
  clash_found
  output_has "a x origin/main"
}

test_stack_counts_once() {
  # d clashes with a, so also with everything on top of a
  stack a b c
  branch d a other
  clash_found
  output_has "a x d"
  output_lacks "b x d"
  output_lacks "c x d"
}

test_stack_does_not_clash_with_itself() {
  branch a f one
  branch b f two a
  git switch -q a
  echo three >f; git commit -qa --amend -m amended
  clash_ok
}

test_merged_and_empty_branches_ignored() {
  branch a f one
  git push -q origin a
  (cd ../other && git fetch -q && git merge -q --squash origin/a >/dev/null && git commit -qm sq && echo later >f && git commit -qam later && git push -q)
  git switch -q --no-track -c empty main
  branch b g two
  clash_ok
}

test_landing_order() {
  # big clashes with both others, so it goes last; on-small2 needs small2 first
  branch big f1 one; echo one >f2; git add .; git commit -qm f2
  branch small1 f1 two
  branch small2 f2 two
  git switch -qc on-small2; commit z
  clash_found
  output_has "Suggested landing order: small1 small2 on-small2 big"
}

test_only_given_branches() {
  branch a f one
  branch b f two
  branch c g one
  branch d g two
  clash_found c
  output_has "c x d"
  output_lacks "a x b"
  ! clash nope || fail "accepted an unknown branch"
  output_has "no branch nope"
}

run_tests
