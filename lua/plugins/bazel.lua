return {
    {
        -- Fork adding `:Pesto -C <dir>`, `require'pesto'.run{}`, `User PestoBuild*` events,
        -- `build_term_height` and `build_term_toggleterm`.
        'ImmanuelHaffner/pesto.nvim',
        branch = 'dev',
        dev = true,
        dependencies = { 'ImmanuelHaffner/nvu.nvim' },
        ---@type pesto.Config
        opts = {
            build_term_height = function()
                return require'nvu.layout'.adaptive_extent{ frac = 0.15, extent = vim.o.lines, min = 5, max = 15 }
            end,
            -- As toggleterm terminal 99, listed in `<leader>ft` and `<leader>f\`.
            build_term_toggleterm = true,
        },
        -- Pesto is lazy by default (see :h lua-plugin-lazy)
        lazy = false,
    }
}
