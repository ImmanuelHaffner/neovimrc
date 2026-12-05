-- The seamline statusline: the toggle picks it, and both of its lines configure and draw without an error.

local eq = MiniTest.expect.equality

local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
local lazy = vim.fn.stdpath('data') .. '/lazy'
local child = MiniTest.new_child_neovim()

local T = MiniTest.new_set{
    hooks = {
        pre_case = function()
            child.restart{ '-u', root .. '/tests/minimal_init.lua' }
            child.lua([[
                local lazy = ...
                for _, plugin in ipairs{ 'seamline.nvim', 'nvu.nvim', 'nvim-navic' } do
                    vim.opt.rtp:append(lazy .. '/' .. plugin)
                end
                vim.env.NVIM_STATUSLINE = 'seamline'
                vim.o.termguicolors = true
                vim.o.laststatus = 3
                vim.o.columns = 160
                _G.notes = {}
                vim.notify = function(msg) table.insert(_G.notes, msg) end
            ]], { lazy })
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

T['NVIM_STATUSLINE=seamline picks seamline, anything else galaxyline'] = function()
    eq(child.lua[[
        local statusline = require'statusline'
        local picks = {}
        for _, value in ipairs{ 'seamline', 'galaxyline', '' } do
            vim.env.NVIM_STATUSLINE = value
            picks[#picks + 1] = statusline.impl()
        end
        vim.env.NVIM_STATUSLINE = nil
        picks[#picks + 1] = statusline.impl()
        return picks
    ]], { 'seamline', 'galaxyline', 'galaxyline', 'galaxyline' })
end

T['the main line draws without an error'] = function()
    child.lua[[
        require'statusline.seamline'.setup()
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
        require'statusline.seamline'.setup()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'foo', 'bar', 'foo' })
    ]]
    child.type_keys('/foo<CR>')
    eq(vim.list_contains(drawn(), 'search'), true)
    child.lua[[require'statusline'.clear_search()]]
    eq(vim.list_contains(drawn(), 'search'), false)
end

T['neo-tree windows draw the short line'] = function()
    child.lua[[
        require'statusline.seamline'.setup()
        vim.bo.filetype = 'neo-tree'
    ]]
    local names = drawn()
    eq(vim.list_contains(names, 'mode'), true)
    eq(vim.list_contains(names, 'cursor'), false)
end

return T
