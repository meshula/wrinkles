-- lazy.nvim caches this spec outside the checkout. Resolve paths at load time.
local function spec(name)
  return {
    name,
    optional = true,
    ft = 'wrinkles_tla',
    build = 'make -C tree-sitter-tla',
    init = function()
      vim.filetype.add({ extension = { tla = 'wrinkles_tla' } })
    end,
    config = function(plugin, opts)
      vim.opt.runtimepath:prepend(plugin.dir .. '/tree-sitter-tla')
      if opts.register_outline then
        opts.register_outline('wrinkles_tla', require('wrinkles_tla').symbols)
      end
    end,
  }
end

-- Match the default checkout name or the existing parser-specific alias.
return { spec('wrinkles'), spec('tree-sitter-tla') }
