return {
    {
        -- Upstream renamed the repo from `fff.nvim` to `fff`; the Lua module is still `fff`.
        'dmtrKovalenko/fff',
        build = function(plugin)
            -- Downloads the picker binary the Lua plugin loads (or `cargo build`).
            require'fff.download'.download_or_build_binary()
            -- Also install the standalone `fff-mcp` server binary consumed by
            -- MCPHub (registered in servers.json). The installer resolves the latest
            -- stable *release* of fff-mcp, so its version is independent of the plugin
            -- revision in lazy-lock.json and the two can drift apart.
            local installer = plugin.dir .. '/install-mcp.sh'
            if vim.uv.fs_stat(installer) then
                local out = vim.system({ 'bash', installer }, { text = true }):wait()
                if out.code ~= 0 then
                    vim.notify('fff-mcp install failed:\n' .. (out.stderr or ''), vim.log.levels.WARN)
                end
            else
                vim.notify('fff-mcp installer not found at ' .. installer, vim.log.levels.WARN)
            end
        end,
        dependencies = { 'folke/which-key.nvim' },
        lazy = false,  -- the plugin lazy-initialises its index itself
        config = function()
            require'fff'.setup{
                -- Match adaptive_pickers' find_files prompt icon for a consistent look.
                prompt = '󰱼 ',
                title = 'FFFiles',
                max_results = 100,
                -- The plugin defaults to indexing `$HOME` too; a Neovim started in `~` then indexed 12 M files, holding
                -- 650 MB and 13 minutes of background CPU, and tried to place 3 M inotify watches over three hours.
                enable_home_dir_scanning = false,
                -- Index on first use rather than at `UIEnter`.  `plugin/fff.lua` reads this key raw from `vim.g.fff`, so the
                -- documented default of `true` never applies, and an eager start in `~` only warns that it refuses to index it.
                lazy_sync = true,
                layout = {
                    -- Same 0.8 fractions our nvu.layout adaptive extents default to.
                    height = 0.8,
                    width = 0.8,
                    prompt_position = 'bottom',
                    preview_position = 'right',
                    preview_size = 0.5,
                    -- Follow the global window border so fff matches our other floats.
                    border = nil,
                    -- Mirror nvu.telescope's path shortening philosophy.
                    path_shorten_strategy = 'middle',
                },
                git = { status_text_color = true },
                -- Blend the picker with the theme the way our other floats do.
                hl = { normal = 'NormalFloat' },
            }

            -- fff re-indexes on every `:cd` and `:tcd`, tab switches included, throwing away the previous index.
            -- Opening the picker already re-indexes the current directory, so drop that handler but keep the
            -- group's frecency tracking.  The group appears on fff's first successful `ensure_initialized`, hence a
            -- wrapper that retires itself once it has run.
            local has_core, core = pcall(require, 'fff.core')
            if has_core then
                local ensure_initialized = core.ensure_initialized
                ---@diagnostic disable-next-line: duplicate-set-field
                core.ensure_initialized = function(...)
                    local fuzzy = ensure_initialized(...)
                    if pcall(vim.api.nvim_clear_autocmds, { group = 'fff_file_tracking', event = 'DirChanged' }) then
                        core.ensure_initialized = ensure_initialized
                    end
                    return fuzzy
                end
            end

            local fff = require'fff'
            local wk = require'which-key'
            wk.add{
                { '<leader>F', group = 'FFF (fast find)' },
                { '<leader>Ff', function() fff.find_files() end, desc = 'FFFind files' },
                { '<leader>Fl', function() fff.live_grep() end, desc = 'FFF live grep' },
                {
                    '<leader>Fz',
                    function() fff.live_grep{ grep = { modes = { 'fuzzy', 'plain' } } } end,
                    desc = 'FFF fuzzy grep',
                },
                { '<leader>Fs', function() fff.scan_files() end, desc = 'FFF rescan files' },
            }
            wk.add{
                mode = { 'n', 'x' },
                { '<leader>Fw', function() fff.live_grep_under_cursor() end, desc = 'FFF grep word/selection' },
            }
        end,
    },
}
