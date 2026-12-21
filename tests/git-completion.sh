#!/usr/bin/env bash
# Tests for the tab completion of the git-* commands (dot_shellrc.d/git-completion.zsh, git.sh): presses tab in a real
# interactive zsh, with the completion that comes with it. Run with `mise run test:git`.
set -uo pipefail
. "$(dirname "$0")/git-lib.sh"
REPO="$(cd "$(dirname "$0")/.." && pwd)"

mkdir -p "$TMP/home/.local/bin" "$TMP/home/.shellrc.d"
cp -R "$REPO/dot_local/lib" "$TMP/home/.local/lib"
cp "$REPO/dot_shellrc.d/git.sh" "$REPO/dot_shellrc.d/git-completion.zsh" "$TMP/home/.shellrc.d/"
for file in "$BIN"/executable_git-*; do cp "$file" "$TMP/home/.local/bin/${file##*/executable_}"; done
git config --global alias.reincarnate 'log -1'

cat >"$TMP/press-tab.zsh" <<'ZSH'
# press-tab.zsh <typed> <expected>: prints the screen once the expected text shows up, or after 10 seconds
zmodload zsh/zpty
zpty z "env HOME=$HOME TERM=dumb zsh -f"
output=
wait_for() {
  local chunk; integer i
  output=
  for i in {1..200}; do
    while zpty -r -t z chunk; do output+=$chunk; done
    [[ $output == *$1* ]] && return
    sleep 0.05
  done
}
zpty -w z "stty columns 130 rows 200 -echo; PS1='> '; LISTMAX=1000; autoload -Uz compinit; compinit -D -u"
zpty -w z ". ~/.shellrc.d/git.sh; print rea''dy"
wait_for ready
zpty -w -n z "$1"$'\t'
wait_for "$2"
# The rest of the list
sleep 0.3
while zpty -r -t z chunk; do output+=$chunk; done
print -r -- "$output"
ZSH
# press_tab <typed> <expected>
press_tab() {
  HOME="$TMP/home" zsh -f "$TMP/press-tab.zsh" "$1" "$2" >"$PWD/../out" 2>&1
  grep -qF -- "$2" ../out || { cat ../out >&2; fail "'$1<tab>' lacks: $2"; }
}

test_zsh_lists_own_commands_with_descriptions() {
  press_tab 'git ' 'delete branches already merged'
  grep -q 'tidy  *-- delete' ../out || fail "tidy missing"
  grep -q 'restack  *-- rebase' ../out || fail "restack missing"
  grep -q 'commit  *-- record changes' ../out || fail "git's own commands missing"
  ! grep -q reincarnate ../out || fail "aliases flood the list"
}

test_zsh_lists_aliases_once_a_letter_is_typed() {
  press_tab 'git re' 'reincarnate'
  grep -q 'restack  *-- rebase' ../out || fail "restack missing"
}

test_zsh_completes_name_and_options() {
  press_tab 'git ti' 'git tidy '
  press_tab 'git tidy --' '--dry-run'
  grep -q -- '--yes  *-- do not ask' ../out || fail "--yes missing"
}

test_every_own_command_is_described() {
  local file
  for file in "$BIN"/executable_git-*; do
    sed -n 2p "$file" | grep -q '^#description ' || fail "${file##*/}: second line is not a #description"
  done
}

test_bash_options() {
  local options
  options=$(HOME="$TMP/home" PATH="$TMP/home/.local/bin:$PATH" bash --norc -c '
    __gitcomp() { echo $1; }
    . ~/.shellrc.d/git.sh
    _git_tidy')
  [ "$options" = "--dry-run --yes --no-fetch" ] || fail "got '$options'"
}

command -v zsh >/dev/null || { echo "zsh not found" >&2; exit 1; }
run_tests
