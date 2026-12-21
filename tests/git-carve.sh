#!/usr/bin/env bash
# Tests for dot_local/bin/executable_git-carve, against throwaway repos. Run with `mise run test:git`.
set -uo pipefail
. "$(dirname "$0")/git-lib.sh"

carve() { "$BIN/executable_git-carve" "$@" >"$TMP/out" 2>&1; }
carve_ok() { carve "$@" || { cat "$TMP/out" >&2; fail "carve failed"; }; }
carve_fails() {
  local before
  before=$(git for-each-ref; git status --porcelain)
  ! carve "$@" || { cat "$TMP/out" >&2; fail "carve should have failed"; }
  [ "$before" = "$(git for-each-ref; git status --porcelain)" ] || fail "changed something"
}
files() { [ "$(git diff --no-renames --name-status "$1" | tr '\t\n' ' ;')" = "$2" ] || fail "$1: '$(git diff --no-renames --name-status "$1" | tr '\t\n' ' ;')', expected '$2'"; }

# A branch that changes, adds, deletes and renames files in several folders, on top of a trunk that has them
big_branch() {
  (cd ../other && git pull -q && mkdir db api && echo 1 >db/old && echo 1 >api/a && echo 1 >"api/with space" && git add . && git commit -qm base && git push -q)
  git pull -q
  git switch -q --no-track -c big main
  mkdir ui
  git rm -q db/old; mkdir -p db; echo 2 >db/new; git add .; git commit -qm "Migrate"
  echo 2 >api/a; chmod +x api/a; git mv "api/with space" ui/moved; git add .; git commit -qm "Use new schema"
  echo 3 >ui/page; echo 3 >README; git add .; git commit -qm "Show it"
}

test_by_path() {
  big_branch
  before=$(git rev-parse big)
  carve_ok schema=db api=api rest
  files main..schema "A db/new;D db/old;"
  files schema..api "M api/a;D api/with space;"
  files api..rest "A README;A ui/moved;A ui/page;"
  [ "$(git rev-parse "rest^{tree}")" = "$(git rev-parse "big^{tree}")" ] || fail "content differs"
  [ "$(git ls-tree api api/a | cut -c1-6)" = 100755 ] || fail "file mode lost"
  [ "$before" = "$(git rev-parse big)" ] || fail "moved the original"
  on_branch big
  git log -1 --format=%B api -- | grep -q "Use new schema" || fail "message of api: $(git log -1 --format=%B api --)"
  [ -z "$(git status --porcelain)" ] || fail "worktree changed"
}

test_result_is_a_stack() {
  big_branch
  carve_ok schema=db api=api rest
  git switch -q schema; echo more >db/new; git commit -qa --amend -m amended
  git switch -q rest
  "$BIN/executable_git-restack" >"$TMP/out" 2>&1 || { cat "$TMP/out" >&2; fail "restack failed"; }
  output_has "api: rebase onto schema"
  output_has "rest: rebase onto api"
  [ "$(git show rest:db/new)" = more ] || fail "change of the lowest branch is missing"
  [ "$(git rev-list --count origin/main..rest)" = 3 ] || fail "commits: $(git log --oneline origin/main..rest)"
}

test_several_paths_and_first_match() {
  big_branch
  carve_ok "one=db,ui/page" "two=ui,api" rest
  files main..one "A db/new;D db/old;A ui/page;"
  files one..two "M api/a;D api/with space;A ui/moved;"
  files two..rest "A README;"
}

test_by_commit() {
  big_branch
  carve_ok first=@big~2 second=@big~1 third
  [ "$(git log --format=%s main..first)" = Migrate ] || fail "first"
  [ "$(git log --format=%s first..second)" = "Use new schema" ] || fail "second"
  [ "$(git rev-parse third)" = "$(git rev-parse big)" ] || fail "third"
}

test_only_its_own_changes() {
  # Carving a branch in the middle of a stack leaves its parent alone
  git switch -qc below; commit b
  git switch -qc big; echo x >x; echo y >y; git add .; git commit -qm xy
  carve_ok ex=x rest
  files below..ex "A x;"
  files ex..rest "A y;"
}

test_refusals() {
  big_branch
  carve_fails schema=db api=api
  output_has "ui/page"
  carve_fails schema=db none=nowhere rest
  output_has "none"
  carve_fails big=db rest
  output_has "big already exists"
  carve_fails schema=db schema=api rest
  output_has "twice"
  carve_fails "bad name=db" rest
  output_has "not a valid branch name"
  carve_fails rest schema=db
  output_has "last"
  carve_fails first=@big~1 second=@big~2 rest
  output_has "order"
  carve_fails first=@nope rest
  carve_fails first=@big~2 second=db rest
  output_has "mix"
  carve_fails schema=db api=api,ui,README rest
  output_has "rest"
  echo dirty >README
  carve_fails schema=db rest
  output_has "uncommitted changes"
}

test_dry_run() {
  big_branch
  before=$(git for-each-ref)
  carve_ok --dry-run schema=db rest
  output_has "schema"
  output_has "db/new"
  [ "$before" = "$(git for-each-ref)" ] || fail "changed something"
}

test_suggests_when_called_without_arguments() {
  big_branch
  carve_ok
  output_has "Migrate"
  output_has "db/new"
  output_has "git carve big-api=api big-db=db big-ui=ui big-rest"
}

test_file_replaced_by_folder() {
  echo f >thing; git add .; git commit -qm thing; git push -q
  git switch -qc big; git rm -q thing; mkdir thing; echo x >thing/x; echo y >y; git add .; git commit -qm x
  carve_ok why=y rest
  [ "$(git rev-parse "rest^{tree}")" = "$(git rev-parse "big^{tree}")" ] || fail "content differs"
}

run_tests
