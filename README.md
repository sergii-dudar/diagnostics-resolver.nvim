# diagnostics-resolver.nvim

Fixes the diagnostic at the cursor with one key: you choose a fix, and the plugin edits the code.

![Three MapStruct problems of a mapper, each one fixed with one key](demo/demo.gif)

## Features

- **One key** for a diagnostic on the cursor line, or for a diagnostic of the method under the cursor (for example,
  when the cursor is on one of its annotations). A picker opens when several diagnostics match.
- **Current position**: the plugin uses the line where the diagnostic is shown now, also after you edit the lines
  above it.
- **Save between two fixes**: MapStruct reports its diagnostics again only after a save and a build. Save the file
  after a fix, and the other diagnostics go to their new lines.
- **Language modules**, loaded by filetype. Java is built in, with fixes for
  [MapStruct](https://mapstruct.org/) diagnostics:
  - Unmapped target properties: add `@Mapping(target = "…", source = "")` or `@Mapping(target = "…", ignore = true)`
    for the properties you select.
  - "Consider to declare/implement a mapping method": add the suggested method, for a property or a whole parameter.
  - Forged nested mappings: add the nested mapping method, or map or ignore the nested target properties.
  - Enum constants with no target constant: add an enum mapping method with a `@ValueMapping` line for each constant.
- **Your own fixes** for any filetype with `register()`.

## Origin

This plugin is an extraction of working code from my personal Neovim config
([dotfiles](https://github.com/sergii-dudar/dotfiles/tree/master/nvim/.config/nvim)). I used this code there every day
before I moved it to its own repository.

## Requirements

- Neovim 0.13 (the version I use and test with).
- The Java Tree-sitter parser.
- [snacks.nvim](https://github.com/folke/snacks.nvim) and [reef.nvim](https://github.com/sergii-dudar/reef.nvim).
- Optional: [mapstruct.nvim](https://github.com/sergii-dudar/mapstruct.nvim). All MapStruct fixes except the
  unmapped target properties get the types of the mapper method from it.

## Install

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
    "sergii-dudar/diagnostics-resolver.nvim",
    dependencies = { "sergii-dudar/reef.nvim", "folke/snacks.nvim" },
    keys = {
        { "<leader>cj", function() require("diagnostics-resolver").resolve_current() end, desc = "Resolve Diagnostic" },
    },
},
```

## API

- `resolve_current()`: fix a supported diagnostic at the cursor.
- `register(filetype, pattern, resolver)`: add a fix for the diagnostic messages that match the Lua `pattern`.
  `resolver(ctx)` gets `ctx.bufnr`, `ctx.diagnostic` (at its current position) and `ctx.pattern`. A new pattern comes
  after the built-in ones. A known pattern gets the new resolver.

```lua
require("diagnostics-resolver").register("java", "^Clean%-up: ", function(ctx)
    -- fix ctx.diagnostic in ctx.bufnr
end)
```

## Add a language

1. Add `lua/diagnostics-resolver/lang/<name>/init.lua`:

   ```lua
   return {
       name = "Rust", -- used in the messages: "[Rust Diagnostics] ..."
       -- Optional: the rows of the function at a position, for a cursor that is not on the diagnostic line.
       scope_rows_at = function(bufnr, row, col) end,
       -- The first pattern that matches the message wins.
       resolvers = {
           { pattern = "^some message", module = "diagnostics-resolver.lang.rust.some-fix" },
       },
   }
   ```

2. Add the filetype to `language_modules` in `lua/diagnostics-resolver/init.lua`.

Each fix module has a `resolve(ctx)` function. It loads only when its fix runs.

## Tests

Run `busted` in the repo root. The specs use the shared test helper of reef.nvim. If reef.nvim is not in
`~/tools/nvim.projects/reef.nvim` or in the lazy.nvim folder, set `REEF_PATH` to its folder.

## Demo

`demo/render.sh` renders the GIF again with [VHS](https://github.com/charmbracelet/vhs). The tape
`demo/demo.tape` drives a real Neovim with jdtls and mapstruct.nvim, with the keys of my config. The demo project
uses MapStruct 1.6.3: it and its processor must be in the local Maven repository.

**Status: stable beta.** I use the plugin every day, and it has automated tests. The API can still change.
