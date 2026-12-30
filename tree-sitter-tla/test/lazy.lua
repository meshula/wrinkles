vim.go.loadplugins = true
vim.cmd('filetype plugin on')
local plugins = vim.fn.stdpath('data') .. '/lazy/'
vim.opt.runtimepath:prepend(plugins .. 'lazy.nvim')
local tmp = vim.fn.tempname()
local mode = arg[1] or 'local'
local name = mode == 'repo' and 'wrinkles' or 'tree-sitter-tla'
local spec, registered
if mode == 'local' then
  spec = dofile('lazy-spec.lua')
else
  -- Exercise lazy.nvim's package discovery without contacting GitHub.
  local repo = tmp .. '/plugins/' .. name
  vim.fn.mkdir(repo, 'p')
  assert(vim.uv.fs_copyfile('../lazy.lua', repo .. '/lazy.lua'))
  assert(vim.uv.fs_symlink(vim.fn.getcwd(), repo .. '/tree-sitter-tla'))
  spec = { 'meshula/wrinkles' }
  if mode == 'alias' then
    spec.name = name
    spec.opts = {
      register_outline = function(ft, provider)
        assert(ft == 'wrinkles_tla')
        registered = provider
      end,
    }
  end
end
require('lazy').setup({ spec }, {
  pkg = { cache = tmp .. '/pkg-cache.lua' },
  root = tmp .. '/plugins',
  lockfile = tmp .. '/lock.json',
  state = tmp .. '/state.json',
  install = { missing = false },
  change_detection = { enabled = false },
  performance = { rtp = { reset = false } },
})
local plugin = require('lazy.core.config').plugins[name]
assert(not plugin._.loaded)
if mode ~= 'local' then
  assert(plugin.build == 'make -C tree-sitter-tla')
end
vim.cmd.edit('../test_files/just_track.tla')
assert(plugin._.loaded and vim.bo.filetype == 'wrinkles_tla')
assert(vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()])
assert(vim.fn.exists(':TlaOutline') == 2)
if mode == 'repo' then return end
vim.opt.runtimepath:prepend(plugins .. 'snacks.nvim')
local symbols = require('snacks.picker.source.treesitter').symbols(
  { tree = true, filter = { default = { 'Field' } } },
  { filter = { current_buf = vim.api.nvim_get_current_buf() } }
)
assert(symbols[1].name == '"Track-001"')
assert(symbols[2].parent == symbols[1] and symbols[3].parent == symbols[2])
assert(symbols[3].name == '"Clip-001"')

local provider = require('wrinkles_tla').symbols
if mode == 'alias' then
  assert(registered == provider)
end
local typed = provider(vim.api.nvim_get_current_buf())
assert(typed[1].name == 'Timeline "Track-001"' and typed[1].depth == 0)
assert(typed[2].name == 'Track "Track-001"')
assert(typed[3].name == 'Warp "Linear Accel"')
assert(typed[4].name == 'Clip "Clip-001"')
for i = 2, 4 do
  assert(typed[i].parent == typed[i - 1] and typed[i].depth == i - 1)
end
