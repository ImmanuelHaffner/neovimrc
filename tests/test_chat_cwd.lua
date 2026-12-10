-- `chat_cwd`: chats keep their own working directory, whichever window and tab shows them.

local H = require 'tests.helpers'
local eq = MiniTest.expect.equality

local cwd, group, dirs

--- A fresh chat buffer, as CodeCompanion leaves it once shown: filetype set.
--- @return integer
local function chat_buf()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].filetype = 'codecompanion'
    return buf
end

--- Show `buf` in a new split of the current window, as `UI:open` does, then fire `CodeCompanionChatOpened`.
--- @param buf integer
--- @return integer win
local function open(buf)
    vim.cmd('vsplit')
    local win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, buf)
    vim.api.nvim_exec_autocmds('User', { pattern = 'CodeCompanionChatOpened', data = { bufnr = buf } })
    return win
end

--- Show `buf` in the existing `win`, as `UI:show_in_win` does when cycling chats.
local function show_in(win, buf)
    vim.api.nvim_win_set_buf(win, buf)
    vim.api.nvim_set_current_win(win)
    vim.api.nvim_exec_autocmds('User', { pattern = 'CodeCompanionChatOpened', data = { bufnr = buf } })
end

local function wcwd(win)
    return vim.fn.getcwd(win, vim.api.nvim_tabpage_get_number(vim.api.nvim_win_get_tabpage(win)))
end

local function setup()
    cwd = H.fresh 'chat_cwd'
    group = vim.api.nvim_create_augroup('test_chat_cwd', { clear = true })
    cwd.setup(group)
    local base = vim.fn.resolve(vim.fn.tempname())
    dirs = {}
    for _, name in ipairs{ 'a', 'b', 'c' } do
        dirs[name] = base .. '/' .. name
        vim.fn.mkdir(dirs[name], 'p')
    end
    vim.cmd('cd ' .. dirs.a)
end

local function teardown()
    vim.api.nvim_del_augroup_by_id(group)
    vim.cmd('silent! tabonly | silent! only')
    vim.cmd('cd ' .. dirs.a)
end

local T = MiniTest.new_set{ hooks = { pre_case = setup, post_case = teardown } }

T['a chat keeps its cwd when reopened in a tab with another :tcd'] = function()
    local buf = chat_buf()
    local win = open(buf)
    eq(vim.b[buf].chat_cwd, dirs.a)
    vim.api.nvim_win_close(win, true)

    vim.cmd('tabnew')
    vim.cmd('tcd ' .. dirs.b)
    win = open(buf)
    eq(wcwd(win), dirs.a)
    -- The code window beside it keeps the tab's directory.
    eq(vim.fn.getcwd(-1, 0), dirs.b)
end

T['a new chat takes the directory it was opened from'] = function()
    vim.cmd('tabnew')
    vim.cmd('tcd ' .. dirs.b)
    local buf = chat_buf()
    eq(wcwd(open(buf)), dirs.b)
    eq(vim.b[buf].chat_cwd, dirs.b)
end

T[':lcd in the chat window moves that chat only'] = function()
    local one, two = chat_buf(), chat_buf()
    local win = open(one)
    vim.cmd('lcd ' .. dirs.b)
    eq(vim.b[one].chat_cwd, dirs.b)

    -- Cycling to another chat in the same window shows that chat's directory, and back again.
    vim.b[two].chat_cwd = dirs.c
    show_in(win, two)
    eq(wcwd(win), dirs.c)
    show_in(win, one)
    eq(wcwd(win), dirs.b)
    eq(vim.b[two].chat_cwd, dirs.c)
end

T[':lcd in another window moves no chat'] = function()
    local code = vim.api.nvim_get_current_win()
    local buf = chat_buf()
    local win = open(buf)
    vim.api.nvim_set_current_win(code)
    vim.cmd('lcd ' .. dirs.b)
    eq(vim.b[buf].chat_cwd, dirs.a)
    eq(wcwd(win), dirs.a)
end

T[':tcd moves the chats shown in its tab, not elsewhere'] = function()
    local here = chat_buf()
    local code = vim.api.nvim_get_current_win()
    local win = open(here)
    vim.api.nvim_set_current_win(code)

    vim.cmd('tabnew')
    local there = chat_buf()
    local other = open(there)
    vim.cmd('wincmd p')
    vim.cmd('tcd ' .. dirs.c)

    eq(vim.b[there].chat_cwd, dirs.c)
    eq(wcwd(other), dirs.c)
    eq(vim.b[here].chat_cwd, dirs.a)
    eq(wcwd(win), dirs.a)
end

T[':tcd leaves a hidden chat alone'] = function()
    local buf = chat_buf()
    vim.api.nvim_win_close(open(buf), true)
    vim.cmd('tcd ' .. dirs.b)
    eq(vim.b[buf].chat_cwd, dirs.a)
end

T[':cd skips the chats of a tab with its own :tcd'] = function()
    local free = chat_buf()
    local code = vim.api.nvim_get_current_win()
    open(free)
    vim.api.nvim_set_current_win(code)

    vim.cmd('tabnew')
    vim.cmd('tcd ' .. dirs.b)
    local bound = chat_buf()
    open(bound)
    vim.cmd('wincmd p')
    vim.cmd('tabprevious')
    vim.cmd('cd ' .. dirs.c)

    eq(vim.b[free].chat_cwd, dirs.c)
    eq(vim.b[bound].chat_cwd, dirs.b)
end

T['switching windows moves no chat'] = function()
    local code = vim.api.nvim_get_current_win()
    vim.cmd('lcd ' .. dirs.b)
    local buf = chat_buf()
    vim.b[buf].chat_cwd = dirs.c
    local win = open(buf)
    vim.api.nvim_set_current_win(code)
    vim.api.nvim_set_current_win(win)
    eq(vim.b[buf].chat_cwd, dirs.c)
end

return T
