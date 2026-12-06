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
