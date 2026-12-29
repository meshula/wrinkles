# Wrinkles TLA for Neovim

Building requires Make, Node.js, the Tree-sitter CLI and a C compiler.

## lazy.nvim

Add the bundled local spec to your plugin list, adjusting the checkout path.

```lua
local spec = vim.fn.expand('~/workspace/wrinkles/tree-sitter-tla/lazy-spec.lua')
if vim.fn.filereadable(spec) == 1 then
  table.insert(result, dofile(spec))
end
```

Here `result` is the table returned by your plugins module. The spec registers
the filetype at startup and loads the plugin on the first timeline. It runs
`make` if the parser is missing. After grammar changes, run
`:Lazy build tree-sitter-tla` and restart Neovim.

Snacks users can run `:lua Snacks.picker.treesitter()` to browse named
timeline items. For typed labels like `Track "Track-001"`, a custom Snacks
Tree-sitter finder can return `require("wrinkles_tla").symbols(ctx.filter.current_buf)`
for `wrinkles_tla` buffers. Run `nvim --headless -n -u NONE -i NONE -l test/lazy.lua`
from this directory to test with lazy.nvim and snacks.nvim installed under
Neovim's standard data directory in `lazy/`.

## Manual installation

From the repository root run

```sh
make -C tree-sitter-tla
```

Add the directory to Neovim's runtime path in `init.lua` before plugins load.
Replace the path with your checkout.

```lua
vim.opt.runtimepath:prepend('/absolute/path/to/wrinkles/tree-sitter-tla')
```

Restart Neovim and open a timeline. This plugin assigns **all** `.tla` files
to `wrinkles_tla`, including files that might otherwise open as TLA+.
It requires filetype plugins and Tree-sitter ABI 15. Tested on Neovim 0.13
with Tree-sitter CLI 0.27.3 on macOS.

Run `:TlaOutline` to list the Timeline root and its tracks, stacks, warps, clips, gaps and transitions in
the window's location list. Press Enter to jump, or use `:lnext` and
`:lprevious`. Run the command again after editing to refresh the list.
The outline is built on demand. Tree-sitter generates the lexer and parser
in C and Neovim reuses the incremental tree.

For optional folding use `:setlocal foldmethod=expr foldexpr=v:lua.vim.treesitter.foldexpr()`.
The indent query is for plugins that consume Tree-sitter indent captures.

## Development

Edit `grammar.js` and rerun make. Generated sources and binaries are local
build outputs. Run `make test` here for corpus and headless Neovim tests,
and `make samples` for all three repository sample directories.

The grammar covers the Zig literal syntax in
[`tla_text.zig`](../src/opentimelineio/serialization/tla_text.zig)
and accepts legacy prefix unions and bare structs from schema 1 production
files. The Zig reader remains responsible for field and type validation.
