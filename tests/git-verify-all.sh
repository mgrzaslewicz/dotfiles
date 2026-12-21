#!/usr/bin/env bash
# Tests for dot_local/bin/executable_git-verify-all, against throwaway repos. Run with `mise run test:git`.
set -uo pipefail
. "$(dirname "$0")/git-lib.sh"

verify() { "$BIN/executable_git-verify-all" "$@" >"$TMP/out" 2>&1; }
verify_ok() { verify "$@" || { cat "$TMP/out" >&2; fail "verify-all failed"; }; }
verify_fails() {
  local code=0
  verify "$@" || code=$?
  [ "$code" = 1 ] || { cat "$TMP/out" >&2; fail "expected exit code 1, got $code"; }
}
result() { grep -qE "^$2 +$1( |\$)" "$TMP/out" || { cat "$TMP/out" >&2; fail "$1 is not '$2'"; }; }
no_leftovers() {
  [ "$(git worktree list | wc -l)" -eq 1 ] || { git worktree list >&2; fail "worktree left behind"; }
}
branch() { git switch -q --no-track -c "$1" main; commit "$2" "${3:-}"; }

test_pass_and_fail() {
  branch good g
  branch bad b
  before=$(git for-each-ref; git status --porcelain)
  verify_fails -- sh -c 'echo checking; test ! -e b'
  result good pass
  result bad FAIL
  log=$(sed -n 's/^FAIL .*log: //p' "$TMP/out")
  grep -q checking "$log" || fail "no log at '$log'"
  [ "$before" = "$(git for-each-ref; git status --porcelain)" ] || fail "changed something"
  no_leftovers
}

test_runs_on_top_of_current_trunk() {
  # Fine on its own, broken together with what is on the trunk now
  branch a a
  advance_trunk
  verify_fails -- sh -c '! { test -e a && test -e m2; }'
  result a FAIL
}

test_conflict_with_trunk() {
  branch a f mine
  advance_trunk f theirs
  verify_fails -- true
  result a conflicts
}

test_passes_are_remembered() {
  branch a a
  verify_ok -- sh -c "echo run >>$PWD/../runs"
  verify_ok -- sh -c "echo run >>$PWD/../runs"
  [ "$(wc -l <../runs)" -eq 1 ] || fail "ran again"
  output_has "cached"
  verify_ok --no-cache -- sh -c "echo run >>$PWD/../runs"
  [ "$(wc -l <../runs)" -eq 2 ] || fail "--no-cache did not run"
  verify_ok -- true
  output_lacks "cached"
  echo changed >a; git commit -qam changed
  verify_ok -- sh -c "echo run >>$PWD/../runs"
  [ "$(wc -l <../runs)" -eq 3 ] || fail "did not run for changed content"
}

test_failures_run_again() {
  branch a a
  verify_fails -- sh -c "test -e $PWD/../fixed"
  touch ../fixed
  verify_ok -- sh -c "test -e $PWD/../fixed"
}

test_configured_command() {
  branch a a
  ! verify || fail "ran without a command"
  output_has "verify-all.command"
  git config verify-all.command 'test -e a && echo "$PWD" >../../where 2>/dev/null; test -e a'
  verify_ok
  result a pass
}

test_only_given_branches() {
  branch a a
  branch b b
  verify_ok b -- true
  result b pass
  output_lacks "pass       a"
  ! verify nope -- true || fail "accepted an unknown branch"
}

test_merged_and_empty_branches_left_out() {
  git switch -q --no-track -c empty main
  verify_ok -- false
  output_has "Nothing to verify"
}

test_runs_in_parallel() {
  branch a a
  branch b b
  mkdir ../meet
  # Each waits for the other, for up to 5 seconds
  verify_ok -j 2 -- sh -c "touch $PWD/../meet/\$\$; for i in \$(seq 50); do [ \$(ls $PWD/../meet | wc -l) -lt 2 ] || exit 0; sleep 0.1; done; exit 1"
  rm ../meet/*
  verify_fails -j 1 --no-cache -- sh -c "touch $PWD/../meet/\$\$; sleep 0.2; n=\$(ls $PWD/../meet | wc -l); rm $PWD/../meet/\$\$; [ \$n -ge 2 ]"
}

test_cleans_up_when_interrupted() {
  branch a a
  "$BIN/executable_git-verify-all" -- sh -c "touch $PWD/../started; sleep 20" >/dev/null 2>&1 &
  pid=$!
  for _ in $(seq 100); do [ ! -e ../started ] || break; sleep 0.05; done
  [ -e ../started ] || fail "did not start"
  kill -TERM "$pid"
  wait "$pid"
  no_leftovers
}

run_tests
