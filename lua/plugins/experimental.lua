-- The AI factory (`:Factory`), which lives in my personal experiments repository and is loaded from its working
-- copy.  The repository is private, so this entry names only where the copy lives, and is enabled only on machines
-- that have it.
local dir = vim.fn.expand('~/experimental-immanuel-haffner/nvim')
-- Arca tooling creates `~/.arca` on its devboxes.
local arca = vim.uv.fs_stat(vim.fn.expand('~/.arca')) ~= nil

return {
    {
        name = 'factory',
        dir = dir,
        enabled = vim.uv.fs_stat(dir) ~= nil,
        cmd = { 'Factory' },
        -- On an Arca, loaded at startup, so that the statusline's `factory` segment shows what wants attention and the
        -- follower checks reviews and incidents from the start; elsewhere only on `:Factory`, since every editor that
        -- loads it asks GitHub and PagerDuty at each interval.
        event = arca and 'VeryLazy' or nil,
        -- Passed to require'factory'.setup; a task keeps what it was started with, so edits apply to new tasks only.
        opts = function()
            -- Diagrams drawn by our beautiful-mermaid fork (declared and built in `mcphub.lua`), once built; until
            -- then nil, which looks in node's global modules, where nothing is installed on purpose (upstream hangs on
            -- diagrams the fork fixed), so diagrams show as their source.
            local bm = require'lazy.core.config'.plugins['beautiful-mermaid']
            local bm_module = bm and vim.fs.joinpath(bm.dir, 'dist/index.js')
            if not (bm_module and vim.uv.fs_stat(bm_module)) then bm_module = nil end
            return {
                -- Seconds between checks of a finished review's PR for merges and answers; false turns them off.
                follow = { interval = 600 },
                -- Seconds between asking what awaits me (reviews requested of me; PagerDuty incidents assigned to me;
                -- the SEVs of our products and the tickets that are mine), listed under Available, the tickets
                -- only counted; false turns it off.  PagerDuty and Jira are read through the MCP hub, where it hosts
                -- their servers.
                offers = { interval = 600, sources = { 'databricks.searches', 'databricks.pagerduty' } },
                modules = {
                    -- The Jira searches.  The factory notifies a new SEV0, or SEV1 of a Mission Critical customer, of
                    -- our products at once (`alerts`, over the module's defaults), and counts the tickets not done that
                    -- are assigned to me, that I watch, or that no one has taken in our scope (`tickets`), by the group
                    -- of their state: open, active, or waiting on a deployment, a postmortem review or someone else.
                    ['databricks.searches'] = {
                        -- The Quercus team's products, by project, any condition making a ticket ours.
                        scopes = {
                            ES = {
                                -- Eng-Team: Quercus.  Scan API and quercus-cp have no component of their own.
                                'cf[14623] = 45408',
                                -- ES Component: DBSQLCP.ResultCache, SafeSpark.FilteringService,
                                -- Storage.QuercusMaterialization.
                                'cf[18150] in (20682, 20735, 56644)',
                                -- ES Related Components, which catch tickets another team owns that involve ours:
                                -- the same three.
                                'cf[18152] in (22606, 22654, 56652)',
                            },
                            SASP = 'labels = quercus',
                            -- Component: Query Result Cache.
                            SC = 'component = 26495',
                        },
                        -- Support tickets, which an ES ticket is cloned from, are the backline's, not mine.
                        ignore = { 'SUP' },
                    },
                    -- The ticket glyph in the blue of the statusline's ticket counts.
                    ['databricks.jira'] = { hl = { fg = require'theme'.colors().blue15 } },
                },
                workspaces = {
                    reviews = '~/Documents/databricks/pr-reviews',
                },
                -- `snapshots`: each review's agents here and its findings browser read the PR's head in a gitfold
                -- snapshot of its own, held through `wt snapshot`, side by side, instead of taking turns with the review
                -- worktree, which then only receives the PR's refs.
                worktrees = {
                    universe = { reviews = '~/worktrees/universe/pr-reviews', snapshots = true },
                    runtime = { reviews = '~/worktrees/runtime/pr-reviews', snapshots = true },
                },
                tasks = {
                    -- `on`: steps whose agents run on an arclet of the task's own.  Only the panel and the judge right
                    -- after it gain from one: the drafter and the verifier are single short agents, and an arclet that
                    -- stopped while the task waited for me has to fetch the PR again first.
                    review = { jobs = 8, isaac = true, on = { agents = 'arclet', synthesis = 'arclet' } },
                },
                mermaid = { module = bm_module },
            }
        end,
    },
}
