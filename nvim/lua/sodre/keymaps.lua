local map = vim.keymap.set

-- ABNT2 dead keys turn `a and 'a into à and á, so these restore mark jumps.
local dead_key_marks = {
    ["á"] = "'a", ["à"] = "`a", ["Á"] = "'A", ["À"] = "`A",
    ["ç"] = "'c", ["Ç"] = "'C",
    ["é"] = "'e", ["è"] = "`e", ["É"] = "'E", ["È"] = "`E",
    ["í"] = "'i", ["ì"] = "`i", ["Í"] = "'I", ["Ì"] = "`I",
    ["ó"] = "'o", ["ò"] = "`o", ["Ó"] = "'O", ["Ò"] = "`O",
    ["ú"] = "'u", ["ù"] = "`u", ["Ú"] = "'U", ["Ù"] = "`U",
}
for key, jump in pairs(dead_key_marks) do
    map("n", key, jump)
end

map("n", "n", "nzzzv")
map("n", "N", "Nzzzv")
map("n", "J", "mzJ`z")
map("n", "<C-d>", "<C-d>zz")
map("n", "<C-u>", "<C-u>zz")
map("n", "Q", "<nop>")
map("n", "ds<space>", "F<space>xf<space>x")
map("n", "<leader><space>", "<cmd>nohlsearch<CR>")
map("n", "<leader>s", [[:%s/\<<C-r><C-w>\>/<C-r><C-w>/gI<Left><Left><Left>]])

map("x", "<", "<gv")
map("x", ">", ">gv")

map("x", "<leader>p", [["_dP]])
map({ "n", "x" }, "<leader>y", [["+y]])
map("n", "<leader>Y", [["+Y]])

-- vim-system-copy replacement: cp{motion} copies, cP copies the line, cv/cV paste below/above.
map({ "n", "x" }, "cp", [["+y]])
map("n", "cP", [["+yy]])
map("n", "cv", "<cmd>put +<CR>")
map("n", "cV", "<cmd>put! +<CR>")

map("i", "<C-w>", "<Esc>ea")
map("i", "<C-b>", "<Esc>bi")
map("i", "<C-o>", "<Esc>o")
map("i", "<S-CR>", "<CR><Esc>0<BS>a")

-- Only a whole ":" command is corrected, so a search for "W" or ":e W" is left alone.
for _, typo in ipairs({ "W", "Q", "Wq", "WQ", "wQ", "Wa", "Qall", "W!", "Q!", "Qall!" }) do
    vim.cmd(("cnoreabbrev <expr> %s getcmdtype() ==# ':' && getcmdline() ==# '%s' ? '%s' : '%s'"):format(typo, typo, typo:lower(), typo))
end

-- Neovim's default LSP maps (grr, gra, ...) would delay ReplaceWithRegister's gr{motion}.
for _, lhs in ipairs({ "grr", "gra", "grn", "gri", "grt", "grx" }) do
    pcall(vim.keymap.del, "n", lhs)
end
pcall(vim.keymap.del, "x", "gra")
