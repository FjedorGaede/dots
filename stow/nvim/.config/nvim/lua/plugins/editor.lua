-- Editor enhancement plugins

-- Install mini editor plugins
addPackage(
    "nvim-mini/mini.pairs",
    "nvim-mini/mini.surround",
    "nvim-mini/mini.trailspace",
    "nvim-mini/mini.keymap",
    "nvim-mini/mini.move"
)

-- Configure mini.pairs
local MiniPairs = require("mini.pairs")
MiniPairs.setup({
    modes = { command = false },
    -- Global mappings. Each right hand side should be a pair information, a
    -- table with at least these fields (see more in |MiniPairs.map|):
    -- - <action> - one of 'open', 'close', 'closeopen'.
    -- - <pair> - two character string for pair to be used.
    -- By default pair is not inserted after `\`, quotes are not recognized by
    -- `<CR>`, `'` does not insert pair after a letter.
    -- Only parts of tables can be tweaked (others will use these defaults).
    mappings = {
        [")"] = { action = "close", pair = "()", neigh_pattern = "[^\\]." },
        ["]"] = { action = "close", pair = "[]", neigh_pattern = "[^\\]." },
        ["}"] = { action = "close", pair = "{}", neigh_pattern = "[^\\]." },
        ["["] = {
            action = "open",
            pair = "[]",
            neigh_pattern = ".[%s%z%)}%]]",
            register = { cr = true },
            -- foo|bar -> press "[" -> foo[bar
            -- foobar| -> press "[" -> foobar[]
            -- |foobar -> press "[" -> [foobar
            -- | foobar -> press "[" -> [] foobar
            -- foobar | -> press "[" -> foobar []
            -- {|} -> press "[" -> {[]}
            -- (|) -> press "[" -> ([])
            -- [|] -> press "[" -> [[]]
        },
        ["{"] = {
            action = "open",
            pair = "{}",
            -- neigh_pattern = ".[%s%z%)}]",
            neigh_pattern = ".[%s%z%)}%]]",
            register = { cr = true },
            -- foo|bar -> press "{" -> foo{bar
            -- foobar| -> press "{" -> foobar{}
            -- |foobar -> press "{" -> {foobar
            -- | foobar -> press "{" -> {} foobar
            -- foobar | -> press "{" -> foobar {}
            -- (|) -> press "{" -> ({})
            -- {|} -> press "{" -> {{}}
        },
        ["("] = {
            action = "open",
            pair = "()",
            -- neigh_pattern = ".[%s%z]",
            neigh_pattern = ".[%s%z%)]",
            register = { cr = false },
            -- foo|bar -> press "(" -> foo(bar
            -- foobar| -> press "(" -> foobar()
            -- |foobar -> press "(" -> (foobar
            -- | foobar -> press "(" -> () foobar
            -- foobar | -> press "(" -> foobar ()
        },
        -- Single quote: Prevent pairing if either side is a letter
        ['"'] = {
            action = "closeopen",
            pair = '""',
            neigh_pattern = "[^%w\\][^%w]",
            register = { cr = false },
        },
        -- Single quote: Prevent pairing if either side is a letter
        ["'"] = {
            action = "closeopen",
            pair = "''",
            neigh_pattern = "[^%w\\][^%w]",
            register = { cr = false },
        },
        -- Backtick: Prevent pairing if either side is a letter
        ["`"] = {
            action = "closeopen",
            pair = "``",
            neigh_pattern = "[^%w\\][^%w]",
            register = { cr = false },
        },
    },
})

-- Configure mini.trailspace
local MiniTrailspace = require("mini.trailspace")
MiniTrailspace.setup({})

-- Configure mini.move
local MiniMove = require('mini.move')
MiniMove.setup({})

-- Configure mini.surround
local MiniSurround = require('mini.surround')
MiniSurround.setup({})

-- Configure mini.keymap
local MiniKeymap = require("mini.keymap")
MiniKeymap.setup({})

-- This is used to make accepting the completion and CR in minipairs working and also just basic new line
MiniKeymap.map_multistep('i', '<CR>', { 'pmenu_accept', 'minipairs_cr' })

-- Press ESC + ESC so that the highlighting of a serach turns off
MiniKeymap.map_combo({ 'n', 'i', 'x' ,'c' }, '<Esc>', function() vim.cmd('nohlsearch') end)

-- Make Backspace work nicely
MiniKeymap.map_multistep('i', '<BS>', { 'minipairs_bs' })

-- ## Setup Treesitter  ## --

local setup_treesitter = function()
    addPackage(
        { src = "nvim-treesitter/nvim-treesitter", branch = "main", build = ":TSUpdate" }
    )

    local TreeSitter = require("nvim-treesitter")
    TreeSitter.setup({})

    local ensure_installed = {
        "vim",
        "vimdoc",
        "go",
        "typescript",
        "lua",
        "bash",
        "zsh",
        "python",
        "markdown",
        "json",
        "html",
        "angular",
        "css",
        "scss",
    }

    -- install() skips parsers that are already installed
    TreeSitter.install(ensure_installed)

	local group = vim.api.nvim_create_augroup("TreeSitterConfig", { clear = true })
	vim.api.nvim_create_autocmd("FileType", {
		group = group,
		callback = function(args)
			-- pcall: also covers parsers bundled with nvim (diff, query, …),
			-- which nvim-treesitter's get_installed() doesn't list
			local has_ts = pcall(vim.treesitter.start, args.buf)
			require("core.folding").attach(args.buf, has_ts)
		end,
	})
end

setup_treesitter()

return {}
