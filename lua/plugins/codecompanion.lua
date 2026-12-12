return {
    {
        'ImmanuelHaffner/codecompanion.nvim',
        branch = 'dev',
        dependencies = {
            'nvim-lua/plenary.nvim',
            'nvim-treesitter/nvim-treesitter',
            'ImmanuelHaffner/mcphub.nvim',
            -- Databricks AI Gateway adapters. Lives in a private repo, so this entry
            -- names nothing but the repository itself.
            --
            -- Enabled only when that repo is already checked out locally. `enabled` is
            -- evaluated before any plugin loads, so it cannot ask the plugin what it
            -- needs; presence of the working copy is both the condition that actually
            -- matters and one this file can test without knowing anything about
            -- credentials. It also has to be tested, not assumed: `dev.fallback` is on
            -- in init.lua, so a missing directory would send lazy off to clone a
            -- repository this machine may have no access to, at every startup.
            {
                'ImmanuelHaffner/cc-db-aigateway.nvim',
                url = 'git@ImmanuelHaffner:ImmanuelHaffner/cc-db-aigateway.nvim.git',
                dev = true,
                enabled = function()
                    -- Mirrors `dev.path` from init.lua, which is lazy's own root.
                    return vim.uv.fs_stat(vim.fn.stdpath('data') .. '/lazy/cc-db-aigateway.nvim') ~= nil
                end,
            },
            'folke/which-key.nvim',
        },
        config = function()
            -- The Databricks AI Gateway adapter and everything it needs -- the workspace
            -- host, the token file layout, the model catalogue and the per-model
            -- capability matrix -- live in the private cc-db-aigateway.nvim. It
            -- registers the adapter itself, from the `db_aigateway` extension
            -- configured below, so this public repo names nothing but the extension
            -- key and the adapter's display name.
            --
            -- Only the availability probe is still needed here, for the default-adapter
            -- ladder, and it is guarded so this config keeps loading on a machine that
            -- cannot see that plugin: the ladder then simply falls through to copilot.
            local ok_db, db = pcall(require, 'cc_db_aigateway')

            -- Every option the plugin reads.  It ships fallbacks only and decides no
            -- policy of its own, so the values live here; the extension configured
            -- below is what registers the adapter from them.
            --
            -- Applied to the plugin *now*, before the default-adapter ladder runs.
            -- The extension applies the same table again during `cc.setup()`, but that
            -- is too late for the ladder: `get_default_adapter()` is evaluated while the
            -- argument to `cc.setup()` is still being built, so without this call the
            -- ladder would consult the plugin's pristine defaults and could name an
            -- adapter the extension never registers.  `setup()` merges from pristine
            -- defaults, so applying the same options twice is indistinguishable from
            -- applying them once.
            local db_opts = {
                adapters = {
                    gateway = {
                        enabled = true,
                        name = 'Databricks AI Gateway (Anthropic)',
                        model = 'databricks-claude-opus-5-5',
                        -- Offer CodeCompanion's own `memory` tool instead of Anthropic's
                        -- predefined one. Both run the same client-side code; only the
                        -- schema differs, and only CodeCompanion's can carry `cwd`.
                        available_tools = { memory = { enabled = false } },
                    },
                },
                models = {
                    -- Requested where the model accepts it; the plugin degrades it
                    -- to the highest level each model actually allows.  It is also a
                    -- ceiling: the plugin's per-model recommendations can lower it
                    -- (Opus 5.5 and Haiku 5.5 start at `medium`) but never raise a
                    -- model above it.
                    preferred_effort = 'high',
                    anthropic = {
                        -- Per-model entries here bypass both the recommendation and
                        -- the ceiling above.  Opus 5.5 is the default model, and the
                        -- recommended `medium` would otherwise lower it from `high`.
                        preferred_effort = { ['databricks-claude-opus-5-5'] = 'high' },
                    },
                },

                token = {
                    refresh = true,
                },
            }
            if ok_db then
                db.setup(db_opts)
            end

            -- Check if Docker service is running (Linux with systemd only)
            local function check_docker_service()
                -- Only check on Linux with systemd
                if vim.fn.has('linux') == 0 or vim.fn.executable('systemctl') == 0 then
                    return
                end

                local result = vim.fn.system('systemctl status docker.service')
                if not string.match(result, 'Active: active %(running%)') then
                    vim.notify(
                        'Warning: Docker service is not running! CodeCompanion features may not work properly.',
                        vim.log.levels.WARN,
                        { title = 'CodeCompanion Check' }
                    )
                end
            end

            -- Run the check when Neovim starts
            check_docker_service()

            --- Returns the default adapter based on available credentials/configuration.
            --- Adapters are checked in priority order; first available one wins.
            ---
            --- The candidates come from cc-db-aigateway, which reports *whether* each of
            --- its adapters has a usable credential; this config decides *which* one wins
            --- and owns the final fallback.  With the plugin absent -- a machine without
            --- access to that private repo -- the list is empty and copilot is chosen.
            --- @return string adapter_name The name of the adapter to use.
            local function get_default_adapter()
                local adapters = ok_db and db.candidates() or {}

                -- Check each adapter in priority order.
                for _, adapter in ipairs(adapters) do
                    if adapter.is_available() then
                        return adapter.name
                    end
                end

                -- Fallback adapter (always available via GitHub auth).
                return 'copilot'
            end

            -- Load Neovim-specific additions from file
            local plugin_root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h:h')
            local additions_path = plugin_root .. '/assets/code-companion-neovim-additions.md'
            local neovim_additions = ''
            if vim.fn.filereadable(additions_path) == 1 then
                neovim_additions = table.concat(vim.fn.readfile(additions_path), '\n')
            end

            local claude = require'claude_plugins'
            local claude_plugins = claude.plugins()

            local function n(lhs) return { modes = { n = lhs } } end

            local cc = require'codecompanion'
            cc.setup{
                adapters = {
                    http = {
                        copilot = function()
                            return require'codecompanion.adapters'.extend('copilot', {
                                schema = {
                                    model = {
                                        default = 'claude-sonnet-4',
                                    },
                                },
                            })
                        end,
                        -- The `Databricks AI Gateway (Anthropic)` adapter is deliberately
                        -- absent here: cc-db-aigateway.nvim registers it from its
                        -- `db_aigateway` extension, configured under `extensions` below,
                        -- which owns every option the adapter takes. The adapter carries
                        -- the internal workspace host, the serving-endpoint names, the
                        -- probed output ceilings and the credential layout, none of which
                        -- belong in a public configuration.
                    }
                },
                interactions = {
                    chat = {
                        adapter = get_default_adapter(),
                        -- The defaults sit on `g*`, `{`/`}`, `q`, `?` and `gR`, all of which shadow native
                        -- commands; move every chat action under the local leader instead. A table holding
                        -- only `modes` deep-merges into the default, keeping its callback and description.
                        keymaps = {
                            -- Truncating the whole chat is destructive and never wanted.
                            clear = false,
                            options = n'<LocalLeader>?',
                            stop = n'<LocalLeader>q',
                            regenerate = n'<LocalLeader>r',
                            rules = n'<LocalLeader>R',
                            _btw = n'<LocalLeader>b',
                            change_adapter = n'<LocalLeader>a',
                            change_effort = n'<LocalLeader>e',
                            system_prompt = n'<LocalLeader>s',
                            debug = n'<LocalLeader>d',
                            codeblock = n'<LocalLeader>c',
                            yank_code = n'<LocalLeader>y',
                            fold_code = n'<LocalLeader>z',
                            goto_file_under_cursor = n'<LocalLeader>o',
                            copilot_stats = n'<LocalLeader>S',
                            sync_all = n'<LocalLeader>wa',
                            sync_diff = n'<LocalLeader>wd',
                            yolo_mode = n'<LocalLeader>ty',
                            clear_approvals = n'<LocalLeader>tx',
                            next_chat = n']C',
                            previous_chat = n'[C',
                            close = {
                                modes = {
                                    n = '<C-c>',
                                    i = '<C-c>',
                                },
                                index = 4,
                                callback = function(chat)
                                    local choice = vim.fn.confirm('Close this chat?', '&Yes\n&No', 2, 'Question')
                                    if choice ~= 1 then return end
                                    -- Signal to BufUnload guard that this is a legitimate close
                                    vim.b[chat.bufnr]._cc_closing = true
                                    chat:close()
                                    local chats = require('codecompanion').buf_get_chat()
                                    if vim.tbl_count(chats) == 0 then return end
                                    local window_opts = chat.ui.window_opts or { default = true }
                                    chats[1].chat.ui:open({ window_opts = window_opts })
                                end,
                                description = '[Chat] Close (with confirmation)',
                            },
                        },
                        slash_commands = {
                            -- A fork continues the same conversation, and that history already
                            -- carries the prompts of the tools and rules the source chat was
                            -- granted, so inherit its context rather than loading the defaults.
                            ['fork'] = {
                                opts = {
                                    context = 'inherit',  -- inherit|default
                                },
                            },
                        },
                        tools = {
                            -- The `memory` tool needs no approval.
                            ['memory'] = {
                                opts = {
                                    require_approval_before = false,
                                },
                            },
                            -- neovim_context tool is registered via the nvu.editor_context extension
                            opts = {
                                auto_submit_errors = true, -- Send any errors to the LLM automatically?
                                auto_submit_success = true, -- Send any successful output to the LLM automatically?
                                -- Replace CodeCompanion's built-in tools system prompt. The stock
                                -- one (config.lua) instructs the model to edit via an
                                -- `insert_edit_into_file` tool that does not exist in this setup
                                -- (we edit through the `neovim__*` MCP tools) and to otherwise
                                -- "print out a code block" — both of which conflict with our real
                                -- editing contract and were a source of tool-naming confusion.
                                -- This version keeps the useful agentic guidance (gather context,
                                -- prefer parallel calls, don't narrate tool names) and adds an
                                -- explicit "only call tools that exist" rule.
                                system_prompt = {
                                    enabled = true,
                                    replace_main_system_prompt = false,
                                    ---@param _ { ctx: CodeCompanion.SystemPrompt.Context, tools: string[] }
                                    ---@return string
                                    prompt = function(_)
                                        return [[<toolUseInstructions>
You have a set of tools for retrieving context and performing actions. Use them to answer the user's question or complete the task.
Only ever call a tool that actually appears in your available tool list. Never invent a tool name, and never write out a JSON code block of tool inputs instead of issuing a real tool call.
Gather context before acting: don't assume the state of the code or the workspace — read the relevant files first. You don't need to re-read a file that is already provided in context.
Call tools repeatedly, and in parallel when the calls are independent, until you have done everything you can to complete the request. Don't give up unless the task genuinely can't be done with the tools you have.
When a tool takes a file path, use the exact path the user or a previous tool gave you.
Follow each tool's JSON schema exactly and include all required properties.
Don't announce tool names to the user (say "I'll edit the file", not "I'll use the X tool"), and don't repeat yourself after a tool call — pick up where you left off.
</toolUseInstructions>]]
                                    end,
                                },
                                default_tools = {
                                    'memory',
                                    'kgmemory',
                                    'neovim',  -- all tools from the Neovim MCP server
                                    -- The `fff*` and `mcphub` entries are deliberately NOT listed here.
                                    -- `sync_mcp_tools()` below writes the global ones into this very table
                                    -- from the hub's live state: the static `fff_universe` / `fff_runtime`
                                    -- and `mcphub`'s native server, each only while it is connected.
                                    -- Project-scoped fff servers never go here, since that would hand
                                    -- every chat every project's index; `lua/project/chat.lua` attaches
                                    -- them to each chat from the directory it was opened in.
                                },
                            },
                            groups = {
                                ['dev'] = {
                                    description = "Default developer setup",
                                    tools = {
                                        'read_file',
                                        'file_search',
                                        'grep_search',
                                        'neovim_context',  -- custom tool for editor state
                                        'neovim',  -- all tools from the Neovim MCP server
                                    },
                                    opts = {
                                        collapse_tools = false, -- When true, show as a single group reference instead of individual tools
                                    },
                                },
                            },
                        },
                        opts = {
                            ---Replace CodeCompanion's built-in (Copilot-derived) system prompt
                            ---entirely with a lean, harness-specific one.
                            ---
                            ---Why replace rather than extend: the stock prompt carries generic
                            ---assistant filler that Opus 4.8 auto-calibrates around anyway, plus a
                            ---code-EDIT convention (```` {path} … `...existing code...` blocks) that
                            ---directly conflicts with our MCP `neovim__*` edit flow. Combined with
                            ---the tools prompt's reference to a non-existent `insert_edit_into_file`
                            ---tool, that produced three competing edit instructions — a literal
                            ---source of tool-naming confusion. We drop all of it and keep only what
                            ---the model genuinely can't infer: this chat buffer's Markdown rendering
                            ---constraints, and the dynamic environment context. The real editing
                            ---contract (`neovim__*` tools) lives in `neovim_additions`, appended last.
                            ---@param ctx CodeCompanion.SystemPrompt.Context language, cwd, date, nvim_version, os, project_root
                            ---@return string
                            system_prompt = function(ctx)
                                local base_prompt = table.concat({
                                    'You are an AI programming assistant working inside the Neovim text editor.',
                                    '',
                                    'Your responses render in a Markdown buffer with live Markdown rendering, so:',
                                    '- Do not use H1 or H2 headers.',
                                    '- Wrap filenames, paths, and code symbols in backticks.',
                                    '- Use four-backtick code fences with a correct language ID (e.g. ````lua).',
                                    '- Do not wrap your whole response in a code fence.',
                                    '',
                                    'Additional context:',
                                    string.format('- All non-code prose must be written in the %s language.', ctx.language),
                                    string.format('- The current working directory is %s.', ctx.cwd),
                                    string.format('- The current date is %s.', ctx.date),
                                    string.format('- The Neovim version is %s.', ctx.nvim_version),
                                    string.format('- The user is on a %s machine; prefer system-appropriate commands.', ctx.os),
                                }, '\n')

                                return base_prompt .. '\n' .. neovim_additions
                            end,

                            ---Decorate the user message before it's sent to the LLM
                            ---@param message string
                            ---@param _ CodeCompanion.Adapter
                            ---@param _ table
                            ---@return string
                            prompt_decorator = function(message, _, _)
                                local prompt = string.format([[<prompt>%s</prompt>]], message)
                                return prompt
                            end,
                        },
                    },
                    inline = {
                        adapter = get_default_adapter(),
                    },
                    cmd = {
                        adapter = get_default_adapter(),
                    },
                    background = {
                        adapter = get_default_adapter(),
                        chat = {
                            opts = {
                                enabled = true,  -- enable background chat actions (e.g. auto-title generation)
                            },
                        },
                    },
                },
                display = {
                    action_palette = {
                        opts = {
                            show_preset_actions = true,
                        }
                    },

                    chat = {
                        show_token_count = true,
                        show_settings = false,  -- when `true` prevents changing adapter/model

                        --- Fold reasoning from its heading up to, not including, the blank line above `### Response`.
                        --- The fork's default heading style copies render-markdown's `h3`; restyle it here under
                        --- `reasoning_fold.heading` if `lua/plugins/markdown.lua` ever customises headings.
                        reasoning_fold = { include_heading = true },

                        --- Initial width only.  The `CodeCompanionHooks` handlers below remember
                        --- whatever geometry the window is given and restore it on reopen.
                        window = {
                            width = 0.4,
                            -- Each tab has a chat window of its own, so opening one never closes another tab's.
                            pertab = true,
                        },

                        --- Customize how tokens are displayed
                        --- @param tokens number
                        --- @param _ CodeCompanion.Adapter
                        --- @return string
                        token_count = function(tokens, _)
                            return ' (' .. tokens .. ' tokens)'
                        end,
                    },
                },
                rules = {
                    opts = {
                        chat = {
                            -- Load the autoload rule groups (e.g. `default`) into the prompt library so
                            -- prompts that name no rules still pick up the autoload groups.
                            autoload_groups_in_prompt_library = true,
                        },
                    },
                },
                skills = {
                    -- The defaults plus Cursor's personal skills, after the skills of the plugins enabled in
                    -- Claude Code.  `tbl_deep_extend` replaces lists wholesale, so the defaults must be
                    -- restated; later entries win on a name clash, so personal and project skills override
                    -- plugin ones.
                    dirs = vim.list_extend(claude.skill_dirs(claude_plugins), {
                        '~/.config/codecompanion/skills',
                        '.codecompanion/skills',
                        '~/.agents/skills',
                        '~/.cursor/skills',
                        '~/.claude/skills',
                        '.claude/skills',
                    }),
                },
                -- The commands and agents of the Claude Code plugins, as `/<plugin>:<command>` and
                -- `/<plugin>:agent:<agent>`, beside the markdown prompts.
                prompt_library = vim.tbl_extend('error', claude.prompt_library(claude_plugins), {
                    markdown = {
                        dirs = {
                            function() return vim.fn.getcwd() .. '/.prompts' end,  -- Project-specific prompts
                            '~/.config/nvim/prompts',                              -- Global prompts
                            -- Work prompts, versioned in the personal experiments repository; a machine
                            -- without that clone skips it, since a missing directory loads nothing.
                            '~/experimental-immanuel-haffner/prompts',
                        },
                    },
                }),
                extensions = {
                    -- Databricks AI Gateway adapters, from the private cc-db-aigateway.nvim.
                    -- Registration happens inside the extension, from the `db_opts` table
                    -- above -- the plugin ships fallbacks only and decides no policy of its
                    -- own, in particular it never picks the default adapter.
                    --
                    -- Skipped rather than attempted when the plugin is unavailable, so a
                    -- machine without access to that repo gets no error in the log.
                    db_aigateway = {
                        enabled = ok_db,
                        opts = db_opts,
                    },
                    -- Neovim context extension from nvu library (provides #neovim_context variable and neovim_context tool)
                    editor_context = {
                        callback = 'codecompanion._extensions.editor_context',
                        opts = {
                            require_approval_before = false,  -- This is a read-only tool, no approval needed
                        },
                    },
                    -- Event bus from nvu library: turns silent editor state changes (e.g. a manual
                    -- :cd/:lcd/:tcd) into a system message injected into every live chat's stack, so
                    -- the LLM is told when the cwd moves under it instead of reasoning against a stale
                    -- root (registers a sink that fans out via Chat:add_message).
                    event_bus = {
                        callback = 'codecompanion._extensions.event_bus',
                        opts = {},
                    },
                    mcphub = {
                        callback = 'mcphub.extensions.codecompanion',
                        opts = {
                            make_vars = true,
                            make_slash_commands = true,
                            show_result_in_chat = true,
                            show_server_tools_in_chat = false,  -- Hide individual MCP tools from @ completion; use groups instead
                        }
                    },
                }
            }

            claude.patch_codecompanion(claude_plugins)

            -- Extend (don't override) the built-in `default` rules preset with global
            -- instruction files from the home directory. This MUST run *after* `cc.setup{}`
            -- because setup rebuilds `M.config` from `vim.deepcopy(defaults)` (see
            -- codecompanion/config.lua:1348), wiping out any pre-setup mutations.
            do
                local rules_files = require'codecompanion.config'.config.rules.default.files
                table.insert(rules_files, '~/AGENTS.md')
                table.insert(rules_files, { path = '~/CLAUDE.md', parser = 'claude' })
            end

            -- Use vertical layout for the action palette so the preview gets more space.
            -- Supply a custom previewer that:
            --   1. Renders the preview buffer through `mdrender`, which forces the raw-markup cursor
            --      line off: the renderer's own filetype hook attaches with the global default, and
            --      the FileType autocmd in `mdrender` cannot override it because the buffer is not in
            --      the preview window yet when FileType fires (Telescope schedules win_set_buf
            --      asynchronously)
            --   2. Sets wrap=true on the preview window for readable markdown
            local ok_tp, telescope_provider = pcall(require, 'codecompanion.providers.actions.telescope')
            if ok_tp then
                local previewers = require('telescope.previewers')

                local action_previewer = previewers.new_buffer_previewer({
                    define_preview = function(self, entry)
                        local width = vim.api.nvim_win_get_width(self.state.winid) - 4
                        entry.preview_command(entry, self.state.bufnr, width)
                        vim.bo[self.state.bufnr].filetype = 'markdown'
                        -- The renderer's filetype hook attaches synchronously from the assignment
                        -- above, with the raw-markup cursor line enabled; render through `mdrender`
                        -- to force it off so the whole preview, cursor line included, is rendered.
                        require'mdrender'.preview(self.state.bufnr)
                        -- Telescope sets wrap=false on every preview window; override for markdown.
                        -- After enabling wrap we must re-render so that virtual text and concealment
                        -- are recalculated for the new wrap state.
                        vim.schedule(function()
                            if self.state and self.state.winid and vim.api.nvim_win_is_valid(self.state.winid) then
                                vim.wo[self.state.winid].wrap = true
                                require'mdrender'.preview(self.state.bufnr)
                            end
                        end)
                    end,
                })

                local original_picker = telescope_provider.picker
                function telescope_provider:picker(items, opts)
                    opts = vim.tbl_deep_extend('force', opts or {}, {
                        layout_strategy = 'vertical',
                        layout_config = {
                            width = require'nvu.layout'.adaptive_extent{
                                frac = 0.7, extent = vim.o.columns, min = 80, max = 200,
                            },
                            preview_height = 0.7,
                        },
                        previewer = action_previewer,
                    })
                    -- Defer picker creation so that any in-flight Telescope cleanup
                    -- (e.g. scheduled prompt buffer deletion from a parent picker's
                    -- unmount) completes before the new picker opens.  Without this,
                    -- the deferred buf_delete of the first picker can reset the mode
                    -- after the second picker's feedkeys('A') has already run.
                    local provider = self
                    vim.schedule(function()
                        original_picker(provider, items, opts)
                    end)
                end
            end

            local wk = require'which-key'
            wk.add{
                { '<leader>ac', group = 'CodeCompanion…' },
                { '<leader>aca', '<cmd>CodeCompanionActions<cr>', desc = 'Actions' },
                { '<leader>act', '<cmd>CodeCompanionChat Toggle<cr>', desc = 'Toggle Chat' },
                { '<leader>acc', ':CodeCompanionCmd ', desc = 'Prompt command', silent = false, },
                { '<leader>ace', '<cmd>CodeCompanion /explain<cr>', desc = 'Explain' },
            }

            wk.add{
                mode = { 'v' },
                { '<C-e>', '<cmd>CodeCompanion /explain<cr>', desc = 'Explain' },
            }

            local cc_group = vim.api.nvim_create_augroup('CodeCompanionHooks', {})

            vim.api.nvim_create_autocmd('FileType', {
                group = cc_group,
                pattern = 'codecompanion',
                callback = function(args)
                    wk.add{
                        buffer = args.buf,
                        { '<LocalLeader>w', group = 'Sync context' },
                        { '<LocalLeader>t', group = 'Tool approvals' },
                    }
                end,
            })

            -- Each chat keeps its own working directory, whichever window and tab shows it.
            require'chat_cwd'.setup(cc_group)

            -- Remember the chat window's arrangement across an interval where it has no window.
            --
            -- `shared_ui.open` rebuilds the window from `display.chat.window` on every open and runs `vertical resize
            -- <width>`, so toggling the chat off and on with `<leader>act` used to snap a hand-sized window back to the
            -- configured fraction.  Cycling keeps its size because our fork hands the window over instead of rebuilding
            -- it, but a toggle genuinely destroys the window and nothing survives it.
            --
            -- Capture on `WinResized` rather than `WinLeave` / `WinClosed`: the hand-over swaps buffers with
            -- `nvim_win_set_buf`, which fires neither, so a leave-based record would go stale and this handler would
            -- then clobber the size the user is looking at. `WinResized` is also deferred until Neovim is back in the
            -- main loop (see `:help WinScrolled`), so CodeCompanion's own resize during `open` cannot overwrite the
            -- record before we restore from it.
            --
            -- Restore synchronously from `CodeCompanionChatOpened`, which CodeCompanion fires at the end of `UI:open`
            -- with the new window already current.  A repaint only happens once Neovim is back in the main loop, so the
            -- configured width is never painted.
            do
                -- One record rather than one per chat or per tab: the size last set is the size meant for whichever
                -- chat window opens next.
                local geometry = nil

                -- How does this window sit in the tabpage?  Either a float, or the leaf of a
                -- `row` (side by side, hence a vertical split) or a `col` (stacked, hence
                -- horizontal).  `edge` names the end it occupies, which `wincmd H/J/K/L` can
                -- reproduce; it stays nil for a window in the middle.
                local function classify(winnr)
                    if vim.api.nvim_win_get_config(winnr).relative ~= '' then
                        return { layout = 'float' }
                    end
                    local found
                    local function walk(node, layout, index, count)
                        if node[1] == 'leaf' then
                            if node[2] == winnr and layout then
                                found = { layout = layout, index = index, count = count }
                            end
                            return
                        end
                        local children = node[2]
                        local kind = node[1] == 'row' and 'vertical' or 'horizontal'
                        for i, child in ipairs(children) do
                            walk(child, kind, i, #children)
                        end
                    end
                    walk(vim.fn.winlayout(), nil, 1, 1)
                    if not found then return nil end
                    local edge
                    if found.index == 1 then
                        edge = found.layout == 'vertical' and 'left' or 'top'
                    elseif found.index == found.count then
                        edge = found.layout == 'vertical' and 'right' or 'bottom'
                    end
                    return { layout = found.layout, edge = edge }
                end

                -- Sizes are stored as a fraction of the editor rather than in absolute columns
                -- and rows, so a window hidden at one screen size comes back at the same
                -- proportion after the terminal is resized.  `vim.o.columns` / `vim.o.lines` are
                -- the totals CodeCompanion itself divides by for `display.chat.window.width`, so
                -- these fractions are directly comparable to that setting.
                --
                -- The way back, fraction to cells, is `nvu.layout.adaptive_extent`.
                local function fraction(size, total)
                    return total > 0 and size / total or 0
                end

                local function capture(winnr)
                    local where = classify(winnr)
                    if not where then return end
                    where.width = fraction(vim.api.nvim_win_get_width(winnr), vim.o.columns)
                    where.height = fraction(vim.api.nvim_win_get_height(winnr), vim.o.lines)
                    -- A zero fraction would fall outside `adaptive_extent`'s (0, 1] domain on the
                    -- way back, so never record one
                    if where.width <= 0 or where.height <= 0 then return end
                    if where.layout == 'float' then
                        local cfg = vim.api.nvim_win_get_config(winnr)
                        where.float = {
                            relative = cfg.relative,
                            row = fraction(type(cfg.row) == 'number' and cfg.row or 0, vim.o.lines),
                            col = fraction(type(cfg.col) == 'number' and cfg.col or 0, vim.o.columns),
                        }
                    end
                    geometry = where
                end

                local edge_to_wincmd = { left = 'H', right = 'L', top = 'K', bottom = 'J' }

                local function restore(winnr)
                    -- `wincmd` and `resize` act on the current window, and CodeCompanion leaves
                    -- the chat window current when it fires the event
                    if not geometry or vim.api.nvim_get_current_win() ~= winnr then return end
                    local adaptive_extent = require'nvu.layout'.adaptive_extent
                    local where = classify(winnr)
                    if geometry.layout == 'float' or (where and where.layout == 'float') then
                        -- A split cannot become a float nor a float a split, so only a float that
                        -- is still a float can be put back.  Set the geometry keys alone, leaving
                        -- the border and the title CodeCompanion just set for *this* chat intact.
                        if geometry.layout == 'float' and where and where.layout == 'float' then
                            -- `row` and `col` are offsets, not extents, and zero is a legitimate
                            -- value for them, so `adaptive_extent` and its one-cell floor do not
                            -- apply here
                            local function offset(frac, total)
                                return math.max(0, math.floor(frac * total + 0.5))
                            end
                            pcall(vim.api.nvim_win_set_config, winnr, {
                                relative = geometry.float.relative,
                                row = offset(geometry.float.row, vim.o.lines),
                                col = offset(geometry.float.col, vim.o.columns),
                                width = adaptive_extent{ frac = geometry.width, extent = vim.o.columns },
                                height = adaptive_extent{ frac = geometry.height, extent = vim.o.lines },
                            })
                        end
                        return
                    end
                    -- Rearrange only when the arrangement actually differs, so a window handed
                    -- over by the registry patch is left exactly as the user left it
                    if not where or where.layout ~= geometry.layout or where.edge ~= geometry.edge then
                        local key = edge_to_wincmd[geometry.edge]
                        if key then vim.cmd('wincmd ' .. key) end
                    end
                    -- `adaptive_extent` clamps to the screen and `resize` clamps to what is
                    -- actually free, so a shrunken editor needs no special case here
                    if geometry.layout == 'vertical' then
                        local target = adaptive_extent{ frac = geometry.width, extent = vim.o.columns }
                        if vim.api.nvim_win_get_width(winnr) ~= target then
                            vim.cmd('vertical resize ' .. target)
                        end
                    else
                        local target = adaptive_extent{ frac = geometry.height, extent = vim.o.lines }
                        if vim.api.nvim_win_get_height(winnr) ~= target then
                            vim.cmd('resize ' .. target)
                        end
                    end
                end

                vim.api.nvim_create_autocmd('WinResized', {
                    group = cc_group,
                    desc = 'Remember the CodeCompanion chat window geometry',
                    callback = function()
                        for _, winnr in ipairs(vim.v.event.windows or {}) do
                            if vim.api.nvim_win_is_valid(winnr)
                                and vim.bo[vim.api.nvim_win_get_buf(winnr)].filetype == 'codecompanion'
                            then
                                capture(winnr)
                            end
                        end
                    end,
                })

                vim.api.nvim_create_autocmd('User', {
                    group = cc_group,
                    pattern = 'CodeCompanionChatOpened',
                    desc = 'Restore the remembered CodeCompanion chat window geometry',
                    callback = function()
                        restore(vim.api.nvim_get_current_win())
                    end,
                })
            end

            -- Strip expensive nvim-cmp sources from CodeCompanion chat buffers.
            -- cmp-buffer's on_lines watcher re-indexes the full buffer on every
            -- text change → extreme lag during LLM streaming in large (10k+
            -- line) chats.  CC's cmp provider registers a FileType autocmd
            -- (cmp/setup.lua) that calls cmp.setup.filetype('codecompanion', ...)
            -- with all global sources appended.  We counter this with our own
            -- deferred FileType autocmd that strips everything except CC's own
            -- sources (the `/`, `@`, `#` trigger-character sources still work).
            do
                local cmp_ok, cmp = pcall(require, 'cmp')
                if cmp_ok then
                    -- Hardcode the CC-native source names so we never depend on
                    -- reading back a filetype config that another autocmd may not
                    -- have populated yet (race during session restore, lazy load,
                    -- or when CC's one-shot FileType autocmd has already self-removed).
                    local cc_only_sources = {
                        { name = 'codecompanion_acp_commands' },
                        { name = 'codecompanion_editor_context' },
                        { name = 'codecompanion_models' },
                        { name = 'codecompanion_slash_commands' },
                        { name = 'codecompanion_tools' },
                    }
                    vim.api.nvim_create_autocmd('FileType', {
                        group = cc_group,
                        pattern = 'codecompanion',
                        callback = function()
                            -- Defer so CC's own FileType autocmd (which appends
                            -- global sources like buffer/lsp) runs first; we then
                            -- overwrite with only the CC-native sources.
                            vim.schedule(function()
                                cmp.setup.filetype('codecompanion', {
                                    sources = cc_only_sources,
                                })
                            end)
                        end,
                        desc = 'Strip expensive cmp sources from CodeCompanion chat buffers',
                    })
                end
            end

            --- Disable expensive rendering on CodeCompanion chat buffers.
            --- Stops treesitter highlighting and the underlying parser, and
            --- disables the Markdown renderer at the state level.
            --- See: https://github.com/olimorris/codecompanion.nvim/issues/552
            ---
            --- Performance context (measured on a 2800-line chat buffer):
            ---   TS full reparse with injections: ~36ms (scales to ~300ms at 10k lines)
            ---   Renderer enable + render:        ~45ms (scales similarly)
            local function disable_chat_rendering(bufnr)
                bufnr = bufnr or vim.api.nvim_get_current_buf()
                -- Stop treesitter highlighting
                if vim.treesitter.highlighter.active[bufnr] then
                    vim.treesitter.stop(bufnr)
                end
                -- Destroy the TS parser so its on_bytes callback doesn't maintain a
                -- (growing and ultimately stale) parse tree during long streaming sessions.
                -- vim.treesitter.start() will recreate it when re-enabling.
                local ok_parser, parser = pcall(vim.treesitter.get_parser, bufnr)
                if ok_parser and parser and parser.destroy then
                    parser:destroy()
                end
                -- Disable the Markdown renderer at the state level so its autocmds early-return
                require'mdrender'.disable(bufnr)
            end

            --- Re-enable rendering after LLM streaming or insert mode ends.
            --- Staggers re-enables: TS highlighting first (lets the highlighter
            --- lazily parse only the visible range), then the Markdown renderer
            --- after a short defer so the UI unblocks between the two expensive
            --- operations.
            local function enable_chat_rendering(bufnr)
                bufnr = bufnr or vim.api.nvim_get_current_buf()
                vim.schedule(function()
                    if not vim.api.nvim_buf_is_valid(bufnr) then return end
                    -- Re-enable treesitter highlighting; the highlighter's on_win
                    -- callback will lazily parse only the visible range.
                    vim.treesitter.start(bufnr, 'markdown')
                    -- Defer the renderer's re-enable so the first redraw (with TS) completes
                    -- before it adds its own decorations (~45ms at 2800 lines).
                    vim.defer_fn(function()
                        if not vim.api.nvim_buf_is_valid(bufnr) then return end
                        require'mdrender'.enable(bufnr)
                    end, 50)
                end)
            end

            -- Disable rendering while LLM is streaming to prevent lag
            vim.api.nvim_create_autocmd('User', {
                pattern = { 'CodeCompanionRequestStarted' },
                group = cc_group,
                callback = function(args)
                    local bufnr = args.data and args.data.bufnr
                    if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
                        vim.b[bufnr]._cc_streaming = true
                        disable_chat_rendering(bufnr)
                        -- Disable undo history during streaming to prevent memory bloat
                        vim.bo[bufnr].undolevels = -1
                    end
                end,
                desc = 'Disable TS and Markdown rendering during CodeCompanion streaming',
            })

            -- Re-enable rendering after streaming completes
            vim.api.nvim_create_autocmd('User', {
                pattern = { 'CodeCompanionRequestFinished' },
                group = cc_group,
                callback = function(args)
                    local bufnr = args.data and args.data.bufnr
                    if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
                        vim.b[bufnr]._cc_streaming = false
                        -- Re-enable undo (restore default)
                        vim.bo[bufnr].undolevels = vim.api.nvim_get_option_value('undolevels', { scope = 'global' })
                        enable_chat_rendering(bufnr)
                    end
                end,
                desc = 'Re-enable TS and Markdown rendering after CodeCompanion streaming',
            })

            -- Tell the user when a chat needs attention while this Neovim is in the background
            vim.api.nvim_create_autocmd('User', {
                pattern = { 'CodeCompanionToolApprovalRequested', 'CodeCompanionChatDone' },
                group = cc_group,
                callback = function(args)
                    local data = args.data or {}
                    local bufnr = data.bufnr
                    local chat = bufnr and vim.api.nvim_buf_is_valid(bufnr)
                        and vim.fn.fnamemodify(vim.api.nvim_buf_get_name(bufnr), ':t') or ''
                    if args.match == 'CodeCompanionToolApprovalRequested' then
                        require'desktop_notify'.send('Neovim: approve ' .. (data.name or 'tool'), chat)
                    else
                        require'desktop_notify'.send('Neovim: reply finished', chat)
                    end
                end,
                desc = 'Desktop notification for pending tool approvals and finished replies',
            })

            -- Which chats need the user, for the statusline's `chats` segment and its jump.
            require'chat_attention'.setup()

            -- Disable rendering during insert mode to prevent per-keystroke lag.  Treesitter always
            -- needs this; whether the Markdown renderer does depends on which one is active.
            -- markview's TextChangedI autocmd fires on every keystroke even with modes={'n'}, because
            -- it still runs actions.clear(), so it has to be disabled at the state level;
            -- render-markdown never registers TextChangedI unless insert is one of its render modes.
            vim.api.nvim_create_autocmd('InsertEnter', {
                group = cc_group,
                pattern = '*',
                callback = function(args)
                    if vim.bo[args.buf].filetype ~= 'codecompanion' then return end
                    disable_chat_rendering(args.buf)
                end,
                desc = 'Disable TS/markview on InsertEnter in CodeCompanion chat',
            })

            vim.api.nvim_create_autocmd('InsertLeave', {
                group = cc_group,
                pattern = '*',
                callback = function(args)
                    if vim.bo[args.buf].filetype ~= 'codecompanion' then return end
                    -- Don't re-enable if the LLM is currently streaming
                    if vim.b[args.buf]._cc_streaming then return end
                    enable_chat_rendering(args.buf)
                end,
                desc = 'Re-enable TS/markview on InsertLeave in CodeCompanion chat',
            })

            -- Exit insert mode after a prompt-library slash command is completed.
            -- Two hooks needed: CompleteDone for the built-in <C-_> completion,
            -- and cmp's confirm_done for nvim-cmp (<C-n>/<C-p>).
            local function stopinsert_deferred()
                vim.defer_fn(function()
                    if vim.api.nvim_get_mode().mode:sub(1, 1) == 'i' then
                        vim.cmd.stopinsert()
                    end
                end, 50)
            end

            -- Hook 1: built-in completion via <C-_> (vim.fn.complete)
            vim.api.nvim_create_autocmd('CompleteDone', {
                group = cc_group,
                callback = function(args)
                    if vim.bo[args.buf].filetype ~= 'codecompanion' then return end
                    local item = vim.v.completed_item
                    if item.user_data and type(item.user_data) == 'table' and item.user_data.from_prompt_library then
                        stopinsert_deferred()
                    end
                end,
                desc = 'Exit insert mode after prompt-library slash command (built-in completion)',
            })

            -- Hook 2: nvim-cmp completion via <C-n>/<C-p>
            do
                local cmp_ok, cmp = pcall(require, 'cmp')
                if cmp_ok then
                    cmp.event:on('confirm_done', function(evt)
                        if vim.bo.filetype ~= 'codecompanion' then return end
                        local entry = evt.entry
                        if entry.source.name ~= 'codecompanion_slash_commands' then return end
                        local item = entry:get_completion_item()
                        if item.from_prompt_library then
                            stopinsert_deferred()
                        end
                    end)
                end
            end

            --- Refresh the CodeCompanion prompt library cache (silently, in background)
            local function refresh_prompt_library()
                local context = require('codecompanion.utils.context').get(vim.api.nvim_get_current_buf())
                require('codecompanion.action_palette').refresh_cache(context)
            end

            -- Refresh prompt library on CWD change
            vim.api.nvim_create_autocmd('DirChanged', {
                group = cc_group,
                callback = refresh_prompt_library,
                desc = 'Refresh CodeCompanion prompt library on CWD change',
            })

            -- Refresh prompt library after session load
            vim.api.nvim_create_autocmd('SessionLoadPost', {
                group = cc_group,
                callback = refresh_prompt_library,
                desc = 'Refresh CodeCompanion prompt library after session load',
            })

            -- Meta-groups: combine tools from multiple MCP servers by prefix.
            -- After mcphub registers dynamic tools (e.g. `databricks_slack__slack_read_api_call`),
            -- we scan the tool registry and build groups that aggregate tools from several servers.
            local db_dev_servers = {
                'databricks_confluence',
                'databricks_devportal',
                'databricks_github',
                'databricks_glean',
                'databricks_jira',
                'databricks_safe',
                'databricks_testman',
            }
            -- `databricks_google` (~90 tools) and `databricks_storage_console` (~50) stay out of the dev and
            -- incident groups for their size; add them to a chat by their own group when needed.
            local meta_groups = {
                ['db_dev'] = {
                    description = 'Databricks development: DevPortal, Testman, SAFE, GitHub, Jira, Confluence, Glean',
                    servers = db_dev_servers,
                },
                -- A superset of `db_dev`, because mitigation and the fix need the same tools as development.
                ['db_incident'] = {
                    description = 'Incident triage to fix: db_dev plus PagerDuty, Slack, observability, logs, data',
                    servers = vim.list_extend(vim.deepcopy(db_dev_servers), {
                        'databricks_client_v2',
                        'databricks_debug_copilot',
                        'databricks_fortress_ira',
                        'databricks_genie',
                        'databricks_logs_summariser',
                        'databricks_observability',
                        'databricks_pagerduty',
                        'databricks_rolodex',
                        'databricks_slack',
                    }),
                },
                ['db_postmortem'] = {
                    description = 'Postmortems: Google Docs, Confluence, Jira, Slack, PagerDuty, Glean',
                    servers = {
                        'databricks_confluence',
                        'databricks_glean',
                        'databricks_google',
                        'databricks_jira',
                        'databricks_pagerduty',
                        'databricks_slack',
                    },
                },
            }

            --- Build meta-groups by scanning CodeCompanion's tool registry for namespaced tools.
            --- Each MCP tool is registered as `<server>__<tool_name>` by mcphub; we match the prefix.
            local function build_meta_groups()
                local cc_config = require('codecompanion.config')
                local tools_cfg = cc_config.interactions.chat.tools
                local groups = tools_cfg.groups or {}

                for group_name, spec in pairs(meta_groups) do
                    local tool_names = {}
                    for _, server_prefix in ipairs(spec.servers) do
                        local prefix = server_prefix .. '__'
                        for tool_key, _ in pairs(tools_cfg) do
                            if type(tool_key) == 'string' and tool_key:sub(1, #prefix) == prefix then
                                table.insert(tool_names, tool_key)
                            end
                        end
                    end
                    table.sort(tool_names)

                    if #tool_names > 0 then
                        groups[group_name] = {
                            description = spec.description,
                            tools = tool_names,
                            opts = { collapse_tools = true },
                        }
                    else
                        groups[group_name] = nil  -- remove stale group if servers aren't connected
                    end
                end
            end

            -- Keep the dynamic MCP entries of `default_tools` in sync with the hub's live state.
            --
            -- The global `fff*` servers and `mcphub`'s own native server are only worth exposing while
            -- they are connected, so they cannot be written down statically.  CodeCompanion reads
            -- `default_tools` when a chat is created (`chat/init.lua`), so rewriting that live table is
            -- enough for every chat opened afterwards.
            local function sync_mcp_tools()
                local tools = require('codecompanion.config').interactions.chat.tools.opts.default_tools
                if not tools then return end

                -- The entries this function owns; every other entry of `default_tools` is left alone.
                for i = #tools, 1, -1 do
                    local name = tools[i]
                    if type(name) == 'string' and (name == 'mcphub' or name:match('^fff')) then
                        table.remove(tools, i)
                    end
                end

                local state = require('mcphub.state').server_state or {}
                vim.list_extend(tools, require'project.chat'.global_tool_names(state))
            end

            -- When MCPHub finishes registering tools/resources (may happen after chat is already open),
            -- rebuild meta-groups and refresh tools + editor_context (variables) on all open chats.
            -- The mcphub CC extension's initial vim.schedule(M.register) often runs before the hub
            -- is ready, so the first `servers_updated` event is the earliest reliable point where
            -- MCP tools and variables become available.
            require('mcphub').on({ 'servers_updated', 'tool_list_changed', 'resource_list_changed' },
                vim.schedule_wrap(function()
                    build_meta_groups()
                    sync_mcp_tools()
                    local EditorContext = require('codecompanion.interactions.shared.editor_context')
                    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
                        if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].filetype == 'codecompanion' then
                            local chat = cc.buf_get_chat(buf)
                            if chat then
                                -- Project servers that have connected since the chat was opened.
                                -- mcphub's own `servers_updated` handler, registered first, has
                                -- already made their tool groups by the time this runs.
                                require'project.chat'.attach(chat)
                                -- Refresh tools (schema, groups, etc.)
                                if chat.tools then
                                    chat.tools:refresh({ adapter = chat.adapter })
                                end
                                -- Refresh editor_context so MCP variables (#mcp:…) are available
                                chat.editor_context = EditorContext.new('chat')
                            end
                        end
                    end
                end)
            )

            -- Patch Chat:set_title to update registry `name` (shown in the
            -- Telescope picker list) WITHOUT clobbering `description`.
            --
            -- The stock set_title writes `description = title`, which replaces
            -- the "[No messages]" sentinel.  The Telescope preview_command
            -- checks for that sentinel to decide whether to show the live
            -- buffer content; once it's gone the preview just shows the title
            -- string.  We therefore skip the description update entirely and
            -- only touch `name` + the fields that don't affect the preview.
            local Chat = require('codecompanion.interactions.chat')
            local registry = require('codecompanion.interactions.shared.registry')
            function Chat:set_title(title)
                assert(type(title) == 'string', 'title must be a string')
                self.title = title
                self.ui.title = title
                registry.update(self.bufnr, { name = title })
                pcall(vim.api.nvim_buf_set_name, self.bufnr, title)
            end

            -- Chat auto-scroll: honour `scrolloff`, and keep tailing the stream.
            --
            -- Two defects in `codecompanion.interactions.chat.ui`, both traced by
            -- instrumenting a live streaming response:
            --
            --  1. Following dies mid-stream and never revives.  `UI:is_following()` infers
            --     "is the cursor still tracking the stream?" from the cursor's position: it
            --     must sit on the buffer's last line, or on the exact `{line, col}` pair the
            --     previous follow recorded in `cursor.followed_to`.  Neither survives a
            --     write.  `Builder:_write()` inserts the chunk *at* the cursor, which stays
            --     put while the buffer grows beneath it, and `_set_trailing_blanks()` deletes
            --     surplus blank lines from *above* it -- deliberately, since deleting from
            --     the bottom would drop anchored extmarks -- dragging the cursor upwards.
            --     The debounced `CursorMoved` handler reads the resulting mismatch as a user
            --     motion and latches `cursor.moved_by_user`, after which `follow()` returns
            --     early forever, and `UI:move_cursor()` refuses to re-follow because it only
            --     does so when `not is_active()` -- that is, never while you sit in the chat
            --     window.  Observed live: cursor pinned at line 765 while the buffer grew
            --     past 811.
            --
            --  2. Following parks the cursor on the buffer's *last* line, where `scrolloff`
            --     is unsatisfiable -- there are no lines below to scroll into view -- so the
            --     streamed text hugs the window's bottom row.
            --
            -- (1) is fixed by not inferring intent from coordinates at all.  Every candidate
            -- heuristic (cursor on the last line, remembered position, even a drift-tracking
            -- extmark) is defeated by the writes themselves, because a write relocates the
            -- cursor for reasons that have nothing to do with the reader.  `vim.on_key`
            -- supplies the one signal that does mean something -- a keystroke the human
            -- actually typed -- so tailing becomes a sticky per-chat flag that only genuine
            -- input can flip: steer away from the bottom and tailing stops, return to the
            -- bottom and it resumes.
            --
            -- (2) is fixed by scrolling the view after each follow until `scrolloff` rows sit
            -- free below the last line.  `CTRL-E` scrolls past the end of the buffer, and a
            -- later `nvim_win_set_cursor()` onto that line does not pull the view back (both
            -- verified); every appended line eats one row of the gap and a single `CTRL-E`
            -- restores it, so the correction stays incremental.
            local ChatUI = require('codecompanion.interactions.chat.ui')

            --- Set by `vim.on_key` when the user types inside a chat buffer and consumed by
            --- the cursor autocmd below.  A cursor movement arriving without it was caused by
            --- a write, not by the reader, and must not disturb the tailing flag.
            local user_typed = false

            --- The live chat buffers, so the (very hot) key callback decides with one lookup.
            ---@type table<integer, true>
            local chat_bufs = {}

            --- Per chat buffer: is it tailing the stream?  Absent means yes -- a chat tails
            --- until the user steers away.  Kept here rather than on the `UI` object so that
            --- upstream's class stays unpolluted.
            ---@type table<integer, boolean>
            local tailing = {}

            vim.on_key(function(_, typed)
                -- `typed` is the key *before* mappings: non-empty for what the human pressed,
                -- empty for keys Nvim produced itself (mapping expansion, `feedkeys()`).  That
                -- asymmetry is the whole point -- it is what separates reader from writer.
                if typed ~= '' and chat_bufs[vim.api.nvim_get_current_buf()] then user_typed = true end
            end, vim.api.nvim_create_namespace('CodeCompanionUserInput'))

            --- The last line worth calling "the bottom": the final non-blank one, so that the
            --- blank run CodeCompanion keeps below the cursor still counts as being at the end.
            ---@param bufnr integer chat buffer
            ---@return integer line 1-based
            local function bottom_line(bufnr)
                local count = vim.api.nvim_buf_line_count(bufnr)
                for line = count, math.max(1, count - 5), -1 do
                    if vim.api.nvim_buf_get_lines(bufnr, line - 1, line, false)[1] ~= '' then return line end
                end
                return count
            end

            --- Scroll `winnr` so that `scrolloff` screen rows stay free below the last line.
            --- No-op unless the buffer already overflows the window, so nothing that would
            --- otherwise be visible gets scrolled out of sight.
            ---@param winnr integer window showing the chat buffer
            local function keep_bottom_gap(winnr)
                if not (winnr and vim.api.nvim_win_is_valid(winnr)) then return end
                pcall(vim.api.nvim_win_call, winnr, function()
                    local height = vim.api.nvim_win_get_height(winnr)
                    local off = vim.api.nvim_get_option_value('scrolloff', { win = winnr })
                    if off < 0 then off = vim.go.scrolloff end  -- window-local unset: global applies
                    -- Never claim more than half the window, else `scrolloff` at the *top*
                    -- fights back and drags the cursor along.
                    local gap = math.min(off, math.max(0, math.floor(height / 2) - 1))
                    if gap <= 0 or vim.fn.line('w0') <= 1 then return end
                    if vim.fn.line('w$') < vim.api.nvim_buf_line_count(0) then return end
                    for _ = 1, gap do
                        if height - vim.fn.winline() >= gap then break end
                        local before = vim.fn.winsaveview()
                        vim.cmd('normal! \5')  -- CTRL-E: scroll the view, leave the cursor put
                        local after = vim.fn.winsaveview()
                        if after.topline == before.topline and after.skipcol == before.skipcol then break end
                    end
                end)
            end

            ---@return boolean tailing a fresh chat until the user says otherwise
            function ChatUI:is_following()
                return tailing[self.chat_bufnr] ~= false
            end

            local orig_follow = ChatUI.follow
            function ChatUI:follow()
                -- Upstream's `moved_by_user` latch is precisely what strands the cursor
                -- mid-buffer; `__tail` is the authority now, so clear it before delegating.
                self.cursor.moved_by_user = false
                self.cursor.pos = nil
                orig_follow(self)
                if self:is_visible() then keep_bottom_gap(self.winnr) end
            end

            ---@param _ boolean upstream's `was_following`, superseded by `__tail`
            function ChatUI:move_cursor(_)
                if not require('codecompanion.config').display.chat.auto_scroll then return end
                if not self:is_following() then return end
                -- Never fight a typist: CodeCompanion drops back to normal mode on submit, so
                -- insert mode here means the user is composing, not watching.
                if self:is_active() and vim.startswith(vim.api.nvim_get_mode().mode, 'i') then return end
                self:follow()
            end

            vim.api.nvim_create_autocmd('User', {
                pattern = 'CodeCompanionChatCreated',
                group = cc_group,
                callback = function(request)
                    local bufnr = request.buf
                    chat_bufs[bufnr] = true

                    vim.api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI' }, {
                        buffer = bufnr,
                        group = cc_group,
                        callback = function()
                            if not user_typed then return end
                            user_typed = false
                            tailing[bufnr] = vim.api.nvim_win_get_cursor(0)[1] >= bottom_line(bufnr)
                        end,
                        desc = 'Track whether the user steered the chat away from the bottom',
                    })

                    vim.api.nvim_create_autocmd('BufUnload', {
                        buffer = bufnr,
                        group = cc_group,
                        once = true,
                        callback = function()
                            chat_bufs[bufnr] = nil
                            tailing[bufnr] = nil
                            require'project.chat'.forget(bufnr)
                        end,
                        desc = 'Forget an unloaded CodeCompanion chat buffer',
                    })
                end,
                desc = 'Keep the chat tailing the stream unless the user scrolls away',
            })

            -- Protect chat buffers from accidental deletion (`:bdel`, `:bw`).
            --
            -- Layer 1 – switch buftype to `acwrite` and keep `modified=true`.
            --   `nofile` buffers silently ignore the modified flag, so `:bdel`
            --   always succeeds.  `acwrite` respects it, making `:bdel` fail
            --   with "No write since last change" while still behaving like a
            --   non-file buffer in every other regard.
            --
            -- Layer 2 – `BufUnload` autocmd catches forced deletion (`:bdel!`)
            --   and properly deregisters the chat so no ghost entry remains in
            --   the "Open chats…" picker.
            vim.api.nvim_create_autocmd('User', {
                pattern = 'CodeCompanionChatCreated',
                group = cc_group,
                callback = function(request)
                    local bufnr = request.buf

                    -- Layer 1: make buffer protected via acwrite + modified
                    vim.bo[bufnr].buftype = 'acwrite'
                    vim.bo[bufnr].modified = true

                    -- No-op BufWriteCmd so `:w` doesn't error; re-arm modified flag.
                    vim.api.nvim_create_autocmd('BufWriteCmd', {
                        buffer = bufnr,
                        group = cc_group,
                        callback = function()
                            vim.bo[bufnr].modified = true
                        end,
                        desc = 'No-op write for protected CodeCompanion chat buffer',
                    })

                    -- Keep modified=true after content changes (LLM streaming
                    -- uses nvim_buf_set_lines which resets it).
                    vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
                        buffer = bufnr,
                        group = cc_group,
                        callback = function()
                            if not vim.bo[bufnr].modified then
                                vim.bo[bufnr].modified = true
                            end
                        end,
                        desc = 'Keep CodeCompanion chat buffer marked as modified',
                    })

                    -- Layer 2: catch forced deletion (`:bdel!`) and clean up
                    -- the chat properly so no ghost entry lingers in the registry.
                    vim.api.nvim_create_autocmd('BufUnload', {
                        buffer = bufnr,
                        group = cc_group,
                        once = true,
                        callback = function()
                            -- When chat:close() deletes the buffer it already
                            -- cleans up the registry.  Detect that case via a
                            -- per-buffer flag so we don't double-close.
                            if vim.b[bufnr] and vim.b[bufnr]._cc_closing then
                                return
                            end
                            -- Forced deletion from outside – clean up the chat.
                            vim.schedule(function()
                                local chat = cc.buf_get_chat(bufnr)
                                if chat then
                                    chat:close()
                                end
                            end)
                        end,
                        desc = 'Clean up CodeCompanion chat on forced buffer deletion',
                    })
                end,
                desc = 'Protect CodeCompanion chat buffers from accidental deletion',
            })

            -- Automatically attach current buffer to new chat
            vim.api.nvim_create_autocmd('User', {
                pattern = 'CodeCompanionChatCreated',
                group = cc_group,
                callback = function(request)
                    -- Render output nicely as Markdown
                    vim.treesitter.start(request.buf, 'markdown')
                    vim.wo.colorcolumn = ''

                    -- Auto-include neovim context on chat initialization
                    local chat = cc.buf_get_chat(request.buf)
                    if chat then
                        -- The project servers of the directory this chat was opened from.  This
                        -- fires after the chat loaded `default_tools`, so these add to them.
                        require'project.chat'.attach(chat)

                        local ok, ext = pcall(require, 'codecompanion._extensions.editor_context')
                        if ok and ext.exports then
                            local context = ext.exports.get_formatted_context(chat.buffer_context)
                            if context and context ~= '' then
                                chat:add_message({
                                    role = 'user',
                                    content = '<neovimContext>\n' .. context .. '\n</neovimContext>',
                                }, { visible = false })
                            end
                        end
                    end
                end,
            })

            -- Speech-to-text integration (macOS: <D-F8> to record, <F8><D-v> to paste & submit)
            require'speech'.setup()
        end,
    },
}
