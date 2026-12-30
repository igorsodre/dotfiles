local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
local lockfile = vim.fn.stdpath("config") .. "/lazy-lock.json"

-- lazy.nvim writes the commit it runs from into the lock file, so a new machine has to start from the locked one.
local function checkout_locked_commit()
    local read, lines = pcall(vim.fn.readfile, lockfile)
    local parsed, lock = pcall(vim.json.decode, read and table.concat(lines, "\n") or "")
    local commit = parsed and vim.tbl_get(lock, "lazy.nvim", "commit")
    if not commit then return end
    local out = vim.fn.system({ "git", "-C", lazypath, "checkout", "--quiet", commit })
    if vim.v.shell_error ~= 0 then
        vim.api.nvim_echo({ { "Failed to check out the locked lazy.nvim:\n" .. out, "WarningMsg" } }, true, {})
    end
end

if not vim.uv.fs_stat(lazypath) then
    local out = vim.fn.system({
        "git", "clone", "--filter=blob:none", "--branch=stable",
        "https://github.com/folke/lazy.nvim.git", lazypath,
    })
    if vim.v.shell_error ~= 0 then
        vim.api.nvim_echo({ { "Failed to clone lazy.nvim:\n" .. out, "ErrorMsg" } }, true, {})
        return
    end
    checkout_locked_commit()
end
vim.opt.rtp:prepend(lazypath)

require("lazy").setup({
    spec = {
        { import = "sodre.plugins.shared" },
        { import = "sodre.plugins.terminal" },
    },
    lockfile = lockfile,
    install = { missing = true, colorscheme = { "onedark", "habamax" } },
    checker = { enabled = false },
    change_detection = { enabled = false },
    rocks = { enabled = false },
})
