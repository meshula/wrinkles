-- Load with dofile so the spec works wherever Wrinkles is checked out.
local dir = vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p'))

return {
  dir = dir,
  ft = 'wrinkles_tla',
  init = function()
    vim.filetype.add({ extension = { tla = 'wrinkles_tla' } })
  end,
  build = 'make',
  config = function(plugin)
    -- Local plugins can skip lazy.nvim's install/build step.
    if vim.fn.filereadable(plugin.dir .. '/parser/wrinkles_tla.so') == 0 then
      local result = vim.system({ 'make' }, { cwd = plugin.dir, text = true }):wait()
      assert(result.code == 0, result.stderr .. result.stdout)
    end
  end,
}
