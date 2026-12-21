#!/usr/bin/env bash
# Tests for dot_local/bin/executable_git-land, against throwaway repos and a fake gh. Run with `mise run test:git`.
set -uo pipefail
. "$(dirname "$0")/git-lib.sh"
use_fake_gh
# It runs git-restack and git-submit, which have these names only once installed
mkdir -p "$TMP/installed/bin"
cp -R "$BIN/../lib" "$TMP/installed/lib"
for file in "$BIN"/executable_git-*; do cp "$file" "$TMP/installed/bin/${file##*/executable_}"; done
export GIT_LAND_POLL=0.05 GIT_LAND_GRACE=0

land() { "$TMP/installed/bin/git-land" "$@" >"$TMP/out" 2>&1 </dev/null; }
land_ok() { land "$@" || { cat "$TMP/out" >&2; fail "land failed"; }; }
land_fails() { ! land "$@" || { cat "$TMP/out" >&2; fail "land should have failed"; }; }
# submitted_stack <branch...>
submitted_stack() {
  export GH_STATE="$PWD/../gh"
  mkdir -p "$GH_STATE"
  stack "$@"
  "$TMP/installed/bin/git-submit" >"$TMP/out" 2>&1 || { cat "$TMP/out" >&2; fail "submit failed"; }
  : >"$GH_STATE/calls"
}
set_pr() { jq "map(if .headRefName == \"$1\" then . + $2 else . end)" "$GH_STATE/prs.json" >"$GH_STATE/new" && mv "$GH_STATE/new" "$GH_STATE/prs.json"; }
trunk_log() { git fetch -q origin main; git log --topo-order --reverse --format=%s origin/main | paste -sd';' -; }
not_merged() { ! grep -q merge "$GH_STATE/calls" || fail "merged: $(cat "$GH_STATE/calls")"; [ "$(trunk_log)" = m1 ] || fail "trunk changed: $(trunk_log)"; }

test_lands_the_whole_stack() {
  submitted_stack a b c
  land_ok --yes
  [ "$(trunk_log)" = "m1;a (#1);b (#2);c (#3)" ] || fail "trunk: $(trunk_log)"
  [ "$(grep -v view "$GH_STATE/calls" | paste -sd';' -)" = "merge 1 --squash;edit 2 -> main;merge 2 --squash;edit 3 -> main;merge 3 --squash" ] ||
    fail "calls: $(cat "$GH_STATE/calls")"
  on_branch c
  output_has "git tidy"
}

test_merged_branch_not_recognizable_in_the_trunk() {
  submitted_stack a b
  # As if the merge commit was different from the branch: a must be skipped because it was landed, not by its content
  echo 'echo different >a; git add a; git commit -q --amend --no-edit; git push -qf; rm "$GH_STATE/after-merge"' >"$GH_STATE/after-merge"
  land_ok --yes
  [ "$(trunk_log)" = "m1;a (#1);b (#2)" ] || fail "trunk: $(trunk_log)"
}

test_one() {
  submitted_stack a b
  land_ok --yes --one
  [ "$(trunk_log)" = "m1;a (#1)" ] || fail "trunk: $(trunk_log)"
  commits origin/main..b b
  output_has "Next: #2"
}

test_merge_method() {
  submitted_stack a
  echo MERGE >"$GH_STATE/merge-method"
  land_ok --yes
  [ "$(trunk_log)" = "m1;a;Merge #1" ] || fail "trunk: $(trunk_log)"
  git switch -q --no-track -c b origin/main
  commit b
  "$TMP/installed/bin/git-submit" >/dev/null 2>&1
  land_ok --yes --squash
  grep -q 'merge 2 --squash' "$GH_STATE/calls" || fail "method not used"
}

test_waits_for_checks() {
  submitted_stack a
  printf '%s\n' '[{"status":"QUEUED"}]' '[{"status":"IN_PROGRESS"}]' '[{"status":"COMPLETED","conclusion":"SUCCESS"}]' >"$GH_STATE/checks"
  land_ok --yes
  [ "$(paste -sd';' "$GH_STATE/calls")" = "view 1;view 1;view 1;merge 1 --squash;view 1" ] || fail "calls: $(cat "$GH_STATE/calls")"
}

test_checks_that_show_up_late() {
  submitted_stack a
  # No checks at first is no reason to merge: they may not have started yet
  printf '%s\n' '[]' '[]' '[{"status":"COMPLETED","conclusion":"FAILURE"}]' >"$GH_STATE/checks"
  GIT_LAND_GRACE=5 land_fails --yes
  output_has "checks failed"
  not_merged
}

test_repository_without_checks() {
  submitted_stack a
  echo '[]' >"$GH_STATE/checks"
  land_ok --yes
  [ "$(trunk_log)" = "m1;a (#1)" ] || fail "trunk: $(trunk_log)"
}

test_refusals() {
  submitted_stack a b
  land_fails
  output_has "--yes"
  set_pr a '{isDraft: true}'
  land_fails --yes; output_has "is a draft"
  set_pr a '{isDraft: false, reviewDecision: "REVIEW_REQUIRED"}'
  land_fails --yes; output_has "review"
  set_pr a '{reviewDecision: "CHANGES_REQUESTED"}'
  land_fails --yes; output_has "review"
  set_pr a '{reviewDecision: "", mergeable: "CONFLICTING"}'
  land_fails --yes; output_has "conflicts"
  set_pr a '{mergeable: "MERGEABLE", mergeStateStatus: "BLOCKED"}'
  land_fails --yes; output_has "GitHub does not allow"
  set_pr a '{mergeStateStatus: "CLEAN", baseRefName: "b"}'
  land_fails --yes; output_has "git submit"
  set_pr a '{baseRefName: "main"}'
  echo '[{"state":"FAILURE"}]' >"$GH_STATE/checks"
  land_fails --yes; output_has "checks failed"
  rm "$GH_STATE/checks"
  echo dirty >b
  land_fails --yes; output_has "uncommitted changes"
  git checkout -q -- b
  git commit -q --allow-empty -m unpushed
  land_fails --yes; output_has "git submit"
  not_merged
}

test_missing_pull_request() {
  submitted_stack a
  git switch -qc b; commit b
  land_fails --yes
  output_has "b has no open pull request"
  not_merged
}

test_stops_when_the_next_branch_conflicts() {
  submitted_stack a b
  git push -q origin origin/main:refs/heads/tmp
  (cd ../other && commit b theirs && git push -q)
  land_fails --yes
  [ "$(trunk_log)" = "m1;b;a (#1)" ] || fail "trunk: $(trunk_log)"
  output_has "git submit"
  output_has "stopped at b"
}

run_tests
