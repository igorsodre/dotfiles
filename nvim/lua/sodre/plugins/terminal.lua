local function has_ui()
    return #vim.api.nvim_list_uis() > 0
end

local specs = {
    {
        "navarasu/onedark.nvim",
        priority = 1000,
        config = function()
            require("onedark").setup({ style = "dark" })
            require("onedark").load()
        end,
    },
    {
        "mason-org/mason.nvim",
        opts = {},
    },
    {
        "mason-org/mason-lspconfig.nvim",
        dependencies = { "mason-org/mason.nvim", "neovim/nvim-lspconfig" },
        opts = function()
            return {
                ensure_installed = has_ui() and { "vtsls", "eslint", "lua_ls", "jsonls" } or {},
                automatic_enable = true,
            }
        end,
    },
    {
        "saghen/blink.cmp",
        version = "1.*",
        event = "InsertEnter",
        opts = {
            keymap = { preset = "default" },
            fuzzy = { implementation = "lua" },
            sources = { default = { "lsp", "path", "buffer" } },
        },
    },
    {
        "nvim-telescope/telescope.nvim",
        dependencies = { "nvim-lua/plenary.nvim" },
        cmd = "Telescope",
        keys = {
            { "<C-p>", "<cmd>Telescope find_files<CR>", desc = "Find files" },
            { "<leader>e", "<cmd>Telescope find_files<CR>", desc = "Find files" },
            { "<leader>b", "<cmd>Telescope buffers<CR>", desc = "Buffers" },
            { "<leader>g", "<cmd>Telescope live_grep<CR>", desc = "Search text" },
            { "<leader>*", "<cmd>Telescope grep_string<CR>", desc = "Search word under cursor" },
        },
        opts = {},
    },
    {
        "nvim-treesitter/nvim-treesitter",
        branch = "main",
        lazy = false,
        build = function()
            if vim.fn.executable("tree-sitter") == 1 then
                require("nvim-treesitter").install({ "typescript", "tsx", "javascript", "json", "lua", "bash", "markdown" }):wait(300000)
            end
        end,
        config = function()
            vim.api.nvim_create_autocmd("FileType", {
                group = vim.api.nvim_create_augroup("sodre_treesitter", { clear = true }),
                callback = function(args)
                    pcall(vim.treesitter.start, args.buf)
                end,
            })
        end,
    },
    {
        "lewis6991/gitsigns.nvim",
        event = "BufReadPre",
        opts = {},
    },
    {
        "nvim-tree/nvim-tree.lua",
        cmd = { "NvimTreeToggle", "NvimTreeFindFile" },
        keys = {
            { "<F3>", "<cmd>NvimTreeToggle<CR>", desc = "File tree" },
            { "<F4>", "<cmd>NvimTreeFindFile<CR>", desc = "Show file in tree" },
        },
        init = function()
            vim.g.loaded_netrw = 1
            vim.g.loaded_netrwPlugin = 1
        end,
        opts = {
            view = { width = 40 },
            renderer = { icons = { show = { file = false, folder = false, folder_arrow = true, git = true } } },
        },
    },
    {
        "windwp/nvim-autopairs",
        event = "InsertEnter",
        opts = {},
    },
}

-- A cond on each spec, not on the import, keeps these plugins in lazy-lock.json when Neovim runs inside VS Code.
for _, spec in ipairs(specs) do
    spec.cond = not vim.g.vscode
end

return specs
