-- Native folding (replaces nvim-ufo)
--
-- foldexpr: treesitter where a parser is active, indent otherwise
--           (set per buffer in the treesitter FileType autocmd, plugins/editor.lua).
-- foldtext: syntax-highlighted first line + "··· N lines" + trimmed last line.

local M = {}

--- Highlighted chunks for one buffer line, using treesitter captures.
---@param buf integer
---@param lnum integer 1-based
---@return [string, string][]
local function line_chunks(buf, lnum)
    local row = lnum - 1
    local line = vim.api.nvim_buf_get_lines(buf, row, lnum, false)[1] or ""

    -- byte index (1-based) -> highlight group; later captures win
    local hl = {}
    local ok, caps = pcall(vim.treesitter.get_captures, buf, row)
    if ok then
        for _, c in ipairs(caps) do
            if not c.capture:match("^_") and c.capture ~= "spell" and c.capture ~= "nospell" then
                local s = c.row < row and 0 or c.col
                local e = c.end_row > row and #line or c.end_col
                local group = "@" .. c.capture .. "." .. c.lang
                for i = s + 1, e do
                    hl[i] = group
                end
            end
        end
    end

    local tab = string.rep(" ", vim.bo[buf].tabstop)
    local chunks = {}
    local start = 1
    for i = 1, #line + 1 do
        if i > #line or hl[i] ~= hl[start] then
            if i > start then
                local text = line:sub(start, i - 1):gsub("\t", tab)
                table.insert(chunks, { text, hl[start] or "Normal" })
            end
            start = i
        end
    end
    return chunks
end

function M.foldtext()
    local buf = vim.api.nvim_get_current_buf()
    local fs, fe = vim.v.foldstart, vim.v.foldend
    local chunks = line_chunks(buf, fs)
    local last = (vim.api.nvim_buf_get_lines(buf, fe - 1, fe, false)[1] or ""):match("^%s*(.-)%s*$")
    table.insert(chunks, { ("  ··· %d lines  "):format(fe - fs), "Comment" })
    table.insert(chunks, { last, "Normal" })
    return chunks
end

vim.o.foldtext = M.foldtext
vim.opt.fillchars:append({ fold = " " })
vim.o.foldlevel = 99
vim.o.foldlevelstart = 99
vim.o.foldenable = true

--- Called per buffer: treesitter folds if a parser runs, else indent.
---@param buf integer
---@param has_ts boolean
function M.attach(buf, has_ts)
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
        if has_ts then
            vim.wo[win][0].foldmethod = "expr"
            vim.wo[win][0].foldexpr = vim.treesitter.foldexpr
        else
            vim.wo[win][0].foldmethod = "indent"
        end
    end
end

return M
