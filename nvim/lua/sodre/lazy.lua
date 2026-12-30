local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
local lockfile = vim.fn.stdpath("config") .. "/lazy-lock.json"

local function locked_commit()
    local read, lines = pcall(vim.fn.readfile, lockfile)
    local parsed, lock = pcall(vim.json.decode, read and table.concat(lines, "\n") or "")
    local entry = parsed and type(lock) == "table" and lock["lazy.nvim"]
    local commit = type(entry) == "table" and entry.commit
    return type(commit) == "string" and commit or nil
end

-- Git sets these variables when Neovim is its commit editor, and git here would then change that repository.
-- Git's background maintenance would write to the new clone while it is moved.
local function run_git(...)
    local output = vim.fn.system({
        "env", "-u", "GIT_DIR", "-u", "GIT_WORK_TREE", "-u", "GIT_INDEX_FILE",
        "git", "-c", "maintenance.auto=false", "-c", "gc.auto=0", ...
    })
    return vim.v.shell_error == 0, output
end

-- lazy.nvim writes the commit it runs from into the lock file, so a new machine has to start from the locked one.
-- The clone is moved into place only when it is complete, so the next start tries again after a failure.
local function install_lazy()
    local clone = vim.fn.stdpath("data") .. "/lazy.nvim.new"
    vim.fn.delete(clone, "rf")
    local ok, output = run_git("clone", "--filter=blob:none", "--branch=stable", "https://github.com/folke/lazy.nvim.git", clone)
    if not ok then return "Failed to clone lazy.nvim:\n" .. output end
    local commit = locked_commit()
    if commit then
        ok, output = run_git("-C", clone, "checkout", "--quiet", commit)
        if not ok then return "Failed to check out lazy.nvim " .. commit .. " from " .. lockfile .. ":\n" .. output end
    end
    vim.fn.mkdir(vim.fs.dirname(lazypath), "p")
    local moved, reason = vim.uv.fs_rename(clone, lazypath)
    if not moved then return "Failed to move lazy.nvim into place: " .. reason end
end

if not vim.uv.fs_stat(lazypath) then
    local problem = install_lazy()
    if problem then
        vim.api.nvim_echo({ { problem, "ErrorMsg" } }, true, {})
        return
    end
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
