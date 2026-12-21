local opt = vim.opt

opt.ignorecase = true
opt.smartcase = true
opt.hlsearch = true
opt.incsearch = true
opt.scrolloff = 8
opt.number = true
opt.relativenumber = true
opt.undofile = true
opt.swapfile = false
opt.backup = false
opt.timeoutlen = 500

opt.expandtab = true
opt.tabstop = 4
opt.softtabstop = 4
opt.shiftwidth = 4
opt.smartindent = true

opt.wrap = false
opt.termguicolors = true
opt.signcolumn = "yes"
opt.colorcolumn = "120"
opt.updatetime = 250
opt.isfname:append("@-@")
opt.wildignore:append({ "*.o", "*.obj", ".git", "*.pyc", "__pycache__", "*.so", "*.swp", "*.zip", "*.db", "*.sqlite" })

local group = vim.api.nvim_create_augroup("sodre_options", { clear = true })

vim.api.nvim_create_autocmd("TextYankPost", {
    group = group,
    callback = function()
        local highlight = vim.hl.hl_op or vim.hl.on_yank
        highlight({ higroup = "IncSearch", timeout = 150 })
    end,
})
