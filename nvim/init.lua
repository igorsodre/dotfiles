vim.g.mapleader = ","
vim.g.maplocalleader = ","

require("sodre.options")
require("sodre.keymaps")
require("sodre.lazy")
require("sodre.textobjects").setup()

if vim.g.vscode then
    require("sodre.vscode")
else
    require("sodre.terminal")
end
