--- Diagnostic resolver registry and dispatcher.
---
--- Resolvers are registered per filetype by diagnostic-message Lua pattern. Each resolver
--- receives the matched diagnostic context and owns its UI/application flow.
---
--- A language module (`diagnostics-resolver.lang.<name>`, see `DiagnosticsResolverLanguage`)
--- brings the built-in resolvers of a filetype. It loads at the first use in a buffer of that
--- filetype; a resolver module loads only when its resolver runs.

local M = {}

--- Language modules by filetype. A new language: add `lua/diagnostics-resolver/lang/<name>/init.lua`
--- and one line here.
local language_modules = {
    java = "diagnostics-resolver.lang.java",
}

---@class DiagnosticsResolverEntry
---@field pattern string Lua pattern matched against `diagnostic.message`
---@field resolve? fun(ctx: table): boolean|nil
---@field module? string module with a `resolve(ctx)` function, required when the resolver runs

---@class DiagnosticsResolverLanguage
---@field name string language name for messages, such as "Java"
---@field resolvers DiagnosticsResolverEntry[] built-in resolvers; the first matching pattern wins
---@field scope_rows_at? fun(bufnr: integer, row: integer, col: integer): integer|nil, integer|nil rows of the
---scope (such as the method) at a position, used when no supported diagnostic is on the cursor line

---@class DiagnosticsResolverRegistry
---@field language DiagnosticsResolverLanguage|nil
---@field patterns string[] patterns in priority order
---@field entries table<string, DiagnosticsResolverEntry>

---@type table<string, DiagnosticsResolverRegistry>
local registries = {}

--- Add an entry to a registry. A known pattern keeps its position and gets the new entry.
---@param registry DiagnosticsResolverRegistry
---@param entry DiagnosticsResolverEntry
local function put(registry, entry)
    if not registry.entries[entry.pattern] then
        registry.patterns[#registry.patterns + 1] = entry.pattern
    end
    registry.entries[entry.pattern] = entry
end

--- Return the registry of a filetype. The first call loads the language module of the filetype.
---@param filetype string
---@return DiagnosticsResolverRegistry
local function registry_for(filetype)
    if registries[filetype] then
        return registries[filetype]
    end

    local language = language_modules[filetype] and require(language_modules[filetype]) or nil
    local registry = { language = language, patterns = {}, entries = {} }
    for _, entry in ipairs(language and language.resolvers or {}) do
        put(registry, entry)
    end
    registries[filetype] = registry
    return registry
end

--- Register a resolver for a diagnostic message pattern of a filetype.
--- A new pattern comes after the built-in resolvers of the language; a known pattern keeps its
--- position and gets the new resolver.
---@param filetype string
---@param pattern string Lua pattern matched against `diagnostic.message`
---@param resolver fun(ctx: table): boolean|nil
function M.register(filetype, pattern, resolver)
    put(registry_for(filetype), { pattern = pattern, resolve = resolver })
end

--- Find the first resolver matching a diagnostic message.
---@param registry DiagnosticsResolverRegistry
---@param diagnostic table
---@return string|nil pattern
---@return DiagnosticsResolverEntry|nil entry
local function find_resolver(registry, diagnostic)
    local message = diagnostic and diagnostic.message or ""
    for _, pattern in ipairs(registry.patterns) do
        if message:match(pattern) then
            return pattern, registry.entries[pattern]
        end
    end
    return nil, nil
end

---@class DiagnosticsResolverCandidate
---@field diagnostic table diagnostic at its current buffer position
---@field pattern string
---@field entry DiagnosticsResolverEntry

--- Return a diagnostic at the position where Neovim currently renders it.
--- `vim.diagnostic.get()` reports the published position, which goes stale as soon
--- as lines are inserted above it. The location extmark follows the text, and jdtls
--- only republishes annotation-processor diagnostics after a rebuild.
---@param bufnr integer
---@param diagnostic table
---@return table|nil diagnostic nil when the diagnosed text no longer exists
local function at_current_position(bufnr, diagnostic)
    if type(diagnostic) ~= "table" then
        return nil
    end
    if not diagnostic._extmark_id or not diagnostic.namespace then
        return diagnostic
    end

    local ok, mark = pcall(function()
        local namespace = vim.diagnostic.get_namespace(diagnostic.namespace)
        return vim.api.nvim_buf_get_extmark_by_id(
            bufnr,
            namespace.user_data.location_ns,
            diagnostic._extmark_id,
            { details = true }
        )
    end)
    if not ok or type(mark) ~= "table" or type(mark[1]) ~= "number" then
        return diagnostic
    end

    local details = mark[3] or {}
    if details.invalid then
        return nil
    end

    local current = vim.deepcopy(diagnostic)
    current.lnum = mark[1]
    current.col = mark[2]
    current.end_lnum = details.end_row or mark[1]
    current.end_col = details.end_col or mark[2]
    return current
end

--- Collect the supported diagnostics accepted by a position filter.
--- Diagnostics published twice for the same position are offered once.
---@param registry DiagnosticsResolverRegistry
---@param diagnostics table[]
---@param accept fun(diagnostic: table): boolean
---@return DiagnosticsResolverCandidate[]
local function supported_candidates(registry, diagnostics, accept)
    local candidates = {}
    local seen = {}

    for _, diagnostic in ipairs(diagnostics) do
        if type(diagnostic.lnum) == "number" and accept(diagnostic) then
            local pattern, entry = find_resolver(registry, diagnostic)
            local key = table.concat({ diagnostic.lnum, tostring(diagnostic.col), diagnostic.message or "" }, "\0")
            if entry and not seen[key] then
                seen[key] = true
                candidates[#candidates + 1] = {
                    diagnostic = diagnostic,
                    pattern = pattern,
                    entry = entry,
                }
            end
        end
    end

    return candidates
end

--- Return the resolve function of an entry. A module entry is required here, on first use.
---@param entry DiagnosticsResolverEntry
---@return function|nil resolve
---@return string|nil err why the resolver is not available
local function resolve_function(entry)
    if entry.resolve then
        return entry.resolve
    end
    local ok, module = pcall(require, entry.module)
    if not ok then
        return nil, tostring(module)
    end
    if type(module) ~= "table" or type(module.resolve) ~= "function" then
        return nil, "no resolve(ctx) function"
    end
    return module.resolve
end

--- Run the resolver selected for a diagnostic.
---@param bufnr integer
---@param candidate DiagnosticsResolverCandidate
local function dispatch(bufnr, candidate)
    local resolve, err = resolve_function(candidate.entry)
    if not resolve then
        vim.notify(
            ("[Diagnostics] Could not load the resolver %s:\n%s"):format(tostring(candidate.entry.module), err),
            vim.log.levels.ERROR
        )
        return
    end
    resolve({
        bufnr = bufnr,
        diagnostic = candidate.diagnostic,
        pattern = candidate.pattern,
    })
end

--- Resolve a supported diagnostic on the current cursor line.
--- A cursor elsewhere inside the scope of the language (for Java a method, such as on one of
--- its annotations) resolves the diagnostics of that scope. Several supported diagnostics open
--- a picker.
---@return boolean resolved whether a resolver was dispatched or offered
function M.resolve_current()
    local bufnr = vim.api.nvim_get_current_buf()
    local cursor = vim.api.nvim_win_get_cursor(0)
    local cursor_lnum = cursor[1] - 1
    local registry = registry_for(vim.bo[bufnr].filetype)
    local language = registry.language
    local label = language and language.name .. " " or ""

    local diagnostics = {}
    for _, diagnostic in ipairs(vim.diagnostic.get(bufnr)) do
        diagnostics[#diagnostics + 1] = at_current_position(bufnr, diagnostic)
    end

    local candidates = supported_candidates(registry, diagnostics, function(diagnostic)
        return cursor_lnum >= diagnostic.lnum and cursor_lnum <= (diagnostic.end_lnum or diagnostic.lnum)
    end)

    if #candidates == 0 and language and language.scope_rows_at then
        local start_row, end_row = language.scope_rows_at(bufnr, cursor_lnum, cursor[2] or 0)
        if start_row and end_row then
            candidates = supported_candidates(registry, diagnostics, function(diagnostic)
                return diagnostic.lnum >= start_row and diagnostic.lnum <= end_row
            end)
        end
    end

    if #candidates == 0 then
        vim.notify("[" .. label .. "Diagnostics] No supported diagnostic on current line", vim.log.levels.INFO)
        return false
    end

    if #candidates == 1 then
        dispatch(bufnr, candidates[1])
        return true
    end

    vim.ui.select(candidates, {
        prompt = "Resolve " .. label .. "diagnostic",
        format_item = function(candidate)
            return candidate.diagnostic.message
        end,
    }, function(candidate)
        if not candidate then
            return
        end
        -- The picker hands focus back asynchronously; resolvers edit the current window.
        vim.schedule(function()
            dispatch(bufnr, candidate)
        end)
    end)
    return true
end

return M
