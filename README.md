# macos-dotfiles

The macOS config for the work MacBook.
A `Brewfile` installs the software, and GNU stow links the config files into `~`.
It replaces the nix-darwin and Home Manager setup in [fveracoechea/dotfiles](https://github.com/fveracoechea/dotfiles).
The migration plan and the cutover steps are in [fveracoechea/dotfiles#47](https://github.com/fveracoechea/dotfiles/issues/47).

## Layout

The repo root mirrors `$HOME`, so `stow .` links everything in one command.
`.stowrc` sets `--target=~` and `--no-folding`.
With `--no-folding`, stow links files, not directories, so apps that write state into their config directory do not write into the repo.
`.stow-local-ignore` keeps the repo-only files out of `~`: `AGENTS.md`, `Brewfile`, `justfile`, `macos/`, `themes/`, `wallpapers/`, and `.gitattributes`.
It also ignores `.claude/settings.local.json`, because a Claude Code session in this repo writes local settings there.

## Neovim

[fveracoechea/neovim](https://github.com/fveracoechea/neovim) owns the shared Linux/macOS Lua configuration, plugin lockfile, and editor checks.
`neovim_revision` in `justfile` pins one commit.
`just neovim` maintains its checkout under `$XDG_DATA_HOME/neovim-config` and links individual configuration files into `$XDG_CONFIG_HOME/nvim`.
Both variables default to their standard paths under `~`.
Stow no longer owns Neovim files.
The Brewfile and `just bun-globals` supply the external tools; Nix is not needed.

The installer refuses unrelated configuration files and local changes to its managed checkout or plugin lockfile.
Update plugins in a separate shared-repository development checkout, commit its lockfile, then advance `neovim_revision` here.
Sessions and undo files live under Neovim's state directory, not in this repo.
`just check-neovim` exercises the pinned installation recipe twice in an isolated home, then runs shared checks and editor startup assertions.

### Migrating the old Stow installation

Before pulling the migration, run `just unstow` from the old checkout.
This removes the old Neovim links while Stow still knows their source files.
Preserve any plugin lockfile edits and sessions before updating.
Then pull the migration and run `just install`.
The new installer fails safely if old links remain; it does not replace them automatically.

## Operator

[fveracoechea/operator](https://github.com/fveracoechea/operator) owns the global agent instructions, the skills, the Operator CLI, its Claude Code Hooks, and its OpenCode plugin.
Edit the global instructions and skills in Operator, not here.
The root `AGENTS.md` contains repository-specific quality checks and requires changes to be committed and pushed to `main`.
`operator_version` at the top of the `justfile` pins one Operator release for all of them.

- `just operator` installs the release from JSR and writes the `operator` command to `~/.bun/bin`, because the JSR package has no `bin`.
  It links each skill in the release, `my-opinions` and Matt Pocock's skills included, into `~/.claude/skills` and `~/.config/opencode/skills`.
  A link follows the installed package, so an upgrade moves the CLI and every skill together, and the recipe removes the link of a skill that a release drops.
  It refuses a copy of the same name in those folders or in `~/.agents/skills`, because the copy would shadow the release.
  Then it writes the OpenCode plugin and links the Operator Herdr plugin.
- `just opencode-plugin` writes `~/.config/opencode/plugins/operator.ts`, one line that loads `src/opencode-server.ts` from the installed package.
  The path is machine-specific, so the file stays out of Stow.
- `just agents` writes `agents/AGENTS.md` from the pinned release tag to `~/.config/opencode/AGENTS.md` and `~/.claude/CLAUDE.md`.
  Operator tags never move, so the tag pins the instructions.
- `just check-agents` allows the root `AGENTS.md` but rejects other tracked agent-instruction files or copies of Operator's opinions.
  It also fails if the pinned global instructions load a skill that no recipe installs.

The Herdr plugin prepares each new worktree: it copies the env files git ignores and runs `bun install --frozen-lockfile`.
Its manifest runs the `operator` on Herdr's `PATH`, so an upgrade needs no new link.

`.config/.bunfig.toml` maps the `@jsr` scope to the JSR registry.
Bun reads this file, not `~/.bunfig.toml`, because `.zshenv` sets `XDG_CONFIG_HOME`.
`.zshenv` also sets `BUN_INSTALL` to `~/.bun`. Without it, Bun puts global packages under `XDG_CACHE_HOME`, which is not on `PATH`.

To take a new Operator release, read its changelog and upgrade guides, change `operator_version`, run `just check-agents`, and run `just operator agents`.
Then quit and restart OpenCode, because it loads the plugin when it starts.

### Upgrading from Operator 3.x

Operator 4 replaced the SuperAgent and WorkerAgent CLI, and Operator 6 removed the `adr`, `setup-ts-deep-modules`, `pr-review`, and `chief-of-staff` skills.
Neither release migrates or removes the old device setup, so on a Mac that ran 3.x:

1. Finish or drop the work the old release ran, with its worktrees and branches.
2. Move away the old skill copies in `~/.claude/skills`, `~/.config/opencode/skills`, and `~/.agents/skills`, then run `just operator agents skills`.
   `just operator` names each copy that still shadows the release.
3. Run `operator herdr link --replace` once, then `herdr plugin unlink operator.wake`.
4. Delete `~/.config/operator/`, `~/.local/state/operator/`, and `~/.config/opencode/agents/{super,worker}.md`.

The guides are [Upgrading to Operator 4.0.0](https://github.com/fveracoechea/operator/blob/main/docs/upgrading-to-4.md) and [Upgrading to Operator 6](https://github.com/fveracoechea/operator/blob/main/docs/upgrading-to-6.md).

## OpenCode

Homebrew installs OpenCode v2, and the `opencode-desktop` cask installs the desktop app.
The desktop app updates itself, so `just upgrade` skips it.
`opencode.json` holds the server settings in the native v2 shape, and `cli.json` holds the terminal client settings.
`just check-opencode` validates both files against the schemas at their `$schema` URLs.
It then loads the stowed config with the installed OpenCode and Herdr in an empty home.
The check fails if OpenCode logs a warning, drops an expected setting, or if Herdr changes `cli.json`.
It also writes the Operator plugin twice and checks that OpenCode loads one agent for each agent file in the installed release.

The Operator plugin applies the same Policies as the Claude Code Hooks, such as `bun-only`, `no-co-authored-by`, and `adr-gate`.
It also adds Operator's review agents, such as `comment-sicko` and `correctness-reviewer`, and one tool per Workflow, such as `operator_code_review`.
The agents use OpenCode's default model and provider.

The plugin does not format, so `opencode.json` sets the `formatter` entry from Operator's [OpenCode setup](https://github.com/fveracoechea/operator/blob/main/docs/opencode-setup.md).
An object keeps every built-in formatter on and overrides `oxfmt` to run under Bun, because Node cannot load a TypeScript oxfmt config from `node_modules`.

`cli.json` registers `./herdr-opencode`, so `herdr integration install opencode` only writes its own plugin files.
Herdr also writes its v1 plugin files, because `herdr integration status` reads them.
OpenCode v2 does not load `tui.jsonc`, and the v1 server plugin does nothing in v2.

`cli.json` selects the `active` theme, a link to `opencode.json` in the active theme (see [Themes](#themes)).
Each `opencode.json` is OpenCode's built-in theme with `background.base` set to `transparent` in the base and dark layers, so the Ghostty background shows through.
Upstream Catppuccin uses Pink for purple step 400, so that theme uses Mauve there: Latte Mauve in light mode and Mocha Mauve in dark mode.
`cli.json` sets the mode to `system`, so OpenCode follows the macOS appearance.

`just opencode-themes` writes each theme from `themes.json` at the tag of the installed OpenCode.
`just upgrade` runs it after Homebrew, so commit the themes when an upgrade changes them.
`just check-opencode` fails when a committed theme differs from the installed release.
OpenCode falls back to its default theme for an unknown name, so the check also confirms that `active` resolves to a transparent theme for every theme.

OpenCode reads theme files when it starts.
Quit OpenCode before you add or rename a theme, because a running TUI writes its fallback theme into `cli.json`.

When you change a setting in the OpenCode TUI, OpenCode replaces the `cli.json` link with a file.
Copy the change into the repo, quit OpenCode, delete `~/.config/opencode/cli.json`, and run `just restow`.
A running TUI writes the file again as soon as you delete it.

OpenCode v2 keeps the `lsp` settings, but it does not start language servers or expose an LSP tool.
The return of LSP is tracked in [anomalyco/opencode#38528](https://github.com/anomalyco/opencode/issues/38528).
The `lsp` list keeps only `typescript`.
[fveracoechea/dotfiles](https://github.com/fveracoechea/dotfiles) also lists `nixd`, which this Mac does not install.
For diagnostics, agents run the project lint and typecheck commands.

`glow` renders long Markdown answers in a Herdr pane.

## Herdr

Stow links `.config/herdr/config.toml`.
`just herdr-plugins`, also run by `just setup`, installs two Herdr extensions with `herdr plugin install`:
[herdr-nvim](https://github.com/ChmaraX/herdr-nvim) and [herdr-gitview](https://github.com/ChmaraX/herdr-gitview).
Herdr checks out each pinned commit and its build step downloads the macOS release binary.
The pins match [fveracoechea/dotfiles](https://github.com/fveracoechea/dotfiles).
Keep `herdr_nvim_revision` on the commit of the `herdr-nvim` Lua plugin in the Neovim lockfile.
The recipe reinstalls an extension only when its commit differs, keeps its enabled state, and leaves a locally linked copy alone.

| Shortcut | Action |
| --- | --- |
| `Ctrl+b`, then `i` | Toggle the Neovim sidebar |
| `Ctrl+b`, then `f` | Pick a file to open in Neovim |
| `Ctrl+b`, then `m` | Toggle the Git view sidebar |
| `Ctrl+b`, then `t` | Open or jump to the Git view tab |

Run `herdr server reload-config` after you change `config.toml` with a Herdr session open.

## Themes

Catppuccin Mocha and Nord each have a folder in `themes/`, which stays out of Stow.
`just theme nord` points `~/.local/state/theme` at `themes/nord`, reapplies Spotify, sets the wallpaper, reloads Ghostty, and restarts borders.
`just theme` with no name reapplies the current theme, and `just setup` starts with Catppuccin.
The link is machine-local state, so switching never changes the repo.

| App | How it reads the theme |
| --- | --- |
| Ghostty | `config-file = ?~/.local/state/theme/ghostty`. Ghostty does not read `XDG_STATE_HOME`. |
| borders | `bordersrc` sources `borders` from the state link. |
| OpenCode | `~/.config/opencode/themes/active.json` links to `opencode.json` through the state link. |
| hunk | `~/.config/hunk/config.toml` links to `hunk.toml` through the state link. |
| Spotify | `just spotify` applies the Comfy color scheme named in `spicetify`. |
| Neovim | The shared config reads the name of the folder that `$XDG_STATE_HOME/theme` points to, and falls back to Catppuccin. |
| Wallpaper | `just theme-wallpaper` recolors `wallpapers/yellow-mountains.jpg` with the [lutgen](https://github.com/ozwaldorf/lutgen-rs) palette named in `lutgen`, once per palette, into `~/.cache/wallpapers`. |
| Herdr, Yazi, bat, lazygit | They use the terminal's ANSI palette, so they follow Ghostty. |

Restart OpenCode and Neovim after a switch.
To add a theme, copy `themes/catppuccin` to a folder named after OpenCode's built-in theme, change each file, and add it to the Neovim config.
`just check-theme` switches to every theme in an empty home, fails when a theme folder lacks a file or a link does not resolve, and has Ghostty validate each theme where Ghostty is installed. CI has no Ghostty.

Spotify uses [Comfy](https://github.com/Comfy-Themes/Spicetify) at `comfy_revision`.
Upstream `theme.js` and `user.css` load `theme.script.js` and `app.css` from `comfy-themes.github.io` on every start, so `just spotify-theme` vendors those two files in their place.
Comfy downloads its `color.ini` color values at startup, so `just spotify-theme` points that download at `comfy_revision` too. Its version analytics stay off unless you turn them on in its settings.
Comfy saves the color scheme you pick in its settings and applies it over spicetify's, so the vendored script forgets that choice on every start, and `just theme` decides.
`just check-theme` fails when the vendored files differ from `comfy_revision`.

## Claude Code

Homebrew installs the `claude-code` cask.
Stow links `settings.json`, `statusline.sh`, and the `lsp` plugin into `~/.claude`.
`settings.json` is a link to the repo file, so a setting that Claude Code writes shows in `git diff`.
`settings.json` already has the herdr `SessionStart` hook, so `herdr integration install claude` only writes its hook script.
The hook command holds the absolute path of `~/.claude/hooks`, so change it if your home directory is different.

`settings.json` also wires every Operator Hook, the fragments that `operator claude-hooks list` prints, through the `operator` on `PATH`.
They apply the same Policies as the OpenCode plugin, and `format-on-save` runs the project's own formatter.
After an Operator upgrade, compare `operator claude-hooks list` with `settings.json`, because the release notes can change an event or a matcher.
The `cc` alias starts Claude Code with `--dangerously-skip-permissions`.

Claude Code loads `~/.claude/skills/lsp` as a plugin, and `.lsp.json` lists its language servers.
For TypeScript it runs `tsc --lsp --stdio`, the server built into TypeScript 7.
`typescript-language-server` needs `tsserver.js`, and TypeScript 7 does not ship it.

## MCP servers

OpenCode connects globally to Slack, Datadog, PostHog, and browse through `.config/opencode/opencode.json`, with Code Mode enabled by default.
`just claude-mcp`, also run by `just setup`, adds missing user-wide Datadog, PostHog, and browse servers to Claude Code.
It preserves existing entries and keeps `~/.claude.json`, which also contains machine-local state, out of Git.
Claude Code's Slack connection comes from its enabled Slack plugin.

Both clients use Datadog US1 with `toolsets=all` and the PostHog endpoint `https://mcp.posthog.com/mcp`.
Authenticate separately in each client: `/mcps` in OpenCode, and `/mcp` in a new Claude Code session.
OAuth credentials stay outside the repository.

### browse

[browse](https://github.com/anomalyco/browse) lets agents drive the signed-in Chrome through an extension.
`just bun-globals` installs `@opencode/browse` when it is missing, and its launcher runs on the Brewfile's Node.
`opencode.json` and `just claude-mcp` add the `browse mcp` server to each client.
The setup skips `browse install`, because it opens a picker and the Chrome Web Store and writes the agent configs itself.

Unlike the other Bun globals, browse is not pinned.
Its relay installs each stable release with `bun add -g`, so a pin would only downgrade it.

`just check-opencode` checks the loaded entry and lists the browse tools in an empty home.
Listing the tools does not start the relay or need the extension.
The extension and pairing are manual steps, and the relay token and browser keys stay in `~/.local/share/browse`.

## Install

```sh
brew bundle --file=Brewfile
stow -n -v .   # preview the links
just install
just macos
```

`just install` runs `brew bundle`, `stow .`, the pinned Bun globals, and the one-time setup.
Each setup step is safe to run again.

## Recipes

| Recipe | What it does |
| --- | --- |
| `just upgrade` | Upgrades the Brewfile packages, restarts an outdated AeroSpace, then installs the latest hunk, herdr, gh-stack, and frontend-design skills, and regenerates the OpenCode themes. |
| `just theme [name]` | Switches every themed app to a folder in `themes/`, or reapplies the current theme. |
| `just aerospace-restart` | Restarts AeroSpace when its server is older than its CLI. |
| `just restow` | Links new files and removes stale links. |
| `just unstow` | Removes every link. |
| `just bun-globals` | Installs the npm-only tools at pinned versions. |
| `just operator` | Installs the pinned Operator release, links its skills, and installs its OpenCode and Herdr plugins. |
| `just opencode-plugin` | Writes the OpenCode plugin file that loads the installed Operator. |
| `just agents` | Writes the global agent instructions from the pinned Operator release. |
| `just opencode-themes` | Writes the OpenCode themes from the installed release. |
| `just neovim` | Installs the pinned shared Neovim configuration without Nix. |
| `just herdr-plugins` | Installs the pinned herdr-nvim and herdr-gitview extensions. |
| `just check-neovim` | Checks the real Neovim installation in an isolated home. |
| `just claude-mcp` | Adds missing user-wide Datadog, PostHog, and browse MCP servers to Claude Code. |
| `just spotify` | Applies Comfy with the active theme's color scheme. Run it again after each Spotify update. |
| `just spotify-theme` | Vendors Comfy at `comfy_revision`. |
| `just wallpaper <file>` | Sets the desktop picture to a file in `wallpapers/`, or to a path. |
| `just theme-wallpaper` | Recolors `theme_wallpaper` with the active theme's palette and sets it. |
| `just check` | Runs the repo checks. CI runs this same recipe. |

`brew bundle cleanup` runs by hand, not on every install.

## Update

```sh
git pull
just upgrade
just restow
just setup
```

A cask upgrade replaces AeroSpace.app, but the old server keeps running.
That server stops tiling windows from apps that start later, so `just upgrade` restarts AeroSpace when `aerospace --version` shows different client and server versions.

After an OpenCode upgrade, quit every OpenCode process and start OpenCode in a new terminal.
A process that is still running keeps the old config.

## Manual steps

- Turn on the caps lock rule in Karabiner-Elements > Complex Modifications.
- Set the pointer size to 1.5 in System Settings > Accessibility > Pointer Control. `com.apple.universalaccess` is SIP-protected, so a script cannot write it.
- Keep secrets in `~/.config/zsh/secrets.zsh`. It is not in git.
- Add the [browse extension](https://chromewebstore.google.com/detail/mfnicocicmmlkpjnaffgihfjhdgjkdjg) to Chrome, then run `browse pair` and enter the code in the extension's options. `browse status` shows what is missing.
