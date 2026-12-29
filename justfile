set shell := ["bash", "-euo", "pipefail", "-c"]

# The zsh config sets these too. A first `just install` runs in a shell that
# started before stow, and Bun puts global packages under XDG_CACHE_HOME
# when BUN_INSTALL is not set.
export XDG_CONFIG_HOME := env("XDG_CONFIG_HOME", home_directory() / ".config")
export BUN_INSTALL := env("BUN_INSTALL", home_directory() / ".bun")

# Operator ships the CLI, the skills, the OpenCode plugin, and the global agent instructions.
# Upgrade this pin on a schedule. Operator tags never move, so the tag pins the instructions too.
operator_version := "7.0.0"
operator_release := "https://jsr.io/@fveracoechea/operator/" + operator_version
operator_source := "https://raw.githubusercontent.com/fveracoechea/operator/v" + operator_version

# The gh stack extension and its agent skill come from this release.
gh_stack_version := "v0.3.0"

# Shared Lua configuration and plugin lockfile, updated together.
neovim_revision := "468b830e24eca5a0b305a2575d9b8377ea1a5e19"

# Herdr extensions at the release commits fveracoechea/dotfiles pins.
# Keep herdr-nvim on the commit of the Lua plugin in the Neovim lockfile.
herdr_nvim_revision := "88a68c77fe82476bdfcba39d36c3fa37109f35a8"
herdr_gitview_revision := "f69e71bbbb53237c27d8282c1d4a95d11380daf1"

comfy_revision := "0fd1d38141791b6cb4f66bc341ac83e7595cc87c"

theme_state := env("XDG_STATE_HOME", home_directory() / ".local/state") / "theme"

theme_wallpaper := "yellow-mountains.jpg"

ghostty := "/Applications/Ghostty.app/Contents/MacOS/ghostty"

# List the recipes.
default:
    @just --list

# Install the software, link the config into ~, and run the one-time setup.
install: brew stow bun-globals setup

brew:
    brew bundle --file=Brewfile

# Upgrade every Brewfile package. Casks that update themselves are skipped.
# Then restart an outdated AeroSpace, and reinstall the skills, so the herdr skill matches the new herdr.
# Regenerate the OpenCode themes from the new release. Commit the themes if they change.
upgrade: && aerospace-restart skills opencode-themes
    brew update
    brew bundle --file=Brewfile
    brew cleanup

# A cask upgrade replaces AeroSpace.app under the running server.
# The old server keeps running and stops tiling windows from apps that start later.
aerospace-restart:
    #!/usr/bin/env bash
    set -euo pipefail
    pgrep -xq AeroSpace || exit 0
    versions() {
      local output client server
      # A mismatch prints a warning, so the exit status says nothing about the versions.
      output="$(aerospace --version 2>&1 || true)"
      client="$(sed -nE 's/^aerospace CLI client version: ([^ ]+).*/\1/p' <<<"$output")"
      server="$(sed -nE 's/^AeroSpace\.app server version: ([^ ]+).*/\1/p' <<<"$output")"
      if [[ -z $client || -z $server ]]; then
        printf 'error: cannot read the AeroSpace versions:\n%s\n' "$output" >&2
        return 1
      fi
      printf '%s %s\n' "$client" "$server"
    }
    # An assignment fails with versions. A here-string into read would hide the failure.
    current="$(versions)"
    read -r client server <<<"$current"
    [[ $client != "$server" ]] || exit 0
    printf 'Restarting the AeroSpace %s server for the %s app\n' "$server" "$client"
    osascript -e 'quit app "AeroSpace"'
    for _ in {1..10}; do pgrep -xq AeroSpace || break; sleep 1; done
    if pgrep -xq AeroSpace; then
      echo "error: AeroSpace did not quit. Quit it by hand, then run just aerospace-restart." >&2
      exit 1
    fi
    open -a AeroSpace
    # The server answers only after it starts.
    for _ in {1..10}; do
      sleep 1
      current="$(versions 2>/dev/null)" || continue
      read -r client server <<<"$current"
      [[ $client != "$server" ]] || exit 0
    done
    echo "error: the AeroSpace server did not start at version $client." >&2
    exit 1

stow:
    stow .

restow:
    stow -R .

unstow:
    stow -D .

# npm-only tools. Pin exact versions and upgrade them on a schedule.
# browse is the exception: it updates itself with bun add -g, so a pin would only downgrade it.
bun-globals:
    bun add -g graphql-language-service-cli@5.0.0 @stylelint/language-server@1.2.0 oxlint@1.99.0
    command -v browse >/dev/null || bun add -g @opencode/browse

# Setup that reads the stowed config. Each step is safe to run again.
setup: gh-stack skills operator agents claude-mcp neovim herdr-plugins theme-links
    # The Ghostty syntax ships inside Ghostty.app. Stow refuses absolute links.
    ln -sf /Applications/Ghostty.app/Contents/Resources/bat/syntaxes/ghostty.sublime-syntax ~/.config/bat/syntaxes/
    bat cache --build
    # cli.json already registers ./herdr-opencode, so the installer writes only its own files.
    herdr integration install opencode
    # settings.json already has the herdr hook, so the installer writes only the hook script.
    herdr integration install claude
    ya pkg install
    # Without a UI, the config waits until every plugin and parser is installed.
    nvim --headless +qa
    brew services start borders
    open -a AeroSpace

# A pinned checkout stays outside Stow ownership and refuses local edits.
_neovim-source:
    #!/usr/bin/env bash
    set -euo pipefail
    dir="${XDG_DATA_HOME:-$HOME/.local/share}/neovim-config"
    url=https://github.com/fveracoechea/neovim.git
    if [[ ! -d $dir/.git ]]; then
      [[ ! -e $dir ]] || { printf 'Neovim checkout path already exists: %s\n' "$dir" >&2; exit 1; }
      mkdir -p "$(dirname "$dir")"
      git clone --quiet "$url" "$dir"
    fi
    [[ $(git -C "$dir" remote get-url origin) == "$url" ]] || { printf 'Unexpected Neovim checkout origin\n' >&2; exit 1; }
    [[ -z $(git -C "$dir" status --porcelain) ]] || { printf 'Neovim checkout has local changes: %s\n' "$dir" >&2; exit 1; }
    if [[ $(git -C "$dir" rev-parse HEAD) != "{{ neovim_revision }}" ]]; then
      git -C "$dir" fetch --quiet origin "{{ neovim_revision }}"
      git -C "$dir" checkout --quiet --detach "{{ neovim_revision }}"
    fi

# Install the shared configuration without Nix or directory folding.
neovim: _neovim-source
    bash "${XDG_DATA_HOME:-$HOME/.local/share}/neovim-config/scripts/install.sh"

# Herdr builds each extension from its pinned commit and downloads its release binary.
# A reinstall keeps the enabled state. A locally linked development copy stays linked.
herdr-plugins:
    #!/usr/bin/env bash
    set -euo pipefail
    install() {
      local id="$1" repo="$2" revision="$3" entry
      entry="$(herdr plugin list --plugin "$id" --json | jq -ce '.result.plugins[0] // {}')"
      if jq -e '.source.kind == "local"' <<<"$entry" >/dev/null; then
        printf 'Leaving Herdr plugin %s linked to %s\n' "$id" "$(jq -r .plugin_root <<<"$entry")"
        return
      fi
      if [[ $(jq -r '.source.resolved_commit // ""' <<<"$entry") != "$revision" ]]; then
        herdr plugin install "$repo" --ref "$revision" -y >/dev/null
      fi
    }
    install chmarax.herdr-nvim ChmaraX/herdr-nvim "{{ herdr_nvim_revision }}"
    install chmarax.gitview ChmaraX/herdr-gitview "{{ herdr_gitview_revision }}"

# Add missing user-wide MCP servers without replacing existing entries.
claude-mcp:
    claude mcp get datadog >/dev/null 2>&1 || claude mcp add --transport http --scope user datadog 'https://mcp.datadoghq.com/v1/mcp?toolsets=all'
    claude mcp get posthog >/dev/null 2>&1 || claude mcp add --transport http --scope user posthog https://mcp.posthog.com/mcp
    claude mcp get browse >/dev/null 2>&1 || claude mcp add browse --scope user -- browse mcp

# The gh stack extension at the pinned release.
gh-stack:
    #!/usr/bin/env bash
    set -euo pipefail
    installed="$(gh extension list | awk -F'\t' '$2 == "github/gh-stack" {print $3}')"
    if [[ $installed != "{{ gh_stack_version }}" ]]; then
      [[ -z $installed ]] || gh extension remove stack
      gh extension install github/gh-stack --pin "{{ gh_stack_version }}"
    fi

# Agent skills for Claude Code and OpenCode. Operator installs its own skills.
skills:
    bunx skills add -g modem-dev/hunk --skill hunk-review -a claude-code -a opencode -y
    # The skill matches the pinned gh stack extension.
    bunx skills add -g "github/gh-stack#{{ gh_stack_version }}" --skill gh-stack -a claude-code -a opencode -y
    # herdr prints its skill and does not install it.
    mkdir -p "$HOME/.claude/skills/herdr" "$XDG_CONFIG_HOME/opencode/skills/herdr"
    herdr --skill >"$HOME/.claude/skills/herdr/SKILL.md"
    herdr --skill >"$XDG_CONFIG_HOME/opencode/skills/herdr/SKILL.md"
    # Operator 3.x installed this one. Operator 4 and later ship no Anthropic skills.
    bunx skills add -g anthropics/skills --skill frontend-design -a claude-code -a opencode -y

# JSR's package has no bin, so the recipes find it under Bun's global install.
operator_package := BUN_INSTALL / "install/global/node_modules/@fveracoechea/operator"

# Operator at the pinned release: the CLI, its skills, its OpenCode plugin, and its Herdr plugin.
operator: && opencode-plugin
    #!/usr/bin/env bash
    set -euo pipefail
    # .config/.bunfig.toml maps the @jsr scope to the JSR registry.
    bun add -g --exact "@fveracoechea/operator@npm:@jsr/fveracoechea__operator@{{ operator_version }}"
    package="{{ operator_package }}"
    [[ -f $package/src/bin.ts ]] || { echo "error: no Operator package at $package" >&2; exit 1; }
    bin="$BUN_INSTALL/bin"
    mkdir -p "$bin"
    tmp="$(mktemp "$bin/operator.XXXXXX")"
    trap 'rm -f "$tmp"' EXIT
    printf '#!/bin/sh\nexec bun "%s/src/bin.ts" "$@"\n' "$package" >"$tmp"
    chmod 755 "$tmp"
    mv -f "$tmp" "$bin/operator"
    # Each skill is a link into the installed release, so an upgrade moves every skill with the CLI.
    # A copy of the same name would shadow the release, so the recipe refuses it instead of deleting it.
    status=0
    for dir in "$HOME/.claude/skills" "$XDG_CONFIG_HOME/opencode/skills"; do
      mkdir -p "$dir"
      # A skill that a later release drops leaves a dangling link.
      for link in "$dir"/*; do
        if [[ -L $link && $(readlink "$link") == "$package/skills/"* && ! -e $link ]]; then
          rm "$link"
        fi
      done
      for skill in "$package"/skills/tooling/*/ "$package"/skills/frontend/*/ "$package"/skills/vendor/*/*/; do
        skill="${skill%/}"
        target="$dir/$(basename "$skill")"
        if [[ -e $target && ! -L $target ]]; then
          echo "error: $target is a copy that shadows Operator's skill. Move it away and run just operator again." >&2
          status=1
          continue
        fi
        ln -sfn "$skill" "$target"
      done
    done
    for skill in "$package"/skills/tooling/*/ "$package"/skills/frontend/*/ "$package"/skills/vendor/*/*/; do
      copy="$HOME/.agents/skills/$(basename "$skill")"
      if [[ -e $copy || -L $copy ]]; then
        echo "error: $copy shadows Operator's skill in OpenCode. Move it away and run just operator again." >&2
        status=1
      fi
    done
    # Linking again from the same release folder is safe. A link from another folder fails until
    # someone replaces it with operator herdr link --replace.
    "$bin/operator" herdr link >/dev/null
    exit "$status"

# OpenCode loads every file in its plugin folder. This one loads the installed release.
opencode-plugin:
    #!/usr/bin/env bash
    set -euo pipefail
    server="{{ operator_package }}/src/opencode-server.ts"
    [[ -f $server ]] || { echo "error: no Operator OpenCode plugin at $server. Run just operator." >&2; exit 1; }
    file="$XDG_CONFIG_HOME/opencode/plugins/operator.ts"
    mkdir -p "$(dirname "$file")"
    tmp="$(mktemp "$file.XXXXXX")"
    trap 'rm -f "$tmp"' EXIT
    printf "export {default} from '%s'\n" "$server" >"$tmp"
    chmod 644 "$tmp"
    mv -f "$tmp" "$file"

# Global instructions from the pinned release tag.
agents:
    #!/usr/bin/env bash
    set -euo pipefail
    agents="$(curl -fsSL "{{ operator_source }}/agents/AGENTS.md")"
    # OpenCode and Claude Code read the same instructions.
    for file in "$XDG_CONFIG_HOME/opencode/AGENTS.md" "$HOME/.claude/CLAUDE.md"; do
      mkdir -p "$(dirname "$file")"
      tmp="$(mktemp "$file.XXXXXX")"
      printf '%s\n' "$agents" >"$tmp"
      chmod 644 "$tmp"
      # mv replaces an old link. A write through the link would change its target.
      mv -f "$tmp" "$file"
    done

# Switch every themed app to a folder in themes/, or reapply the current theme.
theme name="": (theme-links name) theme-wallpaper && spotify
    #!/usr/bin/env bash
    set -euo pipefail
    # Ghostty reloads its config on SIGUSR2. Its process name is a truncated path, so pgrep misses it.
    ps -axo pid=,args= | awk '$2 == "{{ ghostty }}" {print $1}' | xargs kill -USR2
    brew services restart borders >/dev/null
    echo "Restart OpenCode and Neovim to load $(basename "$(readlink "{{ theme_state }}")")."

# Point the theme state link at a folder in themes/, or keep the current one.
theme-links name="":
    #!/usr/bin/env bash
    set -euo pipefail
    state="{{ theme_state }}"
    themes="{{ justfile_directory() }}/themes"
    name="{{ name }}"
    if [[ -z $name ]]; then
      name="$(basename "$(readlink "$state" || echo catppuccin)")"
    fi
    if [[ ! $name =~ ^[a-z0-9-]+$ || ! -d $themes/$name ]]; then
      echo "error: no theme named '$name'. Pick one of: $(ls "$themes" | xargs)" >&2
      exit 1
    fi
    if [[ $state != "$HOME/.local/state/theme" ]]; then
      echo "error: Ghostty reads ~/.local/state/theme, so XDG_STATE_HOME must be ~/.local/state." >&2
      exit 1
    fi
    if [[ -e $state && ! -L $state ]]; then
      echo "error: $state is not a link. Move it away and run just theme again." >&2
      exit 1
    fi
    mkdir -p "$(dirname "$state")" "$XDG_CONFIG_HOME/opencode/themes" "$XDG_CONFIG_HOME/hunk"
    ln -sfn "$state/opencode.json" "$XDG_CONFIG_HOME/opencode/themes/active.json"
    ln -sfn "$state/hunk.toml" "$XDG_CONFIG_HOME/hunk/config.toml"
    ln -sfn "$themes/$name" "$state"

# OpenCode's built-in themes from the installed release, with a transparent
# background so the terminal shows through. Catppuccin Pink is purple step 400
# upstream, so Mauve replaces it in each flavor.
opencode-themes dir=(justfile_directory() / "themes"):
    #!/usr/bin/env bash
    set -euo pipefail
    version="$(opencode --version)"
    tag="${version#opencode }"
    if [[ ! $tag =~ ^v2\.[0-9]+\.[0-9]+$ ]]; then
      echo "error: cannot read the OpenCode version from '$version'." >&2
      exit 1
    fi
    themes="$(curl -fsSL "https://raw.githubusercontent.com/anomalyco/opencode/$tag/packages/cli-rs/crates/ui/src/theme/generated/themes.json")"
    generate() {
      local file="{{ dir }}/$1/opencode.json" tmp
      mkdir -p "$(dirname "$file")"
      tmp="$(mktemp "$file.XXXXXX")"
      jq -e --arg name "$1" "
        .themes[] | select(.name == \$name) | .document
        | .base.background.base = \"transparent\"
        | .dark.background.base = \"transparent\"
        $2
      " <<<"$themes" >"$tmp" || { rm -f "$tmp"; echo "error: OpenCode $tag has no built-in theme named $1." >&2; return 1; }
      chmod 644 "$tmp"
      mv -f "$tmp" "$file"
    }
    for theme in "{{ justfile_directory() }}"/themes/*/; do
      case "$(basename "$theme")" in
        catppuccin) generate catppuccin '| .light.hue.purple["400"] = "#8839ef" | .dark.hue.purple["400"] = "#cba6f7"' ;;
        *) generate "$(basename "$theme")" '' ;;
      esac
    done

# Theme Spotify with the active theme's Comfy color scheme. Run it again after each Spotify update.
spotify:
    spicetify config current_theme Comfy color_scheme "$(cat "{{ theme_state }}/spicetify")" inject_css 1 inject_theme_js 1 replace_colors 1 overwrite_assets 1
    @# A backup exists after the first apply, and backup refuses to replace it. After a Spotify update, apply fails until backup runs.
    spicetify apply || spicetify backup apply

# Vendor Comfy at comfy_revision. Its theme.js and user.css only load
# theme.script.js and app.css from comfy-themes.github.io, so the vendored
# files are those two, and Spotify loads no code from the network.
spotify-theme dir=(justfile_directory() / ".config/spicetify/Themes/Comfy"):
    #!/usr/bin/env bash
    set -euo pipefail
    source="https://raw.githubusercontent.com/Comfy-Themes/Spicetify/{{ comfy_revision }}"
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    curl -fsSL "$source/Comfy/color.ini" -o "$tmp/color.ini"
    # Comfy saves its own Color-Scheme and applies it over spicetify's color_scheme, so the script forgets it and `just theme` decides.
    curl -fsSL "$source/Comfy/theme.script.js" \
      | sed 's|Comfy-Themes/Spicetify/main/Comfy/color.ini|Comfy-Themes/Spicetify/{{ comfy_revision }}/Comfy/color.ini|' \
      | perl -pe 's#^(\tlet configScheme = Spicetify\.Config\?\.color_scheme \|\| "Comfy";)$#$1\n\tdelete config["Color-Scheme"];#' >"$tmp/theme.js"
    grep -q "Spicetify/{{ comfy_revision }}/Comfy/color.ini" "$tmp/theme.js"
    grep -q '^	delete config\["Color-Scheme"\];$' "$tmp/theme.js"
    curl -fsSL "$source/Comfy/app.css" -o "$tmp/user.css"
    curl -fsSL "$source/LICENCE" -o "$tmp/LICENCE"
    chmod 644 "$tmp"/*
    mkdir -p "{{ dir }}"
    mv -f "$tmp"/* "{{ dir }}/"

# Apply the macOS defaults.
macos:
    macos/defaults.sh

# Set the desktop picture to a file in wallpapers/.
wallpaper file:
    osascript -e 'tell application "System Events" to tell every desktop to set picture to POSIX file "{{ if file =~ '/' { file } else { justfile_directory() / "wallpapers" / file } }}"'

# Recolor theme_wallpaper with the active theme's lutgen palette, once per palette, and set it.
theme-wallpaper:
    #!/usr/bin/env bash
    set -euo pipefail
    palette="$(cat "{{ theme_state }}/lutgen")"
    file="${XDG_CACHE_HOME:-$HOME/.cache}/wallpapers/$palette-{{ theme_wallpaper }}"
    if [[ ! -f $file ]]; then
      mkdir -p "$(dirname "$file")"
      tmp="$(mktemp -d)"
      trap 'rm -rf "$tmp"' EXIT
      if ! log="$(lutgen apply -p "$palette" "{{ justfile_directory() }}/wallpapers/{{ theme_wallpaper }}" -o "$tmp/{{ theme_wallpaper }}" 2>&1)"; then
        printf '%s\n' "$log" >&2
        exit 1
      fi
      mv "$tmp/{{ theme_wallpaper }}" "$file"
    fi
    just --justfile "{{ justfile() }}" wallpaper "$file"

# Run every repo check. CI runs this same recipe.
check: check-stow check-ssh check-agents check-shell check-theme check-neovim check-opencode

# Stow into an empty home. This catches conflicts, and repo-only files
# that .stow-local-ignore misses.
check-stow:
    #!/usr/bin/env bash
    set -euo pipefail
    home="$(mktemp -d)"
    trap 'rm -rf "$home"' EXIT
    stow --target="$home" .
    allowed=" .claude .config .ssh .zshenv bin "
    status=0
    for entry in $(ls -A "$home"); do
      if [[ $allowed != *" $entry "* ]]; then
        echo "error: stow linked ~/$entry. Add it to .stow-local-ignore." >&2
        status=1
      fi
    done
    folded="$(find "$home" -type l -exec test -d {} \; -print)"
    if [[ -n $folded ]]; then
      echo "error: stow linked whole directories. Keep --no-folding in .stowrc:" >&2
      echo "$folded" >&2
      status=1
    fi
    exit "$status"

# Only the ssh config is in git. A key must never be committed.
check-ssh:
    #!/usr/bin/env bash
    set -euo pipefail
    extra="$(git ls-files .ssh | grep -vx '.ssh/config' || true)"
    if [[ -n $extra ]]; then
      echo "error: only .ssh/config may be in git. Remove:" >&2
      echo "$extra" >&2
      exit 1
    fi

# Operator owns the global instructions and opinions. Only the root AGENTS.md
# is repo-specific. Each skill that the pinned instructions load must be installed.
check-agents:
    #!/usr/bin/env bash
    set -euo pipefail
    status=0
    copies="$(git ls-files -- '*AGENTS.md' '*CLAUDE.md' '*OPINIONS.md' ':(top,exclude)AGENTS.md')"
    if [[ -n $copies ]]; then
      echo "error: only the root AGENTS.md is repo-specific. Edit global instructions in Operator and remove:" >&2
      echo "$copies" >&2
      status=1
    fi
    agents="$(curl -fsSL "{{ operator_source }}/agents/AGENTS.md")"
    named="$(grep -o 'the `[a-z-]*` skill' <<<"$agents" | cut -d'`' -f2)"
    if [[ -z $named ]]; then
      echo "error: the pinned AGENTS.md names no skill. Update this check." >&2
      status=1
    fi
    # just skills names each skill with --skill or writes it to skills/<name>/SKILL.md.
    # just operator installs each skill in the release.
    release="$(curl -fsSL "{{ operator_release }}_meta.json" | jq -r '.manifest | keys[]' | sed -nE 's#^/skills/(tooling|frontend)/([^/]+)/SKILL\.md$#\2#p; s#^/skills/vendor/[^/]+/([^/]+)/SKILL\.md$#\1#p')"
    if [[ -z $release ]]; then
      echo "error: the pinned release lists no skills. Update this check for its layout." >&2
      status=1
    fi
    recipe="$(just --show skills | grep -oE -- '--skill [a-z-]+|/skills/[a-z-]+/SKILL\.md' | sed -E 's#^--skill ##; s#^/skills/##; s#/SKILL\.md$##')"
    installed=" $recipe $release "
    installed="$(tr '\n' ' ' <<<"$installed")"
    for name in $named; do
      if [[ $installed != *" $name "* ]]; then
        echo "error: the pinned AGENTS.md loads the $name skill, and no recipe installs it." >&2
        status=1
      fi
    done
    exit "$status"

check-shell:
    shellcheck --external-sources macos/*.sh .config/borders/bordersrc themes/*/borders

# Switch to every theme in an empty home and check its files and links.
check-theme:
    #!/usr/bin/env bash
    set -euo pipefail
    home="$(mktemp -d)"
    trap 'rm -rf "$home"' EXIT
    stow --target="$home" .
    isolated=(env -i PATH="$PATH" HOME="$home" XDG_CONFIG_HOME="$home/.config" XDG_STATE_HOME="$home/.local/state")
    status=0
    expected="$(ls themes/catppuccin)"
    for theme in themes/*/; do
      name="$(basename "$theme")"
      if [[ "$(ls "$theme")" != "$expected" ]]; then
        echo "error: themes/$name must have the same files as themes/catppuccin:" >&2
        diff <(echo "$expected") <(ls "$theme") >&2 || true
        status=1
      fi
      if ! lutgen palette "$(cat "$theme/lutgen")" >/dev/null 2>&1; then
        echo "error: themes/$name/lutgen does not name a lutgen palette." >&2
        status=1
      fi
      "${isolated[@]}" just theme-links "$name"
      "${isolated[@]}" just theme-links
      if [[ "$(readlink "$home/.local/state/theme")" != "$PWD/themes/$name" ]]; then
        echo "error: just theme-links did not select $name." >&2
        status=1
      fi
      for link in .config/opencode/themes/active.json .config/hunk/config.toml; do
        if ! cmp -s "$home/$link" "$theme/$(basename "$(readlink "$home/$link")")"; then
          echo "error: ~/$link does not resolve to the $name theme." >&2
          status=1
        fi
      done
      ghostty="{{ ghostty }}"
      if [[ -x $ghostty ]]; then
        want="$(sed -n 's/^theme = //p' "$theme/ghostty")"
        got="$("${isolated[@]}" "$ghostty" +show-config | sed -n 's/^theme = //p')"
        if [[ $got != "$want" ]] || ! "${isolated[@]}" "$ghostty" +validate-config >&2; then
          echo "error: Ghostty did not load theme '$want' for $name. It loaded '$got'." >&2
          status=1
        fi
      fi
    done
    if "${isolated[@]}" just theme-links ../themes 2>/dev/null; then
      echo "error: just theme-links accepted a name outside themes/." >&2
      status=1
    fi
    if "${isolated[@]}" XDG_STATE_HOME="$home/elsewhere" just theme-links 2>/dev/null; then
      echo "error: just theme-links accepted a state folder that Ghostty does not read." >&2
      status=1
    fi
    just spotify-theme "$home/comfy"
    if ! diff -r .config/spicetify/Themes/Comfy "$home/comfy" >/dev/null; then
      echo "error: .config/spicetify/Themes/Comfy does not match comfy_revision. Run just spotify-theme and commit it." >&2
      status=1
    fi
    exit "$status"

# Exercise the actual consumer recipe and shared assertions in an empty home.
check-neovim:
    #!/usr/bin/env bash
    set -euo pipefail
    home="$(mktemp -d)"
    trap 'rm -rf "$home"' EXIT
    isolated=(env -i PATH="$PATH" HOME="$home" BUN_INSTALL="$BUN_INSTALL"
      XDG_CONFIG_HOME="$home/.config" XDG_DATA_HOME="$home/.local/share"
      XDG_STATE_HOME="$home/.local/state" XDG_CACHE_HOME="$home/.cache")
    "${isolated[@]}" just neovim
    "${isolated[@]}" just neovim
    source="$home/.local/share/neovim-config"
    "${isolated[@]}" just --justfile "$source/justfile" check
    "${isolated[@]}" bash "$source/tests/start.sh"
    "${isolated[@]}" bash "$source/tests/themes.sh"

# OpenCode drops a setting it does not know with no warning, so the schemas
# catch typos. Then the installed OpenCode and herdr run against the stowed
# config in an empty home, the way `just install` runs them.
check-opencode:
    #!/usr/bin/env bash
    set -euo pipefail
    version="$(opencode --version)"
    if [[ $version != "opencode v2."* ]]; then
      echo "error: $version is not OpenCode v2. Run brew upgrade opencode." >&2
      exit 1
    fi
    # check-jsonschema never refreshes a cached schema, so new settings would fail.
    for file in .config/opencode/opencode.json .config/opencode/cli.json; do
      check-jsonschema --no-cache --schemafile "$(jq -r '.["$schema"]' "$file")" "$file"
    done
    home="$(mktemp -d)"
    trap 'rm -rf "$home"' EXIT
    stow --target="$home" .
    # BUN_INSTALL keeps the real global packages, so the plugin loads the installed Operator.
    isolated=(env -i PATH="$PATH" HOME="$home" BUN_INSTALL="$BUN_INSTALL" XDG_CONFIG_HOME="$home/.config"
      XDG_STATE_HOME="$home/.local/state" XDG_DATA_HOME="$home/.local/share" XDG_CACHE_HOME="$home/.cache")
    "${isolated[@]}" just opencode-plugin
    "${isolated[@]}" just opencode-plugin
    cli="$home/.config/opencode/cli.json"
    before="$(shasum .config/opencode/cli.json)"
    # Twice, because setup must converge when it runs again.
    "${isolated[@]}" herdr integration install opencode >/dev/null
    "${isolated[@]}" herdr integration install opencode >/dev/null
    status=0
    if [[ ! -L $cli ]]; then
      echo "error: herdr replaced the cli.json link with a file." >&2
      status=1
    fi
    if [[ "$(shasum .config/opencode/cli.json)" != "$before" ]]; then
      echo "error: herdr changed .config/opencode/cli.json. Add its change to the repo:" >&2
      git diff -- .config/opencode/cli.json >&2
      status=1
    fi
    if [[ "$(jq '[.plugins[] | select(. == "./herdr-opencode")] | length' "$cli")" != 1 ]]; then
      echo "error: cli.json must register ./herdr-opencode once." >&2
      status=1
    fi
    # An unknown theme name falls back to the default theme with no warning.
    for theme in themes/*/; do
      name="$(basename "$theme")"
      "${isolated[@]}" just theme-links "$name"
      theme="$home/.config/opencode/themes/$(jq -r .theme.name "$cli").json"
      if ! jq -e '.base.background.base == "transparent"' "$theme" >/dev/null; then
        echo "error: cli.json must select the $name theme with a transparent background." >&2
        status=1
      fi
    done
    generated="$home/themes"
    just opencode-themes "$generated"
    for theme in themes/*/; do
      if ! diff -u "$theme/opencode.json" "$generated/$(basename "$theme")/opencode.json" >&2; then
        echo "error: the OpenCode themes do not match $version. Run just opencode-themes and commit them." >&2
        status=1
      fi
    done
    log="$home/opencode.log"
    # The empty home has no MCP OAuth tokens. On a fast network the servers answer
    # 401 before OpenCode exits, so only those warnings are expected.
    # A command can exit while browse lists its tools. Its shutdown closes the
    # connection or ends the process. The handshake below checks browse itself.
    # Since v2.5, the shutdown also interrupts remote MCP connects that are still pending.
    # The server and the CLI write the log out of order, so the first pass reads
    # the time the command began to exit, and the second compares timestamps.
    warnings() {
      local found
      found="$(awk '
        NR == FNR {
          if (!shutdown && /message="shutdown started"/) shutdown = $1
          next
        }
        /level=(WARN|ERROR|FATAL)/ \
          && !(/ server=(datadog|posthog|slack) / && / (status=401|error=Unauthorized|status\.status=needs_auth) /) \
          && !(shutdown && $1 >= shutdown && / server=browse / && /error="(Connection closed|MCP server process exited)"/) \
          && !(shutdown && $1 >= shutdown && /message="mcp connect failed"/ && /status\.error="Error: All fibers interrupted without error"/)
      ' "$log" "$log")"
      [[ -n $found ]] || return 1
      printf '%s\n' "$found" >&2
      # Shows whether a warning came before or after the command began to exit.
      grep -m1 'message="shutdown started"' "$log" >&2 || true
    }
    loaded="$(cd "$home" && "${isolated[@]}" opencode api --standalone config.get --print-logs 2>"$log")"
    if warnings; then
      echo "error: OpenCode warned when it loaded opencode.json." >&2
      status=1
    fi
    if ! jq -e '
      [.[] | select(.type == "document") | .info][0]
      | .model == {providerID: "claude-agent", model: "opus"}
        and .agents.build.model == {providerID: "claude-agent", model: "opus", variant: "medium"}
        and (.agents | keys) == ["build", "plan"]
        and .agents.plan == {disabled: true}
        and (.lsp | keys) == ["typescript"]
        and (.default_agent // "build") == "build"
        and .providers["claude-agent"].models.opus.settings.effort == "medium"
        and .providers.openai.models["gpt-6.1-sol"].variants[0].id == "high"
        and .providers.openai.settings.compaction == {type: "native"}
        and .compaction == {buffer: "35%", keep: {tokens: 25000}}
        and .formatter.oxfmt.command == ["bun", "--bun", "oxfmt", "--no-error-on-unmatched-pattern", "$FILE"]
        and .permissions == [{action: "*", resource: "*", effect: "allow"}]
        and .websearch.provider == "claude-agent"
        and .mcp.servers.browse == {type: "local", command: ["browse", "mcp"]}
    ' <<<"$loaded" >/dev/null; then
      echo "error: OpenCode did not load the expected settings from opencode.json." >&2
      status=1
    fi
    # OpenCode starts MCP servers in the background, so run the browse handshake directly.
    # Listing tools neither starts the relay nor needs the extension.
    # Updates stay off, so a check never changes the installed browse.
    tools="$(printf '%s\n' \
      '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"opencode","version":"2"}}}' \
      '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
      '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
      | "${isolated[@]}" OPENCODE_BROWSER_AUTO_UPDATE=off browse mcp \
      | jq -s '[.[] | select(.id == 2) | .result.tools[]] | length')" || tools=0
    if [[ $tools == 0 ]]; then
      echo "error: browse mcp listed no tools. Run just bun-globals." >&2
      status=1
    fi
    agents="$(cd "$home" && "${isolated[@]}" opencode debug agents --standalone --print-logs 2>"$log")"
    if warnings; then
      echo "error: OpenCode warned when it loaded the agents and the Operator plugin." >&2
      status=1
    fi
    # The plugin registers one agent per file in the release's opencode/agents/.
    expected="$(cd "{{ operator_package }}/opencode/agents" && ls -- *.md | sed 's/\.md$//' | jq -Rsc 'split("\n") | map(select(. != ""))')"
    if ! jq -e --argjson expected "$expected" '
      ($expected | length) > 0
      and all(.[]; .id != "plan" and .id != "super" and .id != "worker")
      and ([.[].id] | contains($expected))
      and all(.[] | select(.id as $id | $expected | index($id)); .mode == "all")
    ' <<<"$agents" >/dev/null; then
      echo "error: OpenCode did not load the Operator plugin agents, or still loads plan, super, or worker. Run just operator." >&2
      status=1
    fi
    exit "$status"
