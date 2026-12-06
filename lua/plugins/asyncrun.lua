return {
    { 'skywind3000/asyncrun.vim',
        config = function()
            -- Refreshes the statusline's AsyncRun status; seamline raises when it is not set up.
            vim.g.asyncrun_exit = [[silent lua pcall(function() require'seamline'.invalidate'asyncrun' end)]]
        end,
        keys = {
            -- { '<F5>', '<cmd>AsyncRun -program=make<cr>', desc = 'Make' },
            { '<F5>', function()
                vim.api.nvim_call_function('asyncrun#run', { false, { program = 'make' }, '' })
            end, desc = 'Make' },
        },
    },
}
