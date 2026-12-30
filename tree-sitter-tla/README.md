# Wrinkles TLA for Neovim

Building requires Make, Node.js, the Tree-sitter CLI and a C compiler.

## lazy.nvim

With lazy.nvim package discovery enabled (the default), add this entry to
your plugin list. The repository's [lazy.lua](../lazy.lua) supplies the build
command, filetype detection and runtime path.

```lua
{ "meshula/wrinkles" },
```

If you already installed the plugin as `tree-sitter-tla`, keep that name
to reuse its checkout and lockfile entry. A custom outline picker can
optionally register the typed symbol provider. For example, with the
`snacks_treesitter_picker_foldable` module in your Neovim config, use this
entry instead of the one above.

```lua
{
    "meshula/wrinkles",
    name = "tree-sitter-tla",
    opts = { register_outline = require("snacks_treesitter_picker_foldable").register },
},
```

The callback receives the filetype and a function taking a buffer number.
Neither Snacks nor a callback is required for highlighting or `:TlaOutline`.
Update the installed checkout to a revision containing `lazy.lua` before
removing any existing inline build and filetype settings.

For local development, add `dofile('/path/to/wrinkles/tree-sitter-tla/lazy-spec.lua')`
to the plugin list. Run `make test-lazy` here to test both repository names
and the local spec with lazy.nvim and snacks.nvim installed under Neovim's
standard data directory in `lazy/`.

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
