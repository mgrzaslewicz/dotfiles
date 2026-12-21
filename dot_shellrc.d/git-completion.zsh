# Tab completion of the git-* commands in ~/.local/bin, sourced by git.sh. `git <tab>` lists them first, with
# descriptions, then git's main commands. Aliases (gitalias.txt has hundreds) join in once a letter is typed.
# `git tidy -<tab>` completes options.
#
# Nothing to register for a new command: the description is the script's second line, "#description ...", and the
# options are read from its -h output ("  -n, --dry-run  show ...").
#
# Wraps whichever completion is installed for git: zsh's own does not list such commands, and the one that comes with
# git (Homebrew) shows them only when nothing else matches.
(( $+functions[compdef] )) || return 0

_git_with_own_commands() {
  local dir=~/.local/bin file line name ret=1
  local -a own options
  if (( CURRENT == 2 )); then
    for file in $dir/git-*(N-.x); do
      { read -r line; read -r line } <$file
      [[ $line == '#description '* ]] || continue
      own+=("${${file:t}#git-}:${line#\#description }")
    done
    _describe -t own-commands 'my commands' own && ret=0
  elif [[ $PREFIX == -* && -x $dir/git-$words[2] ]]; then
    for line in ${(f)"$($dir/git-$words[2] -h 2>/dev/null)"}; do
      [[ $line =~ '^  (-[a-zA-Z], )?(--[a-z-]+)  +(.*)$' ]] && options+=("$match[2]:$match[3]")
    done
    _describe -o 'option' options && ret=0
    return ret
  fi
  _git "$@" && ret=0
  return ret
}
compdef _git_with_own_commands git

# Without group names everything ends up in one alphabetical list
zstyle ':completion:*:*:git:*' group-name ''
zstyle ':completion:*:*:git:*:descriptions' format '%B%d%b'
zstyle -e ':completion:*:*:git:*' tag-order '
  if (( CURRENT == 2 )) && [[ -z $PREFIX ]]; then
    reply=("! aliases alias-commands all-commands third-party-commands ancillary-* interaction-* plumbing-*")
  else
    reply=()
  fi'
