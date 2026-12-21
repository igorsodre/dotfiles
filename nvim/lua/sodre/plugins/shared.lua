local function textobj(lhs, method, ...)
    local args = { ... }
    vim.keymap.set({ "x", "o" }, lhs, function()
        require("various-textobjs")[method](unpack(args))
    end, { desc = method .. " text object" })
end

-- The plugin's one-key maps would replace Vim's own r, R, C, n, L, Q, |, !, . and g; in visual and operator modes.
local DISABLED_DEFAULTS = { "n", "gw", "C", "Q", "r", "R", "gW", "!", "|", "gG", "L", "g;", ".", "iv", "av" }

return {
    { "tpope/vim-surround" },
    { "tpope/vim-repeat" },
    { "vim-scripts/ReplaceWithRegister" },
    { "vim-scripts/argtextobj.vim" },
    {
        "chrisgrieser/nvim-various-textobjs",
        event = "VeryLazy",
        opts = { keymaps = { useDefaults = true, disabledDefaults = DISABLED_DEFAULTS } },
        config = function(_, opts)
            require("various-textobjs").setup(opts)
            textobj("iv", "subword", "inner")
            textobj("av", "subword", "outer")
        end,
    },
}
