--- Attention notifications, routed to wherever the user is looking.
---
--- A notification for a session the user is looking at is dropped.
--- If another Neovim of this user has focus, it shows the notification through its own `vim.notify`.
--- Only when no Neovim has focus does it reach the desktop.
---
--- The focused session is found through a focus file that whichever session gains focus overwrites with its pid and
--- server address, and that it removes again on losing focus if it still names it.
--- Focus events from two sessions arrive in either order, and this ownership check makes both orders end with the file
--- naming the session that has focus, or naming none.
---
--- On an Arca devbox, `notify-send` is Arca Client's shim, which forwards the notification to the laptop's desktop.
--- It takes only `<summary> [body]` (no app name; urgency, expiry and icon are ignored), so titles must name Neovim
--- themselves.
local M = {}

local focused = false
local bin
local focus_file = vim.fn.stdpath'run' .. '/nvim-notify-focus.json'
local peers = {} ---@type table<string, integer> server address -> RPC channel

local function read_focus()
    local fd = io.open(focus_file, 'r')
    if not fd then return nil end
    local ok, owner = pcall(vim.json.decode, fd:read'*a')
    fd:close()
    return ok and type(owner) == 'table' and owner or nil
end

local function claim_focus()
    if vim.v.servername == '' then return end
    -- Written aside and renamed, so a reader never sees a half-written file.
    local tmp = ('%s.%d'):format(focus_file, vim.fn.getpid())
    if vim.fn.writefile({ vim.json.encode{ pid = vim.fn.getpid(), addr = vim.v.servername } }, tmp) == 0 then
        vim.uv.fs_rename(tmp, focus_file)
    end
end

local function release_focus()
    local owner = read_focus()
    if owner and owner.pid == vim.fn.getpid() then os.remove(focus_file) end
end

local function set_focus(state)
    focused = state
    if state then claim_focus() else release_focus() end
end

--- Shown in the receiving session, so the code is sent as a string and needs nothing from this module there.
local SHOW = [[
local title, body, origin = ...
vim.schedule(function()
    vim.notify(body ~= '' and body or title, vim.log.levels.INFO, { title = ('%s (%s)'):format(title, origin) })
end)
]]

---@return boolean delivered
local function route_to(addr, title, body)
    local origin = vim.fn.fnamemodify(vim.fn.getcwd(-1, -1), ':~')
    for _ = 1, 2 do
        local ch = peers[addr]
        if not ch then
            local mode = addr:find'/' and 'pipe' or 'tcp'
            local ok, res = pcall(vim.fn.sockconnect, mode, addr, { rpc = true })
            if not ok or res == 0 then return false end
            ch, peers[addr] = res, res
        end
        -- A cached channel whose peer went away raises here; drop it and reconnect once.
        if pcall(vim.rpcnotify, ch, 'nvim_exec_lua', SHOW, { title, body, origin }) then return true end
        peers[addr] = nil
    end
    return false
end

local function desktop(title, body)
    if not bin then return end
    vim.system({ bin, title, body }, { text = true }, function(res)
        if res.code ~= 0 then
            vim.schedule(function()
                vim.notify(('notify-send failed (%d): %s'):format(res.code, vim.trim(res.stderr or '')),
                    vim.log.levels.WARN)
            end)
        end
    end)
end

--- Notify the user, unless they are looking at this Neovim anyway.
---@param title string
---@param body? string
function M.send(title, body)
    if focused then return end
    body = body or ''
    local owner = read_focus()
    if owner and owner.pid ~= vim.fn.getpid() and type(owner.addr) == 'string' then
        if vim.uv.kill(owner.pid, 0) == 0 and route_to(owner.addr, title, body) then return end
        os.remove(focus_file) -- its owner is gone or unreachable
    end
    desktop(title, body)
end

function M.setup()
    -- Only the Arca shim reaches the desktop in front of the user; a real notify-send would notify the remote host.
    local path = vim.fn.exepath'notify-send'
    bin = path ~= '' and vim.fn.resolve(path):find('/.arca-client/', 1, true) and path or nil

    -- Neovide reports focus to the remote Neovim (`nvim_ui_set_focus`), so these fire over SSH too.
    -- A session without a UI, like a headless server Neovide has detached from, has no focus whatever it last heard.
    local group = vim.api.nvim_create_augroup('DesktopNotify', { clear = true })
    local function on(event, state)
        vim.api.nvim_create_autocmd(event, { group = group, callback = function() set_focus(state()) end })
    end
    on('FocusGained', function() return true end)
    on('FocusLost', function() return false end)
    on('UIEnter', function() return true end)
    on('UILeave', function() return focused and #vim.api.nvim_list_uis() > 0 end)
    on('VimLeavePre', function() return false end)
    if #vim.api.nvim_list_uis() > 0 then set_focus(true) end
end

return M
