vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.cmd('filetype plugin on')
vim.cmd('runtime plugin/wrinkles_tla.lua')
vim.cmd.edit(vim.fn.tempname() .. '.tla')
assert(vim.bo.filetype == 'wrinkles_tla')
local buf = vim.api.nvim_get_current_buf()
assert(vim.treesitter.highlighter.active[buf])
for _, name in ipairs({ 'highlights', 'folds', 'indents', 'locals', 'outline' }) do
  assert(vim.treesitter.query.get('wrinkles_tla', name))
end

local function check(source, expected)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, source)
  vim.cmd.TlaOutline()
  local list = vim.fn.getloclist(0)
  assert(#list == #expected, vim.inspect(list))
  for i, label in ipairs(expected) do
    assert(list[i].text == label and list[i].lnum == i, vim.inspect(list))
  end
  vim.cmd.lclose()
end

check({ '.name = "Edit",',
        '.tracks = .track(.{ .name = "V1", .children = [',
        '.clip(.{ .name = "shot", .media = .uri(.{}) })] })' },
      { 'Timeline "Edit"', '  Track "V1"', '    Clip "shot"' })
check({ '.schema_version = 1,', '.children = [track { .name = "V2" }]' }, { 'Timeline', '  Track "V2"' })
check({ '.{ .name = "Braced", .tracks = .{} }' }, { 'Timeline "Braced"' })
check({ '.broken = [' }, {})
assert(vim.treesitter.get_parser(buf):parse()[1]:root():has_error())

-- Repair the same buffer and check captures on a repository timeline.
vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.fn.readfile('../test_files/just_track.tla'))
local root = vim.treesitter.get_parser(buf):parse()[1]:root()
assert(not root:has_error())
local highlights = vim.treesitter.query.get('wrinkles_tla', 'highlights')
local seen = {}
for id, node in highlights:iter_captures(root, buf) do
  seen[highlights.captures[id] .. ':' .. vim.treesitter.get_node_text(node, buf)] = true
end
assert(seen['constructor:.track'] and seen['variable.member:.name'] and seen['number:inf'])
