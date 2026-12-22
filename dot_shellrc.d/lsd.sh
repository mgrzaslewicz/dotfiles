if command -v lsd >/dev/null 2>&1; then
    # fir unreadable blue on green where o=rwx
    export LS_COLORS="${LS_COLORS:+$LS_COLORS:}ow=1;34:tw=1;34;4"
    alias ls="lsd"
    alias ll="lsd -lah"
    alias llf="lsd -lah | grep $1"
fi
