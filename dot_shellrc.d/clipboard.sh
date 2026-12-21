# System clipboard from the terminal, named after vim's y (yank) and p (put). Works on macOS, Wayland and X11.
#   cat file | clipy
#   clipp | grep foo

# Copies stdin to the clipboard.
clipy() {
  if command -v pbcopy >/dev/null 2>&1; then
    pbcopy
  elif [ -n "${WAYLAND_DISPLAY:-}" ] && command -v wl-copy >/dev/null 2>&1; then
    wl-copy
  elif command -v xclip >/dev/null 2>&1; then
    # xclip stays in the background to serve the clipboard; holding stdout open would hang a surrounding pipe or $(...)
    xclip -selection clipboard -i >/dev/null
  elif command -v xsel >/dev/null 2>&1; then
    xsel --clipboard --input
  else
    echo "No clipboard tool found (need pbcopy, wl-copy, xclip, or xsel)" >&2
    return 1
  fi
}

# Prints the clipboard to stdout, without adding a trailing newline.
clipp() {
  if command -v pbpaste >/dev/null 2>&1; then
    pbpaste
  elif [ -n "${WAYLAND_DISPLAY:-}" ] && command -v wl-paste >/dev/null 2>&1; then
    wl-paste --no-newline
  elif command -v xclip >/dev/null 2>&1; then
    xclip -selection clipboard -o
  elif command -v xsel >/dev/null 2>&1; then
    xsel --clipboard --output
  else
    echo "No clipboard tool found (need pbpaste, wl-paste, xclip, or xsel)" >&2
    return 1
  fi
}
