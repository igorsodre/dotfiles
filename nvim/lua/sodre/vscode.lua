local vscode = require("vscode")
local map = vim.keymap.set

vim.g.clipboard = vim.g.vscode_clipboard

local function action(name)
    return function()
        vscode.action(name)
    end
end

-- `=` would run VS Code's formatter here, so the IdeaVim gv=gv tail is left out.
map("x", "J", ":m '>+1<CR>gv", { silent = true })
map("x", "K", ":m '<-2<CR>gv", { silent = true })

-- VS Code sends Ctrl+I as its own key; in a terminal it is Tab, so this map lives here only.
map("i", "<C-i>", "<Esc>O")

map("n", "<leader>a", action("workbench.action.previousEditor"))
map("n", "<leader>d", action("workbench.action.nextEditor"))
map("n", "<leader>h", action("workbench.action.splitEditorDown"))
map("n", "<leader>v", action("workbench.action.splitEditorRight"))
map("n", "<leader>f", action("editor.action.formatDocument"))
map("x", "<leader>f", action("editor.action.formatSelection"))
