--- Java language module of diagnostics-resolver: the built-in Java resolvers (MapStruct) and the
--- method scope that `resolve_current()` uses when the cursor line has no supported diagnostic.
---
--- Resolver modules load when their resolver runs, so the MapStruct engine (mapstruct.nvim) loads
--- only for a MapStruct fix.

local MAPSTRUCT = "diagnostics-resolver.lang.java.mapstruct."

---@type DiagnosticsResolverLanguage
return {
    name = "Java",

    --- Rows of the method declaration at a position. Annotations belong to the declaration, so a
    --- cursor on `@Mapping` resolves the diagnostics of its method.
    scope_rows_at = function(bufnr, row, col)
        return require("diagnostics-resolver.lang.java.context").method_rows_at(bufnr, row, col)
    end,

    resolvers = {
        -- Forged mappings of collection, stream, and map elements are described with an
        -- element kind ("Collection element", "Map value", ...) instead of "property".
        -- They must win over the generic unmapped-target resolvers, which would add the
        -- annotations to the owning method instead of the forged element mapping.
        {
            pattern = 'Unmapped target properties: ".*"%. Mapping from property ".*" to ".*"',
            module = MAPSTRUCT .. "nested-properties-mapping-method",
        },
        {
            pattern = 'Unmapped target properties: ".*"%. Mapping from %u%a+ %a+ ".*" to ".*"',
            module = MAPSTRUCT .. "nested-properties-mapping-method",
        },
        {
            pattern = "Unmapped target properties: .*",
            module = MAPSTRUCT .. "unmapped-target",
        },
        {
            pattern = 'Unmapped target property: ".*"%. Mapping from property ".*" to ".*"',
            module = MAPSTRUCT .. "nested-mapping-method",
        },
        {
            pattern = 'Unmapped target property: ".*"%. Mapping from %u%a+ %a+ ".*" to ".*"',
            module = MAPSTRUCT .. "nested-mapping-method",
        },
        {
            pattern = "Unmapped target property: .*",
            module = MAPSTRUCT .. "unmapped-target",
        },
        {
            pattern = "Can't map property .*Consider to declare/implement a mapping method: .*",
            module = MAPSTRUCT .. "mapping-method",
        },
        {
            pattern = "Can't map %u%a+ %a+ \".*Consider to declare/implement a mapping method: .*",
            module = MAPSTRUCT .. "mapping-method",
        },
        {
            pattern = "Can't map parameter .*Consider to declare/implement a mapping method: .*",
            module = MAPSTRUCT .. "parameter-mapping-method",
        },
        {
            pattern = '^The following constants from the property ".*" enum have no corresponding constant in the ".*" enum and must .-mapped via adding additional mappings: .*',
            module = MAPSTRUCT .. "enum-mapping-method",
        },
    },
}
