--- Desktop notifications from a remote Neovim through the Arca Client bridge.
---
--- On an Arca devbox, `notify-send` is Arca Client's shim, which forwards the notification to the laptop's desktop.
--- It takes only `<summary> [body]` (no app name; urgency and icon are ignored), so titles must name Neovim themselves.
local M = {}

local focused = true
local bin

--- Notify the desktop, unless Neovim has focus and the user is looking at it anyway.
---@param title string
---@param body? string
function M.send(title, body)
    if focused or not bin then return end
    vim.system({ bin, title, body or '' }, { text = true }, function(res)
        if res.code ~= 0 then
            vim.schedule(function()
                vim.notify(('notify-send failed (%d): %s'):format(res.code, vim.trim(res.stderr or '')),
                    vim.log.levels.WARN)
            end)
        end
    end)
end

function M.setup()
    -- Only the Arca shim reaches the desktop in front of the user; a real notify-send would notify the remote host.
    local path = vim.fn.exepath'notify-send'
    bin = path ~= '' and vim.fn.resolve(path):find('/.arca-client/', 1, true) and path or nil

    -- Neovide reports focus to the remote Neovim (`nvim_ui_set_focus`), so these fire over SSH too.
    local group = vim.api.nvim_create_augroup('DesktopNotify', { clear = true })
    vim.api.nvim_create_autocmd('FocusLost', { group = group, callback = function() focused = false end })
    vim.api.nvim_create_autocmd('FocusGained', { group = group, callback = function() focused = true end })
end

return M
