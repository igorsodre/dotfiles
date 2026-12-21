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
check("dead-key à is mapped to `a", mapping == "`a", mapping)
check("insert <C-w> is mapped to <Esc>ea", vim.fn.maparg("<C-w>", "i") == "<Esc>ea")
check("insert <C-b> is mapped to <Esc>bi", vim.fn.maparg("<C-b>", "i") == "<Esc>bi")
check("<S-q> is not mapped in insert mode", vim.fn.maparg("<S-q>", "i") == "" and vim.fn.maparg("Q", "i") == "")
check("terminal <C-i> is left as Tab", vim.fn.maparg("<C-i>", "i") == "")
check(":W abbreviation is not set in insert mode", vim.fn.maparg("W", "i", true) == "")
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

-- Abbreviations expand only for typed keys, hence the "t" flag.
vim.keymap.set("c", "<F2>", "<Cmd>lua vim.g.typed_cmdline = vim.fn.getcmdline()<CR>")
local function typed_cmdline(keys)
    vim.g.typed_cmdline = nil
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys .. "<F2><C-c>", true, false, true), "tx", false)
    return vim.g.typed_cmdline
end
for _, case in ipairs({
    { ":W ", "w ", ":W becomes :w" },
    { ":Wq ", "wq ", ":Wq becomes :wq" },
    { ":W! ", "w! ", ":W! becomes :w!" },
    { "/W ", "W ", "a search for W is left alone" },
    { ":e W ", "e W ", "a W argument is left alone" },
    { ":echo Q ", "echo Q ", "a Q argument is left alone" },
}) do
    local got = typed_cmdline(case[1])
    check("abbreviation: " .. case[3], got == case[2], vim.inspect(got))
end
vim.keymap.del("c", "<F2>")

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
local function range_in(buffer, symbol, line)
    local first, last = textobjects.find_range(buffer, { symbol }, line, "function", false)
    return first and (first .. "-" .. last) or "none"
end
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
vim.cmd("enew")
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "foo_bar_baz", "fooBarBaz" })
vim.api.nvim_win_set_cursor(0, { 1, 4 })
vim.cmd("normal div")
vim.api.nvim_win_set_cursor(0, { 2, 4 })
vim.cmd("normal civXX")
local subword_lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
check("div deletes a snake_case segment without its _", subword_lines[1] == "foo__baz", subword_lines[1])
check("civ changes a camelCase segment", subword_lines[2] == "fooXXBaz", subword_lines[2])
vim.cmd("bwipeout!")
for _, lhs in ipairs({ "r", "R", "C", "n", "L", "Q", "|", "!", ".", "gw" }) do
    check("visual " .. lhs .. " keeps its Vim meaning", vim.fn.maparg(lhs, "x") == "" and vim.fn.maparg(lhs, "o") == "", vim.fn.maparg(lhs, "x"))
end

local symbols_without_lsp, reason = textobjects.symbols(bufnr)
check("no language server: symbols return at once with a reason", symbols_without_lsp == nil and reason ~= nil, tostring(reason))

-- Starts an in-process language server; answer(callback) handles its documentSymbol request.
local function start_server(buffer, name, answer)
    return vim.lsp.start({
        name = name,
        root_dir = vim.fn.getcwd(),
        cmd = function(dispatchers)
            local closing, request_id = false, 0
            return {
                request = function(method, _, callback)
                    request_id = request_id + 1
                    if method == "initialize" then
                        vim.schedule(function()
                            callback(nil, { capabilities = { documentSymbolProvider = true } })
                        end)
                    elseif method == "textDocument/documentSymbol" then
                        answer(callback)
                    elseif method == "shutdown" then
                        vim.schedule(function()
                            callback(nil, nil)
                        end)
                    end
                    return true, request_id
                end,
                notify = function(method)
                    if method == "exit" then
                        closing = true
                        dispatchers.on_exit(0, 0)
                    end
                    return true
                end,
                is_closing = function()
                    return closing
                end,
                terminate = function()
                    closing = true
                end,
            }
        end,
    }, { bufnr = buffer })
end
local function symbols_from_servers(answers)
    local buffer = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buffer, vim.fn.tempname() .. ".ts")
    for name, answer in pairs(answers) do
        start_server(buffer, name, answer)
    end
    vim.wait(2000, function()
        return #vim.lsp.get_clients({ bufnr = buffer, method = "textDocument/documentSymbol" }) == vim.tbl_count(answers)
    end)
    local result, why = textobjects.symbols(buffer)
    for _, client in ipairs(vim.lsp.get_clients({ bufnr = buffer })) do
        client:stop(true)
    end
    vim.api.nvim_buf_delete(buffer, { force = true })
    return result, why
end
local silent_result, silent_reason = symbols_from_servers({ silent = function() end })
check("an LSP timeout is reported", silent_result == nil and silent_reason == "LSP request timed out", tostring(silent_reason))
local failing_result, failing_reason = symbols_from_servers({
    failing = function(callback)
        vim.schedule(function()
            callback({ code = -32603, message = "boom" }, nil)
        end)
    end,
})
check("an LSP error is reported", failing_result == nil and tostring(failing_reason):find("boom", 1, true) ~= nil, tostring(failing_reason))
local decorated = symbols_from_servers({
    decorated = function(callback)
        local function span(first, last, col)
            return { start = { line = first, character = col }, ["end"] = { line = last, character = 9 } }
        end
        vim.schedule(function()
            callback(nil, { { name = "find", kind = 6, range = span(2, 5, 0), selectionRange = span(3, 3, 4) } })
        end)
    end,
})
check("a symbol keeps the position of its name", decorated ~= nil and decorated[1].start == 2 and decorated[1].name_line == 3 and decorated[1].name_col == 4, vim.inspect(decorated))
local mixed_start = vim.uv.hrtime()
local mixed_result, mixed_reason = symbols_from_servers({
    hanging = function() end,
    good = function(callback)
        local position = { line = 0, character = 0 }
        local range = { start = position, ["end"] = position }
        vim.schedule(function()
            callback(nil, { { name = "f", kind = 12, range = range, selectionRange = range } })
        end)
    end,
})
local mixed_ms = (vim.uv.hrtime() - mixed_start) / 1e6
check("a hanging server does not delay another server's answer", mixed_ms < 1500, mixed_ms .. " ms")
check("a hanging server does not hide another server's symbols", mixed_result ~= nil and #mixed_result == 1 and mixed_result[1].kind == "Function", tostring(mixed_reason))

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
vim.api.nvim_buf_set_lines(scratch, -1, -1, false, {
    "const fetchAll = async function () {", -- 35
    "    return 1;",
    "};",
    "const gen = async function* () {}", -- 38
    "const typed: (a: number) => void = noop;", -- 39
    "const table: Record<string, () => void> = {};", -- 40
    "const both: () => void = () => {};", -- 41
})
check("an async function expression is a function", textobjects.looks_like_function(scratch, variable(35, 37)))
check("an async generator expression is a function", textobjects.looks_like_function(scratch, variable(38, 38)))
check("a => in a type annotation is not a function", not textobjects.looks_like_function(scratch, variable(39, 39)))
check("a => in a generic type argument is not a function", not textobjects.looks_like_function(scratch, variable(40, 40)))
check("an arrow function with a function type is a function", textobjects.looks_like_function(scratch, variable(41, 41)))
textobjects.symbols = function()
    return {}
end
vim.api.nvim_win_set_cursor(0, { 5, 4 })
pcall(vim.cmd, "normal cifXX")
check("cif with no function cancels the change", not vim.api.nvim_buf_get_lines(scratch, 4, 5, false)[1]:find("XX", 1, true), vim.api.nvim_buf_get_lines(scratch, 4, 5, false)[1])
vim.cmd("bwipeout!")

local function scratch_buffer(filetype, lines)
    vim.cmd("enew")
    local buffer = vim.api.nvim_get_current_buf()
    vim.cmd("noautocmd setlocal filetype=" .. filetype)
    vim.api.nvim_buf_set_lines(buffer, 0, -1, false, lines)
    return buffer
end
local function body(buffer, symbol, line, target)
    local a, b, why = textobjects.find_range(buffer, { symbol }, line, target, true)
    return tostring(a) .. "-" .. tostring(b), why
end

local python = scratch_buffer("python", {
    "def build(name):",
    "    return {",
    "        'name': name,",
    "    }",
    "class Settings:",
    "    defaults = {",
    "        'a': 1,",
    "    }",
    "@decorated({",
    "    'b': 2,",
    "})",
    "def wrapped(",
    "    value,",
    "):",
    "    data = {",
    "        'c': value,",
    "    }",
})
local python_body, python_reason = body(python, { kind = "Function", start = 0, finish = 3, children = {} }, 2, "function")
check("if in a Python function with a dict finds no body", python_body == "nil-nil" and python_reason ~= nil, python_body)
check("ic in a Python class with a dict finds no body", body(python, { kind = "Class", start = 4, finish = 7, children = {} }, 6, "class") == "nil-nil", (body(python, { kind = "Class", start = 4, finish = 7, children = {} }, 6, "class")))
check("if in a decorated Python function finds no body", body(python, { kind = "Function", start = 8, finish = 16, children = {} }, 15, "function") == "nil-nil", (body(python, { kind = "Function", start = 8, finish = 16, children = {} }, 15, "function")))
vim.cmd("bwipeout!")

local lua = scratch_buffer("lua", {
    "local function make()",
    "    local t = {",
    "        a = 1,",
    "    }",
    "    return t",
    "end",
})
check("if in a Lua function with a table finds no body", body(lua, { kind = "Function", start = 0, finish = 5, children = {} }, 2, "function") == "nil-nil", (body(lua, { kind = "Function", start = 0, finish = 5, children = {} }, 2, "function")))
vim.cmd("bwipeout!")

local csharp = scratch_buffer("cs", {
    "[HttpGet]",
    "public void Run()",
    "{",
    "    var x = 1;",
    "}",
    "public int Count => items.Length;",
    "var square = (int n) => n * n;",
})
check("if finds a body whose { is alone on the next line", body(csharp, { kind = "Method", start = 0, finish = 4, children = {} }, 3, "function") == "3-3", (body(csharp, { kind = "Method", start = 0, finish = 4, children = {} }, 3, "function")))
check("af on a C# => property finds nothing", range_in(csharp, { kind = "Property", start = 5, finish = 5, children = {} }, 5) == "none", range_in(csharp, { kind = "Property", start = 5, finish = 5, children = {} }, 5))
check("af on a C# => variable finds nothing", range_in(csharp, { kind = "Variable", start = 6, finish = 6, children = {} }, 6) == "none", range_in(csharp, { kind = "Variable", start = 6, finish = 6, children = {} }, 6))
vim.cmd("bwipeout!")

local typescript = scratch_buffer("typescript", {
    "handler = () => {",
    "    run();",
    "};",
    "callback: () => void;",
    "handle = async () => {};",
})
check("af on a TS property holding an arrow finds it", range_in(typescript, { kind = "Property", start = 0, finish = 2, children = {} }, 1) == "0-2", range_in(typescript, { kind = "Property", start = 0, finish = 2, children = {} }, 1))
check("af on a TS property holding an async arrow finds it", range_in(typescript, { kind = "Property", start = 4, finish = 4, children = {} }, 4) == "4-4", range_in(typescript, { kind = "Property", start = 4, finish = 4, children = {} }, 4))
check("af on a TS property with a function type finds nothing", range_in(typescript, { kind = "Property", start = 3, finish = 3, children = {} }, 3) == "none", range_in(typescript, { kind = "Property", start = 3, finish = 3, children = {} }, 3))
check("af on a TS variable holding an arrow finds it", range_in(typescript, { kind = "Variable", start = 0, finish = 2, children = {} }, 1) == "0-2", range_in(typescript, { kind = "Variable", start = 0, finish = 2, children = {} }, 1))

vim.cmd("bwipeout!")

-- The symbol spans the whole text. The body is the lines holding BODY; without one, no body is expected.
local function check_body(name, filetype, kind, text)
    local lines = vim.split(text, "\n")
    local buffer = scratch_buffer(filetype, lines)
    local want_first, want_last
    for number, line in ipairs(lines) do
        if line:find("BODY", 1, true) then
            want_first, want_last = want_first or number - 1, number - 1
        end
    end
    local target = kind == "Class" and "class" or "function"
    local got = body(buffer, { kind = kind, start = 0, finish = #lines - 1, children = {} }, 0, target)
    check(name, got == tostring(want_first) .. "-" .. tostring(want_last), got)
    vim.cmd("bwipeout!")
end
for _, case in ipairs({
    { "if works after type parameters on their own lines", "typescript", "Function", "function pick<\n  T,\n  K,\n>(o: T, k: K) {\n  BODY();\n}" },
    { "if works after a wrapped union return type", "typescript", "Method", "find(): Promise<\n  A | B\n> {\n  BODY();\n}" },
    { "if works on an arrow that starts on the line after =", "typescript", "Function", "const make =\n  (a: A) =>\n  async () => {\n    BODY();\n  };" },
    { "ic works with extends and implements on their own lines", "typescript", "Class", "class A\n  extends B\n  implements C\n{\n  BODY = 1;\n}" },
    { "ic works with a C# base on its own line", "cs", "Class", "public class A\n    : Base\n{\n    int BODY;\n}" },
    { "if works with a C# where on its own line", "cs", "Method", "void F<T>()\n    where T : new()\n{\n    BODY();\n}" },
    { "if works with a Java throws on its own line", "java", "Method", "void f()\n    throws E {\n    BODY();\n}" },
    { "if works with a Rust where on its own lines", "rust", "Function", "fn f<T>(t: T)\nwhere\n    T: Clone,\n{\n    BODY();\n}" },
    { "if works after a decorator on the same line", "typescript", "Method", "@Get() findAll() {\n  BODY();\n}" },
    { "ic works after a decorator on the same line", "typescript", "Class", "@Injectable() export class A {\n  BODY = 1;\n}" },
    { "if works on a computed method name", "typescript", "Method", "[Symbol.iterator]() {\n  BODY();\n}" },
    { "if works after a C# attribute on the same line", "cs", "Method", "[Fact] public void F() {\n    BODY();\n}" },
    { "if skips destructured parameters before a lone {", "typescript", "Function", "function A({\n  a,\n  b,\n}: Props)\n{\n  BODY();\n}" },
    { "ic does not take a decorator's object for the body", "typescript", "Class", "@Module({\n  a: 1,\n})\nexport class A {}" },
    { "if skips several decorators in a row", "typescript", "Method", "@A\n@b.C<D>({\n  a: 1,\n})\n@E({\n  b: 2,\n}) run(): void;" },
    { "if skips a C# attribute's object", "cs", "Method", "[A(new[] {\n    1,\n})]\n[B] abstract void F();" },
    { "if skips a Rust attribute's braces", "rust", "Function", "#[a({\n    1\n})]\nfn f();" },
    { "if reads JSX text with an apostrophe", "typescriptreact", "Function", "function Card() {\n  BODY();\n  BODY(<p>Don't {on && (\n    BODY\n  )}</p>, BODY);\n}" },
    { "if reads a Rust header with a lifetime and a comment", "rust", "Function", "fn f(x: &'a str) { // it's borrowed\n    BODY();\n}" },
    { "if ignores a brace in a Rust char literal", "rust", "Function", "fn f() {\n    BODY('}');\n    BODY('\\'', '}');\n}" },
    { "if reads JSX text with two apostrophes around a brace", "typescriptreact", "Function", "function Card() {\n  BODY(<p>Don't {on && (<b>can't</b>\n    , BODY)}</p>);\n}" },
    { "if reads JSX text with an apostrophe after a word", "typescriptreact", "Function", "function Card() {\n  BODY(<p>Users' {on ? (\n    BODY\n  ) : null} friends' x</p>, BODY);\n}" },
    { "if reads JSX text with a lone apostrophe after a space", "typescriptreact", "Function", "function Card() {\n  BODY(<p>rock 'n roll {on && (\n    BODY\n  )}</p>, BODY);\n}" },
    { "if ignores a brace in a prefixed C++ character", "cpp", "Function", "int f() {\n    BODY(L'{');\n    BODY(u8'\"');\n}" },
    { "if ignores a brace in a string right after case", "typescript", "Function", "function f(x) {\n  switch (BODY) {\n    case'{': BODY();\n  } BODY();\n}" },
    { "if reads JSX text with a one-letter word before an apostrophe", "typescriptreact", "Function", "function Card() {\n  BODY(<p>L'un {on && (<b>d'eux</b>\n    , BODY)}</p>);\n}" },
    { "if gives no body for {} after an object in the parameters", "typescript", "Constructor", "constructor(\n  private logger = new Logger(X.name, {\n    timestamp: true,\n  }),\n) {}" },
    { "if gives no body for a one-line body after destructured parameters", "typescript", "Function", "function f({\n  a,\n}: P) { return a; }" },
    { "if keeps a body whose last line holds a one-line object", "typescript", "Function", "function f() {\n  BODY();\n  g({}); }" },
    { "if gives no body for a const arrow with an empty body", "typescript", "Constant", "Button = ({\n  a,\n  b,\n}: Props) => {};" },
    { "if gives no body for a const arrow with a one-line body", "typescript", "Constant", "Button = ({\n  a,\n}: Props) => { return a; }" },
    { "if gives no body for a const arrow that returns JSX", "typescriptreact", "Constant", "Button = ({\n  a,\n}: Props) => <button/>" },
    { "if gives no body for a const arrow that returns a name", "typescript", "Constant", "Button = ({\n  a,\n}: Props) => a" },
    { "if gives no body for a class field arrow with an empty body", "typescript", "Property", "f = ({\n  a,\n}) => {};" },
    { "if gives no body for a one-line function expression", "typescript", "Constant", "f = function ({\n  a,\n}) { return a; };" },
    { "if gives no body for a callback that returns a name", "typescript", "Function", "({\n  a,\n}) => a" },
    { "if gives no body for a wrapped arrow that returns a name", "typescript", "Constant", "Row = memo(({\n  a,\n}) => a);" },
    { "if works on a const arrow after destructured parameters", "typescript", "Constant", "f = ({\n  a,\n}: P) => {\n  BODY();\n};" },
    { "if works on an arrow with an object return type", "typescript", "Constant", "f = (a: A): {\n  b: B;\n} => {\n  BODY();\n};" },
    { "if works on a function expression with an object return type", "typescript", "Constant", "f = function (a: A): {\n  b: B;\n} {\n  BODY();\n};" },
    { "if works on an arrow with an arrow as default value", "typescript", "Constant", "f = (a = () => {\n  b();\n}) => {\n  BODY();\n};" },
    { "if works on a curried arrow", "typescript", "Constant", "f = ({\n  a,\n}) => ({\n  b,\n}) => {\n  BODY();\n};" },
    { "if works on an arrow after type arguments with an arrow", "typescript", "Constant", "f = <T extends F<() => void>>(a: T) => {\n  BODY();\n};" },
    { "if works on an arrow inside memo() with type arguments", "typescript", "Constant", "f = memo<(a: A) => B>(({\n  a,\n}) => {\n  BODY();\n});" },
    { "if works on a function inside forwardRef()", "typescript", "Constant", "f = forwardRef(function F({\n  a,\n}, ref) {\n  BODY();\n});" },
    { "if works on useCallback() with a cast after it", "typescript", "Constant", "f = useCallback(async () => {\n  BODY();\n}, [a]) as () => void;" },
    { "if works on the last callback of a call", "typescript", "Constant", "f = createSelector((s) => s.a, (a) => {\n  BODY();\n});" },
    { "if reads JSX text with an apostrophe after a brace", "typescriptreact", "Function", "function Card() {\n  BODY(<p>{u}'s {on && (<b>d'eux</b>\n    , BODY)}</p>);\n}" },
    { "if reads JSX text with an apostrophe after an accent", "typescriptreact", "Function", "function Card() {\n  BODY(<p>café's {on && (<b>d'eux</b>\n    , BODY)}</p>);\n}" },
    { "if reads JSX text with an apostrophe after the word case", "typescriptreact", "Function", "function Card() {\n  BODY(<p>The use case's {n > 1 ? 'a' : (\n    'b')} BODY</p>, BODY);\n}" },
    { "if reads JSX text with an apostrophe after a closing tag", "typescriptreact", "Function", "function Card() {\n  BODY(<p><b>{u}</b>'s {n > 1 ? 'a' : (\n    'b')} BODY</p>, BODY);\n}" },
    { "if reads JSX text with an apostrophe after a self-closing tag", "typescriptreact", "Function", "function Card() {\n  BODY(<p><Name user={u} />'s {n > 1 ? 'a' : (\n    'b')} BODY</p>, BODY);\n}" },
    { "if works on useCallback() with type arguments on their own lines", "typescript", "Constant", "f = useCallback<\n  (v: V) => Promise<void>\n>(async (v) => {\n  BODY();\n}, [a]);" },
    { "if reads JSX text with an apostrophe after a custom element", "typescriptreact", "Function", "function Card() {\n  BODY(<p><my-el>{u}</my-el>'s {n > 1 ? 'a' : (\n    'b')} BODY</p>, BODY);\n}" },
    { "if reads JSX text with 's on its own line", "typescriptreact", "Function", "function Card() {\n  BODY(<p>BODY\n    's {n > 1 ? 'a' : (\n    'b')} BODY</p>, BODY);\n}" },
    { "if reads JSX text that starts with return's", "typescriptreact", "Function", "function Card() {\n  BODY(<p>BODY\n    return's {ok ? 'BODY' : (\n    'b')} BODY</p>, BODY);\n}" },
    { "if ignores a brace in a string right after return", "typescript", "Function", "function f() {\n  BODY();\n  return'{'; BODY\n}" },
    { "if ignores a brace in a string right after else", "typescript", "Function", "function f() {\n  if (a) BODY();\n  else'{'; BODY\n}" },
    { "if ignores a brace in a string right after typeof", "typescript", "Function", "function f() {\n  BODY();\n  typeof'{'; BODY\n}" },
    { "if ignores a brace in a string right after in", "typescript", "Function", "function f() {\n  BODY('a')\n  in'{'; BODY\n}" },
    { "if ignores a brace in a u character", "cpp", "Function", "int f() {\n    BODY(u'{');\n}" },
    { "if ignores a brace in a U character", "cpp", "Function", "int f() {\n    BODY(U'}');\n    BODY();\n}" },
    { "if ignores a brace in a u8 character", "cpp", "Function", "int f() {\n    BODY(u8'{');\n}" },
    { "if reads a Rust escaped quote character", "rust", "Function", "fn f() {\n    BODY('\\\"', \"{\");\n}" },
    { "if gives no body for an arrow with only a default value's body", "typescript", "Constant", "f = (a = () => {\n  b();\n}) => a;" },
    { "if skips an object type in type arguments", "typescript", "Constant", "f = wrap<() => void, (b: B) => {\n  c: C;\n}>((a) => a);" },
    { "if gives no body for a wrapped one-line function expression", "typescript", "Constant", "f = wrap(function ({\n  a,\n}) { return a; });" },
    { "if reads JSX text with an apostrophe after case and before a tag", "typescriptreact", "Function", "function Card() {\n  BODY(<p>The use case's {on && (<b>d'</b>\n    , BODY)}</p>);\n}" },
    { "if ignores a Python dict on the header line", "python", "Function", "def f(opts={\n    'a': 1,\n}):\n    return opts" },
    { "if ignores a Lua table on the header line", "lua", "Function", "function m() return {\n    a = 1,\n} end" },
    { "if reads a literal inside a literal that spans lines", "typescript", "Function", "function f() {\n  BODY(`${a}${b ? ` / ${c}` : ''} ${t('x', {\n    BODY\n  })}`);\n  BODY();\n}" },
    { "if reads a division after a non-null value in a literal", "typescript", "Function", "function f() {\n  BODY(`translate(${w! / 2}px)`);\n  if (a) {\n    BODY();\n  } BODY\n}" },
    { "if ignores a Vim dictionary", "viml", "Function", "function! F()\n  let d = {\n    \\ 'a': 1,\n    \\ }\nendfunction" },
    { "if ignores a Ruby hash on the header line", "ruby", "Method", "def f(opts = {\n  a: 1,\n})\n  opts\nend" },
}) do
    check_body(unpack(case))
end
for _, extension in ipairs({ "py", "lua", "rb", "vim", "vimrc", "ideavimrc", "gvim", "ideavim", "exrc" }) do
    local unnamed = scratch_buffer("", { "f({", "  a", "})" })
    vim.cmd("noautocmd file " .. vim.fn.tempname() .. "." .. extension)
    check("if finds no body in a ." .. extension .. " file without a filetype", body(unnamed, { kind = "Function", start = 0, finish = 2, children = {} }, 0, "function") == "nil-nil")
    vim.cmd("bwipeout!")
end

local values = scratch_buffer("typescript", {
    "const map = new Map<string, () => void>();",
    "export type Callback = () => void;",
    "type = () => {};",
    "const Row = memo<() => void>((props) => null);",
})
check("a => in a value's type argument is not a function", not textobjects.looks_like_function(values, variable(0, 0)))
check("a type alias is not a function", not textobjects.looks_like_function(values, variable(1, 1)))
check("a property named type can be a function", textobjects.looks_like_function(values, variable(2, 2)))
check("an arrow inside memo() is a function", textobjects.looks_like_function(values, variable(3, 3)))
vim.cmd("bwipeout!")

-- Object properties, as tsserver nests them under the function and the constant that hold them.
local members = scratch_buffer("typescript", { "const o = {", "  a: ({", "    b,", "  }) => b,", "  c: ({", "    d,", "  }) => {", "    d();", "  },", "};" })
for _, case in ipairs({ { "Method", 1, 3, "nil-nil" }, { "Property", 1, 3, "nil-nil" }, { "Method", 4, 8, "7-7" }, { "Property", 4, 8, "7-7" } }) do
    local kind, start, finish, want = unpack(case)
    local member = { kind = kind, start = start, finish = finish, children = {} }
    local got = body(members, { kind = "Constant", start = 0, finish = 9, children = { member } }, start, "function")
    check("if on an object " .. kind:lower() .. " at line " .. start + 1 .. " gives " .. want, got == want, got)
end
vim.cmd("bwipeout!")
local mocks = scratch_buffer("typescript", {
    "beforeEach(async () => {",
    "  const repo = {",
    "    save: (() => {}) as any,",
    "    create: vi",
    "      .fn()",
    "      .mockImplementation((dto) => Promise.resolve(dto)),",
    "    ...pick((k) => k),",
    "    list: [1],",
    "  };",
    "});",
    "interface I {",
    "  cb: () => void;",
    "}",
    "class A {",
    "  cb: () => void;",
    "}",
    "type X = {",
    "  cb: () => void;",
    "};",
})
local function property(first, last)
    return { kind = "Property", start = first, finish = last, children = {} }
end
local nested = {
    { kind = "Function", start = 0, finish = 9, children = {
        { kind = "Constant", start = 1, finish = 8, children = { property(2, 2), property(3, 5), property(6, 6), property(7, 7) } },
    } },
    { kind = "Interface", start = 10, finish = 12, children = { property(11, 11) } },
    { kind = "Class", start = 13, finish = 15, children = { property(14, 14) } },
    { kind = "Variable", start = 16, finish = 18, children = { property(17, 17) } },
}
for _, case in ipairs({
    { "an object property with a cast arrow", 2, "2-2" },
    { "an object property with a wrapped mock call", 3, "3-5" },
    { "an object spread of a call with an arrow", 6, "6-6" },
    { "an object property without a function", 7, "0-9" },
    { "an interface member with a function type", 11, "none" },
    { "a class member with a function type", 14, "none" },
    { "a type alias member with a function type", 17, "none" },
}) do
    local start, finish = textobjects.find_range(mocks, nested, case[2], "function", false)
    local got = start and start .. "-" .. finish or "none"
    check("af on " .. case[1] .. " gives " .. case[3], got == case[3], got)
end
vim.cmd("bwipeout!")

-- The parser build, with a stub installer and a temporary home that holds tree-sitter.
local treesitter = lazy.plugins["nvim-treesitter"]
local real_home, real_path = vim.env.HOME, vim.env.PATH
local real_installer, real_config = package.loaded["nvim-treesitter"], package.loaded["nvim-treesitter.config"]
local home = vim.fn.tempname()
local parser_dir = home .. "/parser"
vim.fn.mkdir(home .. "/.local/bin", "p")
vim.fn.mkdir(parser_dir, "p")
vim.fn.writefile({ "#!/bin/sh" }, home .. "/.local/bin/tree-sitter")
vim.uv.fs_chmod(home .. "/.local/bin/tree-sitter", 493)
package.loaded["nvim-treesitter.config"] = {
    get_install_dir = function()
        return parser_dir
    end,
}
local function write_parser(name)
    vim.fn.writefile({}, parser_dir .. "/" .. name .. ".so")
end
-- Runs the build; on_wait(languages) plays the installer.
local function run_build(on_wait)
    local call = {}
    package.loaded["nvim-treesitter"] = {
        install = function(languages, options)
            call = { path = vim.env.PATH, languages = languages, force = options and options.force }
            return {
                wait = function()
                    return on_wait(languages)
                end,
            }
        end,
    }
    vim.env.PATH = "/nonexistent"
    local ok, message = pcall(treesitter.build, treesitter)
    return ok, tostring(message), call
end
vim.env.HOME = home
local raised, raised_message = run_build(function()
    error("install raised")
end)
check("PATH is restored when the install raises", vim.env.PATH == "/nonexistent", vim.env.PATH)
check("an error in the install is passed on", not raised and raised_message:find("not built: .*install raised") ~= nil, raised_message)
local incomplete, incomplete_message = run_build(function(languages)
    for _, name in ipairs(languages) do
        if name ~= "markdown_inline" then
            write_parser(name)
        end
    end
    return true
end)
check("a parser file that is still missing is an error", not incomplete and incomplete_message:find("not built: markdown_inline", 1, true) ~= nil, incomplete_message)
package.loaded["nvim-treesitter.config"].get_install_dir = function()
    error("no install folder")
end
local folderless, folderless_message = run_build(function() end)
check("an error while listing the parsers says not built", not folderless and folderless_message:find("not built: .*no install folder") ~= nil, folderless_message)
package.loaded["nvim-treesitter.config"].get_install_dir = function()
    return parser_dir
end
local built, built_message, call = run_build(function(languages)
    vim.iter(languages):each(write_parser)
    return true
end)
check("only the missing parsers are built, by force", built and call.force == true and vim.deep_equal(call.languages, { "markdown_inline" }), built_message .. vim.inspect(call))
check("the parser build looks in ~/.local/bin first", call.path == home .. "/.local/bin:/nonexistent", tostring(call.path))
check("PATH is restored after the parser build", vim.env.PATH == "/nonexistent", vim.env.PATH)
vim.fn.delete(parser_dir .. "/lua.so")
vim.fn.delete(home .. "/.local/bin/tree-sitter")
local toolless, toolless_message = run_build(function() end)
check("a missing tree-sitter is an error", not toolless and toolless_message:find("not built: tree-sitter is not installed", 1, true) ~= nil, toolless_message)
vim.env.HOME, vim.env.PATH = real_home, real_path
package.loaded["nvim-treesitter"], package.loaded["nvim-treesitter.config"] = real_installer, real_config
vim.fn.delete(home, "rf")
check("nvim-treesitter changes nothing at startup", treesitter.init == nil)

local query = { "const q = sql`", "  select ${a}", "`;" }
local nested = { "const c = `a ${x ? `in ${'}`'} ` : \"\"} b`;" }
local parse_template = textobjects.parse_template
scratch_buffer("typescriptreact", { "const a = `b`;" })
local has_parser = parse_template(0, 0, 12) and #vim.api.nvim_get_runtime_file("parser/typescript.so", false) > 0
vim.cmd("bwipeout!")
if not has_parser then
    print("skip backtick checks that need the TypeScript parsers")
end
for _, how in ipairs(has_parser and { " (parser)", " (no parser)" } or { " (no parser)" }) do
    textobjects.parse_template = how == " (parser)" and parse_template or function()
        return false
    end
    for _, case in ipairs({
        { "yi` takes every line between the backticks", "typescript", query, { 2, 4 }, "yi`", "\n  select ${a}\n" },
        { "va` takes the backticks too", "typescript", query, { 2, 4 }, "va`y", "`\n  select ${a}\n`" },
        { "yi` takes the inner of two nested literals", "typescript", nested, { 1, 20 }, "yi`", "in ${'}`'} " },
        { "yi` takes the outer of two nested literals", "typescript", nested, { 1, 11 }, "yi`", "a ${x ? `in ${'}`'} ` : \"\"} b" },
        { "ya` on one line is Vim's own, with the space", "typescript", { "const a = `b c`;" }, { 1, 12 }, "ya`", " `b c`" },
        { "yi` before a literal on the line finds it, as in Vim", "typescript", { "const a = `b c`;" }, { 1, 0 }, "yi`", "b c" },
        { "yi` skips backticks in comments, strings and regexes", "typescript", { "// don't `x", "const r = /`/; const s = '`' + `a", "b`;" }, { 3, 0 }, "yi`", "a\nb" },
        { "yi` works in a comment with one escaped backtick", "typescript", { "// a \\`b` c" }, { 1, 7 }, "yi`", "b" },
        { "yi` works in a comment", "typescript", { "f(); // use `foo bar` or `baz`" }, { 1, 27 }, "yi`", "baz" },
        { "yi` works in a string next to a literal", "typescript", { "f('`foo`', `bar`);" }, { 1, 5 }, "yi`", "foo" },
        { "ya` takes the space after the literal first", "typescript", { "g = `b c`  + 1;" }, { 1, 6 }, "ya`", "`b c`  " },
        { "yi` works in a Go raw string", "go", { "var s = `a", "b`" }, { 2, 0 }, "yi`", "a\nb" },
        { "yi` works after a Go raw string that ends in a backslash", "go", { "var s = f(`\\`)", "var q = g(`a", "b`)" }, { 3, 0 }, "yi`", "a\nb" },
        { "yi` skips a backtick after a slash in a regex class", "typescript", { "const r = /[^/`]/;", "const t = `a", "b`;" }, { 3, 0 }, "yi`", "a\nb" },
        { "yi` skips a backtick in a regex after =>", "typescript", { "const s = (x) => /`/.test(x);", "const t = `a", "b`;" }, { 3, 0 }, "yi`", "a\nb" },
        { "yi` works in Markdown on one line", "markdown", { "use `foo bar` here" }, { 1, 7 }, "yi`", "foo bar" },
    }) do
        scratch_buffer(case[2], case[3])
        vim.api.nvim_win_set_cursor(0, case[4])
        vim.fn.setreg('"', "")
        vim.api.nvim_feedkeys(case[5], "tx", false)
        check(case[1] .. how, vim.fn.getreg('"') == case[6], vim.inspect(vim.fn.getreg('"')))
        vim.cmd("bwipeout!")
    end
end
textobjects.parse_template = parse_template
for _, case in ipairs(has_parser and {
    { "yi` after a lone backtick in JSX text", { "const a = <p>Press ` to open</p>;", "const b = `x", "y`;" }, "x\ny" },
    { "yi` after a URL in JSX text", { "const a = <p>http://a.b {`c", "d`}</p>;", "e`;" }, "c\nd" },
} or {}) do
    scratch_buffer("typescriptreact", case[2])
    vim.api.nvim_win_set_cursor(0, { 2, case[1]:find("URL") and 0 or 11 })
    vim.api.nvim_feedkeys("yi`", "tx", false)
    check(case[1], vim.fn.getreg('"') == case[3], vim.inspect(vim.fn.getreg('"')))
    vim.cmd("bwipeout!")
end
local shared = "const c = `foo ${x ? `bar` : ``} z`;"
for _, case in ipairs({ { "ci`X", shared, "const c = `foo ${x ? `bar` : `X`} z`;", 30 }, { "di`", shared, shared, 30 } }) do
    scratch_buffer("typescript", { case[2] })
    vim.api.nvim_win_set_cursor(0, { 1, case[4] })
    vim.api.nvim_feedkeys(case[1] .. "\27", "tx", false)
    check(case[1] .. " on an empty literal next to others", vim.api.nvim_get_current_line() == case[3], vim.api.nvim_get_current_line())
    vim.cmd("bwipeout!")
end
for _, case in ipairs({
    { "over lines", { "const a = sql`", "  one", "`;", "const keep = 1;", "const b = sql`", "  two", "`;" }, { 2, 3 }, { 4, 3 }, "const a = sql``;|const keep = 1;|const b = sql``;" },
    { "from one line to several", { "const a = `one`;", "const b = `two", "three`;" }, { 1, 12 }, { 3, 1 }, "const a = ``;|const b = ``;" },
    { "from code to a comment", { "const a = `one`;", "// use `two` here" }, { 1, 12 }, { 2, 9 }, "const a = ``;|// use `` here" },
    { "on one line", { "const a = `one`; f(`a`, `b`, `ccc`);" }, { 1, 20 }, { 1, 28 }, "const a = `one`; f(``, `b`, ``);" },
}) do
    scratch_buffer("typescript", case[2])
    vim.api.nvim_win_set_cursor(0, case[3])
    vim.api.nvim_feedkeys("di`", "tx", false)
    vim.api.nvim_win_set_cursor(0, case[4])
    vim.api.nvim_feedkeys(".", "tx", false)
    local repeated = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "|")
    check(". repeats di` at the cursor, " .. case[1], repeated == case[5], repeated)
    vim.cmd("bwipeout!")
end
for _, case in ipairs({ { "ci`X", "const e = ``;", "const e = `X`;" }, { "di`", "no ticks here", "no ticks here" } }) do
    scratch_buffer("typescript", { case[2] })
    vim.api.nvim_win_set_cursor(0, { 1, 11 })
    vim.api.nvim_feedkeys(case[1] .. "\27", "tx", false)
    check(case[1] .. " on " .. case[2], vim.api.nvim_get_current_line() == case[3], vim.api.nvim_get_current_line())
    vim.cmd("bwipeout!")
end

local jumps = scratch_buffer("typescript", {
    "class A {", "  run() {}", "  é = 1; go = () => {};", "}",
    "const n = 1;", "const f = () => {", "  xs.map((x) => x);", "};",
    'it("adds", () => {});', "function last() {}",
    "const ids = xs.map((x) => x.id);", "const sorted = useMemo(() => [], []);", "const text = String(xs.map((x) => x));",
    "const Card = React.memo(forwardRef((p, r) => null));", "const load = createThunk('x', async () => {});",
    "describe(A.name, () => {", "  it.each([1])('n %i', (n) => {});", "  xs.at(0)!((n) => n);", "});",
})
local function named(name, kind, line, col, finish, children)
    return { name = name, kind = kind, start = line, start_col = 0, finish = finish or line, finish_col = 99, name_line = line, name_col = col, children = children or {} }
end
local go = named("go", "Property", 2, 9)
go.start_col = 9
local each, other = named("<function>", "Function", 16, 23), named("<function>", "Function", 17, 13)
each.start_col, other.start_col = 23, 13
textobjects.symbols = function()
    return {
        named("last", "Function", 9, 9),
        named("A", "Class", 0, 6, 3, { named("run", "Method", 1, 2), go }),
        named("n", "Constant", 4, 6),
        named("f", "Constant", 5, 6, 7, { named("xs.map() callback", "Function", 6, 9) }),
        named('it("adds") callback', "Function", 8, 11),
        named("ids", "Constant", 10, 6),
        named("sorted", "Constant", 11, 6),
        named("text", "Constant", 12, 6),
        named("Card", "Constant", 13, 6),
        named("load", "Constant", 14, 6),
        named("describe() callback", "Function", 15, 17, 18, { each, other }),
    }
end
local function jump_from(line, keys)
    vim.api.nvim_win_set_cursor(0, { line, 0 })
    vim.cmd.normal(vim.api.nvim_replace_termcodes(keys, true, false, true))
    local position = vim.api.nvim_win_get_cursor(0)
    return position[1] .. ":" .. position[2]
end
local route, line = {}, 1
for _ = 1, 10 do
    table.insert(route, jump_from(line, "<C-2>"))
    line = vim.api.nvim_win_get_cursor(0)[1]
end
check("<C-2> stops at each function in order, not at values and untitled callbacks", table.concat(route, " ") == "2:2 3:10 6:6 9:11 10:9 14:6 15:6 16:17 17:23 17:0", table.concat(route, " "))
check("<C-1> goes back over the same functions", jump_from(10, "<C-1>") == "9:11" and jump_from(8, "<C-1>") == "6:6" and jump_from(6, "<C-1>") == "3:10", jump_from(6, "<C-1>"))
check("a count goes several functions on and stops at the last one", jump_from(1, "3<C-2>") == "6:6" and jump_from(1, "50<C-2>") == "17:23", jump_from(1, "3<C-2>"))
check("<C-1> above the first function stays and says why", jump_from(1, "<C-1>") == "1:0" and vim.api.nvim_exec2("messages", { output = true }).output:find("No function above the cursor", 1, true) ~= nil)
check("<C-o> returns to where the jump started", jump_from(5, "<C-2><C-o>") == "5:0", jump_from(5, "<C-2><C-o>"))
vim.api.nvim_win_set_cursor(0, { 1, 0 })
local before_insert = vim.api.nvim_buf_get_lines(0, 0, -1, false)
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("3ifoo<C-2>X<Esc>", true, false, true), "tx", false)
check("in insert mode the jump ignores the count of the insert", vim.api.nvim_buf_get_lines(0, 1, 2, false)[1]:find("  X", 1, true) == 1, vim.inspect(vim.api.nvim_buf_get_lines(0, 0, 6, false)))
vim.api.nvim_buf_set_lines(0, 0, -1, false, before_insert)
check("after an operator the jump keys cancel it", jump_from(1, "d<C-2>j") == "2:0" and vim.api.nvim_buf_get_lines(0, 0, 1, false)[1] == "class A {", vim.inspect(vim.api.nvim_buf_get_lines(0, 0, 3, false)))
for text, expected in pairs({
    ["const a = useCallback(() => {}, []);"] = true,
    ["const a = async (x: number): Promise<void> => {};"] = true,
    ["const a = wrap<(x: X) => void>((x) => {});"] = true,
    ["const a = uniqBy(users, (u) => u.id);"] = false,
    ["const a = orderBy(users, (u) => u.id);"] = false,
    ["const a = onSnapshot(q, (s) => {});"] = false,
    ["const a = produce(state, (d) => {});"] = false,
    ["const a = zipWith(a, b, (x, y) => x + y);"] = false,
    ["const a = produce((d) => {});"] = true,
    ["const a = groupBy((u) => u.id)(users);"] = false,
    ["const a = flatMap((x) => x.items);"] = true,
    ["const a = <p onClick={() => {}} />;"] = false,
    ["const a = _.debounce((q) => {}, 300);"] = true,
    ["const a = procedure.input(z.string()).query(({ input }) => input);"] = true,
    ["const a = create<State>()((set) => ({}));"] = true,
    ["const a = React.memo((p) => null);"] = true,
    ["const a = (async () => {})();"] = false,
    ["const a = this.items.filter((x) => x);"] = false,
    ["const a = this.items.flatMap((x) => x);"] = false,
    ["const a = setTimeout(() => {}, 1);"] = false,
    ["const a = pick((x) => x).id;"] = false,
    ["const a = ok ? xs.map((x) => x) : [];"] = false,
}) do
    local one = scratch_buffer("typescript", { "", text })
    local stop = textobjects.find_jump(one, { { name = "a", kind = "Constant", start = 1, start_col = 6, finish = 1, finish_col = #text - 1, name_line = 1, name_col = 6, children = {} } }, 0, 1, 1)
    check((expected and "a stop: " or "not a stop: ") .. text, (stop ~= nil) == expected)
    vim.cmd("bwipeout!")
end
local long = ("    step();\n"):rep(40)
for text, expected in pairs({
    ["const a = (async () => {\n" .. long .. "})();"] = false,
    ["const a = pick((x) => {\n" .. long .. "}).id;"] = false,
    ["const a = load(async () => {\n" .. long .. "}).catch((e) => { log(e); });"] = false,
    ["const a = procedure.input(z.object({\n" .. long:gsub("step%(%);", "f: z.string(),") .. "})).mutation(async () => {});"] = true,
    ["const a = memo((props) => {\n" .. long .. "});"] = true,
    ["const a = memo((props) => {\n" .. long .. "return <li>1). First</li>;\n});"] = true,
    ["const a = async ({\n" .. long:gsub("step%(%);", "p,") .. "}) => {};"] = true,
    ["const a = <T,>({\n" .. long:gsub("step%(%);", "p,") .. "}: P<T>) => {};"] = true,
    ["const a: Foo<{\n" .. long:gsub("step%(%);", "p: string;") .. "}> = (x) => {};"] = true,
    ["const a = async (x) => {\n" .. long .. "};"] = true,
    ["const a = (x) => {\n" .. long .. "};"] = true,
    ["const a = {\n" .. long:gsub("step%(%);", "f: () => 1,") .. "};"] = false,
}) do
    local lines = vim.split("\n" .. text, "\n")
    local one = scratch_buffer("typescript", lines)
    local stop = textobjects.find_jump(one, { { name = "a", kind = "Constant", start = 1, start_col = 6, finish = #lines - 1, finish_col = #lines[#lines] - 1, name_line = 1, name_col = 6, children = {} } }, 0, 1, 1)
    check((expected and "a stop with a long value: " or "not a stop with a long value: ") .. lines[2] .. " ... " .. lines[#lines], (stop ~= nil) == expected)
    vim.cmd("bwipeout!")
end
local blocks = { named("context.items.forEach() callback", "Function", 13, 0), named("test.describe() callback", "Function", 14, 0) }
check("an object named like a test block is not a stop", textobjects.find_jump(0, blocks, 0, 1, 1).name == "test.describe() callback")
local pair = { named("C", "Constant", 13, 6, 13, { named("inner", "Function", 13, 30) }), named("z", "Function", 14, 6), named("(get) size", "Property", 15, 2), named("<=>", "Method", 16, 2) }
check("a count takes two functions on one line as one stop", textobjects.find_jump(0, pair, 0, 1, 2).name == "z")
check("a getter and an operator method are stops", textobjects.find_jump(0, pair, 14, 1, 1).name == "(get) size" and textobjects.find_jump(0, pair, 14, 1, 2).name == "<=>")
vim.api.nvim_win_set_cursor(0, { 1, 0 })
vim.cmd.normal(vim.api.nvim_replace_termcodes("v<C-2>", true, false, true) .. "y")
check("<C-2> extends a visual selection", vim.fn.getreg('"') == "class A {\n  r", vim.inspect(vim.fn.getreg('"')))
vim.cmd("bwipeout!")
vim.cmd.buffer(bufnr)

typescript = scratch_buffer("typescript", {})
textobjects.symbols = function()
    return { { kind = "Function", start = 0, finish = 2, children = {} } }
end
vim.api.nvim_buf_set_lines(typescript, 0, -1, false, { "function f()", "    return 1;", "" })
vim.api.nvim_win_set_cursor(0, { 2, 4 })
local _, no_body_message = pcall(vim.cmd, "normal dif")
local no_body_line = vim.api.nvim_buf_get_lines(typescript, 1, 2, false)[1]
check("dif on a function with no { } body cancels and says why", no_body_line == "    return 1;" and tostring(no_body_message):find("The function around the cursor has no multi-line { } body", 1, true) ~= nil, no_body_line .. " / " .. tostring(no_body_message))
vim.cmd("bwipeout!")
vim.cmd.buffer(bufnr)

textobjects.symbols = function()
    return symbols
end
vim.api.nvim_win_set_cursor(0, { 15, 2 })
vim.cmd("normal daf")
local remaining = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n")
check("daf deletes the whole function", not remaining:find("export function add", 1, true) and remaining:find("multiply", 1, true) ~= nil)

-- Runs typed keys in a second Neovim: keys fed inside this one hide an operator that is still waiting.
local function type_keys(lines, cursor, keys, moves)
    local channel = vim.fn.jobstart({ vim.v.progpath, "--clean", "--embed", "--headless", "-n" }, { rpc = true })
    local function request(...)
        return vim.rpcrequest(channel, ...)
    end
    request("nvim_exec_lua", [[
        package.path = ... .. "/lua/?.lua;" .. package.path
        vim.cmd("noautocmd setlocal filetype=typescript")
        local textobjects = require("sodre.textobjects")
        textobjects.setup()
        textobjects.symbols = function() return {} end
    ]], { vim.fn.stdpath("config") })
    request("nvim_buf_set_lines", 0, 0, -1, false, lines)
    request("nvim_win_set_cursor", 0, cursor)
    for index, typed in ipairs(keys) do
        if moves and moves[index] then
            request("nvim_win_set_cursor", 0, moves[index])
        end
        request("nvim_input", typed)
        vim.wait(100)
    end
    local mode = request("nvim_get_mode").mode
    local result = table.concat(request("nvim_buf_get_lines", 0, 0, -1, false), "|")
    local messages = request("nvim_exec2", "messages", { output = true }).output
    vim.fn.jobstop(channel)
    return mode .. " " .. result, messages
end
scratch_buffer("typescript", { "keep this", "const a = ``;", "const b = ``;", "const c = ``;" })
vim.api.nvim_feedkeys("yiwwyiw", "tx", false)
vim.api.nvim_win_set_cursor(0, { 2, 11 })
vim.api.nvim_feedkeys("ci`X\27", "tx", false)
vim.api.nvim_win_set_cursor(0, { 3, 11 })
vim.api.nvim_feedkeys(".", "tx", false)
local kept = vim.fn.getreg('"')
vim.fn.setreg("q", "old")
vim.api.nvim_win_set_cursor(0, { 4, 11 })
vim.api.nvim_feedkeys('"qci`Y\27', "tx", false)
vim.api.nvim_win_set_cursor(0, { 4, 11 })
vim.api.nvim_feedkeys('di`"Qci`Y\27', "tx", false)
vim.fn.setreg("-", "small")
vim.fn.setreg('"', "this")
vim.api.nvim_win_set_cursor(0, { 4, 11 })
vim.api.nvim_feedkeys('"_di`ci`Y\27', "tx", false)
local after_empty = table.concat(vim.api.nvim_buf_get_lines(0, 1, -1, false), "|")
check("ci` on an empty literal keeps the registers", kept == "this" and vim.fn.getreg('"') == "this" and vim.fn.getreg("q") == "old" and vim.fn.getreg("-") == "small" and after_empty == "const a = `X`;|const b = `X`;|const c = `Y`;", kept .. " / " .. vim.fn.getreg("q") .. " / " .. after_empty)
vim.cmd("bwipeout!")
scratch_buffer("typescript", { "one two", "const a = ``;" })
vim.api.nvim_feedkeys("yiw", "tx", false)
vim.bo.modifiable = false
vim.api.nvim_win_set_cursor(0, { 2, 11 })
pcall(vim.api.nvim_feedkeys, "ci`", "tx", false)
vim.bo.modifiable = true
vim.api.nvim_win_set_cursor(0, { 1, 4 })
vim.api.nvim_feedkeys("yiwi\27", "tx", false)
check("a failed ci` does not touch the registers later", vim.fn.getreg('"') == "two", vim.fn.getreg('"'))
vim.cmd("bwipeout!")
scratch_buffer("typescript", { "NEW", "const a = ``;", "f(`q`, ``);", "const b = `x`;" })
vim.api.nvim_feedkeys("yiw", "tx", false)
vim.api.nvim_win_set_cursor(0, { 2, 11 })
vim.api.nvim_feedkeys("gri`", "mtx", false)
vim.api.nvim_win_set_cursor(0, { 3, 8 })
vim.api.nvim_feedkeys(".", "mtx", false)
vim.api.nvim_win_set_cursor(0, { 4, 11 })
vim.api.nvim_feedkeys(".", "mtx", false)
local replaced = table.concat(vim.api.nvim_buf_get_lines(0, 1, -1, false), "|")
check("gri` pastes into empty backticks and repeats", replaced == "const a = `NEW`;|f(`q`, `NEW`);|const b = `NEW`;", replaced)
vim.cmd("bwipeout!")
for _, case in ipairs({
    { "d2i`", { "const a = `one`;" }, 12, "const a = ;" },
    { "dvi`", { "const a = `one`;" }, 12, vim.NIL },
    { "di`", { "// `a \\` b` c" }, 5, "// `` c" },
}) do
    local results = {}
    for _, own in ipairs({ false, true }) do
        scratch_buffer("typescript", case[2])
        vim.api.nvim_win_set_cursor(0, { 1, case[3] })
        vim.api.nvim_feedkeys(case[1], own and "ntx" or "mtx", false)
        table.insert(results, vim.api.nvim_get_current_line())
        vim.cmd("bwipeout!")
    end
    check(case[1] .. " gives the same as Vim's own on: " .. case[2][1], results[1] == results[2] and (case[4] == vim.NIL or results[1] == case[4]), vim.inspect(results))
end
for _, case in ipairs({
    { "gci`", "const a = `b`;", "// const a = `b`;" },
    { "ysi`)", "const a = ``;", "const a = (``);" },
}) do
    scratch_buffer("typescript", { case[2] })
    vim.bo.commentstring = "// %s"
    vim.api.nvim_win_set_cursor(0, { 1, 11 })
    vim.api.nvim_feedkeys(case[1], "mtx", false)
    check(case[1] .. " works on backticks", vim.api.nvim_get_current_line() == case[3] and vim.fn.mode(true) == "n", vim.api.nvim_get_current_line())
    vim.cmd("bwipeout!")
end
scratch_buffer("go", { "f(`abcdefgh`)" })
vim.api.nvim_win_set_cursor(0, { 1, 3 })
vim.api.nvim_feedkeys("yi`", "tx", false)
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "f(`a`, `bcd`)" })
vim.api.nvim_win_set_cursor(0, { 1, 10 })
vim.api.nvim_feedkeys("yi`", "tx", false)
check("yi` in Go reads the text again after an edit", vim.fn.getreg('"') == "bcd", vim.fn.getreg('"'))
vim.cmd("bwipeout!")
local empties = { "f(`q`, ``, ``);", "const b = 1;", "const c = `d`;" }
local unchanged = "n " .. table.concat(empties, "|")
for _, case in ipairs({
    { "daf with no function", { "daf", "j" }, unchanged, "No function around the cursor" },
    { "dif with no function", { "dif", "j" }, unchanged, "No function body around the cursor" },
    { "di` on an empty literal", { "di`", "j" }, unchanged, "Nothing between the backticks" },
    { "yi` on an empty literal", { "yi`", "j" }, unchanged, "Nothing between the backticks" },
    { ". of ci` with no literal", { "ci`dd<Esc>", "." }, "n f(`q`, `dd`, ``);|const b = 1;|const c = `d`;", "No backticks around the cursor", { [2] = { 2, 2 } } },
    { ". of ci` before a literal on the line", { "ci`dd<Esc>", "." }, "n f(`q`, `dd`, ``);|const b = 1;|const c = `dd`;", "", { [2] = { 3, 0 } } },
}) do
    local result, messages = type_keys(empties, { 1, 8 }, case[2], case[5])
    check(case[1] .. " leaves no operator waiting (typed keys)", result == case[3] and messages:find(case[4], 1, true) ~= nil, result .. " / " .. messages)
end

if #failures > 0 then
    print(#failures .. " check(s) failed")
    os.exit(1)
end
print("all Neovim checks passed")
os.exit(0)
