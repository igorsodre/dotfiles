-- Headless checks for the shared Neovim config. Run: nvim --headless -c "luafile check.lua" -- <fixture.ts>
local failures = {}

local function check(name, ok, detail)
    if ok then
        print("ok   " .. name)
    else
        print("FAIL " .. name .. (detail and (": " .. detail) or ""))
        table.insert(failures, name)
    end
end

check("startup has no error message", vim.v.errmsg == "", vim.v.errmsg)

local mapping = vim.fn.maparg("à", "n")
check("dead-key à jumps to mark a", mapping == "`a", mapping)
check("insert <C-w> moves to end of word", vim.fn.maparg("<C-w>", "i") == "<Esc>ea")
check("insert <C-b> moves to start of word", vim.fn.maparg("<C-b>", "i") == "<Esc>bi")
check("<S-q> is not mapped in insert mode", vim.fn.maparg("<S-q>", "i") == "" and vim.fn.maparg("Q", "i") == "")
check("terminal <C-i> is left as Tab", vim.fn.maparg("<C-i>", "i") == "")
check(":W abbreviation is command-line only", vim.fn.maparg("W", "c", true) == "w" and vim.fn.maparg("W", "i", true) == "")
check("af text object is mapped", vim.fn.maparg("af", "o") ~= "" and vim.fn.maparg("af", "x") ~= "")
check("argtextobj ia is mapped", vim.fn.maparg("ia", "o") ~= "")
check("ReplaceWithRegister gr is mapped", vim.fn.maparg("gr", "n") ~= "")

vim.cmd("enew")
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "yank me" })
vim.cmd("messages clear")
vim.cmd("normal! yy")
vim.api.nvim_exec_autocmds("TextYankPost", { modeline = false })
local after_yank = vim.api.nvim_exec2("messages", { output = true }).output
check("yanking prints no deprecation message", not after_yank:find("deprecated", 1, true), after_yank)
vim.cmd("bwipeout!")

local lazy = require("lazy.core.config")
for _, name in ipairs({ "vim-surround", "ReplaceWithRegister", "argtextobj.vim", "nvim-various-textobjs" }) do
    check("shared plugin installed: " .. name, lazy.plugins[name] ~= nil and vim.uv.fs_stat(lazy.plugins[name].dir) ~= nil)
end

-- The text object logic, fed with symbols shaped like both providers return them.
vim.cmd.edit(vim.fn.argv(0))
local bufnr = vim.api.nvim_get_current_buf()
local textobjects = require("sodre.textobjects")
local symbols = {
    { kind = "Class", start = 0, finish = 11, children = {
        { kind = "Property", start = 1, finish = 1, children = {} },
        { kind = "Constructor", start = 3, finish = 5, children = {} },
        { kind = "Method", start = 7, finish = 10, children = {} },
    } },
    { kind = "Function", start = 13, finish = 16, children = {} },
    { kind = "Variable", start = 18, finish = 21, children = {} },
}
local function range(line, target, inner)
    local first, last = textobjects.find_range(bufnr, symbols, line, target, inner)
    return first and (first .. "-" .. last) or "none"
end
check("af inside a method picks the method", range(8, "function", false) == "7-10", range(8, "function", false))
check("if inside a method picks its body", range(8, "function", true) == "8-9", range(8, "function", true))
check("ac inside a method picks the class", range(8, "class", false) == "0-11", range(8, "class", false))
check("af inside an arrow function const", range(19, "function", false) == "18-21", range(19, "function", false))
check("af on a property line finds nothing", range(1, "function", false) == "none", range(1, "function", false))

require("lazy").load({ plugins = { "nvim-various-textobjs" } })
check("iv selects a camelCase segment", vim.fn.maparg("iv", "o", false, true).desc == "subword text object", vim.inspect(vim.fn.maparg("iv", "o", false, true).desc))
for _, lhs in ipairs({ "r", "R", "C", "n", "L", "Q", "|", "!", ".", "gw" }) do
    check("visual " .. lhs .. " keeps its Vim meaning", vim.fn.maparg(lhs, "x") == "" and vim.fn.maparg(lhs, "o") == "", vim.fn.maparg(lhs, "x"))
end

local symbols_without_lsp, reason = textobjects.symbols(bufnr)
check("no language server: symbols return at once with a reason", symbols_without_lsp == nil and reason ~= nil, tostring(reason))

vim.cmd("enew")
local scratch = vim.api.nvim_get_current_buf()
vim.api.nvim_buf_set_lines(scratch, 0, -1, false, {
    "const isFunction = typeof x === 'function';",
    "export const load = async (",
    "    id: string,",
    "): Promise<void> => {",
    "    await fetchIt(id);",
    "};",
    "const handlers = { onClick: () => {} };",
    "function wrapped(",
    "    options = { retry: true },",
    ") {",
    "    return options;",
    "}",
    "function Card({",
    "    title,",
    "}: Props) {",
    "    return title;",
    "}",
    "@Module({",
    "    imports: [],",
    "})",
    "export class AppModule {",
    "    value = '}';",
    "}",
    "const obj = { method() {",
    "    return '{';",
    "}, other: 2 };",
    "export const config = defineConfig({",
    "    rewrite: (p) => p,",
    "});",
    "export function List({ items }: Props) {",
    "    return <ul>{items.map((i) => <Item key={i.id} />)}</ul>;",
    "}",
    "/* ação */ function g() {",
    "    return ação;",
    "}",
})
local function variable(start, finish)
    return { kind = "Variable", start = start, finish = finish, children = {} }
end
check("a typeof 'function' string is not a function", not textobjects.looks_like_function(scratch, variable(0, 0)))
check("an arrow function with wrapped parameters is a function", textobjects.looks_like_function(scratch, variable(1, 5)))
check("an object literal holding arrows is not a function", not textobjects.looks_like_function(scratch, variable(6, 6)))
local wrapped = { { kind = "Function", start = 7, finish = 11, children = {} } }
local first, last = textobjects.find_range(scratch, wrapped, 10, "function", true)
check("if skips a default value with braces in the parameters", first == 10 and last == 10, tostring(first) .. "-" .. tostring(last))
local function inner_range(symbol, line, target)
    local a, b = textobjects.find_range(scratch, { symbol }, line, target, true)
    return tostring(a) .. "-" .. tostring(b)
end
check("if skips destructured parameters", inner_range({ kind = "Function", start = 12, finish = 16, children = {} }, 15, "function") == "15-15", inner_range({ kind = "Function", start = 12, finish = 16, children = {} }, 15, "function"))
check("ic skips a decorator object and a brace in a string", inner_range({ kind = "Class", start = 17, finish = 22, children = {} }, 21, "class") == "21-21", inner_range({ kind = "Class", start = 17, finish = 22, children = {} }, 21, "class"))
check("if finds a method body that closes mid-line", inner_range({ kind = "Method", start = 23, finish = 25, children = {} }, 24, "function") == "24-24", inner_range({ kind = "Method", start = 23, finish = 25, children = {} }, 24, "function"))
check("a config object holding arrows is not a function", not textobjects.looks_like_function(scratch, variable(26, 28)))
check("if works on a JSX component with a self-closing tag", inner_range({ kind = "Function", start = 29, finish = 31, children = {} }, 30, "function") == "30-30", inner_range({ kind = "Function", start = 29, finish = 31, children = {} }, 30, "function"))
check("if reads symbol columns as UTF-16", inner_range({ kind = "Function", start = 32, start_col = 11, finish = 34, finish_col = 1, children = {} }, 33, "function") == "33-33", inner_range({ kind = "Function", start = 32, start_col = 11, finish = 34, finish_col = 1, children = {} }, 33, "function"))
textobjects.symbols = function()
    return {}
end
vim.api.nvim_win_set_cursor(0, { 5, 4 })
vim.cmd("normal cifXX")
check("cif with no function cancels the change", not vim.api.nvim_buf_get_lines(scratch, 4, 5, false)[1]:find("XX", 1, true), vim.api.nvim_buf_get_lines(scratch, 4, 5, false)[1])
vim.cmd("bwipeout!")
vim.cmd.buffer(bufnr)

textobjects.symbols = function()
    return symbols
end
vim.api.nvim_win_set_cursor(0, { 15, 2 })
vim.cmd("normal daf")
local remaining = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
check("daf deletes the whole function", not remaining:find("export function add", 1, true) and remaining:find("multiply", 1, true) ~= nil)

if #failures > 0 then
    print(#failures .. " check(s) failed")
    os.exit(1)
end
print("all Neovim checks passed")
os.exit(0)
