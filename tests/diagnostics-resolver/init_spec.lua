local helper = require("reef.spec_helper")

--- The core with a test language module in place of the Java one: registry, extmark positions, scope
--- fallback, picker, `register()` and the on-demand load of language and resolver modules.
describe("diagnostics-resolver", function()
    local LANG = "diagnostics-resolver.lang.java"
    local resolver
    local state
    local language
    local dispatched
    local dispatched_by
    local scope
    local scope_request

    --- Publish diagnostics for the next `vim.diagnostic.get()`.
    ---@param diagnostics table[]
    local function publish(diagnostics)
        vim.diagnostic.get = function()
            return diagnostics
        end
    end

    --- Register a resolver module test double that records its dispatch.
    ---@param module string
    local function stub_resolver(module)
        helper.stub_module(module, {
            resolve = function(ctx)
                dispatched = ctx
                dispatched_by = module
            end,
        })
    end

    before_each(function()
        _, state = helper.reset_vim()
        dispatched, dispatched_by, scope, scope_request = nil, nil, nil, nil

        stub_resolver("test.fix-one")
        stub_resolver("test.fix")
        language = {
            name = "Test",
            scope_rows_at = function(bufnr, row, col)
                scope_request = { bufnr, row, col }
                if scope then
                    return scope[1], scope[2]
                end
            end,
            resolvers = {
                { pattern = "^Fix one: ", module = "test.fix-one" },
                { pattern = "^Fix.*", module = "test.fix" },
            },
        }
        helper.stub_module(LANG, language)

        state.current_buf = 7
        state.cursor = { 3, 4 }
        vim.bo[7].filetype = "java"
        publish({ { bufnr = 7, lnum = 2, message = "Fix: first" } })

        resolver = helper.reload("diagnostics-resolver")
    end)

    after_each(function()
        helper.clear_stub_modules({ "diagnostics-resolver", LANG, "test.fix-one", "test.fix", "test.empty" })
        package.preload["test.lazy"] = nil
        package.preload["test.broken"] = nil
        package.preload[LANG] = nil
        package.loaded["test.lazy"] = nil
    end)

    describe("dispatch", function()
        it("dispatches the first resolver matching the current-line diagnostic", function()
            -- when
            local resolved = resolver.resolve_current()

            -- then
            assert.is_true(resolved)
            assert.are.equal("test.fix", dispatched_by)
            assert.are.equal(7, dispatched.bufnr)
            assert.are.equal(2, dispatched.diagnostic.lnum)
            assert.are.equal("^Fix.*", dispatched.pattern)
        end)

        it("follows the priority order of the language resolvers", function()
            -- given
            publish({ { bufnr = 7, lnum = 2, message = "Fix one: first" } })

            -- when
            local resolved = resolver.resolve_current()

            -- then
            assert.is_true(resolved)
            assert.are.equal("test.fix-one", dispatched_by)
            assert.are.equal("^Fix one: ", dispatched.pattern)
        end)

        it("names the language in the notification when no diagnostic is supported", function()
            -- given
            publish({ { bufnr = 7, lnum = 2, message = "Some other diagnostic" } })

            -- when
            local resolved = resolver.resolve_current()

            -- then
            assert.is_false(resolved)
            assert.is_nil(dispatched)
            assert.are.equal(
                "[Test Diagnostics] No supported diagnostic on current line",
                state.notifications[1].message
            )
        end)
    end)

    describe("diagnostic positions", function()
        local extmark

        before_each(function()
            extmark = { 5, 4, { end_row = 5, end_col = 7 } }
            vim.diagnostic.get = function(bufnr)
                return {
                    {
                        bufnr = bufnr,
                        lnum = 2,
                        col = 4,
                        end_lnum = 2,
                        end_col = 7,
                        namespace = 11,
                        _extmark_id = 21,
                        message = "Fix: first",
                    },
                }
            end
            vim.diagnostic.get_namespace = function(namespace)
                assert.are.equal(11, namespace)
                return { user_data = { location_ns = 31 } }
            end
            vim.api.nvim_buf_get_extmark_by_id = function(bufnr, namespace, id, opts)
                assert.are.equal(7, bufnr)
                assert.are.equal(31, namespace)
                assert.are.equal(21, id)
                assert.is_true(opts.details)
                return extmark
            end
        end)

        it("follows a diagnostic to the line where it is rendered", function()
            -- given
            state.cursor = { 6, 4 }

            -- when
            local resolved = resolver.resolve_current()

            -- then
            assert.is_true(resolved)
            assert.are.equal(5, dispatched.diagnostic.lnum)
            assert.are.equal(4, dispatched.diagnostic.col)
            assert.are.equal(5, dispatched.diagnostic.end_lnum)
        end)

        it("does not resolve a diagnostic on the line it was published on", function()
            -- given
            state.cursor = { 3, 4 }

            -- when
            local resolved = resolver.resolve_current()

            -- then
            assert.is_false(resolved)
            assert.is_nil(dispatched)
        end)

        it("skips a diagnostic whose text was deleted", function()
            -- given
            state.cursor = { 6, 4 }
            extmark = { 5, 4, { end_row = 5, end_col = 7, invalid = true } }

            -- when
            local resolved = resolver.resolve_current()

            -- then
            assert.is_false(resolved)
            assert.is_nil(dispatched)
        end)

        it("keeps the published position when the extmark is unavailable", function()
            -- given
            state.cursor = { 3, 4 }
            vim.api.nvim_buf_get_extmark_by_id = function()
                return {}
            end

            -- when
            local resolved = resolver.resolve_current()

            -- then
            assert.is_true(resolved)
            assert.are.equal(2, dispatched.diagnostic.lnum)
        end)

        it("resolves the diagnostic in the language scope of the cursor", function()
            -- given
            state.cursor = { 5, 4 }
            scope = { 4, 5 }

            -- when
            local resolved = resolver.resolve_current()

            -- then
            assert.is_true(resolved)
            assert.are.same({ 7, 4, 4 }, scope_request)
            assert.are.equal(5, dispatched.diagnostic.lnum)
        end)

        it("does not borrow the diagnostic of another scope", function()
            -- given
            state.cursor = { 3, 4 }
            scope = { 1, 3 }

            -- when
            local resolved = resolver.resolve_current()

            -- then
            assert.is_false(resolved)
            assert.is_nil(dispatched)
        end)
    end)

    describe("several supported diagnostics", function()
        local offered
        local choice

        before_each(function()
            offered = nil
            choice = 2
            vim.ui = {
                select = function(items, opts, on_choice)
                    offered = { items = items, opts = opts }
                    on_choice(choice and items[choice] or nil)
                end,
            }
            vim.diagnostic.get = function(bufnr)
                return {
                    { bufnr = bufnr, lnum = 2, col = 4, message = "Fix: first" },
                    { bufnr = bufnr, lnum = 2, col = 4, message = "Some other diagnostic" },
                    { bufnr = bufnr, lnum = 2, col = 4, message = "Fix one: ttl" },
                }
            end
        end)

        it("offers only the supported diagnostics and resolves the chosen one", function()
            -- when
            local resolved = resolver.resolve_current()

            -- then
            assert.is_true(resolved)
            assert.are.equal(2, #offered.items)
            assert.are.equal("Resolve Test diagnostic", offered.opts.prompt)
            assert.are.equal("Fix: first", offered.opts.format_item(offered.items[1]))
            assert.are.equal("^Fix one: ", dispatched.pattern)
        end)

        it("resolves nothing when the picker is cancelled", function()
            -- given
            choice = nil

            -- when
            local resolved = resolver.resolve_current()

            -- then
            assert.is_true(resolved)
            assert.is_nil(dispatched)
        end)

        it("dispatches a diagnostic published twice without a picker", function()
            -- given
            vim.diagnostic.get = function(bufnr)
                return {
                    { bufnr = bufnr, lnum = 2, col = 4, message = "Fix: first" },
                    { bufnr = bufnr, lnum = 2, col = 4, message = "Fix: first" },
                }
            end

            -- when
            local resolved = resolver.resolve_current()

            -- then
            assert.is_true(resolved)
            assert.is_nil(offered)
            assert.are.equal("^Fix.*", dispatched.pattern)
        end)
    end)

    describe("language and resolver modules", function()
        it("uses no language name for a filetype without a language module", function()
            -- given
            vim.bo[7].filetype = "text"

            -- when
            local resolved = resolver.resolve_current()

            -- then
            assert.is_false(resolved)
            assert.is_nil(dispatched)
            assert.is_nil(scope_request)
            assert.are.equal("[Diagnostics] No supported diagnostic on current line", state.notifications[1].message)
        end)

        it("loads the language module once, at its first use", function()
            -- given
            local loads = 0
            helper.unload(LANG)
            package.preload[LANG] = function()
                loads = loads + 1
                return language
            end
            resolver = helper.reload("diagnostics-resolver")
            assert.are.equal(0, loads)

            -- when
            resolver.resolve_current()
            resolver.resolve_current()

            -- then
            assert.are.equal(1, loads)
        end)

        it("loads a resolver module only when its resolver runs", function()
            -- given
            local loads = 0
            package.preload["test.lazy"] = function()
                loads = loads + 1
                return {
                    resolve = function(ctx)
                        dispatched = ctx
                    end,
                }
            end
            table.insert(language.resolvers, { pattern = "^Lazy: ", module = "test.lazy" })
            publish({ { bufnr = 7, lnum = 2, message = "Fix: first" } })
            resolver.resolve_current()
            assert.are.equal(0, loads)

            -- when
            publish({ { bufnr = 7, lnum = 2, message = "Lazy: first" } })
            local resolved = resolver.resolve_current()

            -- then
            assert.is_true(resolved)
            assert.are.equal(1, loads)
            assert.are.equal("^Lazy: ", dispatched.pattern)
        end)

        it("notifies when a resolver module cannot be loaded", function()
            -- given
            package.preload["test.broken"] = function()
                error("boom")
            end
            table.insert(language.resolvers, { pattern = "^Broken: ", module = "test.broken" })
            publish({ { bufnr = 7, lnum = 2, message = "Broken: first" } })

            -- when
            local resolved = resolver.resolve_current()

            -- then
            assert.is_true(resolved)
            assert.is_nil(dispatched)
            assert.are.equal(vim.log.levels.ERROR, state.notifications[1].level)
            assert.is_truthy(state.notifications[1].message:find("Could not load the resolver test.broken", 1, true))
            assert.is_truthy(state.notifications[1].message:find("boom", 1, true))
        end)

        it("notifies when a resolver module has no resolve function", function()
            -- given
            helper.stub_module("test.empty", {})
            table.insert(language.resolvers, { pattern = "^Empty: ", module = "test.empty" })
            publish({ { bufnr = 7, lnum = 2, message = "Empty: first" } })

            -- when
            resolver.resolve_current()

            -- then
            assert.are.equal(vim.log.levels.ERROR, state.notifications[1].level)
            assert.is_truthy(state.notifications[1].message:find("no resolve(ctx) function", 1, true))
        end)
    end)

    describe("register", function()
        it("resolves a diagnostic with a resolver registered for a new pattern", function()
            -- given
            local custom
            resolver.register("java", "^Custom: ", function(ctx)
                custom = ctx
            end)
            publish({ { bufnr = 7, lnum = 2, message = "Custom: first" } })

            -- when
            local resolved = resolver.resolve_current()

            -- then
            assert.is_true(resolved)
            assert.are.equal(7, custom.bufnr)
            assert.are.equal("^Custom: ", custom.pattern)
            assert.are.equal("Custom: first", custom.diagnostic.message)
        end)

        it("puts a new pattern after the built-in resolvers", function()
            -- given
            local custom
            resolver.register("java", "^Fix: special", function(ctx)
                custom = ctx
            end)
            publish({ { bufnr = 7, lnum = 2, message = "Fix: special" } })

            -- when
            resolver.resolve_current()

            -- then
            assert.is_nil(custom)
            assert.are.equal("test.fix", dispatched_by)
        end)

        it("replaces the resolver of a known pattern and keeps its priority", function()
            -- given
            local custom
            resolver.register("java", "^Fix one: ", function(ctx)
                custom = ctx
            end)
            publish({ { bufnr = 7, lnum = 2, message = "Fix one: first" } })

            -- when
            resolver.resolve_current()

            -- then
            assert.is_nil(dispatched)
            assert.are.equal("^Fix one: ", custom.pattern)
        end)

        it("registers resolvers for a filetype without a language module", function()
            -- given
            local custom
            vim.bo[7].filetype = "lua"
            resolver.register("lua", "^Probe: ", function(ctx)
                custom = ctx
            end)
            publish({ { bufnr = 7, lnum = 2, message = "Probe: first" } })

            -- when
            local resolved = resolver.resolve_current()

            -- then
            assert.is_true(resolved)
            assert.are.equal("^Probe: ", custom.pattern)
            assert.are.equal(0, #state.notifications)
        end)
    end)
end)
