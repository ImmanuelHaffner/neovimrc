-- Which statusline this session draws, and the hooks other modules use to refresh it, whichever it is.
--
-- `NVIM_STATUSLINE=seamline nvim` draws the seamline.nvim line of `statusline.seamline`; any other value, or none,
-- the galaxyline one. The choice is made once, at startup: galaxyline cannot be torn down in a running session.

local M = {}

---@return 'seamline'|'galaxyline'
function M.impl()
    return vim.env.NVIM_STATUSLINE == 'seamline' and 'seamline' or 'galaxyline'
end

--- Whether a search was started with `/` or `?` and not dismissed since; the search count shows only then.
M.search_active = false

local function galaxyline()
    local ok, gl = pcall(require, 'galaxyline')
    return ok and gl or nil
end

--- Redraws the statusline after state it shows changed without an event it listens to.
--- @param segment? string the seamline segment showing that state; galaxyline redraws everything anyway
function M.refresh(segment)
    if M.impl() == 'seamline' then
        if segment then
            -- Raises when seamline is not set up yet, which leaves nothing to refresh.
            pcall(require'seamline'.invalidate, segment)
        else
            vim.cmd'redrawstatus'
        end
        return
    end
    local gl = galaxyline()
    if gl then gl.load_galaxyline() end
end

--- Hides the search count until the next search.
function M.clear_search()
    M.search_active = false
    local gl = M.impl() == 'galaxyline' and galaxyline()
    if gl and gl._mysection then gl._mysection.search_active = false end
    M.refresh'search'
end

return M
