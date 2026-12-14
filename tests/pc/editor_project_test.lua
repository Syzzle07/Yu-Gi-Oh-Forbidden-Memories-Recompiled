-- Tests editor/project.lua without the game:
-- ./tmp/luatest.exe tests/pc/editor_project_test.lua editor/project.lua editor/names.lua
local project_path, names_path = ...
local Project, Names = dofile(project_path), dofile(names_path)

local CARDS = {
    {name = "Blue-eyes White Dragon", attack = 3000, defense = 2500, level = 8, type = 0, attribute = 0,
     star1 = 8, star2 = 1},
    {name = "Kuriboh", attack = 300, defense = 200, level = 1, type = 7, attribute = 1, star1 = 1, star2 = 1},
    {name = "Kuwagata α", attack = 1000, defense = 800, level = 4, type = 9, attribute = 2, star1 = 4, star2 = 0},
    {name = "Dark Hole", attack = 0, defense = 0, level = 0, type = 20, attribute = 0, star1 = 0, star2 = 0},
    {name = "Tiny", attack = 0, defense = 0, level = 1, type = 1, attribute = 3, star1 = 2, star2 = 0},
}
local disc_calls = 0
local game = {count = #CARDS, disc = function(id)
    disc_calls = disc_calls + 1
    local card = {}
    for key, value in pairs(CARDS[id] or {}) do card[key] = value end
    return card
end}

local function project(manifest) return Project.new(game, Names, "mods/x", "x", manifest) end
local function size(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for key, value in pairs(a) do if not same(value, b[key]) then return false end end
    for key in pairs(b) do if a[key] == nil then return false end end
    return true
end

local function test1()
    local p, calls = project(), disc_calls
    assert(not p:is_changed(1) and not p:unsaved(), "a new project has nothing changed or unsaved")
    assert(p:card(1).name == "Blue-eyes White Dragon", "a card has the disc's name")
    assert(p:card(1).attack == 3000 and disc_calls == calls + 1, "a card has the disc's values, read once")
    assert(p:card(1) == p:card(1) and disc_calls == calls + 1, "a card is read from the disc once")
    assert(size(p:fields(1)) == 0, "a new project has no fields")
end

local function test2()
    local p = project()
    p:set(1, "attack", 100)
    assert(p:is_changed(1) and p:unsaved(), "a set field is a change and unsaved")
    local fields = p:fields(1)
    assert(size(fields) == 1 and fields.attack == 100, "only the set field is written")
    assert(p:disc(1).attack == 3000, "the disc's card is not altered")
    p:set(1, "attack", 3000)
    assert(not p:is_changed(1) and size(p:fields(1)) == 0, "the disc's value is no change and no field")
    assert(not p:unsaved(), "and nothing is left to save")
    p:set(1, "attack", 2000)
    p:save(function() return true end)
    p:set(1, "attack", 3000)
    assert(p:unsaved() and next(p:fields(1)) == nil, "once saved, taking it back is a change of the file")
end

local function test3()
    local p = project()
    p:set(1, "attack", 100)
    p:set(1, "name", "Other")
    p:set(2, "level", 5)
    p:reset(1)
    assert(not p:is_changed(1) and p:card(1).name == "Blue-eyes White Dragon", "a reset card is the disc's")
    assert(size(p:fields(1)) == 0 and p:is_changed(2), "a reset card has no fields, another stays changed")
end

local function test4()
    local p = project()
    p:set(2, "type", 0)
    assert(p:fields(2).type == "Dragon", "a type comes out by name")
    p:set(1, "attribute", 1)
    assert(p:fields(1).attribute == "Dark", "an attribute comes out by name")
    p:set(3, "star1", 8)
    p:set(3, "star2", 1)
    assert(same(p:fields(3).stars, {"Sun", "Mars"}), "stars come out by name")
    p:set(5, "star1", 8)
    assert(p:fields(5).stars[2] == 0, "a star of none is the number 0")
    p:set(5, "type", 24)
    assert(p:fields(5).type == 24, "a type past 23 is its number")
end

local function test5()
    local p = project({name = "x", cards = {
        {replace = 1, attack = 500},
        {replace = "2", level = 3},
        {replace = "blue eyes white dragon", defense = 99},
        {replace = "KUWAGATA α", level = 9},
        {replace = 4, type = "Warrior", attribute = 2},
        {copy = 1, attack = 1},
        {replace = 99, attack = 1},
        {replace = 1, description = "kept"},
    }})
    assert(p:card(1).attack == 500, "a replace by number reads its entry")
    assert(p:card(2).level == 3, "a replace by a number in a string reads its entry")
    assert(p:card(1).defense == 99, "a replace by name in other case and punctuation reads its entry")
    assert(p:card(3).level == 9, "a replace by a name that is not ASCII reads its entry")
    assert(p:card(4).type == 3 and p:card(4).attribute == 2, "a type and an attribute read by name or number")
    assert(p:card(1).attack ~= 1, "an entry with copy is ignored")
    assert(p:card(1).description == "kept" and p:fields(1).description == "kept", "a description is kept")
    assert(not project({name = "x"}):unsaved(), "a manifest without cards reads nothing")
    assert(size(project({cards = 5}):fields(1)) == 0, "a manifest whose cards is not a table reads nothing")
end

local function test6()
    local p = project({cards = {{replace = 1, defense = 99}, {replace = 1, attack = 700}}})
    assert(p:card(1).attack == 700, "the later entry's value wins")
    assert(p:card(1).defense == 99, "the earlier entry's other values stay")
end

local function test7()
    local p = project()
    p:set(4, "type", 3)
    local fields = p:fields(4)
    assert(fields.type == "Warrior", "a magic card can be made a monster")
    assert(fields.stars ~= nil, "a magic card made a monster writes stars, unchanged")
end

local function test8()
    local writes = {}
    local function write(folder, name, cards) writes[#writes + 1] = {folder, name, cards} return true end
    local p = project()
    p:set(1, "attack", 100)
    p:set(1, "name", "Other")
    assert(p:save(write) == true, "a save that writes succeeds")
    assert(writes[1][1] == "mods/x" and writes[1][2] == "x", "a new project writes its folder and name")
    assert(size(writes[1][3]) == 1, "only the touched cards are written")
    local card = writes[1][3][1]
    assert(card.attack == 100 and card.name == "Other", "a written card has its whole fields")
    assert(not p:unsaved(), "after a save nothing is unsaved")
    p:set(2, "level", 5)
    p:save(write)
    assert(writes[2][2] == nil, "a saved project writes no name")
    assert(writes[2][3][2] ~= nil and writes[2][3][1] == nil, "only cards touched since the last save")
    p:set(3, "attack", 1)
    local ok, why = p:save(function() return nil, "no room" end)
    assert(ok == nil and why == "no room", "a write that fails returns its why")
    assert(p:unsaved(), "a failed save leaves the project unsaved")
end

local function test9()
    local p = project({cards = {{replace = 1, attack = 500}}})
    local written = "none"
    p:save(function(_, _, cards) written = cards return true end)
    assert(type(written) == "table" and size(written) == 0, "a manifest read and saved untouched writes no card")
end

for _, test in ipairs({test1, test2, test3, test4, test5, test6, test7, test8, test9}) do test() end
print("editor project: ok")
