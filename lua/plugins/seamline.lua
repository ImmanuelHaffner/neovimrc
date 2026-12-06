-- Our own statusline, seamline.nvim, and the line it draws: the segments, colours, icons and separators of the
-- galaxyline line it replaced (`lua/plugins/galaxyline.lua`).
--
-- Lazy imports this file at every startup, before seamline is on the runtime path, so everything that requires
-- seamline or the theme runs inside `config`.
--
-- Two pieces of state live outside seamline, for other modules to change:
-- - `vim.g.statusline_search_active`: a search was started with `/` or `?` and not dismissed since; the search count
--   shows only then. `zen()` in `lua/keymap.lua` clears it.
-- - `vim.g.asyncrun_status`, which AsyncRun sets; `vim.g.asyncrun_exit` in `lua/plugins/asyncrun.lua` refreshes the
--   segment showing it.

local ICON = {
    remote = '\u{f0ac}',
    cwd = '\u{e5fe}',
    git = '\u{f126}',
    asyncrun = '\u{f085}',
    search = '\u{f0349}',
    macro = '\u{f044b}',
    selection = '\u{f0284}',
    cursor = '\u{f245}',
    non_ascii = '\u{f05ca}',
    crumb = '\u{e0b1}',
    -- The dark bar closing the working directory.
    bar = '\u{2590}',
}

--- The half circle closing the LSP status and the breadcrumb, and the slant opening the AsyncRun status.
local HALF_CIRCLE = { { '\u{e0b4}', ink = 'left' } }
local SLANT = { { '\u{e0ba}', ink = 'right' } }

--- Modes that show the pending command; Visual is left out because `%S` flickers there.
local SHOWCMD_MODES = {
    INSERT = true, COMMAND = true, REPLACE = true, SELECT = true, ['S-LINE'] = true, ['S-BLOCK'] = true,
    PROMPT = true, SHELL = true, OPERATOR = true,
}

--- Breadcrumb icon colours, by the icon navic gives each kind of symbol.
local function crumb_styles(c)
    return {
        ['\u{f0295} '] = { fg = c.blue },                        -- function
        ['\u{f07e2} '] = { fg = c.magenta4 },                    -- macro
        ['\u{f0317} '] = { fg = c.orange2 },                     -- namespace, class
        ['\u{f425} '] = { fg = c.orange },                       -- constructor
        ['\u{f01a7} '] = { fg = c.blue },                        -- method
        ['\u{f016a} '] = { fg = c.light_purple, bold = true },   -- array
        ['\u{f0169} '] = { fg = c.light_purple, bold = true },   -- table
        ['\u{e624} '] = { fg = c.magenta },                      -- statement
        ['\u{f002c} '] = { fg = c.orange },
    }
end

--- The remote host galaxyline showed: the Arca alias of the server port, or the host with its connection type.
local function remote_host()
    local Utils = require'utils'
    if not Utils.is_ssh_connection() and not Utils.is_client_server_connection() then return nil end
    local host = vim.fn.hostname()
    local port = tonumber((vim.v.servername or ''):match(':(%d+)$'))
    if vim.fn.isdirectory(vim.fn.expand'~/.arca') == 1 then
        if not port then return 'Arca' end
        if port >= 42137 and port < 42200 then return 'Arca[' .. (port - 42136) .. ']' end
        return 'Arca:' .. port
    end
    if port then return host .. ':' .. port end
    return Utils.is_ssh_connection() and host .. '(SSH)' or host
end

-- Buffer oddities by buffer, `{ tick, trailing_ws, mixed_indent, non_ascii }`. `search()` reads only the current
-- buffer and must not run while the statusline is drawn, so the scan runs from its own autocmds and the segment
-- reads the result.
local oddities = {}

local function scan_oddities()
    local buf = vim.api.nvim_get_current_buf()
    if vim.bo[buf].buftype ~= '' then return end
    local tick = vim.api.nvim_buf_get_changedtick(buf)
    if oddities[buf] and oddities[buf].tick == tick then return end
    local has_tab_indent = vim.fn.search([[^\t]], 'nw') ~= 0
    local has_space_indent = vim.fn.search([[^ ]], 'nw') ~= 0
    oddities[buf] = {
        tick = tick,
        trailing_ws = vim.fn.search([[\S\s\+$]], 'nw') ~= 0,
        mixed_indent = has_tab_indent and has_space_indent,
        non_ascii = vim.fn.search('[^\\x00-\\x7f]', 'nw') ~= 0,
    }
    pcall(require'seamline'.invalidate, 'oddities', buf)
end

--- The breadcrumb from item `from` on, as chunks: ` 󰊕 outer  󰆧 inner `, with `…` for the items left out.
local function crumbs(items, from, styles, sep_fg)
    local chunks = { ' ' } ---@type (string|table)[]
    if from > 1 then chunks[#chunks + 1] = { '… ' .. ICON.crumb .. ' ', fg = sep_fg } end
    for i = from, #items do
        if i > from then chunks[#chunks + 1] = { ICON.crumb .. ' ', fg = sep_fg } end
        local item = items[i]
        local style = styles[item.icon] or {}
        chunks[#chunks + 1] = { item.icon or '', fg = style.fg, bold = style.bold }
        chunks[#chunks + 1] = item.name .. ' '
    end
    return chunks
end

local function chunks_width(chunks)
    local w = 0
    for _, chunk in ipairs(chunks) do
        w = w + vim.api.nvim_strwidth(type(chunk) == 'table' and chunk[1] or chunk)
    end
    return w
end

--- The segments of both lines, by name.
local function segments()
    local S = require'seamline.segments'
    local Utils = require'utils'
    local c = require'theme'.colors()
    local styles = crumb_styles(c)
    local cwd = S.cwd()

    return {
        remote = {
            scope = 'global',
            on = {},
            provider = remote_host,
            render = function(host) return ' ' .. ICON.remote .. ' ' .. host .. ' ' end,
            hl = { fg = c.gray, bg = c.light_red, bold = true },
            priority = 65,
        },
        cwd = S.cwd{
            -- The bar is a third colour, so it is part of the segment rather than a transition.
            fit = function(path, ctx, width)
                return { ' ' .. ICON.cwd .. cwd.fit(path, ctx, width - 2):sub(1, -2), { ICON.bar, fg = c.bg } }
            end,
            hl = { fg = c.gray, bg = c.light_red, bold = true },
            priority = 90,
            shrink = 30,
        },
        mode = {
            scope = 'global',
            -- The terminal number belongs to the current buffer.
            on = { 'ModeChanged', 'BufEnter', 'TermOpen' },
            provider = function()
                local color, name = unpack(Utils.get_vim_mode_info())
                return { name = name, color = color, term = vim.b.toggle_number }
            end,
            render = function(m)
                local text = ' ' .. m.name
                if m.term then
                    text = text .. '[' .. (m.name ~= 'TERMINAL' and 'TERM ' or '') .. m.term .. ']'
                end
                return text .. ' '
            end,
            hl = function(m) return { fg = c.gray, bg = m.color, bold = true } end,
            priority = 100,
        },
        showcmd = {
            scope = 'global',
            on = 'ModeChanged',
            width = 8,
            provider = function()
                local color, name = unpack(Utils.get_vim_mode_info())
                return SHOWCMD_MODES[name] and color or nil
            end,
            render = function() return { { raw = '%S' } } end,
            hl = function(color) return { fg = c.gray, bg = color, bold = true } end,
            priority = 95,
        },
        macro = S.macro{
            render = function(reg) return '  ' .. ICON.macro .. ' recording @' .. reg .. ' ' end,
            hl = { fg = c.fg, bg = c.dark_red },
            priority = 85,
        },
        lsp = S.lsp{ hl = { fg = c.fg, bg = c.gray3 }, transition = HALF_CIRCLE, priority = 40 },
        navic = {
            on = { 'CursorMoved', 'CursorMovedI', 'CursorHold', 'BufEnter', 'InsertLeave', 'LspAttach' },
            provider = function(ctx)
                local ok, navic = pcall(require, 'nvim-navic')
                if not ok or not navic.is_available(ctx.buf) then return nil end
                local data = navic.get_data(ctx.buf)
                if not data or #data == 0 then return nil end
                local items = {}
                for i, d in ipairs(data) do items[i] = { icon = d.icon, name = d.name } end
                return items
            end,
            -- The innermost symbols are kept; outer ones give way to `…`.
            fit = function(items, _, width)
                for from = 1, #items do
                    local chunks = crumbs(items, from, styles, c.gray)
                    if chunks_width(chunks) <= width then return chunks end
                end
                return crumbs(items, #items, styles, c.gray)
            end,
            hl = { fg = c.fg, bg = c.gray3 },
            transition = HALF_CIRCLE,
            priority = 35,
        },
        git = S.git{
            icon = ICON.git,
            on = { 'DirChanged', 'FocusGained', 'BufWritePost', 'SessionLoadPost', { 'User', pattern = 'GitHead' } },
            hl = { fg = c.light_orange, bg = c.gray },
            priority = 50,
            shrink = 20,
        },
        asyncrun = {
            scope = 'global',
            on = { { 'User', pattern = { 'AsyncRunPre', 'AsyncRunStart', 'AsyncRunStop' } } },
            provider = function()
                local status = vim.g.asyncrun_status
                return status ~= nil and status ~= '' and status or nil
            end,
            render = function(status) return ' ' .. ICON.asyncrun .. ' ' .. status .. ' ' end,
            hl = { fg = c.gray, bg = c.red2 },
            transition = SLANT,
            priority = 75,
        },
        search = {
            scope = 'win',
            on = {
                { 'CmdlineEnter', pattern = { '/', '?' } },
                { 'CmdlineLeave', pattern = { '/', '?' } },
                'CursorMoved',
                'WinEnter',
            },
            provider = function(ctx)
                if not vim.g.statusline_search_active or ctx.win ~= vim.api.nvim_get_current_win() then
                    return nil
                end
                -- An incomplete pattern at the prompt, such as `\(`, raises.
                local ok, info = pcall(vim.fn.searchcount, { recompute = 1, maxcount = 0 })
                if not ok or type(info) ~= 'table' or (info.total or 0) == 0 then return nil end
                return { current = info.current, total = info.total, incomplete = info.incomplete }
            end,
            render = function(s)
                local text = (' %s %d/%d '):format(ICON.search, s.current, s.total)
                if s.incomplete == 1 then
                    text = text .. '⏳'
                elseif s.incomplete == 2 then
                    text = text .. '>'
                end
                return text
            end,
            hl = { fg = c.gray, bg = c.orange },
            priority = 80,
        },
        oddities = {
            -- Invalidated by the scan.
            on = {},
            provider = function(ctx)
                local odd = oddities[ctx.buf]
                if not odd then return nil end
                local parts = {}
                if odd.trailing_ws then parts[#parts + 1] = '␣' end
                if odd.mixed_indent then parts[#parts + 1] = '⇥' end
                if odd.non_ascii then parts[#parts + 1] = ICON.non_ascii end
                return #parts > 0 and parts or nil
            end,
            render = function(parts) return '  ' .. table.concat(parts, ' ') .. '  ' end,
            hl = { fg = c.yellow, bg = c.gray3, bold = true },
            priority = 45,
        },
        cursor = {
            scope = 'win',
            on = { 'CursorMoved', 'CursorMovedI', 'ModeChanged' },
            provider = function(ctx)
                local pos = vim.api.nvim_win_get_cursor(ctx.win)
                local value = {
                    line = pos[1],
                    col = vim.fn.virtcol({ pos[1], pos[2] + 1 }, false, ctx.win),
                    byte = pos[2] + 1,
                }
                local mode = vim.api.nvim_get_mode().mode:sub(1, 1)
                if ctx.win == vim.api.nvim_get_current_win() and (mode == 'v' or mode == 'V' or mode == '\22') then
                    value.lines = math.abs(vim.fn.line'.' - vim.fn.line'v') + 1
                    value.chars = vim.fn.wordcount().visual_chars
                end
                return value
            end,
            render = function(v)
                local text = ''
                if v.lines then text = (' %s %dL,%dC'):format(ICON.selection, v.lines, v.chars) end
                text = text .. (' %s %d,%d'):format(ICON.cursor, v.line, v.col)
                if v.col ~= v.byte then text = text .. ' (B' .. v.byte .. ')' end
                return text
            end,
            hl = { fg = c.gray, bg = c.purple3 },
            priority = 95,
        },
        percent = {
            scope = 'win',
            on = { 'CursorMoved', 'CursorMovedI', 'BufEnter', 'TextChanged', 'TextChangedI' },
            provider = function(ctx)
                local line = vim.api.nvim_win_get_cursor(ctx.win)[1]
                local total = vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(ctx.win))
                if line == 1 then return 'Top' end
                if line == total then return 'Bot' end
                return math.floor(line / total * 100) .. '%'
            end,
            -- The diagonal touches the text on both sides.
            render = function(p) return p .. ' ' end,
            hl = { fg = c.gray, bg = c.blue },
            -- The centred diagonal galaxyline drew before the percentage.
            transition = { { '\u{1fb9e}', ink = 'right' }, { '\u{1fb9c}', ink = 'left' } },
            priority = 60,
        },
    }
end

--- The options of `require'seamline'.setup`.
local function opts()
    local c = require'theme'.colors()
    return {
        fill = c.gray,
        -- Neighbours meet without a glyph, except where a segment sets its own transition.
        transitions = { left = {}, right = {} },
        segments = segments(),
        lines = {
            {
                when = function(ctx) return ctx.filetype:match'^neo%-tree' ~= nil end,
                left = { 'remote', 'cwd', 'mode', 'showcmd', 'macro' },
                right = { 'git', 'asyncrun', 'search' },
            },
            {
                left = { 'remote', 'cwd', 'mode', 'showcmd', 'macro', 'lsp', 'navic' },
                right = { 'git', 'asyncrun', 'search', 'oddities', 'cursor', 'percent' },
            },
        },
    }
end

return {
    {
        'ImmanuelHaffner/seamline.nvim',
        dev = true,
        lazy = false,
        dependencies = { 'SmiteshP/nvim-navic' },
        config = function()
            vim.o.showcmd = true
            vim.o.showcmdloc = 'statusline'
            vim.g.asyncrun_status = ''
            vim.g.statusline_search_active = false

            local group = vim.api.nvim_create_augroup('statusline-seamline', { clear = true })
            vim.api.nvim_create_autocmd('CmdlineEnter', {
                group = group,
                pattern = { '/', '?' },
                callback = function() vim.g.statusline_search_active = true end,
            })
            vim.api.nvim_create_autocmd({ 'InsertLeave', 'TextChanged', 'BufEnter', 'BufWritePost' }, {
                group = group,
                callback = scan_oddities,
            })
            vim.api.nvim_create_autocmd('BufDelete', {
                group = group,
                callback = function(args) oddities[args.buf] = nil end,
            })

            require'seamline'.setup(opts())
        end,
    },
}
