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
-- - The Factory's summary of what wants attention, `require'factory.ui'.summary()`, which the `factory` segment shows
--   once lazy has loaded the factory (at startup on an Arca), refreshed by its `User FactoryChanged`.
-- - Which CodeCompanion chats need the user, `require'chat_attention'.state()`, which the `chats` segment shows,
--   refreshed by its `User ChatAttentionChanged`.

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
    -- nf-fa-industry: nf-md-factory (U+F0247) draws as another icon where a font before the symbols font claims it.
    factory = '\u{f275}',
    -- nf-fa-comments
    chats = '\u{f086}',
    -- The dark bar closing the working directory.
    bar = '\u{2590}',
}

--- The half circle closing the LSP status and the breadcrumb, the one opening the git branch, and the slant opening
--- the AsyncRun status.
local HALF_CIRCLE = { { '\u{e0b4}', ink = 'left' } }
local HALF_CIRCLE_OPEN = { { '\u{e0b6}', ink = 'right' } }
local SLANT = { { '\u{e0ba}', ink = 'right' } }

--- Modes that never show the pending command: in Visual `%S` holds the selection size, which `cursor` shows already.
local SHOWCMD_HIDDEN = { VISUAL = true, ['V-LINE'] = true, ['V-BLOCK'] = true, TERMINAL = true }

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

--- The branch, its divergence from upstream and the counts of changes, from one asynchronous `git status`. Untracked
--- files are left out, since walking for them takes seconds in the large Databricks checkouts.
local function git_status(ctx, done)
    if vim.fn.isdirectory(ctx.cwd) == 0 then return done(nil) end
    local cmd = { 'git', '--no-optional-locks', 'status', '--porcelain=v2', '--branch', '--untracked-files=no' }
    local ok, proc = pcall(vim.system, cmd, { cwd = ctx.cwd, text = true }, function(r)
        -- Outside a repository.
        if r.code ~= 0 then return done(nil) end
        local s = { ahead = 0, behind = 0, staged = 0, unstaged = 0, conflicts = 0 }
        local oid
        for line in r.stdout:gmatch'[^\n]+' do
            local key, val = line:match'^# branch%.(%S+) (.*)$'
            if key == 'oid' then
                oid = val
            elseif key == 'head' then
                s.head = val
            elseif key == 'ab' then
                local a, b = val:match'^%+(%d+) %-(%d+)$'
                if a then s.ahead, s.behind = tonumber(a), tonumber(b) end
            elseif line:match'^u ' then
                s.conflicts = s.conflicts + 1
            else
                local x, y = line:match'^[12] (.)(.)'
                if x and x ~= '.' then s.staged = s.staged + 1 end
                if y and y ~= '.' then s.unstaged = s.unstaged + 1 end
            end
        end
        if s.head == '(detached)' then s.head = 'HEAD detached at ' .. (oid or ''):sub(1, 7) end
        done(s)
    end)
    if not ok then return done(nil, proc) end
    return { kill = function() proc:kill(15) end }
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

--- The spinner of the Factory's busy count, the one its tab turns.
local SPIN = { '⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏' }

--- Which count of the Factory's segment an offer goes to, by what offers it; an offer of any other kind is counted
--- under its own glyph.
local FACTORY_OFFER = {
    ['databricks.searches'] = function() return 'sev' end,
    ['databricks.pagerduty'] = function(g) return g.urgent and 'paging' or 'acked' end,
    pr_review = function(g)
        if g.label ~= 'for you' then return 'team' end
        return g.dim and 'you_draft' or 'you'
    end,
    self_review = function() return 'self' end,
}

--- What the Factory's segment counts, in its order, each `{ name, glyph, attention?, idle?, drafts? }`: what wants
--- attention shows longest and names the headline's item, what only runs or is done goes first, and the drafts among
--- a count, which want no attention, follow it in parentheses, under the name `drafts`. Nerd Font icons carry a space
--- of their own, since terminals draw them wider than the one cell Neovim gives them; the busy count's glyph is the
--- spinner's frame.
local FACTORY_COUNTS = {
    { 'sev', '\u{f071} ', attention = true },  -- nf-fa-warning
    { 'paging', '\u{f0f3} ', attention = true },  -- nf-fa-bell
    { 'acked', '\u{f0f3} ' },
    { 'failed', '✗', attention = true },
    { 'waiting', '\u{f03e4} ', attention = true },  -- nf-md-pause
    { 'news', '\u{f112} ', attention = true },  -- nf-fa-reply
    { 'you', '\u{f007} ', attention = true, drafts = 'you_draft' },  -- nf-fa-user
    { 'team', '\u{f0c0} ' },  -- nf-fa-users
    { 'self', '\u{f45e} ' },  -- nf-oct-checklist
    { 'tickets', '\u{f0303} ' },  -- nf-md-jira
    { 'busy', idle = true },
    { 'done', '✓', idle = true },
}

--- How long the headline's title may be, in cells.
local FACTORY_TITLE = 35

--- The groups of the tickets' states, in the order their counts show, e.g. `53/25/4`; a group the Factory names besides
--- follows them.
local FACTORY_TICKETS = { 'open', 'active', 'waiting' }

--- The Factory's summary as the segment counts it: `n` and `first`, the count and the item to look at first by the
--- names of `FACTORY_COUNTS`, `extra`, the offers of other kinds, and the spinner's frame while a task runs. Nothing
--- until lazy has loaded the factory, since requiring it here would load it, and start its follower, in every editor;
--- and nothing while nothing counts.
local function factory_summary()
    local ui = package.loaded['factory.ui']
    if not ui then return nil end
    local s = ui.summary()
    local n, first, extra = {}, {}, {}
    local function add(name, k, item)
        n[name], first[name] = (n[name] or 0) + k, first[name] or item
    end
    for _, tier in ipairs{ 'failed', 'waiting', 'news', 'busy', 'done' } do
        if s.counts[tier] > 0 then add(tier, s.counts[tier], s.first[tier]) end
    end
    for _, g in ipairs(s.offers) do
        local name = FACTORY_OFFER[g.kind] and FACTORY_OFFER[g.kind](g)
        if name then add(name, g.n, g.first) else extra[#extra + 1] = g end
    end
    -- The tickets, a count per group, every group of `FACTORY_TICKETS` shown, so that each count keeps its place.
    local groups = {}
    for _, g in ipairs(s.tickets or {}) do
        groups[g.label] = (groups[g.label] or 0) + g.n
        first.tickets = first.tickets or g.first
    end
    local tickets
    if next(groups) then
        tickets = {}
        for _, name in ipairs(FACTORY_TICKETS) do
            tickets[#tickets + 1] = { name, groups[name] or 0 }
            groups[name] = nil
        end
        local others = vim.tbl_keys(groups)
        table.sort(others)
        for _, name in ipairs(others) do tickets[#tickets + 1] = { name, groups[name] } end
        n.tickets = table.concat(vim.tbl_map(function(t) return t[2] end, tickets), '/')
    end
    if not next(n) and #extra == 0 then return nil end
    return { n = n, first = first, extra = extra, tickets = tickets,
        frame = n.busy and SPIN[math.floor(vim.uv.now() / 100) % #SPIN + 1] }
end

--- `text` cut to `cells`, ending in `…` where it was cut.
local function truncate(text, cells)
    if vim.api.nvim_strwidth(text) <= cells then return text end
    local out, w = {}, 0
    for _, ch in ipairs(vim.fn.split(text, [[\zs]])) do
        local cw = vim.api.nvim_strwidth(ch)
        if w + cw > cells - 1 then break end
        out[#out + 1], w = ch, w + cw
    end
    return table.concat(out) .. '…'
end

--- `color`, `#rrggbbaa`, laid over `under`, `#rrggbb`: the colour it shows as there.
local function blend(color, under)
    local a = tonumber(color:sub(8, 9), 16) / 255
    local out = '#'
    for i = 2, 6, 2 do
        local x, y = tonumber(color:sub(i, i + 1), 16), tonumber(under:sub(i, i + 1), 16)
        out = out .. ('%02x'):format(math.floor(x * a + y * (1 - a) + 0.5))
    end
    return out
end

--- The Factory's segment: a count for each thing `FACTORY_COUNTS` names, in its own colour on a dark slate blue, the
--- icon in the colour of the most urgent, and that item's title. Narrower, it gives up the title, then the counts of
--- what only runs or is done, then those of what wants no attention, then all but their total.
local function factory_segment(c)
    -- Apart from the buffer and from the oddities segment, its neighbour when nothing runs and no search shows.
    local bg = c.incremental_search_blue
    local dim_red = blend(c.red3, bg)
    local color = {
        sev = c.red, paging = c.red, acked = dim_red, failed = dim_red, waiting = c.gray6, news = c.orange,
        you = c.yellow4, team = c.cyan4, self = c.magenta, tickets = c.blue15, busy = c.light_blue, done = c.green2,
    }
    -- How a group's ticket count stands out from the others, which show in the tickets' colour: the tickets in progress
    -- bold, those waiting on someone else muted, as tasks at a gate are.
    local ticket_style = { active = { bold = true }, waiting = { fg = c.gray6 } }
    local function count(name, glyph, k)
        return { glyph .. k .. ' ', fg = color[name] or c.fg, bold = (name == 'sev' or name == 'paging') or nil,
            click = name }
    end
    -- The item to name first, and the count it belongs to.
    local function top(v)
        for _, def in ipairs(FACTORY_COUNTS) do
            if def.attention and v.n[def[1]] then return def, v.first[def[1]] end
        end
    end
    local clicks = {
        factory = function() require'factory.ui'.toggle() end,
        top = function(v) require'factory.ui'.reveal(select(2, top(v))) end,
        extra = function(v) require'factory.ui'.reveal(v.extra[1].first) end,
    }
    for _, def in ipairs(FACTORY_COUNTS) do
        for _, name in ipairs{ def[1], def.drafts } do
            clicks[name] = function(v) require'factory.ui'.reveal(v.first[name]) end
        end
    end
    return {
        scope = 'global',
        -- The timer catches what a runner changes, which tells no editor; the event, what this editor learns.
        on = { { 'User', pattern = 'FactoryChanged' } },
        every = function(v) return v and v.frame and 100 or 5000 end,
        provider = factory_summary,
        render = function(v)
            local def, item = top(v)
            local lead = { { ' ' .. ICON.factory .. '  ', fg = def and color[def[1]] or c.fg, click = 'factory' } }
            local function counts(keep)
                local out = vim.deepcopy(lead)
                for _, d in ipairs(FACTORY_COUNTS) do
                    local k = v.n[d[1]]
                    -- Drafts show wherever what wants no attention does, `keep({})`.
                    local drafts = d.drafts and keep({}) and v.n[d.drafts]
                    if drafts then
                        out[#out + 1] = { d[2] .. (k or ''), fg = color[d[1]], click = d[1] }
                        out[#out + 1] = { '(' .. drafts .. ') ', fg = c.gray6, click = d.drafts }
                    elseif d[1] == 'tickets' and k and keep(d) then
                        out[#out + 1] = { d[2], fg = color.tickets, click = 'tickets' }
                        for i, t in ipairs(v.tickets) do
                            local style = ticket_style[t[1]] or {}
                            out[#out + 1] = { tostring(t[2]) .. (i == #v.tickets and ' ' or ''),
                                fg = style.fg or color.tickets, bold = style.bold, click = 'tickets' }
                            if i < #v.tickets then
                                out[#out + 1] = { '/', fg = color.tickets, click = 'tickets' }
                            end
                        end
                    elseif k and keep(d) then
                        out[#out + 1] = count(d[1], d[2] or v.frame, k)
                    end
                    if d[1] == 'self' and keep({}) then
                        for _, g in ipairs(v.extra) do
                            out[#out + 1] = { g.glyph .. ' ' .. g.n .. ' ', fg = g.hl, click = 'extra' }
                        end
                    end
                end
                return out
            end
            local all = counts(function() return true end)
            -- Each variant narrower than the one before; one no narrower would never be chosen.
            local variants = {}
            local function offer(content)
                if #variants == 0 or chunks_width(content) < chunks_width(variants[#variants]) then
                    variants[#variants + 1] = content
                end
            end
            if item then
                local headline = vim.deepcopy(all)
                headline[#headline + 1] = { '│ ', fg = c.gray6 }
                headline[#headline + 1] = { def[2], fg = color[def[1]], click = 'top' }
                headline[#headline + 1] = { truncate(item.title, FACTORY_TITLE) .. ' ', click = 'top' }
                offer(headline)
            end
            offer(all)
            offer(counts(function(d) return not d.idle end))
            offer(counts(function(d) return d.attention end))
            if def then
                local total = 0
                for _, d in ipairs(FACTORY_COUNTS) do
                    if d.attention then total = total + (v.n[d[1]] or 0) end
                end
                local short = vim.deepcopy(lead)
                short[#short + 1] = count(def[1], def[2], total)
                offer(short)
            end
            offer(lead)
            return { variants = variants }
        end,
        hl = { fg = c.fg, bg = bg },
        on_click = clicks,
        transition = SLANT,
        priority = 70,
        shrink = 25,
    }
end

--- What the chats segment counts, in its order, each `{ name, glyph }`; the first two want the user, the others are
--- for the record. Nerd Font icons carry a space of their own, as in `FACTORY_COUNTS`.
local CHAT_COUNTS = {
    { 'blocked', '\u{f256} ' },  -- nf-fa-hand_paper_o
    { 'finished', '✓' },
    { 'working', '⠹' },
    { 'idle', '·' },
}

--- The CodeCompanion chats: the icon, tinted by what wants the user most; where the current chat stands among them;
--- and how many are blocked on the user, finished unseen, working and idle. The position says by its colour where the
--- chat is: `3` bold and `/5` dimmed with chat 3 in the current window, `3/5` dimmed with it only shown in this tab,
--- a plain `5` with no chat in this tab. Narrower, it gives up the working and idle counts, then the position and all
--- but the most urgent count, then that. A click goes to the chat that needs the user most, if any.
---
--- A single chat has no position and no counts: a `1`, bold in the current window and dimmed elsewhere, after the
--- glyph of what it is doing, if anything; while it works, a spinner.
local function chats_segment(c)
    local style = {
        blocked = { fg = c.red, bold = true }, finished = { fg = c.green2 }, working = { fg = c.light_blue },
        idle = { fg = c.gray6 },
    }
    local dim = { fg = c.gray6 }
    return {
        scope = 'global',
        on = { { 'User', pattern = 'ChatAttentionChanged' } },
        every = function(s) return s and s.frame and 100 or nil end,
        provider = function()
            local ok, tracker = pcall(require, 'chat_attention')
            local s = ok and tracker.state() or nil
            if s and #s.chats == 1 and s.working > 0 then s.frame = SPIN[math.floor(vim.uv.now() / 100) % #SPIN + 1] end
            return s
        end,
        render = function(s)
            local n = { blocked = #s.blocked, finished = #s.finished, working = s.working, idle = s.idle }
            local urgent
            for _, d in ipairs(CHAT_COUNTS) do
                if not urgent and n[d[1]] > 0 and d[1] ~= 'idle' then urgent = d end
            end
            local icon = { ' ' .. ICON.chats .. ' ', fg = urgent and style[urgent[1]].fg or c.fg }
            local total = #s.chats
            if total == 1 then
                local one = s.current and { '1 ', fg = c.white, bold = true } or { '1 ', fg = dim.fg }
                local glyph = urgent and (urgent[1] == 'working' and s.frame or urgent[2])
                local full = { icon }
                if glyph then full[#full + 1] = { glyph, fg = style[urgent[1]].fg, bold = style[urgent[1]].bold } end
                full[#full + 1] = one
                return { variants = { full, { icon } } }
            end
            local position
            if s.current then
                position = { { tostring(s.current), fg = c.white, bold = true }, { '/' .. total .. ' ', fg = dim.fg } }
            elseif s.visible then
                position = { { s.visible .. '/' .. total .. ' ', fg = dim.fg } }
            else
                position = { total .. ' ' }
            end
            local function count(d)
                return { d[2] .. n[d[1]] .. ' ', fg = style[d[1]].fg, bold = style[d[1]].bold }
            end
            local function with_counts(upto)
                local out = { icon, unpack(position) }
                for i = 1, upto do
                    if n[CHAT_COUNTS[i][1]] > 0 then out[#out + 1] = count(CHAT_COUNTS[i]) end
                end
                return out
            end
            local variants = { with_counts(#CHAT_COUNTS) }
            local attention = with_counts(2)
            if chunks_width(attention) < chunks_width(variants[1]) then variants[#variants + 1] = attention end
            if urgent and urgent[1] ~= 'working' then variants[#variants + 1] = { icon, count(urgent) } end
            variants[#variants + 1] = { icon }
            return { variants = variants }
        end,
        hl = { fg = c.fg, bg = c.dark_purple },
        on_click = function() require'chat_attention'.jump() end,
        transition = SLANT,
        priority = 70,
        shrink = 25,
    }
end

--- The segments of both lines, by name.
local function segments()
    local S = require'seamline.segments'
    local Utils = require'utils'
    local c = require'theme'.colors()
    local styles = crumb_styles(c)

    return {
        remote = {
            scope = 'global',
            on = {},
            provider = remote_host,
            -- No trailing space: the working directory, which always outlasts this segment, opens with one.
            render = function(host) return ' ' .. ICON.remote .. ' ' .. host end,
            hl = { fg = c.gray, bg = c.light_red, bold = true },
            priority = 65,
        },
        cwd = S.cwd{
            -- The bar is a third colour, so it is part of the segment rather than a transition.
            fit = function(path, _, width)
                -- Four cells are the spaces, the icon and the bar.
                local short = Utils.shorten_absolute_path(path, width - 4)
                return { ' ' .. ICON.cwd .. ' ' .. short, { ICON.bar, fg = c.bg } }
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
            -- Volatile: no event fires as a count or an operator is typed, but Neovim redraws the statusline whenever
            -- `%S` changes. Read as text rather than passed through raw, it needs no slot and takes only its width.
            scope = 'win',
            provider = function(ctx)
                if ctx.win ~= vim.api.nvim_get_current_win() then return nil end
                local color, name = unpack(Utils.get_vim_mode_info())
                if SHOWCMD_HIDDEN[name] then return nil end
                local text = vim.api.nvim_eval_statusline('%S', {}).str
                return text ~= '' and { text = text, color = color } or nil
            end,
            render = function(v) return v.text .. ' ' end,
            hl = function(v) return { fg = c.gray, bg = v and v.color, bold = true } end,
            priority = 95,
        },
        macro = S.macro{
            -- A pill. Its caps are chunks on the fill rather than a transition, because a segment's one `transition`
            -- is drawn at both boundaries of a centre segment.
            render = function(reg)
                return {
                    { '\u{e0b6}', fg = c.dark_red, bg = c.gray },
                    ' ' .. ICON.macro .. ' recording @' .. reg .. ' ',
                    { '\u{e0b4}', fg = c.dark_red, bg = c.gray },
                }
            end,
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
            -- `GitSignsChanged`: gitsigns staged or reset a hunk.
            on = {
                'DirChanged', 'FocusGained', 'BufWritePost', 'SessionLoadPost',
                { 'User', pattern = { 'GitHead', 'GitSignsChanged' } },
            },
            provider = git_status,
            -- The symbols of the powerlevel10k prompt: ahead, behind, staged, unstaged, conflicted.
            render = function(s)
                local head = ' ' .. ICON.git .. ' ' .. s.head .. ' '
                local counts = {}
                local function add(n, symbol, fg)
                    if n > 0 then counts[#counts + 1] = { symbol .. n .. ' ', fg = fg } end
                end
                add(s.ahead, '⇡', c.cyan2)
                add(s.behind, '⇣', c.cyan2)
                add(s.staged, '+', c.green)
                add(s.unstaged, '!', c.yellow)
                add(s.conflicts, '~', c.red)
                local variants = {}
                if #counts > 0 then variants[1] = { head, unpack(counts) } end
                variants[#variants + 1] = head
                variants[#variants + 1] = ' ' .. ICON.git .. ' '
                return { variants = variants }
            end,
            hl = { fg = c.light_orange, bg = c.gray3 },
            transition = HALF_CIRCLE_OPEN,
            priority = 50,
            shrink = 20,
        },
        factory = factory_segment(c),
        chats = chats_segment(c),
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
                -- Both numbers take the total's digits, so stepping through the matches keeps the width.
                local digits = #tostring(s.total)
                local text = (' %s %' .. digits .. 'd/%d '):format(ICON.search, s.current, s.total)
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
            hl = { fg = c.yellow, bg = c.visual, bold = true },
            priority = 45,
        },
        cursor = {
            scope = 'win',
            on = {
                'CursorMoved', 'CursorMovedI', 'ModeChanged', 'BufEnter', 'TextChanged', 'TextChangedI', 'WinResized',
            },
            provider = function(ctx)
                local pos = vim.api.nvim_win_get_cursor(ctx.win)
                local value = {
                    line = pos[1],
                    col = vim.fn.virtcol({ pos[1], pos[2] + 1 }, false, ctx.win),
                    byte = pos[2] + 1,
                    line_w = #tostring(vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(ctx.win))),
                    col_w = #tostring(vim.api.nvim_win_get_width(ctx.win)),
                }
                local mode = vim.api.nvim_get_mode().mode:sub(1, 1)
                if ctx.win == vim.api.nvim_get_current_win() and (mode == 'v' or mode == 'V' or mode == '\22') then
                    value.lines = math.abs(vim.fn.line'.' - vim.fn.line'v') + 1
                    value.chars = vim.fn.wordcount().visual_chars
                end
                return value
            end,
            -- The padded variant keeps the position at one width, so the segments left of it stay put while the cursor
            -- moves; its padding is the first width given up when the line runs short.
            render = function(v)
                local sel = v.lines and (' %s %dL,%dC'):format(ICON.selection, v.lines, v.chars) or ''
                local byte = v.col ~= v.byte and ' (B' .. v.byte .. ')' or ''
                local function at(line_w, col_w)
                    return sel .. (' %s %' .. line_w .. 'd,%-' .. col_w .. 'd'):format(ICON.cursor, v.line, v.col) .. byte
                end
                return { variants = { at(v.line_w, v.col_w), at(1, 1) } }
            end,
            hl = { fg = c.gray, bg = c.purple3 },
            priority = 95,
            shrink = 10,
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
                left = { 'remote', 'cwd', 'mode', 'showcmd' },
                center = { 'macro' },
                right = { 'git', 'chats', 'factory', 'asyncrun', 'search' },
            },
            {
                left = { 'remote', 'cwd', 'mode', 'showcmd', 'lsp', 'navic' },
                center = { 'macro' },
                right = { 'git', 'chats', 'factory', 'asyncrun', 'search', 'oddities', 'cursor', 'percent' },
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
