# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

This is a personalized Neovim configuration written primarily in Lua. It uses **lazy.nvim** as the plugin manager and follows a modular structure for maintainability.

## Conventions

### Commit Messages

This repository uses **[Conventional Commits](https://www.conventionalcommits.org/)** for every commit.

Format: `<type>(<scope>)<!>: <subject>`, optionally followed by a body and footers.

Common types in this repo:

| Type | Use for |
|------|---------|
| `feat` | New user-facing functionality (new keymap, new plugin, new command) |
| `fix` | Bug fix in config behaviour |
| `refactor` | Restructuring without behaviour change |
| `perf` | Performance improvement |
| `chore` | Tooling, build, lockfile, Makefile, CI |
| `docs` | README, AGENTS.md, prompts, comments, help notes |
| `style` | Formatting only |
| `test` | Tests |

Common scopes: `lazy`, `lsp`, `cmp`, `telescope`, `treesitter`, `keymap`, `theme`, `dap`, `ai` (CodeCompanion), `prompts`, or a per-plugin name (`gitsigns`, `neo-tree`, …) when a change is single-plugin.

Breaking changes get either a `!` after the type/scope (e.g. `feat(lsp)!: …`) or a `BREAKING CHANGE:` footer in the body.

Always use `git commit -e -m "<draft subject>" -m "<draft body>"` so the message opens in an editor tab for the user to review and edit before saving.
This applies whether you author the message yourself or are committing on the user's behalf.

### Markdown Formatting

Write Markdown with **semantic newlines only** — never insert a line break just because a line is "too long".
Soft-wrapping is the UI's job (Neovim's `wrap`, `linebreak`, the viewer's word-wrap).
Hard line breaks in source carry meaning and reviewers read them as such; mid-paragraph wraps create noisy diffs whenever a sentence is edited.

Put a newline:

- After every heading.
- Between paragraphs.
- Around tables, code blocks, and block quotes.
- Between list items (one item per line).
- Optionally between sentences within a paragraph if they express distinct thoughts (semantic break, not formatting).

Do **not** insert a newline:

- Inside a single sentence to fit a column budget.
- Inside a list item to wrap its body.
- Inside a table cell.

This rule covers all `.md` files in this repo, including `AGENTS.md`, `README*`, `.prompts/*.md`, and any working notes.

## Project Structure

```
.
├── init.lua                 # Entry point - bootstraps lazy.nvim and loads modules
├── lua/
│   ├── config.lua           # Global Neovim options and settings
│   ├── keymap.lua           # Key mappings
│   ├── lsp.lua              # LSP configuration
│   ├── autocmd.lua          # Autocommands
│   ├── chat_cwd.lua         # Per-chat working directories for CodeCompanion chat windows
│   ├── chat_attention.lua   # Which CodeCompanion chats need the user, for the statusline's `chats` segment and its jump
│   ├── desktop_notify.lua   # Attention notifications: to the focused Neovim, else the Arca Client `notify-send` bridge
│   ├── functions.lua        # Custom utility functions
│   ├── utils.lua            # Helper utilities
│   ├── project.lua          # `.project.lua` loader (project-local config, bounded root search)
│   ├── project/
│   │   ├── chat.lua         # Attaches project servers to each CodeCompanion chat
│   │   ├── databricks.lua   # Shared config for the Databricks Scala repos and worktrees
│   │   └── mcp.lua          # Project-scoped MCP servers (dynamic fff registration)
│   ├── theme.lua            # Theme/colorscheme settings
│   ├── neovide.lua          # Neovide GUI-specific settings
│   └── plugins/             # Plugin specifications (lazy.nvim format)
│       ├── ai.lua           # AI/CodeCompanion configuration
│       ├── mcphub.lua       # MCPHub client (single hub on a pinned port)
│       ├── lsp.lua          # LSP-related plugins
│       ├── telescope.lua    # Fuzzy finder
│       ├── treesitter.lua   # Syntax highlighting
│       └── ...              # Other plugin configs
├── ftdetect/                # Filetype detection
├── ftplugin/                # Filetype-specific settings
├── after/ftplugin/          # After-load filetype settings
├── syntax/                  # Custom syntax definitions
├── indent/                  # Custom indentation rules
```

## Key Conventions

### Plugin Configuration
- Plugins are defined in `lua/plugins/*.lua` using lazy.nvim spec format
- Each plugin file returns a table (or list of tables) with plugin specs
- Use `lazy = true` for plugins that should be lazy-loaded

### Reading Plugin Documentation
When working on plugin configurations, **always read the plugin's help documentation** to understand available options, commands, and APIs:

```lua
-- Read help for a plugin (e.g., codecompanion)
vim.cmd('help codecompanion')
local buf = vim.api.nvim_get_current_buf()
local cursor = vim.api.nvim_win_get_cursor(0)[1]
local lines = vim.api.nvim_buf_get_lines(buf, cursor - 3, cursor + 40, false)
vim.cmd('helpclose')
print(table.concat(lines, '\n'))
```

Common plugin help topics:
- `:help lazy.nvim` - Plugin manager
- `:help codecompanion` - AI assistant
- `:help telescope` - Fuzzy finder
- `:help nvim-treesitter` - Syntax highlighting
- `:help nvim-lspconfig` - LSP configuration
- `:help which-key` - Key mapping display

Use `:help <plugin>-configuration` or `:help <plugin>-setup` for setup options.

### Inspecting Plugin Runtime State

When verifying that a plugin's `setup(opts)` took effect — particularly after adopting new options — be aware of a common pattern that traps naive inspection.

Many plugins structure their setup like this:

```lua
-- plugin/config.lua
local M = { config = { <defaults> } }
return M

-- plugin/setup.lua  (or plugin/init.lua)
local M = {}
M.config = require('plugin.config').config            -- reference to the defaults
M.setup = function(opts)
    M.config = vim.tbl_deep_extend('force', M.config, opts or {})  -- NEW table
end
return M
```

`vim.tbl_deep_extend` returns a **new** table and reassigns `M.config` in the setup module.
The defaults module's `config` reference is now stale — it still points to the un-mutated original.
If you inspect `require('plugin.config').config` you will see only the un-modified defaults and may falsely conclude that `setup(opts)` did nothing.

Diagnostic recipe when an adopted option appears not to have taken effect:

1. List the keys of the candidate config module: `vim.tbl_keys(require('plugin.config'))`.
   If you only see `{'config'}` and the nested table matches the documented defaults exactly, you're looking at the wrong module.
2. Try the setup module instead: `require('plugin.setup').config` or `require('plugin').config` (entry point varies).
3. Last resort: grep the plugin source for `M.config = vim.tbl_deep_extend` — wherever it lives, *that* `M` is the module to require.

Hit during the lazy-upgrade campaign while verifying the dap-view adoption commit (`db9c2cc`): `require('dap-view.config').config` showed only defaults; the live config was in `require('dap-view.setup').config`.
The adoption *had* taken effect; the inspection was looking at the wrong table.

### CodeCompanion
- Configuration file: `lua/plugins/ai.lua`
- In-editor help: `:help codecompanion`
- Online documentation: https://codecompanion.olimorris.dev/

#### The Databricks AI Gateway adapter is not in this repo

It lives in the **private** `cc-db-aigateway.nvim`, wired in as a dependency of the codecompanion spec with `dev = true` and gated on that working copy existing, so this configuration starts clean on a machine without access to it.
The plugin carries the internal workspace host, the serving-endpoint names, the probed per-model capability matrix and the credential layout — none of which belong in a public repository — and it registers the adapter itself from its `db_aigateway` CodeCompanion extension.

What stays here is **policy**, not adapter internals:

- The options the plugin reads, in the `db_opts` table: which adapter to register, under which display name, with which default model and preferred effort.
- `get_default_adapter()`, the default-adapter ladder. It asks the plugin *whether* a credential resolves (`db.candidates()`) and decides *which* adapter wins, falling back to `copilot`. With the plugin absent the candidate list is empty and copilot is chosen, so nothing here needs to know what a credential looks like.

Two consequences worth knowing before editing that seam:

- **`db.setup(db_opts)` must run before the ladder.** `get_default_adapter()` is evaluated while the argument to `cc.setup()` is still being built, hence before CodeCompanion loads extensions — so without that explicit call the ladder would read the plugin's pristine defaults and could name an adapter the extension never registers.
- **Adapter behaviour is debugged in the plugin, not here.** If a model 400s, the capability matrix (thinking shape, accepted `output_config.effort` values, prompt-cache support, output ceiling) is in that repository's README and `config.models.capabilities`. None of it is discoverable from the API, and every mismatch is a hard 400 rather than an ignored field.

### Statusline

seamline.nvim draws the statusline.
galaxyline, the line it replaced, stays in `lua/plugins/galaxyline.lua` for reference until the migration is complete, with `cond = false`: `cond`, not `enabled`, so `:Lazy clean` keeps its checkout and that of lsp-status, its source of LSP progress.
lsp-status must not load beside seamline, because it replaces the `$/progress` handler that `vim.lsp.status()` and seamline's `lsp` segment rely on.

- `lua/plugins/seamline.lua` holds the plugin spec and the line it draws; `tests/test_statusline.lua` loads that spec and calls its `config()` in a child.
  Lazy imports the file before seamline is on the runtime path, so everything requiring seamline or the theme runs inside `config`.
- Code outside the statusline refreshes a segment with `require'seamline'.invalidate(name)`, wrapped in `pcall` since it raises before seamline is set up.
  The search count shows only while `vim.g.statusline_search_active` is true, which a `/` or `?` prompt sets and `zen()` clears.
- The `factory` segment shows the Factory's `require'factory.ui'.summary()` only once lazy has loaded the factory, read from `package.loaded`, since requiring it from the statusline would load it, and start its follower, in every editor.
  Lazy loads it at `VeryLazy` on an Arca (`~/.arca` exists), elsewhere only on `:Factory`.
  It refreshes on the factory's `User FactoryChanged`, and on a timer for what a runner changes, which tells no editor: every 100 ms while a task runs, for the spinner, else every 5 s.
- The `chats` segment draws `require'chat_attention'.state()`, which the codecompanion spec sets up and which fires `User ChatAttentionChanged` on every change.
  A chat is *blocked* while a CodeCompanion approval or question, an MCPHub approval (also while it waits for focus, before its float opens) or an edit review waits on the user, and *finished* once a turn ended that the user has not seen: not while its window was current with Neovim focused, and not since. The chat in the current window is never counted as either.
  A click jumps to the chat blocked longest, else the one finished longest ago: to its window in this tab, else in another tab, else into this tab's chat window, handed over as `]C` does.
  The tracker depends on events of our forks: `chat_bufnr` on MCPHub's `MCPHubApprovalWindow*`, MCPHub's `MCPHubReviewStarted` / `…Finished`, and CodeCompanion's `ChatTurnEnded`. `ChatDone` alone would miss a turn ended by a rejected tool or by a stop while tools run.

### Lua Style
- Maximum line width: 120 columns
- Use `require'module'` syntax (single quotes, no parentheses for simple requires)
- Prefer `vim.api.*` methods over legacy Vimscript where possible
- Use `which-key` plugin (`wk.add{}`) for key mappings, fall back to `vim.keymap.set()` when unavailable
- Check plugin availability with `pcall`: `local has_wk, wk = pcall(require, 'which-key')`
- Configuration modules expose a `.setup()` function

### Key Mapping Conventions
- Leader key: `<space>`
- `<space>f*` - File/find operations (Telescope)
- `<space><space>` - Window picker
- `<space>fb` - Buffer picker

## Common Commands

### Installation
```bash
make install    # Copies configuration files to ~/.config/nvim
```

The Makefile detects the OS (Linux/macOS) and runs the appropriate install target:
- Removes any existing `~/.config/nvim` directory
- Copies `init.lua`, `lua/`, `after/`, `ftdetect/`, `ftplugin/`, `indent/`, `syntax/`, `assets/`, and `prompts/` to `~/.config/nvim/`
- Installs the `nvimdiff` wrapper script to `~/.local/bin/`

### Development

> **⚠️ CRITICAL: Always edit files in this repository (the CWD), NOT in `~/.config/nvim/`.**
>
> The `~/.config/nvim/` directory is the **deployment target** — it is overwritten entirely by `make install`. Any edits made directly in `~/.config/nvim/` will be **lost** on the next install.
>
> The correct workflow is:
> 1. Edit files in this repo (e.g. `lua/plugins/ai.lua`)
> 2. Run `make install` to deploy to `~/.config/nvim/`
> 3. Restart Neovim (or `:source %` for simple changes)
>
> When using tools that accept file paths, always use **relative paths** (e.g. `lua/plugins/ai.lua`) to ensure edits land in the repo, not the deployed copy.

- Use `:Lazy` to manage plugins
- Use `:checkhealth` to diagnose issues

### Testing

```bash
make test                                      # every tests/test_*.lua, headless
make test_file FILE=tests/test_project_mcp.lua # one file
```

Tests use [mini.test](https://github.com/echasnovski/mini.nvim), which the Makefile clones into the ignored `deps/` on first run; plenary and the mcphub fork come from lazy's directory, so the fork is tested as its working copy.
`tests/minimal_init.lua` prepends the repository to `runtimepath` because `-u` keeps `~/.config/nvim` first, so without it `require` would load the *deployed* copy instead of the working tree under test — which is also why the suite runs before `make install`.

`tests/helpers.lua` provides `H.fake_hub()`: temp global and overlay config files driven through mcphub's real `ConfigManager`, plus a hub stub that records every start and stop in `hub.calls`.
Logic that needs testing therefore lives in `lua/project/*` modules rather than inside plugin specs.

Where a real hub is the point, test against an isolated one, never the shared hub other sessions are working on.
Three environment variables give a probe Neovim a hub that neither reads nor writes the real files:

```bash
export MCPHUB_PORT=27399 MCPHUB_CONFIG=/tmp/mcp-probe/servers.json \
       MCPHUB_PROJECT_OVERLAY=/tmp/mcp-probe/project-servers.json
setsid nohup nvim -i NONE --headless --listen localhost:42221 </dev/null >/tmp/mcp-probe/nvim.log 2>&1 &
nvim --server localhost:42221 --remote-expr "luaeval('require\"project.mcp\".status()')"
```

The probe loads the deployed configuration, so `make install` first.
The probe hub still writes the shared `~/.local/state/mcp-hub/logs/mcp-hub.log`, truncating its history.

## MCP Servers (MCPHub)

MCP servers live in `servers.json` at the repo root — this is the **global MCPHub config**, not an LSP file.
`make install` deploys it to `~/.config/mcphub/servers.json`; never edit the deployed copy, because MCPHub UI toggles written there are lost on the next install.
The UI writes there all the same, so before installing run `cmp servers.json ~/.config/mcphub/servers.json` and sync a divergent deployed copy back into this file first: the install overwrites it without a backup.
Project-scoped servers live in a separate overlay file that `make install` never touches (see **Project-Local Configuration**).

The file must be **strict JSON**: mcphub.nvim parses it with `vim.json.decode`, so despite mcp-hub's own JSON5 support, comments and trailing commas break the entire config.
Document non-obvious entries here rather than inline.

mcp-hub honours these per-server keys: `command`, `args`, `env`, `cwd`, `disabled`, `url`, `headers`, `dev`, `name`.
String values expand `${VAR}` / `${env:VAR}`, `${cmd: …}`, `${workspaceFolder}` and `${userHome}`, but `disabled` is compared with a strict `=== true` and therefore cannot be driven by a placeholder.
mcphub.nvim adds two client-side keys: `autoApprove` (tools that skip confirmation) and `custom_instructions.text`, which is injected into the model's context as that server's tool-group system prompt — use it to explain what a server is for when several similar servers coexist.

### Approval windows and edit reviews

MCPHub's approval float takes focus and answers to single keys (`y`, `n`, `a`, `s`, …), so one that opens while the user types takes the next keystrokes as its answer.
Our MCPHub fork therefore holds it back, like the `apply_edit` and `edit_file` reviews, behind the focus gate configured by the shared `defer` table in `lua/plugins/mcphub.lua`: it opens only once the chat that made the call is the current window, in Normal mode, and no key has been typed for `settle_ms` (`restart_on_input`).
Meanwhile a row under the tool in the chat says why it waits, and stopping the turn or closing the chat gives the call up.
Once open, the float ignores keys until none has been typed into it for `approval.arm_ms` (500 ms).
CodeCompanion's own approvals need neither, since they are buffer-local `g1`–`g4` maps in the chat.

### Image vision (`view_image`)

`view_image` is a native tool of the `neovim` server, from our MCPHub fork, that shows the model an image file; it is off by default and enabled here by `builtin_tools.view_image` in `lua/plugins/mcphub.lua`, read when the hub starts.
It sits in the `neovim` server's `autoApprove`, which covers only paths inside the chat's working directory: anything outside always prompts, whatever the approval settings, and the prompt can approve that directory for the rest of the chat (`f`).
Images over 2576 px on the long edge or 5,000,000 bytes of base64 are downscaled on the client with `sips` (ImageMagick elsewhere); those caps are hard-coded in `lua/mcphub/native/neovim/files/view_image/init.lua`, because they are the provider's, not a preference.
With the gateway adapter the image travels nested in its `tool_result`, through the `FORK(vision)` changes in our CodeCompanion fork (`opts.tool_result_images` on `anthropic`); adapters without that option get it as a separate user message.
The design and its evidence are in `notes/vision-tool-design.md`.

### Mermaid diagrams (`render_mermaid`)

`render_mermaid` is another native tool of the `neovim` server from our MCPHub fork, enabled here by `builtin_tools.mermaid` and sitting in `autoApprove`, since it reads and changes nothing.
It draws a Mermaid diagram into the calling chat as virtual lines below its one-line result, which CodeCompanion does not fold; the model gets only that line.
Rendering is our fork `ImmanuelHaffner/beautiful-mermaid` (branch `dev`, upstream `lukilabs/beautiful-mermaid`), run by `node` in one process per call.
It is a build-only dependency of the mcphub spec: lazy clones it and runs `npm ci && npm run build`, which needs only `npm`, and `builtin_tools.mermaid.module` points at the resulting `dist/index.js` only once it exists, so a failed build falls back to a global `npm install -g beautiful-mermaid`; with neither, the tool is not registered and MCPHub warns once.
The fork's `package-lock.json` omits resolved URLs (`--omit-lockfile-registry-resolved`), so `npm ci` works behind the Databricks npm proxy and the public registry alike.
Work on the renderer happens in topic branches merged into `dev`, each meant as an upstream PR; developing there needs `bun`, which runs its tests, and a rebuild takes effect on the next hub start.
The library takes no width, so every spacing variant, and for a flowchart a redraw across its axis (`LR`/`RL` top-down, `TD`/`TB`/`BT` left-to-right), is rendered up front, and a resize of the chat window just re-picks the first that fits, for the latest `rerender_last` (3) diagrams of that chat.
The tool's defaults turn on the fork's opt-in rendering options: `markers` (source, merge and border-arrowhead glyphs) and `layers` (`elkLayers`: flowchart nodes on ELK's layers, with a lane for each edge spanning several), which costs about 5 ms per variant for the ELK layout.
The drawing reaches the chat through the fork's `chat_output` tool field, which the CodeCompanion extension's `success` handler calls with the row of the result line.

### Databricks servers

The `databricks_*` entries mirror the servers Databricks' own tooling configures in `~/.claude.json`, renamed as `databricks_` plus the upstream name with hyphens turned into underscores (`databricks-v2` → `databricks_client_v2` is the sole irregular).
Their `autoApprove` lists are maintained by toggling tools in the MCPHub UI and syncing the deployed copy back into this file.

Every `dbexec` entry sets `env.DBEXEC_NO_CERT_REFRESH = "1"`, the repo-wide convention for background `dbexec` callers.
Without it, a missing or expired prod cert makes `dbexec` shell out to `dbcert`, which opens a browser tab for SSO — unattended for a background MCP server, and multiplied by every server the hub restarts.
With it set, `dbexec` reads the cached cert and otherwise fails with an error naming `dbcert`, which you then run yourself.

The two HTTP servers (`databricks_security_genie`, `databricks_sqrc`) translate Claude's `headersHelper` into a header placeholder: `"Authorization": "Bearer ${cmd: databricks auth token --host <workspace> -o text}"`.
mcp-hub resolves placeholders per header value at connect time, so the token is fetched on every connection and an expired one needs a server restart rather than refreshing itself.

### Workspace hubs (retired)

Workspace hubs are **off** — `workspace = { enabled = false }` in `lua/plugins/mcphub.lua`.
There is exactly one `mcp-hub` process, shared by every Neovim instance, on the pinned port `27373` — `27374` for SSH and client-server sessions, and `$MCPHUB_PORT` when set; project-scoped servers come from `.project.lua` instead (see **Project-Local Configuration** below).

Why they were abandoned: a workspace hub merges the project config over the global one and therefore **re-spawns every enabled global server**, so each enrolled project carried its own duplicate `fff_universe` and `fff_runtime`.
Three universe indexes at ~3.2 GiB apiece were once live simultaneously — with `Pss` equal to `Rss`, so nothing was shared — on top of ~2.6 GiB per hub for the duplicated Databricks fleet.

Two hard-won details, kept in case markers ever return:

- The merge is a **wholesale replace per server key, not a deep merge**: mcp-hub loads each `--config` in order and assigns `mcpServers[name] = { ...projectEntry }`, so a project entry inherits nothing from the global entry of the same name.
- Validation runs over *every* server, disabled ones included, and throws `Server '<name>' must include either …` when neither `command` nor `url` is present, so a bare `{"disabled": true}` stub breaks the entire hub config. The working opt-out stub is `{"command": "true", "disabled": true}`: it passes validation, logs `Skipping disabled MCP server`, never spawns anything, and adds no tools (only `connected && !disabled` servers are registered).

Retired along with them: the `workspace.look_for` pin.
MCPHub's default `look_for` also accepts `.vscode/mcp.json` and `.cursor/mcp.json` and searches upward without ever stopping at `$HOME`, so with Databricks tooling maintaining `~/.cursor/mcp.json`, every unmarked directory under `$HOME` used to resolve to a `$HOME`-rooted hub that merged Cursor's ~17 duplicate Databricks servers over ours.
With workspaces disabled the question no longer arises.

### fff servers

fff comes in two flavours, and the invariant between them is **one fff index per repository**.

**Static and global.**
`servers.json` defines `fff_universe` and `fff_runtime`, pinned to the read-only checkouts `~/universe` and `~/runtime` so their source is searchable from any cwd.
Both wrap `fff-mcp` in a `sh -c` guard that checks the checkout exists and otherwise exits with an explanatory message, so a machine without those repos shows one failed server instead of a broken config.
Use bare `$HOME` (not `${HOME}`) in such guards so mcp-hub's placeholder pass leaves them alone.

**Project-scoped.**
One `fff-mcp` per project root, registered at runtime by `require'project.mcp'.fff{ root = ctx.root }` from that project's `.project.lua`, and shared by every Neovim instance on the hub.
Its key names the last two path components, lower-cased — `fff_universe_quercus`, `fff_runtime_quercus`, `fff_dotfiles_neovimrc` — so a tool name says which tree it searches; `mcp.fff{ name = … }` overrides it.
Each chat gets only the project server of the directory it was opened from, plus those of its *companions* that are already running (see **Project-Local Configuration**), so a chat opened from `~/Documents` carries no project index at all; `@{<key>}` still adds any server by hand.
Never give `~/universe` or `~/runtime` a project-scoped server: the static pair already covers them, and a second server would index the same tree twice.
The `/fffenroll` prompt (`prompts/fff-enroll.md`) automates enrolling a project.

The flags, which are easy to misread:

- `--no-warmup` skips only the *eager mmap warmup*. That warmup, run concurrently by several instances, is what once drove fff to a measured **178 GiB resident** on this machine.
- `--content-indexing` keeps the bigram content index that makes `grep` fast, which `--no-warmup` would otherwise drop. The two are a pair, not alternatives.
- `--no-update-check` suppresses fff-mcp's check for a newer release *of itself*. It has nothing to do with index freshness — that is `--no-watch`.
- `--max-cached-files` (default 30 000, also `FFF_MAX_CACHED_FILES`) governs steady state. Measured with the flags above: universe reads ~3.2 GiB right after the index build and settles near ~2.2 GiB once clean pages are reclaimed, runtime ~310 MiB; peak resident during scan and build is roughly 1.5× the settled figure, so provision for the peak rather than the plateau. Lower the cap only if RAM matters more than grep latency, since files beyond the limit stay searchable through temporary mmaps released after each grep.
- `--no-watch` is passed to the static pair only. It trades a live index for ~394k inotify watches per instance on universe; those checkouts stay on `master` and change less than daily, so a spawn-time snapshot is acceptable, and refreshing a stale index means restarting the server (`fff-mcp` exposes no rescan tool).

Project servers deliberately keep the watcher, so edits are searchable immediately; inotify headroom is ample (`fs.inotify.max_user_watches` is 8388608 here).

## Project-Local Configuration (`.project.lua`)

A directory becomes a *project* by containing `.project.lua` (the legacy `.project.vim` still works).
`lua/project.lua` loads it, and `init.lua` installs the `DirChanged` handler through `require'project'.setup()`.
The file returns a table with a `load` function:

```lua
return {
    load = function(ctx)
        -- ctx = { root, cwd, cd_mode, first, changed_window }; cd_mode is 'global' | 'tabpage' | 'window'
        require'project.mcp'.fff{ root = ctx.root }
    end,
}
```

Semantics worth knowing before editing one:

- The **chunk runs once per session**, while `load` runs on **every** directory change into the project — including bare window and tab switches — so `load` must be idempotent.
- The cache is keyed on **mtime**, so editing the file re-runs the chunk. That resets any `configured`-style upvalue guard, which is why one-time work must *also* be intrinsically idempotent: per-root augroups with `clear = true`, and upserts rather than appends (a shared `Databricks` augroup with `clear = true` used to make each project wipe the previous one's autocmds, and an appended dap configuration accumulated duplicates).
- The upward search for the root is **bounded**: it never leaves the enclosing repository and never resolves an ancestor at or above `$HOME` (`M.config.boundary_markers`, `M.config.stop_at`). The starting directory itself always counts, so `~/.project.lua` applies while sitting in `~` but never governs `~/Documents/whatever`.
- Files are read through `vim.secure.read`, which prompts once per file *version*; a declined file is skipped for the rest of the session, with a `WARN` naming it, because silence there is indistinguishable from a project that has nothing to do. Recover with `:trust` in that file, then `require'project'.reload()`.
- `DirChanged` is watched for `global`, `tabpage`, `window` and `auto`, so `:lcd` and `:tcd` count too. With `:lcd`, several projects can be active at once.
- Returning a table *without* `load` is legitimate (top-level setup, nothing to do per directory change). Returning something that is not a table is the legacy form: side effects run once per session, plus a warning.
- These files are machine-local and covered by the global gitignore; never commit one — the sole exception is this repo's own `.project.lua`, tracked deliberately as the worked example, which therefore re-prompts `vim.secure.read` after every edit.

`lua/project/mcp.lua` registers project-scoped MCP servers from those hooks.

- **Where they live.** In an overlay config file of their own, `stdpath('state') .. '/mcphub/project-servers.json'` (`M.config.overlay`, or `$MCPHUB_PROJECT_OVERLAY`), which the hub reads after the global `servers.json` through the fork's `config_overlays` option. Only Neovim writes it, and `make install` never touches it. When these entries lived in the global file, every install dropped them.
- **Writes.** `mcp.fff{ root = … }` upserts the entry through mcphub's `ConfigManager`, always with `merge = false`, because a deep merge would splice the old `args` list element-wise into the new one. It compares the desired entry with the file rather than with a cache, since the entry can change or vanish behind its back.
- **Keys.** `M.server_name(root, entries, opts)` derives `fff_<parent>_<base>`, appends `_` plus six hex digits of the root's hash only when the key is taken by another root or had to be truncated, and caps keys at 40 characters so `<key>__multi_grep` stays below the providers' 64-character tool-name limit. Because the key depends on collisions and on `opts.name`, it is looked up by root (`M.name_for(root)`) rather than recomputed, and `mcp.fff` retires any other entry for the same root, which is how older `fff_<base>_<hash>` keys migrate.
- **No resurrection.** The overlay is `ephemeral`: whichever Neovim spawns a hub first disables every entry in it, so a fresh hub starts none of them. Each Neovim then re-enables what *it* asked for (`wanted`) from `on_ready` (`M.resync()`), so what runs follows where sessions are now, not where they were when the hub last ran.
- **Cap.** `M.config.max_active` (4) caps running project servers *hub-wide*: `M.observe()`, on every `servers_updated`, adopts servers other Neovims started, so they are counted and evictable. The least recently used is stopped with `disable = true`; an adopted server is never re-enabled by a session that did not ask for it.
- **Cleanup.** `M.prune()` drops entries whose root has disappeared, as worktrees routinely do, and leftovers older versions wrote into the global file.

`lua/project/chat.lua` decides which chats get which project server.
CodeCompanion's `default_tools` apply to every chat alike, so it holds only global servers: `sync_mcp_tools()` in `lua/plugins/codecompanion.lua` rewrites its `fff*` and `mcphub` entries from the hub's live state on `servers_updated` (`project.chat.global_tool_names`), which works because CodeCompanion reads `default_tools` when a chat is created.
`project.chat.attach(chat)` adds the project servers of the chat's directory — the cwd of the window it was opened from, or the originating buffer's directory when that window shows another chat — on `CodeCompanionChatCreated` and again on every `servers_updated`, so a chat opened while its project is still indexing gets the server once it connects.
Each server is attached at most once per chat, so one the user removed stays removed.

*Companions* are roots passed as `mcp.fff{ companions = { … } }`, for work that spans two repositories.
A chat from the project also gets a companion's server while it is connected, whichever Neovim started it, but nothing ever registers or starts a server on a companion's behalf, so opening one project does not pay for indexing another.

`lua/project/databricks.lua` holds the shared configuration for the Databricks Scala repositories — the canonical checkouts and every worktree under `~/worktrees/**` — so each of their `.project.lua` files is a three-line stub delegating to it.
Keeping that logic in one version-controlled module rather than copied into a dozen gitignored files means a fix costs one edit instead of a dozen, and adding a worktree costs three lines.
It pairs `~/worktrees/universe/<x>` with `~/worktrees/runtime/<x>` as companions when both exist (`M.companions_of`, families in `M.config.worktree_families`), since a change often spans both.

## LSP Setup

LSP servers are configured in `lua/lsp.lua`, which uses nvim-lspconfig with custom handlers.

## Related Projects

### nvu.nvim
We own the **nvu.nvim** library, a collection of Neovim utilities used by this configuration. It is typically located at:
```
~/.local/share/nvim/lazy/nvu.nvim/
```

The library provides:
- **CodeCompanion extensions**: `neovim_context` tool and `#neovim_context` variable (in `lua/codecompanion/_extensions/`)
- **Telescope extensions**: Adaptive pickers with path shortening (in `lua/telescope/_extensions/`)
- **Core utilities**: Editor context, buffer info, path manipulation, highlighting helpers (in `lua/nvu/`)

When making changes to CodeCompanion tools/variables or Telescope utilities, check if they belong in the nvu library rather than this repository.

## Important Notes

- This config targets **Neovim 0.11+**
- Uses `night-owl.nvim` as the primary colorscheme
- Supports project-local configuration via `.project.lua` files in project roots (see **Project-Local Configuration**)
- Terminal integration via toggleterm with numbered terminals
- Async build support via asyncrun.vim (status shown in statusline)
