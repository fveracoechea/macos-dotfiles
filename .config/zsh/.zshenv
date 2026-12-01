export XDG_CONFIG_HOME="$HOME/.config"
export XDG_CACHE_HOME="$HOME/.cache"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_STATE_HOME="$HOME/.local/state"
export XDG_BIN_HOME="$HOME/.local/bin"
# Without it, Bun puts global packages under XDG_CACHE_HOME, which is not on PATH.
export BUN_INSTALL="$HOME/.bun"
# just bun-globals pins browse. Without this, its relay installs each new release.
export OPENCODE_BROWSER_AUTO_UPDATE=off

export EDITOR="nvim"
export VISUAL="nvim"
