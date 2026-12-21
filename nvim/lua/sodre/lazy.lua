local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not vim.uv.fs_stat(lazypath) then
    local out = vim.fn.system({
        "git", "clone", "--filter=blob:none", "--branch=stable",
        "https://github.com/folke/lazy.nvim.git", lazypath,
    })
    if vim.v.shell_error ~= 0 then
        vim.api.nvim_echo({ { "Failed to clone lazy.nvim:\n" .. out, "ErrorMsg" } }, true, {})
        return
    end
end
vim.opt.rtp:prepend(lazypath)

require("lazy").setup({
    spec = {
        { import = "sodre.plugins.shared" },
        { import = "sodre.plugins.terminal" },
    },
    lockfile = vim.fn.stdpath("config") .. "/lazy-lock.json",
    install = { missing = true, colorscheme = { "onedark", "habamax" } },
    checker = { enabled = false },
    change_detection = { enabled = false },
    rocks = { enabled = false },
})
