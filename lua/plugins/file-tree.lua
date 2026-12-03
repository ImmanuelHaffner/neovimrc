--- Show neo-tree and reveal current file.
--- @param toggle boolean whether to toggle the neo-tree
local function show_neo_tree(toggle)
    local reveal_file = vim.fn.expand'%:p'
    if reveal_file == '' then
        reveal_file = vim.fn.getcwd()
    else
        local f = io.open(reveal_file, 'r')
        if f then
            f.close(f)
        else
            reveal_file = vim.fn.getcwd()
        end
    end
    require'neo-tree.command'.execute{
        action = 'focus',          -- OPTIONAL, this is the default value
        toggle = toggle,
        source = 'filesystem',     -- OPTIONAL, this is the default value
        position = 'left',         -- OPTIONAL, this is the default value
        reveal_file = reveal_file, -- path to file or folder to reveal
        reveal_force_cwd = true,   -- change cwd without asking if needed
    }
end

--- Preview `path`. In a terminal, image_preview.nvim draws images inline (WezTerm, Kitty). Neovide renders no
--- terminal image protocol, so there the file goes to the OS viewer: on macOS Neovide's native Quick Look panel,
--- opened by a `neovide.force_click` notification of kind 'file' (col/row anchor the panel), else `xdg-open`.
local function preview(path)
    if not vim.g.neovide then
        require'image_preview'.PreviewImage(path)
    elseif vim.fn.has'mac' == 1 then
        local pos = vim.fn.screenpos(0, vim.fn.line'.', vim.fn.col'.')
        vim.rpcnotify(vim.g.neovide_channel_id, 'neovide.force_click',
            math.max(pos.col - 1, 0), math.max(pos.row - 1, 0), path, vim.o.guifont, 'file')
    else
        vim.system({ 'xdg-open', path }, { detach = true })
    end
end

local preview_desc = not vim.g.neovide and 'Preview image (terminal)'
    or vim.fn.has'mac' == 1 and 'Quick Look'
    or 'Open in default viewer'

--- @param node table|nil neo-tree node
local function preview_node(node)
    if node and node.type == 'file' then preview(node.path) end
end

local home = vim.uv.os_homedir()
local large_repo_prefixes = { home .. '/universe/', home .. '/runtime/', home .. '/worktrees/' }

--- Whether the git worktree at `root` is one of the Databricks monorepos or their worktrees.
--- @param root string
local function is_large_repo(root)
    for _, prefix in ipairs(large_repo_prefixes) do
        if vim.startswith(root .. '/', prefix) then return true end
    end
    return false
end


return {
    {
        'nvim-neo-tree/neo-tree.nvim',
        branch = 'v3.x',
        dependencies = {
            'nvim-lua/plenary.nvim',
            'nvim-tree/nvim-web-devicons', -- not strictly required, but recommended
            'MunifTanjim/nui.nvim',
            'folke/which-key.nvim', -- help popup for the <leader>… mappings inside the tree window
        },
        lazy = false,
        config = function()
            local neotree = require'neo-tree'
            neotree.setup{
                -- Git status marks on files are worth their cost in most repositories, so they stay on.
                --
                -- In very large repositories (Universe: 1.8 M tracked files, 495 k directories) neo-tree's status
                -- command is the problem: it passes `--ignored=traditional`, which bypasses Git's untracked cache and
                -- takes 12–18 s there instead of 3 s.
                --   * The `filesystem` source runs it asynchronously, on opening a worktree and after every write.
                --   * The `buffers` and `git_status` sources run it synchronously (`vim.fn.system`), freezing the UI
                --     for as long: about 22 s measured in Universe.
                --   * Opening a worktree also runs `git ls-files --others --ignored` (11–21 s) asynchronously, twice.
                -- The `before_git_status` handler below drops `--ignored` in the large repositories, so a refresh costs
                -- the cached ~3 s; ignored files there keep only the marks that first-open scan gives them.
                -- `git_status_scope_to_path` does not help: it scopes only when the tree is not at the worktree root.
                enable_git_status = true,
                event_handlers = {
                    {
                        event = 'before_git_status',
                        handler = function(args)
                            if not is_large_repo(args.git_root) then return end
                            for i, arg in ipairs(args.status_args) do
                                if arg == '--ignored=traditional' then args.status_args[i] = '--ignored=no' end
                            end
                        end,
                    },
                },
                filesystem = {
                    async_directory_scan = 'always',  -- never scan synchronously → no UI freeze on huge dirs
                    cwd_target = {
                        -- 'none' = never push neo-tree's root onto Neovim's cwd. It IS handled at
                        -- runtime (manager.get_params_for_cwd), but is missing from neo-tree's own
                        -- type defs / :checkhealth list — hence the diagnostic suppression below.
                        ---@diagnostic disable-next-line: assign-type-mismatch
                        sidebar = 'none',             -- panel modes (left/right/top/bottom/float): never change CWD implicitly
                        ---@diagnostic disable-next-line: assign-type-mismatch
                        current = 'none',             -- 'current' full-window takeover mode: same
                    },
                },
                window = {
                    mappings = {
                        -- Our <leader> is <Space>, which neo-tree binds to `toggle_node` by default.
                        -- That collides twice over: (1) pressing <Space> and pausing collapses the
                        -- node instead of waiting for the rest of a <leader> combo, and (2) which-key
                        -- refuses to install its <Space> *trigger* in a buffer where <Space> is
                        -- already mapped (which-key/triggers.lua → is_mapped), so the help popup
                        -- never appeared here. 'none' (also 'nop'/'noop') is how neo-tree drops a
                        -- default mapping (ui/renderer.lua → set_buffer_mappings, skip_this_mapping).
                        -- Expand/collapse stays on <cr> (open), C (close_node), z (close_all_nodes).
                        ['<space>'] = 'none',

                        -- `desc` is forwarded onto the buffer-local keymap, so it doubles as the
                        -- which-key label and neo-tree's own help text (`?` → show_help). Without it
                        -- the three cd entries below would all just read `cd_here`.
                        ['<F2>'] = { 'close_window', desc = 'Close neo-tree' },
                        ['<leader>p'] = { 'preview_file', desc = preview_desc },
                        -- Explicit CWD relocation to the node under the cursor (see `cd_here` below).
                        ['<leader>cd'] = { 'cd_here', config = { scope = 'cd'  }, desc = ':cd  → node (global)' },
                        ['<leader>ct'] = { 'cd_here', config = { scope = 'tcd' }, desc = ':tcd → node (tab)' },
                        ['<leader>cl'] = { 'cd_here', config = { scope = 'lcd' }, desc = ':lcd → node (prior win)' },
                    },
                },
                commands = {
                    preview_file = function(state) preview_node(state.tree:get_node()) end,

                    -- Explicitly relocate the working directory to the node under the cursor.
                    -- Deliberate action, decoupled from navigation (cwd_target = 'none' above).
                    -- Scope comes from the mapping's `config.scope`:
                    --   'cd'  -> :cd  global  (whole session)
                    --   'tcd' -> :tcd tab     (current tab)          [default if unset]
                    --   'lcd' -> :lcd window  (the file window we came from; focus is on the
                    --            neo-tree window, so we target neo-tree's prior window)
                    -- With bind_to_cwd = true (default), :cd/:tcd re-root the tree via DirChanged;
                    -- :lcd changes only the other window's local cwd and leaves the tree as-is.
                    cd_here = function(state)
                        local node = state.tree:get_node()
                        if not node then return end
                        local dir = node.type == 'directory' and node.path or vim.fn.fnamemodify(node.path, ':h')
                        local scope = (state.config or {}).scope or 'tcd'
                        local esc = vim.fn.fnameescape(dir)
                        if scope == 'lcd' then
                            local win = neotree.get_prior_window()
                            if win <= 0 then
                                vim.notify('neo-tree: no prior window to :lcd', vim.log.levels.WARN)
                                return
                            end
                            vim.api.nvim_win_call(win, function() vim.cmd('lcd ' .. esc) end)
                        else
                            vim.cmd(scope .. ' ' .. esc)  -- 'cd' or 'tcd'
                        end
                        vim.notify('neo-tree: ' .. scope .. ' → ' .. dir)
                    end,
                },
            }

            -- Label the buffer-local <leader>c prefix for which-key, so the popup shows a proper
            -- group name instead of a bare key list; the leaf labels come from each mapping's `desc`
            -- above. which-key keys groups by buffer, so this has to run for every neo-tree buffer —
            -- FileType fires before the window is entered, i.e. before which-key builds its keymap
            -- tree for that buffer (which it does on BufEnter).
            vim.api.nvim_create_autocmd('FileType', {
                group = vim.api.nvim_create_augroup('neo-tree-which-key', { clear = true }),
                pattern = 'neo-tree',
                callback = function(args)
                    if vim.b[args.buf].neo_tree_wk then return end  -- register once per buffer
                    local ok, wk = pcall(require, 'which-key')
                    if not ok then return end
                    vim.b[args.buf].neo_tree_wk = true
                    wk.add{ { '<leader>c', group = 'cwd → node', buffer = args.buf } }
                end,
            })

            -- A trackpad force click makes Neovide run `:NeovideForceClick`, whose built-in entity detection
            -- resolves `<cfile>` against the cwd and so never recognises a neo-tree node (bare name behind an
            -- icon) as a file. A buffer-local command shadows the global one and hands over the node's path.
            if vim.g.neovide and vim.fn.has'mac' == 1 then
                vim.api.nvim_create_autocmd('FileType', {
                    group = vim.api.nvim_create_augroup('neo-tree-force-click', { clear = true }),
                    pattern = 'neo-tree',
                    callback = function(args)
                        vim.api.nvim_buf_create_user_command(args.buf, 'NeovideForceClick', function()
                            local state = require'neo-tree.sources.manager'.get_state_for_window()
                            if state and state.tree then preview_node(state.tree:get_node()) end
                        end, { desc = 'Quick Look the neo-tree node under the cursor' })
                    end,
                })
            end
        end,
        keys = {
            {
                '<F2>',
                function()
                    -- local reveal_file = vim.fn.expand'%:p'
                    -- if reveal_file == '' then
                    --     reveal_file = vim.fn.getcwd()
                    -- else
                    --     local f = io.open(reveal_file, 'r')
                    --     if f then
                    --         f.close(f)
                    --     else
                    --         reveal_file = vim.fn.getcwd()
                    --     end
                    -- end
                    -- require'neo-tree.command'.execute{
                    --     action = 'focus',          -- OPTIONAL, this is the default value
                    --     toggle = true,
                    --     source = 'filesystem',     -- OPTIONAL, this is the default value
                    --     position = 'left',         -- OPTIONAL, this is the default value
                    --     reveal_file = reveal_file, -- path to file or folder to reveal
                    --     reveal_force_cwd = true,   -- change cwd without asking if needed
                    -- }
                    show_neo_tree(true)
                end,
                desc = 'Toggle Neo-tree (filesystem)'
            },
            {
                '<S-F2>',
                function()
                    show_neo_tree(false)
                end,
                desc = 'Open Neo-tree (filesystem)'
            },
        }
    },
    {
        'kyazdani42/nvim-tree.lua',
        enabled = false,
        tag = 'nightly',
        dependencies = {
            'folke/which-key.nvim',
            'nvim-tree/nvim-web-devicons',
        },
        config = function()
            require'nvim-tree'.setup{
                view = { width = 40 },
            }
        end,
        keys = {
            { '<F2>', '<cmd>NvimTreeToggle<cr>', desc = 'Toggle NvimTree' },
        }
    }
}
