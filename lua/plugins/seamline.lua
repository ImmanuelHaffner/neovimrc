return {
    {
        -- Our own statusline, designed to replace galaxyline: drawn when Neovim starts with `NVIM_STATUSLINE=seamline`.
        'ImmanuelHaffner/seamline.nvim',
        dev = true,
        -- `cond`, not `enabled`: lazy treats a disabled plugin as unused, so `:Lazy clean` would delete the working
        -- copy, while a plugin that fails `cond` stays installed.
        cond = function() return require'statusline'.impl() == 'seamline' end,
        lazy = false,
        dependencies = { 'SmiteshP/nvim-navic' },
        config = function() require'statusline.seamline'.setup() end,
    },
}
