-- `chat_attention`: which CodeCompanion chats need the user, and the jump to the one that needs them most.
--
-- Chats are scratch buffers announced by `CodeCompanionChatCreated`; every other event is fired by hand, as
-- CodeCompanion and MCPHub would.

local H = require 'tests.helpers'
local eq = MiniTest.expect.equality

local ca

local function fire(pattern, data)
    vim.api.nvim_exec_autocmds('User', { pattern = pattern, data = data or {} })
end

--- A new chat, announced; not shown in any window.
local function chat()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].filetype = 'codecompanion'
    fire('CodeCompanionChatCreated', { bufnr = buf })
    return buf
end

--- Show `buf` in a new vertical split, which becomes the current window.
local function show(buf)
    vim.cmd('vsplit')
    vim.api.nvim_win_set_buf(0, buf)
    return vim.api.nvim_get_current_win()
end

--- Show `buf` in a new split beside the current window, which stays current.
local function show_aside(buf)
    return vim.api.nvim_open_win(buf, false, { split = 'right' })
end

--- A chat that ran a turn in the background, which ended with `status`.
local function finished(status)
    local buf = chat()
    fire('CodeCompanionChatSubmitted', { bufnr = buf })
    fire('CodeCompanionChatTurnEnded', { bufnr = buf, status = status or 'success' })
    return buf
end

local changes
local T = MiniTest.new_set{
    hooks = {
        pre_case = function()
            ca = H.fresh 'chat_attention'
            ca.setup()
            changes = 0
            vim.api.nvim_create_autocmd('User', {
                group = vim.api.nvim_create_augroup('test_chat_attention', { clear = true }),
                pattern = 'ChatAttentionChanged',
                callback = function() changes = changes + 1 end,
            })
        end,
        post_case = function()
            vim.api.nvim_del_augroup_by_name('test_chat_attention')
            vim.api.nvim_del_augroup_by_name('chat_attention')
            vim.cmd('silent! tabonly | silent! only | enew')
            package.loaded['codecompanion.interactions.shared.registry'] = nil
        end,
    },
}

T['no chat, no state'] = function()
    eq(ca.state(), nil)
    eq(ca.next(), nil)
end

T['chats are ordered by buffer and start idle'] = function()
    local b, a = chat(), chat()
    eq(ca.state(), { chats = { b, a }, blocked = {}, finished = {}, working = 0, idle = 2 })
end

T['the current and the visible chat'] = function()
    local a, b = chat(), chat()
    show(b)
    eq(ca.state().current, 2)
    vim.cmd('wincmd p')
    local s = ca.state()
    eq({ s.current, s.visible }, { nil, 2 })
    show(a)
    vim.cmd('wincmd p')
    eq(ca.state().visible, 1)
    vim.cmd('tabnew')
    eq({ ca.state().current, ca.state().visible }, { nil, nil })
end

T['a turn ended in the background is finished until its window is entered'] = function()
    local buf = chat()
    fire('CodeCompanionChatSubmitted', { bufnr = buf })
    eq(ca.state().working, 1)
    fire('CodeCompanionChatTurnEnded', { bufnr = buf, status = 'success' })
    eq(ca.state().finished, { buf })
    eq(ca.next(), buf)

    show(buf)
    vim.cmd('wincmd p')
    eq(ca.state().finished, {})
    eq(ca.state().idle, 1)
end

T['a turn ended while its window is current is seen, unless Neovim lacks focus'] = function()
    local buf = chat()
    local win = show(buf)
    fire('CodeCompanionChatSubmitted', { bufnr = buf })
    fire('CodeCompanionChatTurnEnded', { bufnr = buf, status = 'success' })
    vim.cmd('wincmd p')
    eq(ca.state().finished, {})

    vim.api.nvim_set_current_win(win)
    vim.api.nvim_exec_autocmds('FocusLost', {})
    fire('CodeCompanionChatSubmitted', { bufnr = buf })
    fire('CodeCompanionChatTurnEnded', { bufnr = buf, status = 'success' })
    -- Finished, but not counted while it is the current chat.
    eq(ca.state().finished, {})
    vim.cmd('wincmd p')
    eq(ca.state().finished, { buf })
    -- Entering it without focus does not count as seeing it; gaining focus there does.
    vim.api.nvim_set_current_win(win)
    vim.cmd('wincmd p')
    eq(ca.state().finished, { buf })
    vim.api.nvim_set_current_win(win)
    vim.api.nvim_exec_autocmds('FocusGained', {})
    vim.cmd('wincmd p')
    eq(ca.state().finished, {})
end

T['a stopped turn is not finished'] = function()
    local buf = chat()
    fire('CodeCompanionChatSubmitted', { bufnr = buf })
    fire('CodeCompanionToolApprovalRequested', { bufnr = buf, name = 'run' })
    fire('CodeCompanionChatStopped', { bufnr = buf })
    fire('CodeCompanionChatTurnEnded', { bufnr = buf, status = 'cancelling' })
    eq(ca.state(), { chats = { buf }, blocked = {}, finished = {}, working = 0, idle = 1 })
end

T['ChatDone after ChatTurnEnded changes nothing, and ends a turn without it'] = function()
    local buf = finished()
    show(buf)
    vim.cmd('wincmd p')
    fire('CodeCompanionChatDone', { bufnr = buf })
    eq(ca.state().finished, {})

    fire('CodeCompanionChatSubmitted', { bufnr = buf })
    fire('CodeCompanionChatDone', { bufnr = buf })
    eq(ca.state().finished, { buf })
end

T['each kind of request blocks its chat until resolved'] = function()
    local buf = chat()
    local requests = {
        { 'CodeCompanionToolApprovalRequested', 'CodeCompanionToolApprovalFinished', { bufnr = buf } },
        { 'CodeCompanionToolQuestionAsked', 'CodeCompanionToolQuestionAnswered', { bufnr = buf, id = 7 } },
        { 'MCPHubApprovalWindowOpened', 'MCPHubApprovalWindowClosed', { chat_bufnr = buf } },
        { 'MCPHubReviewStarted', 'MCPHubReviewFinished', { chat_bufnr = buf, file = '/x' } },
    }
    for _, r in ipairs(requests) do
        fire(r[1], r[3])
        eq({ r[1], ca.state().blocked }, { r[1], { buf } })
        fire(r[2], r[3])
        eq({ r[2], ca.state().blocked }, { r[2], {} })
    end
end

T['overlapping requests block until the last is resolved'] = function()
    local buf = chat()
    fire('MCPHubReviewStarted', { chat_bufnr = buf, file = '/a' })
    fire('MCPHubReviewStarted', { chat_bufnr = buf, file = '/b' })
    fire('MCPHubApprovalWindowOpened', { chat_bufnr = buf })
    fire('MCPHubReviewFinished', { chat_bufnr = buf, file = '/a' })
    fire('MCPHubApprovalWindowClosed', { chat_bufnr = buf })
    eq(ca.state().blocked, { buf })
    fire('MCPHubReviewFinished', { chat_bufnr = buf, file = '/b' })
    eq(ca.state().blocked, {})
end

T['a review outlives the end of its turn, an approval does not'] = function()
    local buf = chat()
    fire('CodeCompanionChatSubmitted', { bufnr = buf })
    fire('CodeCompanionToolApprovalRequested', { bufnr = buf })
    fire('MCPHubReviewStarted', { chat_bufnr = buf, file = '/a' })
    fire('CodeCompanionChatTurnEnded', { bufnr = buf, status = 'cancelling' })
    eq(ca.state().blocked, { buf })
    fire('MCPHubReviewFinished', { chat_bufnr = buf, file = '/a' })
    eq(ca.state().blocked, {})
end

T['an MCPHub request from outside a chat is ignored'] = function()
    chat()
    fire('MCPHubApprovalWindowOpened', {})
    eq(ca.state().blocked, {})
end

T['the current chat is not counted as needing the user, but as working'] = function()
    local buf = chat()
    fire('CodeCompanionChatSubmitted', { bufnr = buf })
    fire('MCPHubApprovalWindowOpened', { chat_bufnr = buf })
    show(buf)
    eq(ca.state(), { chats = { buf }, current = 1, blocked = {}, finished = {}, working = 1, idle = 0 })
    eq(ca.next(), nil)
    vim.cmd('wincmd p')
    eq(ca.state().blocked, { buf })
end

T['next prefers the chat blocked longest, then the one finished longest ago'] = function()
    local done_first, done_later = finished(), finished()
    eq(ca.next(), done_first)
    local blocked_later, blocked_first = chat(), chat()
    fire('MCPHubApprovalWindowOpened', { chat_bufnr = blocked_first })
    fire('CodeCompanionToolApprovalRequested', { bufnr = blocked_later })
    eq(ca.state().blocked, { blocked_first, blocked_later })
    eq(ca.next(), blocked_first)
    fire('MCPHubApprovalWindowClosed', { chat_bufnr = blocked_first })
    fire('CodeCompanionToolApprovalFinished', { bufnr = blocked_later })
    eq(ca.state().finished, { done_first, done_later })
end

T['ChatAttentionChanged fires once per change, never for none'] = function()
    local buf = chat()
    eq(changes, 1)
    fire('CodeCompanionChatSubmitted', { bufnr = buf })
    eq(changes, 2)
    fire('CodeCompanionChatSubmitted', { bufnr = buf })
    vim.cmd('enew')
    eq(changes, 2)
    fire('CodeCompanionChatClosed', { bufnr = buf })
    eq({ changes, ca.state() }, { 3, nil })
end

T['a wiped chat is forgotten'] = function()
    local buf = chat()
    vim.cmd('bwipeout ' .. buf)
    eq(ca.state(), nil)
end

T['setup takes up the chats CodeCompanion already has'] = function()
    local a, b = vim.api.nvim_create_buf(false, true), vim.api.nvim_create_buf(false, true)
    package.loaded['codecompanion'] = { buf_get_chat = function()
        return { { chat = { bufnr = a, _is_turn_active = true } }, { chat = { bufnr = b } } }
    end }
    local ok, err = pcall(ca.setup)
    package.loaded['codecompanion'] = nil
    assert(ok, err)
    eq(ca.state(), { chats = { a, b }, blocked = {}, finished = {}, working = 1, idle = 1 })
end

T['jump'] = MiniTest.new_set()

T['jump']['does nothing when no chat needs the user'] = function()
    local buf = chat()
    show(buf)
    vim.cmd('wincmd p')
    local win = vim.api.nvim_get_current_win()
    eq(ca.jump(), nil)
    eq(vim.api.nvim_get_current_win(), win)
end

T['jump']['focuses the chat in the current tab, and that clears its finished turn'] = function()
    local buf = finished()
    local win = show_aside(buf)
    eq(ca.state().finished, { buf })
    eq(ca.jump(), buf)
    eq(vim.api.nvim_get_current_win(), win)
    eq(ca.state().finished, {})
end

T['jump']['switches to the tab that shows the chat, then to its window'] = function()
    local buf = chat()
    fire('MCPHubApprovalWindowOpened', { chat_bufnr = buf })
    vim.cmd('tabnew')
    local win = show(buf)
    local tab = vim.api.nvim_get_current_tabpage()
    vim.cmd('wincmd p | tabprevious')
    eq(ca.jump(), buf)
    eq({ vim.api.nvim_get_current_tabpage(), vim.api.nvim_get_current_win() }, { tab, win })
end

--- A registry that records how chats were shown and hidden, and shows them as CodeCompanion would.
local function stub_registry(...)
    local calls, entries = {}, {}
    for _, buf in ipairs{ ... } do
        entries[buf] = {
            interaction = 'chat',
            open = function(opts)
                table.insert(calls, { 'open', buf, opts and opts.winnr })
                if opts and opts.winnr then
                    vim.api.nvim_win_set_buf(opts.winnr, buf)
                    vim.api.nvim_set_current_win(opts.winnr)
                else
                    show(buf)
                end
            end,
            hide = function(opts) table.insert(calls, { 'hide', buf, opts and opts.keep_window }) end,
        }
    end
    package.loaded['codecompanion.interactions.shared.registry'] = { get = function(b) return entries[b] end }
    return calls
end

T['jump']["shows a hidden chat in the window of the tab's chat"] = function()
    local hidden, shown = finished(), chat()
    local calls = stub_registry(hidden, shown)
    local win = show(shown)
    local width = vim.api.nvim_win_get_width(win)
    vim.cmd('wincmd p')
    eq(ca.jump(), hidden)
    eq(calls, { { 'hide', shown, true }, { 'open', hidden, win } })
    eq({ vim.api.nvim_get_current_win(), vim.api.nvim_win_get_width(win) }, { win, width })
end

T['jump']['opens a hidden chat in a tab without one'] = function()
    local hidden = finished()
    local calls = stub_registry(hidden)
    eq(ca.jump(), hidden)
    eq(calls, { { 'open', hidden, nil } })
    eq(vim.api.nvim_get_current_buf(), hidden)
end

return T
