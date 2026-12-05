-- LuaLS plugin: teach the language server about Playdate's CoreLibs class() pattern.
--
--   class("Foo").extends(gfx.sprite)
--
-- creates the global `Foo` at runtime, which static analysis can't see. This plugin
-- rewrites it (only inside LuaLS, never on disk) into:
--
--   ---@class Foo : _Sprite
--   ---@overload fun(...): Foo
--   Foo = {}
--
-- so `Foo`, `Foo()` and `self` inside `Foo:method()` all get proper types.

local function parentType(expr)
    expr = expr:gsub("%s", "")
    if expr == "" then return "_Object" end
    if expr:match("%.sprite$") or expr == "sprite" then return "_Sprite" end
    if expr:match("^[%a_][%w_]*$") then return expr end -- another user class
    return "_Object"
end

function OnSetText(uri, text)
    if not text:find("class", 1, true) then return nil end
    local diffs = {}
    local pattern = "()class%(%s*[\"']([%a_][%w_]*)[\"'][^)]*%)%s*%.%s*extends%s*%(([^)]*)%)()"
    for start, name, parent, finish in text:gmatch(pattern) do
        -- only statements at the start of a line (skip comments / strings mid-line)
        local lineStart = text:sub(1, start - 1):match("[^\n]*$")
        if lineStart:match("^%s*$") then
            diffs[#diffs + 1] = {
                start  = start,
                finish = finish - 1,
                text   = ("---@class %s : %s\n---@overload fun(...): %s\n%s = {}")
                    :format(name, parentType(parent), name, name),
            }
        end
    end
    return #diffs > 0 and diffs or nil
end
