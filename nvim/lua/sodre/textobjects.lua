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
local RUST = { rust = true, rs = true }
local QUOTE_KEYWORDS = { case = true, ["return"] = true, ["else"] = true, typeof = true, ["in"] = true }
local CONTRACTIONS = { s = true, re = true, ll = true, ve = true, d = true }
local CHAR_PREFIXES = { L = true, u = true, U = true, u8 = true }
local MAX_HEADER_LINES = 30

-- VS Code's SymbolKind numbers differ from LSP's, so both sources return kind names.
local VSCODE_SYMBOLS_JS = [[
const editor = vscode.window.activeTextEditor;
if (!editor) { return []; }
const symbols = await vscode.commands.executeCommand('vscode.executeDocumentSymbolProvider', editor.document.uri) || [];
function convert(symbol) {
  const range = symbol.range || (symbol.location && symbol.location.range);
  return {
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
    local children = {}
    for _, child in ipairs(symbol.children or {}) do
        table.insert(children, convert_lsp_symbol(child))
    end
    return {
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
        local before = text:sub(1, col - 1)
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

-- The code characters of the symbol's lines, without strings, comments and regex literals.
-- Each entry is { char, line, col } with a 0-based line and a 1-based column.
local function code_chars(bufnr, symbol, last_line)
    local lines = vim.api.nvim_buf_get_lines(bufnr, symbol.start, last_line + 1, false)
    local chars = {}
    local quote, block_comment, regex = nil, false, false
    local previous = ""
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
                if char == "\\" then
                    col = col + 1
                elseif char == quote then
                    quote = nil
                end
            elseif regex then
                if char == "\\" then
                    col = col + 1
                elseif char == "/" then
                    regex = false
                end
            elseif char == "/" and next == "/" then
                break
            elseif char == "/" and next == "*" then
                block_comment = true
                col = col + 1
            elseif char == '"' or char == "'" or char == "`" then
                quote = opens_string(text, col, is_rust, is_js) and char or nil
            elseif char == "/" and next ~= ">" and (previous == "" or previous:match(REGEX_ALLOWED_AFTER)) then
                regex = true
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
    return chars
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

-- Only the value is read, so a "=>" in a type annotation does not count.
function M.looks_like_function(bufnr, symbol, in_object)
    local chars = code_chars(bufnr, symbol, math.min(symbol.finish, symbol.start + MAX_HEADER_LINES))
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

function M.select(target, inner)
    local operator_pending = vim.fn.mode(true):match("^no") ~= nil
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
    if operator_pending then
        -- An <Esc> fed with "x" from inside the mapping is what cancels the pending operator.
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
    end
    local what = inner and (target .. " body") or target
    vim.notify(no_body or ("No " .. what .. " around the cursor" .. (reason and (": " .. reason) or "")), vim.log.levels.INFO)
end

function M.setup()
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
end

return M
