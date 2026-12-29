vim.treesitter.start()

local function outline()
  local buf = vim.api.nvim_get_current_buf()
  local items = {}
  for i, symbol in ipairs(require('wrinkles_tla').symbols(buf)) do
    items[i] = {
      bufnr = buf, lnum = symbol.pos[1], col = symbol.pos[2] + 1,
      text = string.rep('  ', symbol.depth) .. symbol.name,
    }
  end
  vim.fn.setloclist(0, {}, ' ', { title = 'TLA outline', items = items })
  vim.cmd.lwindow()
end

vim.api.nvim_buf_create_user_command(0, 'TlaOutline', outline, {})
vim.b.undo_ftplugin = 'silent! delcommand -buffer TlaOutline | lua vim.treesitter.stop()'
