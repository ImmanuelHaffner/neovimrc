--- Which CodeCompanion chats need the user, and the jump to the one that needs them most.
---
--- A chat needs the user while it is *blocked* on a request (a tool approval, a tool question, an MCPHub approval
--- float or an edit review) and once it has *finished* a turn the user has not looked at yet: a turn that ends while
--- the chat's window is current and Neovim has focus counts as seen, and so does entering its window later. The chat
--- in the current window is never counted as needing the user, whatever its state, since the user is looking at it.
---
--- The state follows events alone, so nothing polls a chat:
--- - CodeCompanion's, with our fork's `ChatTurnEnded`, which marks every end of a turn, also those that never reach
---   `ChatDone` (a turn ended by a rejected tool, a stop while tools run).
--- - MCPHub's approval and review events, which our fork tags with the chat they wait for (`chat_bufnr`).
--- Every change of `state()` fires `User ChatAttentionChanged`, once; the `chats` statusline segment draws it.

local M = {}

---@class chat_attention.Request
---@field kind string `approval`, `question`, `mcp_approval` or `review`
---@field key any Tells requests of one kind apart where several can be open: a question's id, a review's file
---@field seq integer When it was made, in the order of `tick()`

---@class chat_attention.Chat
---@field working boolean A turn is in progress
---@field pending chat_attention.Request[] Requests waiting on the user, oldest first
---@field finished integer? When the turn the user has not seen yet ended, in the order of `tick()`

---@type table<integer, chat_attention.Chat>
local chats = {}

--- Orders requests and finished turns; a counter rather than a clock, so that two events in one tick keep their order.
local seq = 0
local function tick()
    seq = seq + 1
    return seq
end

--- Whether Neovim has terminal focus; assumed until a `FocusLost` says otherwise, so a UI that never reports focus
--- still clears a finished chat the user enters.
local focused = true

--- `state()` as last announced, serialised, so that `ChatAttentionChanged` fires only on a change.
local announced

--- Requests that end with the turn: CodeCompanion's own prompts give no answer event when the turn is stopped. An
--- MCPHub float or review always reports its end, and a review can outlive a stopped turn.
local TURN_BOUND = { approval = true, question = true }

---@param bufnr any
---@return chat_attention.Chat?
local function ensure(bufnr)
    if type(bufnr) ~= 'number' or not vim.api.nvim_buf_is_valid(bufnr) then return nil end
    chats[bufnr] = chats[bufnr] or { working = false, pending = {} }
    return chats[bufnr]
end

---@param bufnr integer
local function seen(bufnr)
    return focused and vim.api.nvim_get_current_buf() == bufnr
end

local function push(kind, bufnr, key)
    local chat = chats[bufnr]
    if chat then table.insert(chat.pending, { kind = kind, key = key, seq = tick() }) end
end

--- Resolve the oldest open request of `kind` (and `key`, when given).
local function pop(kind, bufnr, key)
    local chat = chats[bufnr]
    if not chat then return end
    for i, r in ipairs(chat.pending) do
        if r.kind == kind and (key == nil or r.key == key) then
            table.remove(chat.pending, i)
            return
        end
    end
end

---@param chat chat_attention.Chat
local function drop_turn_bound(chat)
    chat.pending = vim.tbl_filter(function(r) return not TURN_BOUND[r.kind] end, chat.pending)
end

---@param bufnr any
---@param status string? The turn's status; `cancelling` after a stop, which the user caused and needs no telling
local function end_turn(bufnr, status)
    local chat = ensure(bufnr)
    if not chat then return end
    chat.working = false
    drop_turn_bound(chat)
    chat.finished = status ~= 'cancelling' and not seen(bufnr) and tick() or nil
end

--- Handlers of `User` events, by pattern, each given the event's data.
---@type table<string, fun(data: table)>
local USER = {
    CodeCompanionChatCreated = function(d) ensure(d.bufnr) end,
    CodeCompanionChatSubmitted = function(d)
        local chat = ensure(d.bufnr)
        if chat then chat.working, chat.finished = true, nil end
    end,
    CodeCompanionChatTurnEnded = function(d) end_turn(d.bufnr, d.status) end,
    -- Only for a CodeCompanion without our fork's `ChatTurnEnded`, which comes first and leaves nothing to do here.
    CodeCompanionChatDone = function(d)
        if chats[d.bufnr] and chats[d.bufnr].working then end_turn(d.bufnr) end
    end,
    CodeCompanionChatStopped = function(d)
        if chats[d.bufnr] then drop_turn_bound(chats[d.bufnr]) end
    end,
    CodeCompanionChatClosed = function(d) chats[d.bufnr] = nil end,
    CodeCompanionToolApprovalRequested = function(d) push('approval', d.bufnr) end,
    CodeCompanionToolApprovalFinished = function(d) pop('approval', d.bufnr) end,
    CodeCompanionToolQuestionAsked = function(d) push('question', d.bufnr, d.id) end,
    CodeCompanionToolQuestionAnswered = function(d) pop('question', d.bufnr, d.id) end,
    MCPHubApprovalWindowOpened = function(d) push('mcp_approval', d.chat_bufnr) end,
    MCPHubApprovalWindowClosed = function(d) pop('mcp_approval', d.chat_bufnr) end,
    MCPHubReviewStarted = function(d) push('review', d.chat_bufnr, d.file) end,
    MCPHubReviewFinished = function(d) pop('review', d.chat_bufnr, d.file) end,
}

--- The chats and what they need, as the statusline shows them, or nil with no chat open.
---@return { chats: integer[], current: integer?, visible: integer?, blocked: integer[], finished: integer[], working: integer, idle: integer }?
---  `chats`: their buffers in the order `]C` cycles through them. `current`: the index of the chat in the current
---  window. `visible`: without one, the index of the first chat a window of the current tab shows. `blocked`,
---  `finished`: the chats waiting on the user, other than the current one, oldest first. `working`, `idle`: how many
---  of the others are, with the current chat counted here whatever it waits for, so that the counts add up.
function M.state()
    local list = vim.tbl_keys(chats)
    if #list == 0 then return nil end
    table.sort(list)
    local index = {}
    for i, bufnr in ipairs(list) do index[bufnr] = i end

    local cur = vim.api.nvim_get_current_buf()
    local current, visible = index[cur], nil
    if not current then
        for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
            local i = index[vim.api.nvim_win_get_buf(win)]
            if i and (not visible or i < visible) then visible = i end
        end
    end

    local blocked, finished, working, idle = {}, {}, 0, 0
    for _, bufnr in ipairs(list) do
        local chat = chats[bufnr]
        if bufnr ~= cur and #chat.pending > 0 then
            blocked[#blocked + 1] = bufnr
        elseif bufnr ~= cur and chat.finished then
            finished[#finished + 1] = bufnr
        elseif chat.working then
            working = working + 1
        else
            idle = idle + 1
        end
    end
    table.sort(blocked, function(a, b) return chats[a].pending[1].seq < chats[b].pending[1].seq end)
    table.sort(finished, function(a, b) return chats[a].finished < chats[b].finished end)
    return { chats = list, current = current, visible = visible, blocked = blocked, finished = finished,
        working = working, idle = idle }
end

--- The chat a jump goes to: the one blocked longest, else the one finished longest ago; never the current chat.
---@return integer? bufnr
function M.next()
    local s = M.state()
    return s and (s.blocked[1] or s.finished[1])
end

--- Fire `User ChatAttentionChanged` if `state()` differs from what was last announced.
local function announce()
    local now = vim.inspect(M.state())
    if now == announced then return end
    announced = now
    vim.api.nvim_exec_autocmds('User', { pattern = 'ChatAttentionChanged', modeline = false })
end

--- Go to the chat `next()` names, if any: its window in the current tab, else its window in another tab, else show it
--- in the current tab, in the window of the chat shown there if there is one, as `]C` does, so that the window keeps
--- its size.
---@return integer? bufnr The chat gone to
function M.jump()
    local bufnr = M.next()
    if not bufnr then return nil end
    local tab = vim.api.nvim_get_current_tabpage()
    local wins = vim.fn.win_findbuf(bufnr)
    for _, win in ipairs(wins) do
        if vim.api.nvim_win_get_tabpage(win) == tab then
            vim.api.nvim_set_current_win(win)
            return bufnr
        end
    end
    if wins[1] then
        vim.api.nvim_set_current_tabpage(vim.api.nvim_win_get_tabpage(wins[1]))
        vim.api.nvim_set_current_win(wins[1])
        return bufnr
    end
    local ok, registry = pcall(require, 'codecompanion.interactions.shared.registry')
    local entry = ok and registry.get(bufnr)
    if not entry then return nil end
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
        local shown = registry.get(vim.api.nvim_win_get_buf(win))
        if shown and shown.interaction == 'chat' then
            shown.hide{ keep_window = true }
            entry.open{ winnr = win }
            return bufnr
        end
    end
    entry.open()
    return bufnr
end

--- Start tracking, forgetting what an earlier setup tracked; idempotent. Chats CodeCompanion already has are taken up,
--- as working if a turn of theirs is in progress.
function M.setup()
    chats, announced, focused = {}, nil, true
    local cc = package.loaded['codecompanion']
    for _, item in ipairs(cc and cc.buf_get_chat() or {}) do
        local chat = ensure(item.chat.bufnr)
        if chat then chat.working = item.chat._is_turn_active == true end
    end

    local group = vim.api.nvim_create_augroup('chat_attention', { clear = true })
    vim.api.nvim_create_autocmd('User', {
        group = group,
        pattern = vim.tbl_keys(USER),
        callback = function(args)
            USER[args.match](args.data or {})
            announce()
        end,
    })
    -- Entering a chat's window marks its finished turn seen; any change of window or tab may change which chat is
    -- current or visible.
    vim.api.nvim_create_autocmd({ 'WinEnter', 'BufEnter', 'TabEnter', 'FocusGained', 'FocusLost' }, {
        group = group,
        callback = function(args)
            if args.event == 'FocusLost' or args.event == 'FocusGained' then focused = args.event == 'FocusGained' end
            local chat = chats[vim.api.nvim_get_current_buf()]
            if chat and chat.finished and focused then chat.finished = nil end
            announce()
        end,
    })
    -- Fired while the window or buffer is still there, or, for a window opened without entering it, with that window
    -- current for the moment.
    vim.api.nvim_create_autocmd({ 'WinClosed', 'BufWinLeave', 'BufWinEnter' }, {
        group = group,
        callback = function() vim.schedule(announce) end,
    })
    vim.api.nvim_create_autocmd('BufWipeout', {
        group = group,
        callback = function(args)
            if chats[args.buf] then
                chats[args.buf] = nil
                vim.schedule(announce)
            end
        end,
    })
    announce()
end

return M
