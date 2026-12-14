-- Tests of editor/widgets.lua with a fake drawing table. Run: luatest tests/pc/editor_widgets_test.lua editor/widgets.lua
local path = ...
local W = dofile(path)

-- A fake `ui` that records every call: text_width is 8 pixels per UTF-8 character times unit.
local function make_ui(unit, touch)
    local u = {unit = unit or 1, touch = touch or 0, calls = {}}
    local function rec(name, ...)
        u.calls[#u.calls + 1] = {name = name, ...}
    end
    u.fill = function(x, y, w, h, color) rec("fill", x, y, w, h, color) end
    u.text = function(x, middle, text, color) rec("text", x, middle, text, color) end
    u.clip = function(x, y, w, h) rec("clip", x, y, w, h) end
    u.text_width = function(text) return 8 * (utf8.len(text) or 0) end
    return u
end

local function count(u, name)
    local n = 0
    for _, call in ipairs(u.calls) do
        if call.name == name then n = n + 1 end
    end
    return n
end

local function texts(u)
    local out = {}
    for _, call in ipairs(u.calls) do
        if call.name == "text" then out[#out + 1] = call[3] end
    end
    return out
end

local function last_text(u)
    local t = texts(u)
    return t[#t]
end

local tests = {}
local function test(name, f) tests[#tests + 1] = {name = name, f = f} end

test("button press", function()
    local u = make_ui()
    local w = W.new(u)
    w:begin(480, 270)
    w:button("ok", 10, 10, 100, "OK")
    w:finish()
    assert(w:event({type = "down", x = 20, y = 20, button = 1}) == nil)
    local a = w:event({type = "up", x = 20, y = 20, button = 1})
    assert(a and a.id == "ok" and a.kind == "press")
end)

test("disabled button", function()
    local u = make_ui()
    local w = W.new(u)
    w:begin(480, 270)
    w:button("no", 10, 10, 100, "No", {disabled = true})
    w:finish()
    w:event({type = "down", x = 20, y = 20, button = 1})
    assert(w:event({type = "up", x = 20, y = 20, button = 1}) == nil)
end)

test("down on one button, up on another", function()
    local u = make_ui()
    local w = W.new(u)
    w:begin(480, 270)
    w:button("a", 10, 10, 100, "A")
    w:button("b", 10, 100, 100, "B")
    w:finish()
    w:event({type = "down", x = 20, y = 20, button = 1})
    assert(w:event({type = "up", x = 20, y = 120, button = 1}) == nil)
    -- and up where nothing is
    w:event({type = "down", x = 20, y = 20, button = 1})
    assert(w:event({type = "up", x = 400, y = 200, button = 1}) == nil)
end)

test("button draws its box and text", function()
    local u = make_ui(2)
    local w = W.new(u)
    assert(w.row == 56)
    w:begin(480, 270)
    w:button("ok", 10, 10, 100, "OK", {accent = true})
    w:finish()
    assert(count(u, "fill") == 1 and count(u, "text") == 1)
    assert(u.calls[1][5] == W.colors.accent)
    assert(last_text(u) == "OK")
end)

test("touch sets the row height", function()
    local u = make_ui(1, 44)
    local w = W.new(u)
    assert(w.row == 44)
end)

test("label is cut with dots at a character boundary", function()
    local u = make_ui()
    local w = W.new(u)
    w:label(0, 0, 200, "short")
    w:label(0, 30, 40, "abcdef")
    w:label(0, 60, 40, "a\195\169bcd")
    w:label(0, 90, 32, "a\195\169bcd")
    local t = texts(u)
    assert(t[1] == "short" and t[2] == "ab..." and t[3] == "a\195\169bcd" and t[4] == "a...")
end)

-- --- lists: at 10,20, 300 wide and 280 high, so ten rows of 28 ------------

local function list(u, w, count, selected)
    local asked = {}
    u.calls = {}
    w:begin()
    w:list("l", 10, 20, 300, 280, count, function(i)
        asked[#asked + 1] = i
        return "row " .. i, i % 2 == 0 and "even" or nil
    end, selected)
    w:finish()
    return asked
end

local function press(w, x, y)
    local first = w:event({type = "down", x = x, y = y, button = 1})
    local second = w:event({type = "up", x = x, y = y, button = 1})
    return second or first, first
end

local function key(w, name) return w:event({type = "key", key = name}) end

test("only the rows in sight are asked for", function()
    local u = make_ui()
    local w = W.new(u)
    local asked = list(u, w, 5000)
    assert(asked[1] == 1 and #asked == 10, #asked)
    w:event({type = "drag", x = 50, y = 50, dy = -14})
    asked = list(u, w, 5000)
    assert(asked[1] == 1 and asked[#asked] == 11, "half a row down shows parts of eleven")
end)

test("a list scrolls and stops at its ends", function()
    local u = make_ui()
    local w = W.new(u)
    list(u, w, 100)
    local _, moved = w:event({type = "wheel", x = 50, y = 50, wheel = 1})
    assert(not moved, "already at the top")
    _, moved = w:event({type = "wheel", x = 50, y = 50, wheel = -1})
    assert(moved and list(u, w, 100)[1] == 4, "a notch is three rows")
    w:event({type = "drag", x = 50, y = 50, dy = -100000})
    local asked = list(u, w, 100)
    assert(asked[1] == 91 and asked[#asked] == 100)
    w:event({type = "drag", x = 50, y = 50, dy = 100000})
    assert(list(u, w, 100)[1] == 1)
    _, moved = w:event({type = "wheel", x = 400, y = 50, wheel = -1})
    assert(not moved, "the wheel beside the list")
end)

test("the bar scrolls, and only a list too long has one", function()
    local u = make_ui()
    local w = W.new(u)
    list(u, w, 5)
    assert(not w:grabs(305, 50))
    list(u, w, 100)
    assert(w:grabs(305, 50) and not w:grabs(50, 50))
    w:event({type = "down", x = 305, y = 299, button = 1})
    assert(list(u, w, 100)[1] == 91, "a press at the bar's foot")
    w:event({type = "move", x = 600, y = -500})
    assert(list(u, w, 100)[1] == 1, "held, it follows past the list")
    assert(w:event({type = "up", x = 305, y = 25, button = 1}) == nil, "the bar is no row")
    local _, redraw = w:event({type = "move", x = 305, y = 250})
    assert(not redraw, "let go")
end)

test("holding the thumb off its middle does not move it", function()
    local u = make_ui()
    local w = W.new(u)
    list(u, w, 20)
    w:event({type = "down", x = 305, y = 22, button = 1})
    assert(list(u, w, 20)[1] == 1)
    w:event({type = "up", x = 305, y = 22, button = 1})
end)

test("a press gives the row drawn there", function()
    local u = make_ui()
    local w = W.new(u)
    list(u, w, 100)
    w:event({type = "drag", x = 50, y = 50, dy = -14})
    list(u, w, 100)
    assert(press(w, 50, 20 + 13).row == 1 and press(w, 50, 20 + 15).row == 2)
    w:event({type = "down", x = 50, y = 30, button = 1})
    assert(w:event({type = "up", x = 50, y = 130, button = 1}) == nil, "let go on another row")
    list(u, w, 3)
    assert(press(w, 50, 200) == nil, "below the last row")
end)

test("the keys move the selection and keep it in sight", function()
    local u = make_ui()
    local w = W.new(u)
    local selected
    local function go(name)
        list(u, w, 100, selected)
        local action = key(w, name)
        if action then
            assert(action.kind == "row" and action.keys)
            selected = action.row
        end
        local asked = list(u, w, 100, selected)
        return selected, asked[1], asked[#asked]
    end
    assert(go("down") == 1)
    assert(go("up") == 1)
    for _ = 1, 10 do go("down") end
    local row, first, last = go("down")
    assert(row == 12 and first == 3 and last == 12, "whole at the foot")
    assert(go("page_down") == 21)
    row, first, last = go("end")
    assert(row == 100 and last == 100)
    row, first = go("home")
    assert(row == 1 and first == 1)
    list(u, w, 0)
    assert(key(w, "down") == nil, "an empty list")
end)

test("scroll_to shows the row", function()
    local u = make_ui()
    local w = W.new(u)
    w:scroll_to("l", 50)
    local asked = list(u, w, 100)
    assert(asked[1] < 50 and asked[#asked] > 50)
    w:scroll_to("l", 1)
    assert(list(u, w, 100)[1] == 1)
end)

-- --- fields ---------------------------------------------------------------

-- A name and a number (text at x 18, eight pixels a character), a list and a button; `values` is the screen's.
local function form(u, w, values)
    u.calls = {}
    w:begin()
    w:field("name", 10, 10, 200, values.name, {max = 8, placeholder = "none yet"})
    w:field("number", 10, 50, 200, values.number, {digits = true, max = 4})
    w:list("l", 10, 90, 200, 84, 20, function(i) return tostring(i) end, values.row)
    w:button("ok", 10, 180, 100, "OK")
    w:finish()
end

-- An event for the form, whose changes go into `values` as a screen's would; the form is drawn again.
local function send(u, w, values, e)
    local action = w:event(e)
    if action and action.kind == "change" then values[action.id] = action.text end
    if action and action.kind == "row" then values.row = action.row end
    form(u, w, values)
    return action
end

local function new_form(name, number)
    local u, values = make_ui(), {name = name or "", number = number or "12"}
    local w = W.new(u)
    form(u, w, values)
    local function typed(text) return send(u, w, values, {type = "text", text = text}) end
    local function pressed(x, y)
        local done = send(u, w, values, {type = "down", x = x, y = y, button = 1})
        return done, send(u, w, values, {type = "up", x = x, y = y, button = 1})
    end
    local function keyed(name_of_key) return send(u, w, values, {type = "key", key = name_of_key}) end
    return values, typed, pressed, keyed, w, u
end

test("typing goes to the field pressed, at the caret", function()
    local values, typed, pressed, keyed, w = new_form("abcd")
    assert(typed("x") == nil and w:focused() == nil)
    pressed(18 + 17, 20)
    assert(w:focused() == "name")
    typed("X")
    assert(values.name == "abXcd", values.name)
    keyed("left") keyed("left") typed("1")
    assert(values.name == "a1bXcd", values.name)
    keyed("home") typed("0") keyed("end") typed("9")
    assert(values.name == "0a1bXcd9", values.name)
    assert(typed("more") == nil and values.name == "0a1bXcd9", "eight characters at most")
end)

test("a whole character goes, not a byte of it", function()
    local values, typed, pressed, keyed = new_form("caf\195\169")
    pressed(150, 20)
    keyed("backspace")
    assert(values.name == "caf", values.name)
    typed("\195\169\195\168") keyed("left") keyed("left") keyed("delete")
    assert(values.name == "caf\195\168", values.name)
    assert(typed("\9\13") == nil and typed("\255") == nil, "control characters and bytes that are no text")
end)

test("a number is replaced by what is typed first", function()
    local values, typed, pressed, keyed = new_form("", "3000")
    pressed(150, 60)
    typed("2x5")
    assert(values.number == "25", values.number)
    typed("00") typed("9")
    assert(values.number == "2500", values.number)
    pressed(150, 20) pressed(150, 60)
    keyed("backspace")
    assert(values.number == "", "the whole number")
    typed("7") pressed(150, 20) pressed(150, 60) keyed("end") typed("5")
    assert(values.number == "75", "a caret key keeps it")
end)

test("the screen's own value puts the caret at its end", function()
    local values, typed, pressed, keyed = new_form("ab")
    pressed(18, 20)
    typed("1")
    assert(values.name == "1ab")
    values.name = "new"
    keyed("other")
    typed("2")
    assert(values.name == "new2", values.name)
end)

test("tab, enter and a press elsewhere finish a field", function()
    local values, typed, pressed, keyed, w = new_form("ab")
    pressed(150, 20)
    local action = keyed("tab")
    assert(action.kind == "done" and action.id == "name" and action.text == "ab" and w:focused() == "number")
    keyed("tab")
    assert(w:focused() == "name", "round to the first")
    action = keyed("enter")
    assert(action.kind == "done" and action.enter and w:focused() == nil)
    keyed("tab")
    assert(w:focused() == "name", "tab without a focus")
    local done, ok = pressed(20, 190)
    assert(done.kind == "done" and done.id == "name" and ok.kind == "press" and ok.id == "ok")
    assert(values.name == "ab")
end)

test("the list answers the keys a field does not use", function()
    local values, _, pressed, keyed = new_form("ab")
    pressed(150, 20)
    keyed("down") keyed("down")
    assert(values.row == 2 and keyed("left") == nil)
end)

test("another row finishes the field first, but not a search", function()
    local values, typed, pressed, keyed, w, u = new_form("ab")
    pressed(150, 20)
    typed("c")
    local action = keyed("down")
    assert(action.kind == "row" and action.before.kind == "done" and action.before.text == "abc")
    assert(w:focused() == nil and values.name == "abc")
    w:begin()
    w:field("search", 10, 10, 200, "", {keeps = true})
    w:list("l", 10, 90, 200, 84, 20, tostring, 1)
    w:finish()
    w:event({type = "down", x = 20, y = 20, button = 1})
    action = key(w, "down")
    assert(action.row == 2 and not action.before and w:focused() == "search")
    assert(u)
end)

test("what is under a question does not answer", function()
    local u = make_ui()
    local w = W.new(u)
    w:begin()
    w:button("under", 10, 10, 100, "Under")
    w:list("l", 10, 90, 200, 84, 20, tostring, 1)
    w:shut()
    w:button("over", 200, 10, 100, "Over")
    w:finish()
    assert(press(w, 20, 20) == nil and press(w, 20, 100) == nil and key(w, "down") == nil)
    assert(not w:grabs(205, 100) and press(w, 210, 20).id == "over")
end)

test("drawing stays inside lists and fields", function()
    local _, _, pressed, _, _, u = new_form("a long nam")
    pressed(150, 20)
    local clip, kept = nil, 0
    for _, call in ipairs(u.calls) do
        if call.name == "clip" then
            assert((call[1] == nil) == (clip ~= nil), "each clip is taken away before the next")
            clip = call[1] and call or nil
        elseif clip then
            kept = kept + 1
        else
            assert(call.name == "fill" or call[3] == "OK", "text outside a clip: " .. tostring(call[3]))
        end
    end
    assert(clip == nil and kept > 5)
end)

test("what is not drawn any more is forgotten", function()
    local values, typed, pressed, _, w, u = new_form("ab")
    pressed(150, 20)
    w:event({type = "wheel", x = 50, y = 100, wheel = -1})
    w:begin()
    w:finish()
    assert(w:focused() == nil and next(w.states) == nil)
    form(u, w, values)
    assert(typed("x") == nil)
end)

local globals = {}
for name in pairs(_G) do globals[name] = true end
for _, t in ipairs(tests) do
    local ok, why = pcall(t.f)
    if not ok then error(t.name .. ": " .. tostring(why), 0) end
end
dofile(path)
for name in pairs(_G) do assert(globals[name], "a global: " .. tostring(name)) end
print("editor widgets: ok")
