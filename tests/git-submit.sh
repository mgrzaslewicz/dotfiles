#!/usr/bin/env bash
# Tests for dot_local/bin/executable_git-submit, against throwaway repos and a fake gh. Run with `mise run test:git`.
set -uo pipefail
. "$(dirname "$0")/git-lib.sh"
use_fake_gh

submit() {
  export GH_STATE="$PWD/../gh"
  mkdir -p "$GH_STATE"
  : >"$GH_STATE/calls"
  "$BIN/executable_git-submit" "$@" >"$TMP/out" 2>&1
}
submit_ok() { submit "$@" || { cat "$TMP/out" >&2; fail "submit failed"; }; }
submit_fails() { ! submit "$@" || { cat "$TMP/out" >&2; fail "submit should have failed"; }; }
calls() { [ "$(paste -sd';' "$GH_STATE/calls")" = "$1" ] || fail "calls: '$(paste -sd';' "$GH_STATE/calls")', expected '$1'"; }
pushed() {
  local b
  for b in "$@"; do
    [ "$(git ls-remote origin "refs/heads/$b" | cut -f1)" = "$(git rev-parse "$b")" ] || fail "$b is not pushed"
  done
}
pr() { jq -r --arg head "$1" ".[] | select(.headRefName == \$head) | $2" "$GH_STATE/prs.json"; }

test_creates_one_pull_request_per_branch() {
  stack a b
  git switch -qc c; git commit -q --allow-empty -m "First of c" -m "Why it is needed"; echo c >c; git add c; git commit -qm "Second of c"
  submit_ok
  pushed a b c
  calls "create a -> main;create b -> a;create c -> b"
  [ "$(pr a .title)" = a ] || fail "title of a"
  [ "$(pr c .title)" = "First of c" ] || fail "title of c"
  [ "$(pr c .body)" = "Why it is needed

- First of c
- Second of c" ] || fail "body of c: $(pr c .body)"
  output_has "https://example.com/pull/3"
  [ "$(git rev-parse --abbrev-ref b@{upstream})" = origin/b ] || fail "no upstream"
}

test_updates_after_restack() {
  stack a b
  submit_ok
  git switch -q a; echo more >a; git commit -qa --amend -m a
  git switch -q b
  submit_fails
  output_has "git restack"
  calls ""
  "$BIN/executable_git-restack" >/dev/null 2>&1
  submit_ok
  pushed a b
  calls ""
}

test_retargets_when_the_parent_was_merged() {
  stack a b
  submit_ok
  (cd ../other && git fetch -q && git merge -q --squash origin/a >/dev/null && git commit -qm sq && git push -q)
  "$BIN/executable_git-restack" >/dev/null 2>&1
  submit_ok
  calls "edit 2 -> main"
  pushed b
}

test_does_not_overwrite_others_commits() {
  stack a b
  submit_ok
  (cd ../other && git fetch -q && git switch -q a && commit theirs && git push -q)
  echo mine >b; git commit -qa --amend -m b
  git switch -q a; echo mine >a; git commit -qa --amend -m a; git switch -q b
  "$BIN/executable_git-restack" >/dev/null 2>&1
  before=$(git ls-remote origin)
  submit_fails
  [ "$before" = "$(git ls-remote origin)" ] || fail "pushed something"
}

test_draft_and_dry_run() {
  stack a
  submit_ok --dry-run
  output_has "a: push, open a pull request into main"
  calls ""
  [ -z "$(git ls-remote origin refs/heads/a)" ] || fail "pushed"
  submit_ok --draft
  [ "$(pr a .isDraft)" = true ] || fail "not a draft"
}

test_empty_branch_refused() {
  stack a
  git switch -qc b
  submit_fails
  output_has "b has no commits of its own"
  calls ""
}

test_github_unreachable_changes_nothing() {
  stack a
  mkdir -p ../gh; touch ../gh/offline
  submit_fails
  [ -z "$(git ls-remote origin refs/heads/a)" ] || fail "pushed"
}

test_tag_named_like_a_branch() {
  stack a
  git tag a main
  submit_ok
  [ "$(git ls-remote origin refs/heads/a | cut -f1)" = "$(git rev-parse refs/heads/a)" ] || fail "a is not pushed"
}

run_tests
