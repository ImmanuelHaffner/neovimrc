-- The seamline statusline of `lua/plugins/seamline.lua`: both of its lines configure and draw without an error.

local eq = MiniTest.expect.equality

local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
local lazy = vim.fn.stdpath('data') .. '/lazy'
local child = MiniTest.new_child_neovim()

local T = MiniTest.new_set{
    hooks = {
        pre_case = function()
            child.restart{ '-u', root .. '/tests/minimal_init.lua' }
            child.lua([[
                local lazy, root = ...
                for _, plugin in ipairs{ 'seamline.nvim', 'nvu.nvim', 'nvim-navic' } do
                    vim.opt.rtp:append(lazy .. '/' .. plugin)
                end
                vim.o.termguicolors = true
                vim.o.laststatus = 3
                vim.o.columns = 160
                _G.notes = {}
                vim.notify = function(msg) table.insert(_G.notes, msg) end
                -- Configures seamline as lazy does, from the plugin spec.
                _G.setup = function() dofile(root .. '/lua/plugins/seamline.lua')[1].config() end
            ]], { lazy, root })
        end,
        post_once = child.stop,
    },
}

--- The names of the segments the statusline shows, after drawing it.
local function drawn()
    return child.lua[[
        vim.api.nvim_eval_statusline(vim.o.statusline, {})
        local spans = require'seamline.debug'.last(vim.api.nvim_get_current_win())
        return vim.tbl_map(function(s) return s.name end, spans and spans.segments or {})
    ]]
end

T['the main line draws without an error'] = function()
    child.lua[[
        setup()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'one ', 'two', 'three' })
        vim.cmd'doautocmd TextChanged'
    ]]
    local names = drawn()
    for _, name in ipairs{ 'cwd', 'mode', 'oddities', 'cursor', 'percent' } do
        eq(vim.list_contains(names, name), true)
    end
    eq(child.lua_get'require"seamline.errors".list()', {})
    eq(child.lua_get'_G.notes', {})
end

T['the search count shows from a search until zen'] = function()
    child.lua[[
        setup()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'foo', 'bar', 'foo' })
    ]]
    child.type_keys('/foo<CR>')
    eq(vim.list_contains(drawn(), 'search'), true)
    child.lua[[require'keymap'.zen()]]
    eq(vim.list_contains(drawn(), 'search'), false)
end

T['AsyncRun refreshes its status when a job exits'] = function()
    child.lua([[
        setup()
        dofile(... .. '/lua/plugins/asyncrun.lua')[1].config()
        vim.g.asyncrun_status = 'success'
        vim.cmd(vim.g.asyncrun_exit)
    ]], { root })
    eq(vim.list_contains(drawn(), 'asyncrun'), true)
end

T['the Factory shows what wants attention once it is loaded, narrower as room runs out'] = function()
    child.lua[[
        setup()
        vim.cmd'enew'
    ]]
    eq(vim.list_contains(drawn(), 'factory'), false)
    child.lua[[
        local function item(title, ticket)
            return { title = title, links = ticket and { { label = ticket, url = 'https://j/browse/' .. ticket } } or {} }
        end
        local paging = item('Paging incident that runs long into the night', 'ES-1')
        local team = item('A PR for the team', 'ES-1')
        _G.summary = {
            counts = { urgent = 1, failed = 1, waiting = 2, news = 0, offer = 11, busy = 0, done = 3 },
            offers = {
                { kind = 'databricks.pagerduty', urgent = true, n = 1, first = paging },
                { kind = 'pr_review', label = 'for you', urgent = false, n = 7, first = item('For me') },
                { kind = 'pr_review', label = 'for you', urgent = false, dim = true, n = 2, first = item('A draft') },
                { kind = 'pr_review', label = 'for a team', urgent = false, n = 1, first = team },
                { kind = 'elsewhere', urgent = false, n = 1, glyph = 'X', first = item('Other') },
            },
            first = { failed = item('Broke'), waiting = item('Waits'), done = item('Done') },
            tickets = { { kind = 'databricks.searches', label = 'open', n = 4, first = item('ES-2: Open') },
                { kind = 'databricks.searches', label = 'active', n = 2, first = item('ES-3: Active') } },
            items = { paging, team },
        }
        package.loaded['factory.ui'] = { summary = function() return _G.summary end }
        vim.api.nvim_exec_autocmds('User', { pattern = 'FactoryChanged' })
    ]]
    eq(vim.list_contains(drawn(), 'factory'), true)
    local function text() return child.lua_get'vim.api.nvim_eval_statusline(vim.o.statusline, {}).str' end
    -- Every ticket group keeps its place, drafts follow their count in parentheses, and the headline's title is cut to
    -- 35 cells.
    MiniTest.expect.no_equality(text():find(' \u{f275}  \u{f0f3} 1 ✗1 \u{f03e4} 2 \u{f007} 7(2) \u{f0c0} 1 X 1 \u{f0303} 4/2/0 '
        .. '✓3 │ \u{f0f3} Paging incident that runs long int… ', 1, true), nil)
    child.o.columns = 50
    local narrow = text()
    eq({ narrow:find('\u{f275}', 1, true) ~= nil, narrow:find('Paging', 1, true) }, { true, nil })
    eq(child.lua_get'require"seamline.errors".list()', {})
    -- With nothing to count, the segment hides.
    child.lua[[
        _G.summary = { counts = { urgent = 0, failed = 0, waiting = 0, news = 0, offer = 0, busy = 0, done = 0 },
            offers = {}, first = {}, items = {} }
        vim.api.nvim_exec_autocmds('User', { pattern = 'FactoryChanged' })
    ]]
    eq(vim.list_contains(drawn(), 'factory'), false)
end

T['the Factory counts our SEVs first and names the first of them'] = function()
    child.lua[[
        setup()
        vim.cmd'enew'
        local sev = { title = 'ES-1: Down', links = {} }
        _G.summary = {
            counts = { urgent = 2, failed = 0, waiting = 0, news = 0, offer = 0, busy = 0, done = 0 },
            offers = {
                { kind = 'databricks.searches', urgent = true, n = 1, first = sev },
                { kind = 'databricks.pagerduty', urgent = true, n = 1, first = { title = 'Paging', links = {} } },
            },
            first = {},
            items = { sev },
        }
        package.loaded['factory.ui'] = { summary = function() return _G.summary end }
        vim.api.nvim_exec_autocmds('User', { pattern = 'FactoryChanged' })
    ]]
    local text = child.lua_get'vim.api.nvim_eval_statusline(vim.o.statusline, {}).str'
    MiniTest.expect.no_equality(text:find(' \u{f275}  \u{f071} 1 \u{f0f3} 1 │ \u{f071} ES-1: Down ', 1, true), nil)
end

T['the Factory shows the tickets in progress bold and those waiting muted'] = function()
    child.lua[[
        setup()
        vim.cmd'enew'
        local first = { title = 'ES-1: Open', links = {} }
        _G.summary = {
            counts = { urgent = 0, failed = 0, waiting = 0, news = 0, offer = 0, busy = 0, done = 0 },
            offers = {},
            tickets = {
                { kind = 'databricks.searches', label = 'open', n = 52, first = first },
                { kind = 'databricks.searches', label = 'active', n = 21, first = first },
                { kind = 'databricks.searches', label = 'waiting', n = 9, first = first },
            },
            first = {},
            items = {},
        }
        package.loaded['factory.ui'] = { summary = function() return _G.summary end }
        vim.api.nvim_exec_autocmds('User', { pattern = 'FactoryChanged' })
        local r = vim.api.nvim_eval_statusline(vim.o.statusline, { highlights = true })
        -- The highlight of the byte at `at`, resolved to its attributes.
        local function hl(at)
            local group
            for _, h in ipairs(r.highlights) do
                if h.start <= at then group = h.group end
            end
            return vim.api.nvim_get_hl(0, { name = group, link = false })
        end
        local at = r.str:find('52/21/9 ', 1, true) - 1
        _G.styles = { open = hl(at), slash = hl(at + 2), active = hl(at + 3), waiting = hl(at + 6) }
    ]]
    local s = child.lua_get'_G.styles'
    local c = child.lua_get'require"theme".colors()'
    eq({ s.open.bold or false, s.slash.bold or false, s.active.bold or false, s.waiting.bold or false },
        { false, false, true, false })
    eq({ s.open.fg, s.slash.fg, s.active.fg, s.waiting.fg },
        vim.tbl_map(function(x) return tonumber(x:sub(2), 16) end, { c.blue15, c.blue15, c.blue15, c.gray6 }))
end

-- `chat_cwd` pins a chat's window under `noautocmd`, so no `DirChanged` tells the statusline.
T['the cwd follows the chats cycled through one window'] = function()
    local shown = child.lua[[
        setup()
        local cwd = require'chat_cwd'
        local base = vim.fn.resolve(vim.fn.tempname())
        local win = vim.api.nvim_get_current_win()
        local shown = {}
        for _, name in ipairs{ 'chat-one', 'chat-two', 'chat-one' } do
            vim.fn.mkdir(base .. '/' .. name, 'p')
            local buf = vim.api.nvim_create_buf(false, true)
            vim.bo[buf].filetype = 'codecompanion'
            vim.b[buf].chat_cwd = base .. '/' .. name
            vim.api.nvim_win_set_buf(win, buf)
            cwd.show(buf, win)
            local text = vim.api.nvim_eval_statusline(vim.o.statusline, {}).str
            table.insert(shown, text:match'chat%-%a+')
        end
        return shown
    ]]
    eq(shown, { 'chat-one', 'chat-two', 'chat-one' })
end

T['neo-tree windows draw the short line'] = function()
    child.lua[[
        setup()
        vim.bo.filetype = 'neo-tree'
    ]]
    local names = drawn()
    eq(vim.list_contains(names, 'mode'), true)
    eq(vim.list_contains(names, 'cursor'), false)
end

return T
