local kinds = { warp = true, track = true, stack = true, clip = true, gap = true, transition = true }
local text = vim.treesitter.get_node_text

local function item_name(body, buf)
  for child in body:iter_children() do
    local name = child:type() == 'field' and child:field('name')[1]
    if name and text(name, buf) == '.name' then
      local value = child:field('value')[1]
      return value and text(value, buf):match('^[^\r\n]*') or ''
    end
  end
  return ''
end

local M = {}

function M.symbols(buf)
  local root = vim.treesitter.get_parser(buf):parse()[1]:root()
  local query = vim.treesitter.query.get('wrinkles_tla', 'outline')
  local items, stack = {}, {}

  local function add(kind, tag, body)
    local row, col, offset = tag:start()
    while #stack > 0 and offset >= stack[#stack].finish do
      table.remove(stack)
    end
    local name = item_name(body, buf)
    local label = kind:gsub('^%l', string.upper)
    if name ~= '' then
      label = label .. ' ' .. name
    end
    local last_row, last_col, finish = body:end_()
    local parent = stack[#stack]
    local item = {
      name = label, text = label, buf = buf, kind = 'Field',
      pos = { row + 1, col }, end_pos = { last_row + 1, last_col },
      tree = true, depth = #stack, parent = parent and parent.item, last = true,
    }
    if parent then
      if parent.previous then
        parent.previous.last = false
      end
      parent.previous = item
    end
    items[#items + 1] = item
    stack[#stack + 1] = { item = item, finish = finish }
  end

  -- The .tla codec implies Timeline. Its fields may be wrapped in .{}.
  for child in root:iter_children() do
    if child:type() == 'struct' or (child:type() == 'field' and not child:has_error()) then
      add('timeline', child, child:type() == 'struct' and child or root)
      break
    end
  end

  for _, match in query:iter_matches(root, buf) do
    local tag, body = match[1][1], match[2][1]
    local kind = text(tag, buf):gsub('^%.', '')
    if kinds[kind] then
      add(kind, tag, body)
    end
  end
  return items
end

return M
