# Helpers shared by the git-* command tests: throwaway repos in $TMP. Sourced; end the test file with run_tests.
BIN="$(cd "$(dirname "$0")/.." && pwd)/dot_local/bin"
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

# Puts a fake gh first in PATH, for tests that need GitHub: tests/git-fake-gh, with its state in ../gh of each test
use_fake_gh() {
  mkdir -p "$TMP/bin"
  cp "$(dirname "$BIN")/../tests/git-fake-gh" "$TMP/bin/gh"
  PATH="$TMP/bin:$PATH"
}

new_repo() {
  git init -q --bare origin.git
  git clone -q origin.git other 2>/dev/null
  (cd other && commit m1 && git push -q)
  git clone -q origin.git repo
  cd repo || exit 1
}

run_tests() {
  local t failed=0
  for t in $(compgen -A function test_); do
    mkdir "$TMP/$t"
    if (cd "$TMP/$t" && new_repo && "$t"); then echo "ok   $t"; else echo "FAIL $t"; failed=1; fi
  done
  return $failed
}
