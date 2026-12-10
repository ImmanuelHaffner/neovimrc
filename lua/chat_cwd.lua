--- Working directories that belong to CodeCompanion chats rather than to the windows showing them.
---
--- CodeCompanion shows a chat in whatever window it opens or reuses, so a chat took on that window's cwd: one
--- created under one `:tcd` and reopened in a tab with another silently moved there, and chats cycled through one
--- window all shared its directory.  Instead each chat buffer owns a cwd, `b:chat_cwd`, fixed when the chat is
--- first shown, and every window showing the chat gets it as its window-local directory.
---
--- Only an explicit change of directory moves a chat, namely one that would have reached the chat's window had
--- the window no local directory of its own: `:lcd` in that window, `:tcd` in its tab, `:cd` with its tab left
--- without a tab-local directory.  Pinning a window happens under `noautocmd`, so it is never mistaken for one.

local M = {}

---@param buf integer
---@return boolean
function M.is_chat(buf)
    return vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].filetype == 'codecompanion'
end

---@param win integer
---@return integer tabnr which `getcwd()` and `haslocaldir()` take, rather than a handle
local function tabnr(win)
    return vim.api.nvim_tabpage_get_number(vim.api.nvim_win_get_tabpage(win))
end

--- Give `win` the window-local directory `dir`, unless it already has it.
---@param win integer
---@param dir string
local function pin(win, dir)
    local tab = tabnr(win)
    if vim.fn.haslocaldir(win, tab) == 1 and vim.fn.getcwd(win, tab) == dir then return end
    -- A directory deleted since, as worktrees routinely are, leaves the window where it is.
    pcall(vim.api.nvim_win_call, win, function()
        vim.cmd('noautocmd lcd ' .. vim.fn.fnameescape(dir))
    end)
end

--- Show the cwd of chat `buf` in `win`.  A chat shown for the first time takes the directory of the window it
--- was opened from, `source`, or failing that the one `win` has.
---@param buf integer
---@param win integer
---@param source? integer
function M.show(buf, win, source)
    local dir = vim.b[buf].chat_cwd
    if not dir then
        local from = source and vim.api.nvim_win_is_valid(source) and source or win
        dir = vim.fn.getcwd(from, tabnr(from))
        vim.b[buf].chat_cwd = dir
    end
    pin(win, dir)
end

--- Move the chats a directory change of `scope` reached to the directory it set.  Runs after the change.
---@param scope 'window'|'tabpage'|'global'
function M.relocate(scope)
    local current_win = vim.api.nvim_get_current_win()
    local current_tab = vim.api.nvim_get_current_tabpage()
    local moved = {}
    for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
        local nr = vim.api.nvim_tabpage_get_number(tab)
        local reached = (scope == 'tabpage' and tab == current_tab)
            or (scope == 'global' and vim.fn.haslocaldir(-1, nr) == 0)
        for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
            local buf = vim.api.nvim_win_get_buf(win)
            if M.is_chat(buf) and (win == current_win or reached) then
                -- The current window took the change itself; the others get what their tab now has.
                local dir = win == current_win and vim.fn.getcwd() or vim.fn.getcwd(-1, nr)
                vim.b[buf].chat_cwd = dir
                moved[buf] = dir
            end
        end
    end
    -- A chat shown in several windows moves in all of them, even those the change did not reach.
    for buf, dir in pairs(moved) do
        for _, win in ipairs(vim.fn.win_findbuf(buf)) do pin(win, dir) end
    end
end

--- Install the autocmds into `group`.
---@param group integer|string
function M.setup(group)
    --- Show chat `buf` with its cwd in every window showing it.
    ---@param buf integer
    local function show_everywhere(buf)
        if not M.is_chat(buf) then return end
        local ok, chat = pcall(function() return require'codecompanion'.buf_get_chat(buf) end)
        local source = ok and chat and chat.buffer_context and chat.buffer_context.winnr or nil
        for _, win in ipairs(vim.fn.win_findbuf(buf)) do M.show(buf, win, source) end
    end

    -- `UI:open` sets the filetype only after placing a new chat in its window, so `BufWinEnter` misses the first
    -- showing; it covers chats reaching a window any other way, e.g. through `:buffer`.
    vim.api.nvim_create_autocmd('User', {
        group = group,
        pattern = 'CodeCompanionChatOpened',
        callback = function(args)
            local buf = args.data and args.data.bufnr
            if buf then show_everywhere(buf) end
        end,
        desc = 'Give a CodeCompanion chat window the cwd of its chat',
    })
    vim.api.nvim_create_autocmd('BufWinEnter', {
        group = group,
        callback = function(args) show_everywhere(args.buf) end,
        desc = 'Give a CodeCompanion chat window the cwd of its chat',
    })

    vim.api.nvim_create_autocmd('DirChanged', {
        group = group,
        pattern = { 'window', 'tabpage', 'global' },
        callback = function()
            local event = vim.v.event or {}
            -- Entering a window or tab with another cwd moves nothing.
            if event.changed_window then return end
            M.relocate(event.scope)
        end,
        desc = 'Move the CodeCompanion chats an explicit :cd, :tcd or :lcd reached',
    })
end

return M
