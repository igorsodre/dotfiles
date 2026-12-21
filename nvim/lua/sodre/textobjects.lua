local M = {}

local FUNCTION_KINDS = { Function = true, Method = true, Constructor = true }
local CLASS_KINDS = { Class = true, Interface = true, Struct = true, Enum = true }
local PROPERTY_KINDS = { Property = true, Field = true }
local VARIABLE_KINDS = { Variable = true, Constant = true, Property = true, Field = true }
-- Each set holds filetypes and file extensions, because vscode-neovim buffers may have no filetype.
local JS_TS = {
    javascript = true, typescript = true, javascriptreact = true, typescriptreact = true,
    js = true, jsx = true, mjs = true, cjs = true, ts = true, tsx = true, mts = true, cts = true,
}
local BRACELESS = {
    python = true, lua = true, ruby = true, vim = true, viml = true,
    py = true, pyi = true, rb = true, vimrc = true, ideavimrc = true, gvim = true, ideavim = true, exrc = true,
}
local TEMPLATES = vim.tbl_extend("error", { go = true }, JS_TS)
local RUST = { rust = true, rs = true }
local QUOTE_KEYWORDS = { case = true, ["return"] = true, ["else"] = true, typeof = true, ["in"] = true }
local CONTRACTIONS = { s = true, re = true, ll = true, ve = true, d = true }
local CHAR_PREFIXES = { L = true, u = true, U = true, u8 = true }
local MAX_HEADER_LINES = 30
local TEST_BLOCKS = { describe = true, it = true, test = true, suite = true, context = true }
local TEST_MODIFIERS = { describe = true, only = true, skip = true, each = true, concurrent = true, sequential = true }
-- Calls that take a function but return something else.
local VALUE_CALLS = {
    setTimeout = true, setInterval = true, setImmediate = true, requestAnimationFrame = true, effect = true, computed = true,
    renderHook = true, createContext = true, onSnapshot = true, onValue = true, onAuthStateChanged = true,
    onChildAdded = true, onIdTokenChanged = true,
}
-- Calls that return a value, or a function when their first argument is a function: map(users, fn) and map(fn).
local DATA_CALLS = {
    map = true, filter = true, find = true, reduce = true, keyBy = true, groupBy = true, sortBy = true, sumBy = true,
    uniqBy = true, orderBy = true, countBy = true, partition = true, minBy = true, maxBy = true, meanBy = true,
    differenceBy = true, intersectionBy = true, unionBy = true, mapValues = true, mapKeys = true, pickBy = true, omitBy = true,
    flatMap = true, some = true, every = true, findIndex = true, findLast = true, reject = true, times = true,
    takeWhile = true, dropWhile = true, takeRightWhile = true, dropRightWhile = true, findKey = true, findLastIndex = true,
    zipWith = true, uniqWith = true, unionWith = true, differenceWith = true, intersectionWith = true, invokeMap = true,
    xorBy = true, sortedUniqBy = true, forEach = true, chain = true, produce = true,
}
-- Methods that return a function, unlike items.map(...).
local WRAPPER_METHODS = {
    debounce = true, throttle = true, memoize = true, once = true,
    query = true, mutation = true, subscription = true,
}

-- VS Code's SymbolKind numbers differ from LSP's, so both sources return kind names.
local VSCODE_SYMBOLS_JS = [[
const editor = vscode.window.activeTextEditor;
if (!editor) { return []; }
const symbols = await vscode.commands.executeCommand('vscode.executeDocumentSymbolProvider', editor.document.uri) || [];
function convert(symbol) {
  const range = symbol.range || (symbol.location && symbol.location.range);
  const name = symbol.selectionRange || range;
  return {
    name: symbol.name,
    name_line: name.start.line,
    name_col: name.start.character,
    kind: vscode.SymbolKind[symbol.kind],
    start: range.start.line,
    start_col: range.start.character,
    finish: range.end.line,
    finish_col: range.end.character,
    children: (symbol.children || []).map(convert),
  };
}
return symbols.map(convert);
]]

local function is_language(bufnr, names)
    local extension = vim.api.nvim_buf_get_name(bufnr):match("%.(%w+)$")
    return names[vim.bo[bufnr].filetype] == true or names[extension or ""] == true
end

local function convert_lsp_symbol(symbol)
    local range = symbol.range or (symbol.location and symbol.location.range)
    local name = symbol.selectionRange or range
    local children = {}
    for _, child in ipairs(symbol.children or {}) do
        table.insert(children, convert_lsp_symbol(child))
    end
    return {
        name = symbol.name,
        name_line = name.start.line,
        name_col = name.start.character,
        kind = vim.lsp.protocol.SymbolKind[symbol.kind],
        start = range.start.line,
        start_col = range.start.character,
        finish = range["end"].line,
        finish_col = range["end"].character,
        children = children,
    }
end

-- Returns the symbols, or nil and the reason there are none.
local function lsp_symbols(bufnr)
    if #vim.lsp.get_clients({ bufnr = bufnr, method = "textDocument/documentSymbol" }) == 0 then
        return nil, "no language server with document symbols is attached"
    end
    local params = { textDocument = vim.lsp.util.make_text_document_params(bufnr) }
    local answers, found, request_error = 0, nil, nil
    local requests, cancel = vim.lsp.buf_request(bufnr, "textDocument/documentSymbol", params, function(err, result)
        answers = answers + 1
        if err then
            request_error = err.message or tostring(err)
        elseif result and #result > 0 then
            found = found or result
        end
    end)
    local finished, wait_code = vim.wait(2000, function()
        return found ~= nil or answers >= vim.tbl_count(requests)
    end, 10)
    cancel()
    if found then
        return vim.tbl_map(convert_lsp_symbol, found)
    end
    if not finished then
        return nil, wait_code == -1 and "LSP request timed out" or "LSP request interrupted"
    end
    if request_error then
        return nil, "LSP error: " .. request_error
    end
    return {}
end

local function vscode_symbols()
    local ok, result = pcall(require("vscode").eval, VSCODE_SYMBOLS_JS, {}, 3000)
    if ok and type(result) == "table" then
        return result
    end
    return nil, "VS Code returned no symbols"
end

function M.symbols(bufnr)
    if vim.g.vscode then
        return vscode_symbols()
    end
    return lsp_symbols(bufnr)
end

local REGEX_ALLOWED_AFTER = "[%(,=:%[!&|%?{};]"

-- Symbol columns are UTF-16 offsets; Lua strings are indexed by byte.
local function byte_col(text, utf16_col)
    local ok, col = pcall(vim.str_byteindex, text, "utf-16", utf16_col, false)
    return ok and col or utf16_col
end

-- Whether a quote right after a keyword opens a string: "return'x';" does, the JSX text "the use case's" does not.
local function is_keyword_string(text, col, word)
    if not QUOTE_KEYWORDS[word] or not text:sub(1, col - 1 - #word):match("^%s*$") and not text:sub(1, col - 1 - #word):match("[;{}:)]%s*$") then
        return false
    end
    local following = text:match("^'\\?[^']*'%s*(.?)", col)
    return following ~= nil and not following:match("[%w_\128-\255]")
end

-- An apostrophe in JSX text ("Don't") or a Rust lifetime ("&'a str") opens no string.
local function opens_string(text, col, is_rust, is_js)
    local char = text:sub(col, col)
    if char == "`" then
        return true
    end
    if char == "'" and is_rust then
        return text:match("^'\\.[^']*'", col) ~= nil or text:match("^'[^'\128-\191][\128-\191]*'", col) ~= nil
    end
    if char == "'" then
        local before = text:sub(math.max(1, col - 200), col - 1)
        local word = before:match("[%w_\128-\255]+$")
        local prefixes = word and (is_keyword_string(text, col, word) or (not is_js and CHAR_PREFIXES[word]))
        local after_tag = before:match("</[%w_.:$-]*>$") or before:match("/>$")
        local starts_line = is_js and before:match("^%s*$") and CONTRACTIONS[text:match("^'(%l+)%f[%s%z]", col)]
        if (word and not prefixes) or before:match("[%)%]}]$") or after_tag or starts_line then
            return false
        end
    end
    return text:find(char, col + 1, true) ~= nil
end

-- A minified file has very long lines, so only the text just before the position is searched.
local function follows_non_null(text, col)
    return text:sub(math.max(1, col - 20), col - 1):match("[%w_$%)%]]!%s*$") ~= nil
end

local function starts_regex(text, col)
    local before = text:sub(math.max(1, col - 20), col - 1)
    return before:match("=>%s*$") ~= nil or before:match("%f[%w_$]return%s*$") ~= nil
end

-- The code characters of the symbol's lines, without strings, comments and regex literals.
-- Each entry is { char, line, col } with a 0-based line and a 1-based column.
-- The second result lists the template literals: { first line, first column, last line, last column } of the backticks.
local function code_chars(bufnr, symbol, last_line)
    local lines = vim.api.nvim_buf_get_lines(bufnr, symbol.start, last_line + 1, false)
    local chars = {}
    local quote, block_comment, regex = nil, false, false
    local previous = ""
    local templates, opened, holes = {}, {}, {}
    local is_rust, is_js = is_language(bufnr, RUST), is_language(bufnr, JS_TS)
    for index, text in ipairs(lines) do
        local line = symbol.start + index - 1
        local limit = #text
        if line == symbol.finish and symbol.finish_col then
            limit = math.min(limit, byte_col(text, symbol.finish_col))
        end
        local col = (index == 1 and symbol.start_col) and (byte_col(text, symbol.start_col) + 1) or 1
        while col <= limit do
            local char = text:sub(col, col)
            local next = text:sub(col + 1, col + 1)
            if block_comment then
                if char == "*" and next == "/" then
                    block_comment = false
                    col = col + 1
                end
            elseif quote then
                -- A Go raw string has no escapes.
                if char == "\\" and (quote ~= "`" or is_js) then
                    col = col + 1
                elseif char == quote then
                    quote = nil
                    if char == "`" then
                        local start = table.remove(opened)
                        table.insert(templates, { start[1], start[2], line, col })
                        previous = char
                    end
                elseif quote == "`" and is_js and char == "$" and next == "{" then
                    table.insert(holes, 0)
                    quote, previous = nil, "{"
                    col = col + 1
                end
            elseif regex then
                if char == "\\" then
                    col = col + 1
                elseif char == "[" or char == "]" then
                    regex = char == "[" and "class" or true
                elseif char == "/" and regex ~= "class" then
                    regex = false
                end
            elseif char == "/" and next == "/" then
                break
            elseif char == "/" and next == "*" then
                block_comment = true
                col = col + 1
            elseif char == '"' or char == "'" or char == "`" then
                quote = opens_string(text, col, is_rust, is_js) and char or nil
                if quote == "`" then
                    table.insert(opened, { line, col })
                end
            elseif char == "/" and next ~= ">" and (previous == "" or (previous:match(REGEX_ALLOWED_AFTER) and not follows_non_null(text, col)) or starts_regex(text, col)) then
                regex = true
            elseif #holes > 0 then
                if char == "}" and holes[#holes] == 0 then
                    table.remove(holes)
                    quote = "`"
                elseif char == "{" or char == "}" then
                    holes[#holes] = holes[#holes] + (char == "{" and 1 or -1)
                end
                previous = char:match("%s") and previous or char
            elseif not char:match("%s") then
                table.insert(chars, { char, line, col })
                previous = char
            end
            col = col + 1
        end
        if quote ~= "`" then
            quote = nil
        end
        regex = false
    end
    return chars, templates
end

-- The index of the "=" that starts a declaration's value, skipping "=>", "==", "<=", ">=" and "!=".
local function initializer(chars)
    local depth = 0
    for index, entry in ipairs(chars) do
        local char = entry[1]
        if char == "(" or char == "[" or char == "{" then
            depth = depth + 1
        elseif char == ")" or char == "]" or char == "}" then
            depth = depth - 1
        elseif char == "=" and depth == 0 then
            local before, after = chars[index - 1], chars[index + 1]
            local joined_before = before and before[2] == entry[2] and before[3] == entry[3] - 1 and before[1]:match("[=!<>]")
            local joined_after = after and after[2] == entry[2] and after[3] == entry[3] + 1 and after[1]:match("[=>]")
            if not joined_before and not joined_after then
                return index
            end
        end
    end
    return nil
end

-- The index of the ":" or "..." before the value of an object property or spread.
local function property_separator(chars)
    if chars[3] and chars[1][1] .. chars[2][1] .. chars[3][1] == "..." then
        return 3
    end
    local depth = 0
    for index, entry in ipairs(chars) do
        local char = entry[1]
        if char == "(" or char == "[" or char == "{" then
            depth = depth + 1
        elseif char == ")" or char == "]" or char == "}" then
            depth = depth - 1
        elseif char == ":" and depth == 0 then
            return index
        end
    end
    return nil
end

local function follows_gap(chars, index)
    local entry, previous = chars[index], chars[index - 1]
    return previous ~= nil and (previous[2] ~= entry[2] or previous[3] < entry[3] - 1)
end

local function is_type_alias(chars, value)
    local text = {}
    for index = 1, value - 1 do
        table.insert(text, (follows_gap(chars, index) and " " or "") .. chars[index][1])
    end
    return table.concat(text):find("%f[%w_$]type [%w_$\128-\255]") ~= nil
end

local function header_chars(bufnr, symbol)
    return (code_chars(bufnr, symbol, math.min(symbol.finish, symbol.start + MAX_HEADER_LINES)))
end

-- Only the value is read, so a "=>" in a type annotation does not count.
function M.looks_like_function(bufnr, symbol, in_object, chars)
    chars = chars or header_chars(bufnr, symbol)
    local value = in_object and property_separator(chars) or initializer(chars)
    if not value or is_type_alias(chars, value) then
        return false
    end
    local open = {}
    local text = {}
    for index = value + 1, #chars do
        local char = chars[index][1]
        if follows_gap(chars, index) then
            table.insert(text, " ")
        end
        if char == "(" or char == "[" or char == "{" then
            table.insert(open, char)
        elseif char == ")" or char == "]" or char == "}" then
            table.remove(open)
        elseif char == ";" and #open == 0 then
            break
        end
        local only_parens = true
        for _, bracket in ipairs(open) do
            if bracket ~= "(" then
                only_parens = false
                break
            end
        end
        table.insert(text, only_parens and char or " ")
    end
    -- "\1" hides each "=>" while the type arguments are removed, so its ">" does not close one.
    local header = table.concat(text):gsub("=>", "\1"):gsub("%b<>", ""):gsub("\1", "=>")
    return header:find("=>", 1, true) ~= nil or header:find("%f[%w_$.]function%f[^%w_$]") ~= nil
end

local function matches(bufnr, symbol, target, in_object)
    if target == "class" then
        return CLASS_KINDS[symbol.kind] == true
    end
    if FUNCTION_KINDS[symbol.kind] then
        return true
    end
    return VARIABLE_KINDS[symbol.kind] == true
        and is_language(bufnr, JS_TS)
        and M.looks_like_function(bufnr, symbol, in_object and PROPERTY_KINDS[symbol.kind])
end

-- Whether the children of a symbol are members of an object literal, not of a class or a type.
local function holds_object(bufnr, symbol)
    if CLASS_KINDS[symbol.kind] then
        return false
    end
    local chars = code_chars(bufnr, symbol, math.min(symbol.finish, symbol.start + MAX_HEADER_LINES))
    local value = initializer(chars)
    return not (value and is_type_alias(chars, value))
end

-- Returns the innermost match and whether it is a member of an object literal.
local function innermost(bufnr, symbols, line, target, found, found_in_object, in_object)
    for _, symbol in ipairs(symbols) do
        if symbol.start <= line and line <= symbol.finish then
            if matches(bufnr, symbol, target, in_object) then
                found, found_in_object = symbol, in_object
            end
            local children = symbol.children or {}
            if #children > 0 then
                found, found_in_object =
                    innermost(bufnr, children, line, target, found, found_in_object, holds_object(bufnr, symbol))
            end
        end
    end
    return found, found_in_object
end

local function is_arrow(chars, index)
    local next = chars[index + 1]
    return next ~= nil and chars[index][1] == "=" and next[1] == ">" and not follows_gap(chars, index + 1)
end

local CLOSERS = { ["("] = ")", ["["] = "]", ["{"] = "}", ["<"] = ">" }

-- The index after the bracket pair that opens at index.
local function after_pair(chars, index)
    local opener, depth = chars[index][1], 0
    while chars[index] do
        local char = chars[index][1]
        if char == opener then
            depth = depth + 1
        elseif char == CLOSERS[opener] and not (char == ">" and is_arrow(chars, index - 1)) then
            depth = depth - 1
            if depth == 0 then
                return index + 1
            end
        end
        index = index + 1
    end
    return index
end

-- The index of the first character after the leading "@decorator(...)", "[Attribute]" and "#[attribute]" parts.
local function after_decorators(chars)
    local index = 1
    while chars[index] do
        local char, next = chars[index][1], chars[index + 1]
        if char == "[" then
            index = after_pair(chars, index)
        elseif char == "#" and next and next[1] == "[" then
            index = after_pair(chars, index + 1)
        elseif char == "@" then
            index = index + 1
            while chars[index] and not follows_gap(chars, index) and chars[index][1]:match("[%w_$.%(<\128-\255]") do
                index = CLOSERS[chars[index][1]] and after_pair(chars, index) or index + 1
            end
        else
            break
        end
    end
    return index
end

-- Whether a "{ ... }" on one line ends the function or class.
local function ends_with_inline_body(chars, first)
    local last = #chars
    while last > first and chars[last][1] == ";" do
        last = last - 1
    end
    local braces, opened = 0, nil
    for index = first, last do
        local char = chars[index][1]
        if char == "{" then
            opened = braces == 0 and index or opened
            braces = braces + 1
        elseif char == "}" then
            braces = braces - 1
        end
    end
    return opened ~= nil and chars[last][1] == "}" and braces == 0 and chars[opened][2] == chars[last][2]
end

-- Whether the word stands at index, not as part of a longer name or a property.
local function word_at(chars, index, word)
    for offset = 1, #word do
        local entry = chars[index + offset - 1]
        if not entry or entry[1] ~= word:sub(offset, offset) or (offset > 1 and follows_gap(chars, index + offset - 1)) then
            return false
        end
    end
    local before, after = chars[index - 1], chars[index + #word]
    return (not before or follows_gap(chars, index) or not before[1]:match("[%w_$.\128-\255]"))
        and (not after or follows_gap(chars, index + #word) or not after[1]:match("[%w_$\128-\255]"))
end

-- The index of the "{" that opens the body of the "function" expression at index.
local function function_brace(chars, index)
    while chars[index] and chars[index][1] ~= "(" do
        index = chars[index][1] == "<" and after_pair(chars, index) or index + 1
    end
    index = chars[index] and after_pair(chars, index)
    while index and chars[index] do
        local char = chars[index][1]
        if char == "{" then
            local after = chars[after_pair(chars, index)]
            -- A "{ }" followed by one of these is part of the return type.
            if not after or not after[1]:match("[{|&%[]") then
                return index
            end
        end
        index = CLOSERS[char] and after_pair(chars, index) or index + 1
    end
    return nil
end

-- The index of the last character before a JS/TS function value, or nil when the symbol is not such a value.
local function function_value(chars, symbol, start, in_object)
    if VARIABLE_KINDS[symbol.kind] then
        return in_object and PROPERTY_KINDS[symbol.kind] and property_separator(chars) or initializer(chars)
    end
    local index, words = start, ""
    while chars[index] and chars[index][1]:match("[%w_$.\128-\255]") do
        words = words .. chars[index][1]
        index = index + 1
    end
    local char = chars[index] and chars[index][1]
    if char == "=" then
        return is_arrow(chars, index) and start - 1 or index
    elseif char == ":" then
        return index
    elseif (char == "(" or char == "<") and ({ [""] = true, async = true, exportdefault = true, exportdefaultasync = true })[words] then
        return start - 1
    end
    return nil
end

-- The functions in a value: each has its depth in parentheses and the index of its "{", if any.
local function functions_in(chars, value)
    local found, depth, index = {}, 0, value + 1
    while chars[index] and depth >= 0 do
        local char = chars[index][1]
        if depth == 0 and (char == ";" or word_at(chars, index, "as") or word_at(chars, index, "satisfies")) then
            break
        elseif is_arrow(chars, index) then
            local after = chars[index + 2]
            table.insert(found, { depth = depth, brace = after and after[1] == "{" and index + 2 or nil })
            index = index + 2
        elseif word_at(chars, index, "function") then
            local brace = function_brace(chars, index)
            table.insert(found, { depth = depth, brace = brace })
            index = brace or index + 1
        elseif char == "{" or char == "[" then
            index = after_pair(chars, index)
        elseif char == "<" and chars[index + 1] and not (follows_gap(chars, index) and follows_gap(chars, index + 1)) and chars[after_pair(chars, index)] then
            index = after_pair(chars, index)
        else
            depth = depth + (char == "(" and 1 or char == ")" and -1 or 0)
            index = index + 1
        end
    end
    return found
end

-- The lines inside the { } that opens at index, or nil when they are not lines of their own.
local function lines_inside(chars, index)
    local open, after, close = chars[index], chars[index + 1], chars[after_pair(chars, index) - 1]
    if close[1] == "}" and after[2] > open[2] and close[2] - 1 >= open[2] + 1 then
        return open[2] + 1, close[2] - 1
    end
    return nil
end

-- The body of a function held in a value. A function outside parentheses is the value itself;
-- otherwise the value wraps functions, as in memo(...), and the last one with a body counts.
local function value_body_lines(chars, functions)
    local direct = vim.iter(functions):any(function(item)
        return item.depth == 0
    end)
    for index = #functions, 1, -1 do
        local item = functions[index]
        if item.brace and (item.depth == 0 or not direct) then
            local first, last = lines_inside(chars, item.brace)
            if first then
                return first, last
            end
        end
    end
    return nil
end

-- The body of a function or class: the outermost { } pair whose "{" ends its line, the last one on a tie.
local function body_lines(bufnr, symbol, in_object)
    if is_language(bufnr, BRACELESS) then
        return nil
    end
    local chars = code_chars(bufnr, symbol, symbol.finish)
    local start = after_decorators(chars)
    local value = not CLASS_KINDS[symbol.kind]
        and is_language(bufnr, JS_TS)
        and function_value(chars, symbol, start, in_object)
    local functions = value and functions_in(chars, value) or {}
    if #functions > 0 then
        return value_body_lines(chars, functions)
    end
    if ends_with_inline_body(chars, start) then
        return nil
    end
    local stack, best = {}, nil
    for index = start, #chars do
        local entry = chars[index]
        if entry[1] == "{" then
            table.insert(stack, index)
        elseif entry[1] == "}" and #stack > 0 then
            local opened = table.remove(stack)
            local open, after = chars[opened], chars[opened + 1]
            if after[2] > open[2] and (not best or #stack <= best.depth) then
                best = { depth = #stack, first = open[2] + 1, last = entry[2] - 1 }
            end
        end
    end
    if best and best.first <= best.last then
        return best.first, best.last
    end
    return nil
end

-- Returns 0-based start and end lines, or nil without a match; the third value explains a match with no body.
function M.find_range(bufnr, symbols, line, target, inner)
    local symbol, in_object = innermost(bufnr, symbols, line, target, nil, false, false)
    if not symbol then
        return nil
    end
    if inner then
        local first, last = body_lines(bufnr, symbol, in_object)
        if not first then
            return nil, nil, "The " .. target .. " around the cursor has no multi-line { } body"
        end
        return first, last
    end
    return symbol.start, symbol.finish
end

local function select_lines(first, last)
    local mode = vim.fn.mode()
    if mode == "v" or mode == "V" or mode == "\22" then
        vim.cmd("normal! \27")
    end
    vim.api.nvim_win_set_cursor(0, { first + 1, 0 })
    vim.cmd("normal! V")
    vim.api.nvim_win_set_cursor(0, { last + 1, 0 })
end

local function report_nothing_found(message)
    if vim.fn.mode(true):match("^no") then
        -- An error message cancels the operator, and with "." also the text that a change would insert.
        vim.api.nvim_echo({ { message } }, true, { err = true })
    else
        vim.notify(message, vim.log.levels.INFO)
    end
end

function M.select(target, inner)
    local bufnr = vim.api.nvim_get_current_buf()
    local line = vim.api.nvim_win_get_cursor(0)[1] - 1
    local symbols, reason = M.symbols(bufnr)
    local first, last, no_body
    if symbols then
        first, last, no_body = M.find_range(bufnr, symbols, line, target, inner)
    end
    if first then
        select_lines(first, last)
        return
    end
    local what = inner and (target .. " body") or target
    report_nothing_found(no_body or ("No " .. what .. " around the cursor" .. (reason and (": " .. reason) or "")))
end

-- TypeScript lists callbacks as 'it("adds") callback', 'items.map() callback' or, for it.each(...)(...), '<function>'.
local function is_untitled_callback(bufnr, symbol)
    local name = symbol.name or ""
    if name == "<function>" then
        local text = vim.api.nvim_buf_get_lines(bufnr, symbol.start, symbol.start + 1, false)[1] or ""
        local block = text:sub(1, byte_col(text, symbol.start_col)):match("^%s*(%l+)%.[%w.]*each%f[^%w]")
        return not TEST_BLOCKS[block or ""]
    end
    local modifier = name:match("^%l+%.(%l+)")
    local is_block = TEST_BLOCKS[name:match("^(%l+)[.%(]") or ""] and (not modifier or TEST_MODIFIERS[modifier])
    return name:match("%(%) callback$") ~= nil and not is_block
end

local function word_from(chars, index)
    local word = ""
    while chars[index] and chars[index][1]:match("[%w_$\128-\255]") and (word == "" or not follows_gap(chars, index)) do
        word = word .. chars[index][1]
        index = index + 1
    end
    return word, index
end

-- Whether a value is a function, or a call that returns one, as memo(...) does and items.map(...) does not.
local has_function_argument
local function is_function_value(chars, index)
    local char = chars[index] and chars[index][1]
    if char == "(" then
        local after = after_pair(chars, index)
        if chars[after] and chars[after][1] == "(" then
            return false
        end
        return is_arrow(chars, after) or (chars[after] ~= nil and chars[after][1] == ":") or is_function_value(chars, index + 1)
    elseif char == "<" then
        return true
    end
    local word, next = word_from(chars, index)
    if word == "function" or (word == "async" and chars[next] and chars[next][1] ~= ".") or is_arrow(chars, next) then
        return true
    end
    -- Follows "a.b(...).c(...)(...)" to its last call; calls lists the brackets of that call and any call on its result.
    local dotted, calls = false, {}
    while word ~= "" and chars[next] do
        char = chars[next][1]
        if char == "<" then
            next = after_pair(chars, next)
        elseif char == "(" then
            table.insert(calls, next)
            next = after_pair(chars, next)
        elseif char == "." then
            dotted = dotted or word ~= "React"
            calls = {}
            word, next = word_from(chars, next + 1)
        elseif char == "?" or char == "[" then
            return false
        else
            break
        end
    end
    if DATA_CALLS[word] and calls[1] and (#calls > 1 or not is_function_value(chars, calls[1] + 1)) then
        return false
    end
    if VALUE_CALLS[word] or (word:match("^use%u") and not word:match("Callback$") and not word:match("Event$")) or (dotted and not WRAPPER_METHODS[word]) then
        return false
    end
    return vim.iter(calls):any(function(open)
        return has_function_argument(chars, open)
    end)
end

function has_function_argument(chars, open)
    local close, argument_starts, index = after_pair(chars, open) - 1, true, open + 1
    while index < close do
        if argument_starts and is_function_value(chars, index) then
            return true
        end
        argument_starts = chars[index][1] == ","
        index = CLOSERS[chars[index][1]] and chars[index][1] ~= "<" and after_pair(chars, index) or index + 1
    end
    return false
end

-- Whether the first lines of a long value cannot tell: "(...)()" and "a.b(...).c(...)" depend on how they end.
local function needs_whole_value(chars, index)
    local word, next = word_from(chars, index)
    if word == "async" then
        index = next
    end
    if chars[index] and chars[index][1] == "<" then
        index = after_pair(chars, index)
    end
    if not chars[index] then
        return true
    end
    if chars[index][1] == "(" then
        return not is_arrow(chars, after_pair(chars, index))
    end
    word, next = word_from(chars, index)
    return word ~= "" and word ~= "function" and not is_arrow(chars, next)
end

-- A lone ")" in JSX text makes a call seem to end too early.
local function has_paired_parens(chars)
    local depth = 0
    for _, entry in ipairs(chars) do
        depth = depth + (entry[1] == "(" and 1 or entry[1] == ")" and -1 or 0)
    end
    return depth == 0
end

local function holds_function(bufnr, symbol, in_object, chars)
    local value = function_value(chars, symbol, after_decorators(chars), in_object)
    return value ~= nil
        and is_function_value(chars, value + 1)
        and M.looks_like_function(bufnr, symbol, in_object and PROPERTY_KINDS[symbol.kind], chars)
end

local function is_stop(bufnr, symbol, in_object)
    if is_untitled_callback(bufnr, symbol) then
        return false
    end
    -- VS Code reports getters and setters as properties with these prefixes.
    if (symbol.name or ""):match("^%([gs]et%) ") then
        return true
    end
    if not VARIABLE_KINDS[symbol.kind] then
        return matches(bufnr, symbol, "function", in_object)
    end
    if not is_language(bufnr, JS_TS) then
        return false
    end
    local chars = header_chars(bufnr, symbol)
    local from_header = holds_function(bufnr, symbol, in_object, chars)
    if symbol.finish <= symbol.start + MAX_HEADER_LINES then
        return from_header
    end
    local value = function_value(chars, symbol, after_decorators(chars), in_object)
    if value and not needs_whole_value(chars, value + 1) then
        return from_header
    end
    chars = code_chars(bufnr, symbol, symbol.finish)
    return holds_function(bufnr, symbol, in_object, chars) or (from_header and not has_paired_parens(chars))
end

local function collect_functions(bufnr, symbols, in_object, found)
    for _, symbol in ipairs(symbols) do
        if is_stop(bufnr, symbol, in_object) then
            table.insert(found, symbol)
        end
        local children = symbol.children or {}
        if #children > 0 then
            collect_functions(bufnr, children, holds_object(bufnr, symbol), found)
        end
    end
    return found
end

-- Returns the count-th line with a function below (direction 1) or above (-1) the 0-based line, or the last one on the way.
function M.find_jump(bufnr, symbols, line, direction, count)
    local first_on_line, lines = {}, {}
    for _, symbol in ipairs(collect_functions(bufnr, symbols, false, {})) do
        local known = first_on_line[symbol.name_line]
        if (symbol.name_line - line) * direction > 0 and (not known or symbol.name_col < known.name_col) then
            if not known then
                table.insert(lines, symbol.name_line)
            end
            first_on_line[symbol.name_line] = symbol
        end
    end
    table.sort(lines, function(a, b)
        return (a - b) * direction < 0
    end)
    return first_on_line[lines[math.min(count, #lines)]]
end

function M.jump(direction)
    local bufnr = vim.api.nvim_get_current_buf()
    -- After "3ifoo", v:count1 is still 3 in insert mode.
    local count = vim.fn.mode():match("^[iR]") and 1 or vim.v.count1
    local symbols, reason = M.symbols(bufnr)
    local line = vim.api.nvim_win_get_cursor(0)[1] - 1
    local symbol = symbols and M.find_jump(bufnr, symbols, line, direction, count)
    if not symbol then
        local where = direction > 0 and "below" or "above"
        vim.notify("No function " .. where .. " the cursor" .. (reason and (": " .. reason) or ""), vim.log.levels.INFO)
        return
    end
    local text = vim.api.nvim_buf_get_lines(bufnr, symbol.name_line, symbol.name_line + 1, false)[1] or ""
    vim.cmd("normal! m'")
    vim.api.nvim_win_set_cursor(0, { symbol.name_line + 1, byte_col(text, symbol.name_col) })
end

local TEMPLATE_NODES = { template_string = true, template_literal_type = true }

-- Returns whether a parser answered, and the innermost template literal around the position.
function M.parse_template(bufnr, line, col)
    local language = is_language(bufnr, { typescript = true, ts = true, mts = true, cts = true }) and "typescript"
        or is_language(bufnr, { typescriptreact = true, tsx = true }) and "tsx"
        or "javascript"
    local loaded, parser = pcall(vim.treesitter.get_parser, bufnr, language, { error = false })
    if not is_language(bufnr, JS_TS) or not loaded or not parser then
        return false
    end
    local node = parser:parse()[1]:root():descendant_for_range(line, col - 1, line, col)
    while node and not TEMPLATE_NODES[node:type()] do
        node = node:parent()
    end
    if not node then
        return true
    end
    local first_line, first_col, last_line, last_col = node:range()
    return true, { first_line, first_col + 1, last_line, last_col }
end

-- The last whole-file scan, because one key press can look up several positions.
local scanned = {}

-- Returns the innermost template literal around a 0-based line and 1-based column, counting its backticks.
function M.find_template(bufnr, line, col)
    local parsed, found = M.parse_template(bufnr, line, col)
    if parsed then
        return found
    end
    local tick = vim.api.nvim_buf_get_changedtick(bufnr)
    if scanned.bufnr ~= bufnr or scanned.tick ~= tick or scanned.filetype ~= vim.bo[bufnr].filetype then
        local _, templates = code_chars(bufnr, { start = 0, finish = math.huge }, vim.api.nvim_buf_line_count(bufnr))
        scanned = { bufnr = bufnr, tick = tick, filetype = vim.bo[bufnr].filetype, templates = templates }
    end
    -- An inner literal ends before the one around it, so the first match is the innermost.
    for _, template in ipairs(scanned.templates) do
        local after_start = line > template[1] or (line == template[1] and col >= template[2])
        local before_end = line < template[3] or (line == template[3] and col <= template[4])
        if after_start and before_end then
            return template
        end
    end
    return nil
end

local function template_at_cursor()
    local cursor = vim.api.nvim_win_get_cursor(0)
    return M.find_template(vim.api.nvim_get_current_buf(), cursor[1] - 1, cursor[2] + 1)
end

-- Vim's own text object also takes the next literal on the line.
local function next_template_on_line()
    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    local text = vim.api.nvim_get_current_line()
    local tick = text:find("`", col + 1, true)
    while tick do
        local template = M.find_template(vim.api.nvim_get_current_buf(), row - 1, tick)
        if template then
            return template
        end
        tick = text:find("`", tick + 1, true)
    end
    return nil
end

local function is_empty(template)
    return template[1] == template[3] and template[2] + 1 == template[4]
end

-- The backticks that Vim's own text object takes on the cursor line, as in "`foo` in a comment".
local plain_pair
function plain_pair(with_escaped)
    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    local text = vim.api.nvim_get_current_line()
    local ticks, escaped = {}, false
    for index = 1, #text do
        local char = text:sub(index, index)
        if char == "`" and (with_escaped or not escaped) then
            table.insert(ticks, index)
        end
        escaped = char == "\\" and not escaped
    end
    local first = 1
    for index, tick in ipairs(ticks) do
        if tick == col + 1 then
            first = index % 2 == 1 and index or index - 1
        elseif tick <= col then
            first = index
        end
    end
    if ticks[first + 1] then
        return { row - 1, ticks[first], row - 1, ticks[first + 1] }
    end
    return not with_escaped and plain_pair(true) or nil
end

local function find_backticks()
    local template = template_at_cursor()
    if template then
        return template
    end
    local pair = plain_pair()
    if pair then
        local col = vim.api.nvim_win_get_cursor(0)[2] + 1
        local is_text = not M.find_template(0, pair[1], pair[2]) and not M.find_template(0, pair[3], pair[4])
        if not is_language(0, TEMPLATES) or (is_text and pair[2] <= col and col <= pair[4]) then
            return pair
        end
    end
    return next_template_on_line() or pair
end

-- Vim's own a` takes the white space after the literal, or else before it.
local function with_space(template)
    local text = vim.api.nvim_buf_get_lines(0, template[1], template[1] + 1, false)[1]
    local after = #text:match("^[ \t]*", template[4] + 1)
    local before = after == 0 and #text:sub(1, template[2] - 1):match("[ \t]*$") or 0
    return { template[1], template[2] - before, template[3], template[4] + after }
end

-- Puts the registers back when insert mode starts, after "c" has stored the text it removed.
local function keep_registers()
    local unnamed = vim.fn.getreginfo('"').points_to
    local saved = {}
    -- setreg() on an uppercase name appends.
    for _, name in ipairs({ vim.v.register:lower(), "-", unnamed }) do
        if name ~= '"' and name ~= "_" then
            saved[name] = vim.fn.getreginfo(name)
        end
    end
    local group = vim.api.nvim_create_augroup("sodre_keep_registers", { clear = true })
    -- "c" starts insert mode before this runs; an interrupted one never does.
    vim.schedule(function()
        vim.api.nvim_clear_autocmds({ group = group })
    end)
    vim.api.nvim_create_autocmd("InsertEnter", {
        group = group,
        once = true,
        callback = function()
            for name, info in pairs(saved) do
                info.isunnamed = name == unnamed
                vim.fn.setreg(name, info.regcontents and info or "")
            end
        end,
    })
end

-- Whether the operator is gr, which replaces text with a register.
local function is_replace(operator)
    -- The built-in gc stores a Lua function in this option.
    return operator == "g@" and tostring(vim.o.operatorfunc):find("ReplaceWithRegister", 1, true) ~= nil
end

-- "." runs this again, so it must look for the literal itself.
function M.select_template(inner)
    local operator = vim.fn.mode(true):match("^no") and vim.v.operator
    local template = find_backticks()
    if template and inner and is_empty(template) and (operator == "c" or is_replace(operator)) then
        -- An operator needs text to work on, so these get a space to replace.
        vim.api.nvim_buf_set_text(0, template[3], template[4] - 1, template[3], template[4] - 1, { " " })
        template[4] = template[4] + 1
        if operator == "c" then
            keep_registers()
        end
    elseif not template or (inner and is_empty(template)) then
        report_nothing_found(template and "Nothing between the backticks" or "No backticks around the cursor")
        return
    end
    if not inner and template[1] == template[3] then
        template = with_space(template)
    end
    local first_line, first_col, last_line, last_col = unpack(template)
    if inner then
        first_col = first_col + 1
        last_col = last_col - 1
        if last_col == 0 then
            last_line = last_line - 1
            last_col = #vim.api.nvim_buf_get_lines(0, last_line, last_line + 1, false)[1] + 1
        end
    end
    if vim.fn.mode():match("^[vV\22]") then
        vim.cmd("normal! \27")
    end
    -- Only visual mode lets the cursor stand on a line break.
    vim.cmd("normal! v")
    vim.api.nvim_win_set_cursor(0, { first_line + 1, first_col - 1 })
    vim.cmd("normal! o")
    vim.api.nvim_win_set_cursor(0, { last_line + 1, last_col - 1 })
end

-- Returns the keys to run. After an operator without a count or "v" that is select_template, so that "." finds any literal.
-- In visual mode it is Vim's own text object, unless the literal spans lines or shares its line with other backticks.
function M.template_keys(keys)
    if not is_language(vim.api.nvim_get_current_buf(), TEMPLATES) then
        return keys
    end
    local mode = vim.fn.mode(true)
    local is_plain_operator = mode == "no" and vim.v.count < 2
    local _, on_line = vim.api.nvim_get_current_line():gsub("`", "")
    if is_plain_operator and vim.v.operator == "g@" and not is_replace("g@") and keys == "i`" and on_line == 2 then
        local template = find_backticks()
        -- An operator such as surround can act on the empty place between the backticks.
        if template and is_empty(template) then
            return keys
        end
    end
    if not is_plain_operator then
        local template = template_at_cursor()
        if not template or (template[1] == template[3] and on_line == 2) then
            return keys
        end
    end
    return ("<Cmd>lua require('sodre.textobjects').select_template(%s)<CR>"):format(keys == "i`")
end

function M.setup()
    for _, lhs in ipairs({ "i`", "a`" }) do
        vim.keymap.set({ "x", "o" }, lhs, function()
            return M.template_keys(lhs)
        end, { expr = true, desc = "Select " .. (lhs == "i`" and "inside" or "around") .. " backticks" })
    end
    local objects = {
        af = { "function", false },
        ["if"] = { "function", true },
        ac = { "class", false },
        ic = { "class", true },
    }
    for lhs, spec in pairs(objects) do
        vim.keymap.set({ "x", "o" }, lhs, function()
            M.select(spec[1], spec[2])
        end, { desc = "Select " .. spec[1] .. (spec[2] and " body" or "") })
    end
    for lhs, direction in pairs({ ["<C-1>"] = -1, ["<C-2>"] = 1 }) do
        vim.keymap.set({ "n", "x", "i" }, lhs, function()
            M.jump(direction)
        end, { desc = direction > 0 and "Next function" or "Previous function" })
        -- Unmapped after an operator, Neovim reads <C-2> as the count 2.
        vim.keymap.set("o", lhs, "<Esc>")
    end
end

return M
