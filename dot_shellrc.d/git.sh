# git
alias g="git"
alias prpu="git pull --rebase && git push"
alias ggrepall="git branch -a | tr -d \* | sed '/->/d' | xargs git grep"
alias gbackup="git add * && g commit -m 'Manual backup' && git pull --rebase && git push"

# Tab completion of the git-* commands in ~/.local/bin
if [ -n "${ZSH_VERSION:-}" ]; then
  . ~/.shellrc.d/git-completion.zsh
elif [ -n "${BASH_VERSION:-}" ]; then
  # bash-completion lists them by itself, and calls _git_<command> for their arguments
  _git_own_command_options() {
    __gitcomp "$(git "$1" -h 2>/dev/null | sed -nE 's/^  (-[a-zA-Z], )?(--[a-z-]+)  .*/\2/p')"
  }
  for _git_own_command in ~/.local/bin/git-*; do
    [ -x "$_git_own_command" ] || continue
    _git_own_command="${_git_own_command##*/git-}"
    eval "_git_${_git_own_command//-/_}() { _git_own_command_options '$_git_own_command'; }"
  done
  unset _git_own_command
fi
