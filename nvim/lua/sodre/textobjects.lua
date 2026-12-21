local M = {}

local FUNCTION_KINDS = { Function = true, Method = true, Constructor = true }
local CLASS_KINDS = { Class = true, Interface = true, Struct = true, Enum = true }
local VARIABLE_KINDS = { Variable = true, Constant = true, Property = true, Field = true }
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
    local responses = vim.lsp.buf_request_sync(bufnr, "textDocument/documentSymbol", params, 2000) or {}
    for _, response in pairs(responses) do
        if response.result and #response.result > 0 then
            local symbols = {}
            for _, symbol in ipairs(response.result) do
                table.insert(symbols, convert_lsp_symbol(symbol))
            end
            return symbols
        end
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

-- The code characters of the symbol's lines, without strings, comments and regex literals.
-- Each entry is { char, line, col } with a 0-based line and a 1-based column.
local function code_chars(bufnr, symbol, last_line)
    local lines = vim.api.nvim_buf_get_lines(bufnr, symbol.start, last_line + 1, false)
    local chars = {}
    local quote, block_comment, regex = nil, false, false
    local previous = ""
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
                quote = char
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

function M.looks_like_function(bufnr, symbol)
    local chars = code_chars(bufnr, symbol, math.min(symbol.finish, symbol.start + MAX_HEADER_LINES))
    local open = {}
    local text = {}
    for _, entry in ipairs(chars) do
        local char = entry[1]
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
    local header = table.concat(text)
    return header:find("=>", 1, true) ~= nil or header:find("%f[%w_$.]function%f[^%w_$]") ~= nil
end

local function matches(bufnr, symbol, target)
    if target == "class" then
        return CLASS_KINDS[symbol.kind] == true
    end
    if FUNCTION_KINDS[symbol.kind] then
        return true
    end
    return VARIABLE_KINDS[symbol.kind] == true and M.looks_like_function(bufnr, symbol)
end

local function innermost(bufnr, symbols, line, target, found)
    for _, symbol in ipairs(symbols) do
        if symbol.start <= line and line <= symbol.finish then
            if matches(bufnr, symbol, target) then
                found = symbol
            end
            found = innermost(bufnr, symbol.children or {}, line, target, found)
        end
    end
    return found
end

-- The body of a function or class: the outermost { } pair whose "{" ends its line, the last one on a tie.
local function body_lines(bufnr, symbol)
    local chars = code_chars(bufnr, symbol, symbol.finish)
    local stack, best = {}, nil
    for index, entry in ipairs(chars) do
        if entry[1] == "{" then
            table.insert(stack, index)
        elseif entry[1] == "}" and #stack > 0 then
            local opened = table.remove(stack)
            local open, after = chars[opened], chars[opened + 1]
            local ends_line = after ~= nil and after[2] > open[2]
            if ends_line and (not best or #stack <= best.depth) then
                best = { depth = #stack, first = open[2] + 1, last = entry[2] - 1 }
            end
        end
    end
    if best and best.first <= best.last then
        return best.first, best.last
    end
    return nil
end

-- Returns 0-based start and end lines, or nil when the cursor is not inside a match.
function M.find_range(bufnr, symbols, line, target, inner)
    local symbol = innermost(bufnr, symbols, line, target, nil)
    if not symbol then
        return nil
    end
    if inner then
        return body_lines(bufnr, symbol)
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
    local first, last
    if symbols then
        first, last = M.find_range(bufnr, symbols, line, target, inner)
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
    vim.notify("No " .. what .. " around the cursor" .. (reason and (": " .. reason) or ""), vim.log.levels.INFO)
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
