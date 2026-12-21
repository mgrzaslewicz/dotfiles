#!/usr/bin/env bash
# Tests for dot_local/bin/executable_git-fleet, against throwaway repos and a fake gh. Run with `mise run test:git`.
set -uo pipefail
. "$(dirname "$0")/git-lib.sh"
use_fake_gh

fleet() {
  export GH_STATE="$PWD/../gh"
  mkdir -p "$GH_STATE"
  "$BIN/executable_git-fleet" "$@" >"$TMP/out" 2>&1 || { cat "$TMP/out" >&2; fail "fleet failed"; }
}
# row <branch> <column...>: the branch's row starts with these columns
row() {
  local branch="$1" actual
  shift
  actual=$(awk -v branch="$branch" '$2 == branch { $1 = $1; print }' FS='  +' OFS='|' "$TMP/out")
  case "$actual|" in "$1|$branch|$2|"*) ;; *) cat "$TMP/out" >&2; fail "row of $branch: '$actual', expected '$1|$branch|$2|...'" ;; esac
}
# prs <json>
prs() { mkdir -p ../gh; echo "$1" >../gh/prs.json; }

test_parents_distance_and_size() {
  stack a b
  commit b2
  advance_trunk
  fleet
  row a "ready" "origin/main"
  row b "ready" "a"
  grep -E '^ready +a +origin/main +\+1 -1 +\+1 -0 ' "$TMP/out" >/dev/null || { cat "$TMP/out" >&2; fail "row of a"; }
  grep -E '^ready +b +a +\+3 -1 +\+2 -0 ' "$TMP/out" >/dev/null || { cat "$TMP/out" >&2; fail "row of b"; }
}

test_states_from_git() {
  git switch -qc conflicting; commit f mine
  git switch -qc merged main; commit g
  git push -q origin merged
  (cd ../other && git pull -q && git merge -q --squash origin/merged >/dev/null 2>&1; git fetch -q; git merge -q --squash origin/merged >/dev/null 2>&1; git commit -qm sq; git push -q)
  advance_trunk f theirs
  git switch -q --no-track -c empty main
  git worktree add -q -b working ../wt main
  (cd ../wt && commit w && echo more >w2)
  git switch -qc below main; commit x
  git switch -qc above; commit y
  git switch -q below; commit x2
  git switch -qc old main
  echo o >o; git add o
  GIT_COMMITTER_DATE="2020-01-01T00:00:00" git commit -qm o
  git switch -q main
  fleet
  row conflicting "conflicts" "origin/main"
  row merged "merged" "origin/main"
  row empty "empty" "origin/main"
  row working "in progress" "origin/main"
  row above "needs restack" "below"
  row below "ready" "origin/main"
  row old "stale" "origin/main"
}

test_states_from_pull_requests() {
  local b
  for b in failing running rejected approved draft; do git switch -qc $b main; commit $b; done
  git switch -q main
  prs '[
    {"number":1,"headRefName":"failing","isDraft":false,"reviewDecision":"","statusCheckRollup":[{"status":"COMPLETED","conclusion":"SUCCESS"},{"status":"COMPLETED","conclusion":"FAILURE"}]},
    {"number":2,"headRefName":"running","isDraft":false,"reviewDecision":"","statusCheckRollup":[{"status":"IN_PROGRESS","conclusion":""}]},
    {"number":3,"headRefName":"rejected","isDraft":false,"reviewDecision":"CHANGES_REQUESTED","statusCheckRollup":[]},
    {"number":4,"headRefName":"approved","isDraft":false,"reviewDecision":"APPROVED","statusCheckRollup":[{"state":"SUCCESS"}]},
    {"number":5,"headRefName":"draft","isDraft":true,"reviewDecision":"","statusCheckRollup":[]}]'
  fleet
  row failing "ci failing" "origin/main"
  row running "ci running" "origin/main"
  row rejected "changes requested" "origin/main"
  row approved "approved" "origin/main"
  row draft "draft" "origin/main"
  output_has "#4"
  # What needs you comes first
  [ "$(awk -F '  +' 'NR > 1 { print $2 }' "$TMP/out" | paste -sd' ' -)" = "approved failing rejected running draft" ] || { cat "$TMP/out" >&2; fail "order"; }
}

test_works_without_github() {
  stack a
  mkdir -p ../gh; touch ../gh/offline
  fleet
  row a "ready" "origin/main"
  output_has "no pull request data"
  fleet --no-pr
  output_lacks "no pull request data"
}

test_unclear_parent_does_not_stop_it() {
  git switch -qc a; commit a1; commit a2
  git branch x HEAD~1
  git branch y HEAD~1
  fleet
  row a "ready" "?"
}

test_no_branches() {
  fleet
  output_has "No branches"
}

run_tests
