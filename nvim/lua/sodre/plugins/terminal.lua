local function has_ui()
    return #vim.api.nvim_list_uis() > 0
end

local PARSERS = { "typescript", "tsx", "javascript", "json", "lua", "bash", "markdown", "markdown_inline" }

-- nvim-treesitter counts a language as installed when only its queries are, so the parser files are checked here.
local function missing_parsers()
    local directory = require("nvim-treesitter.config").get_install_dir("parser")
    return vim.tbl_filter(function(name)
        return vim.uv.fs_stat(vim.fs.joinpath(directory, name .. ".so")) == nil
    end, PARSERS)
end

-- install.sh puts tree-sitter in ~/.local/bin when the distro's is too old for nvim-treesitter.
local function build_parsers()
    local path = vim.env.PATH
    vim.env.PATH = vim.fn.expand("~/.local/bin") .. ":" .. (path or "")
    local ok, message = pcall(function()
        local missing = missing_parsers()
        if #missing == 0 then
            return
        end
        if vim.fn.executable("tree-sitter") == 0 then
            error("tree-sitter is not installed", 0)
        end
        require("nvim-treesitter").install(missing, { force = true }):wait(300000)
    end)
    vim.env.PATH = path
    -- install.sh searches the output for "not built", because lazy.nvim exits with 0 when a build fails.
    if not ok then
        error("syntax parsers not built: " .. tostring(message), 0)
    end
    local missing = missing_parsers()
    if #missing > 0 then
        error("syntax parsers not built: " .. table.concat(missing, ", ") .. "; see :TSLog", 0)
    end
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
        build = build_parsers,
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
