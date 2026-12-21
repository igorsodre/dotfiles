local map = vim.keymap.set

map("x", "J", ":m '>+1<CR>gv=gv", { silent = true })
map("x", "K", ":m '<-2<CR>gv=gv", { silent = true })
map("n", "<C-a>", "ggVG")
map("n", "<leader>a", "<cmd>bprevious<CR>")
map("n", "<leader>d", "<cmd>bnext<CR>")
map("n", "<leader>h", "<cmd>split<CR>")
map("n", "<leader>v", "<cmd>vsplit<CR>")
map({ "n", "x" }, "<leader>f", function()
    vim.lsp.buf.format({ async = true })
end)

local group = vim.api.nvim_create_augroup("sodre_terminal", { clear = true })

vim.api.nvim_create_autocmd("BufWritePre", {
    group = group,
    callback = function()
        local view = vim.fn.winsaveview()
        vim.cmd([[keeppatterns %s/\s\+$//e]])
        vim.fn.winrestview(view)
    end,
})

vim.api.nvim_create_autocmd("BufReadPost", {
    group = group,
    callback = function(args)
        local mark = vim.api.nvim_buf_get_mark(args.buf, '"')
        local line_count = vim.api.nvim_buf_line_count(args.buf)
        if mark[1] > 1 and mark[1] <= line_count then
            pcall(vim.api.nvim_win_set_cursor, 0, mark)
        end
    end,
})

vim.api.nvim_create_autocmd("LspAttach", {
    group = group,
    callback = function(args)
        local opts = { buffer = args.buf }
        map("n", "gd", vim.lsp.buf.definition, opts)
        map("n", "<F12>", vim.lsp.buf.definition, opts)
        map("n", "gD", vim.lsp.buf.declaration, opts)
        map("n", "gI", vim.lsp.buf.implementation, opts)
        map("n", "gR", vim.lsp.buf.references, opts)
        map("n", "<F2>", vim.lsp.buf.rename, opts)
        map({ "n", "x" }, "<leader>ca", vim.lsp.buf.code_action, opts)
    end,
})

vim.diagnostic.config({ virtual_text = true, severity_sort = true })
