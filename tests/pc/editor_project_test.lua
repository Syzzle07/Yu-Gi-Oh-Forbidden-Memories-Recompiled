-- Tests editor/project.lua without the game:
-- ./tmp/luatest.exe tests/pc/editor_project_test.lua editor/project.lua editor/names.lua editor/pools.lua
local project_path, names_path, pools_path, fusion_path = ...
local Project, Names = dofile(project_path), dofile(names_path)
local Pools = pools_path and dofile(pools_path)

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

-- --- drops ----------------------------------------------------------------

local DISC_POOLS = {
    [1] = {pow = {[1] = 1000, [2] = 1048}, bcd = {[2] = 2048}, tec = {[3] = 2048}},
    [2] = {pow = {[4] = 2048}, bcd = {[5] = 1024, [6] = 1024}, tec = {[5] = 1024, [6] = 1024}},
    [3] = {pow = {[1] = 2048}, bcd = {[1] = 2048}, tec = {[1] = 2048}},
}
local disc_reads = 0
local pools = pools_path and {count = 3, names = {[1] = "Simon Muran", [2] = "Teana", [3] = "Jono"},
    apply = Pools.apply, edit_for = Pools.edit_for, same = Pools.same,
    disc = function(opponent, pool)
        disc_reads = disc_reads + 1
        return (DISC_POOLS[opponent] or {})[pool]
    end}

local function pooled(manifest) return Project.new(game, Names, "mods/x", "x", manifest, pools) end

local function drops_tests()
    local p = pooled()
    assert(p:opponents() == 3 and p:opponent_name(1) == "Simon Muran", "the opponents and their names")
    assert(p:opponent_of("simon muran") == 1 and p:opponent_of("2") == 2, "an opponent by name or number")
    assert(p:opponent_of("Nobody") == nil, "an unknown opponent is none")
    local reads = disc_reads
    assert(p:disc_pool(1, "pow")[1] == 1000 and p:disc_pool(1, "pow")[1] == 1000 and disc_reads == reads + 1,
           "the disc's pool is read once")
    assert(not p:pool_changed(1, "pow") and not p:unsaved(), "untouched, the pool is the disc's and nothing is unsaved")

    p:set_weight(1, "pow", 2, 500)
    assert(p:pool(1, "pow")[2] == 500, "the weight set")
    assert(p:pool(1, "pow")[1] == 1548, "the rest scaled as the port scales them")
    assert(p:pool_changed(1, "pow") and p:opponent_changed(1) and p:unsaved(), "a change, unsaved")
    local edit = p:drop_edit(1, "pow")
    assert(edit and edit[2] == 500 and not edit.replace, "the shortest edit lists the card")

    p:take_out(1, "pow", 1)
    assert(p:pool(1, "pow")[1] == nil, "a card taken out")
    p:reset_pool(1, "pow")
    assert(not p:pool_changed(1, "pow") and not p:unsaved(), "as on the disc again, nothing unsaved")

    local q = pooled({drops = {["SIMON MURAN"] = {pow = {["2"] = 100, replace = true}, bcd = 5},
                               Nobody = {pow = {[1] = 1}}}})
    assert(q:pool(1, "pow")[2] == 2048 and q:pool(1, "pow")[1] == nil,
           "a pool read by name, its card by number, made as the port makes it")
    assert(not q:pool_changed(1, "bcd"), "what the editor cannot read is not shown")

    -- The loader applies every entry in turn: "all" to each opponent, then the others.
    local r = pooled({drops = {["SIMON MURAN"] = {pow = {["2"] = 100, replace = true}},
                               all = {pow = {[1] = 512}}, Teana = {bcd = {[4] = 1024}}}})
    assert(r:pool(1, "pow")[2] == 2048 and r:pool(1, "pow")[1] == nil,
           "an all entry scales every opponent's pool, then the named one's replace applies")
    assert(r:pool(2, "pow")[1] == 512, "all reaches every opponent")
    assert(r:pool(2, "bcd")[4] == 1024 and r:pool(2, "bcd")[5] == 512, "a named opponent's entry, the rest scaled")

    local writes = {}
    q:set_weight(2, "tec", 5, 200)
    q:save(function(folder, name, cards, drops) writes[#writes + 1] = {folder, name, cards, drops} return true end)
    assert(writes[1][4][2] and writes[1][4][2].tec[5] == 200, "the drops are written with the cards")
    assert(writes[1][4][1] == nil, "a pool left as the file has it is not written again")
    assert(writes[1][4][2].pow == nil, "and another pool of the same opponent is not")
    assert(not q:unsaved(), "after a save nothing is unsaved")
end

-- --- fusions --------------------------------------------------------------
--
-- The disc's table is the reader's list, rows {low, high, result}, each card named by
-- yfm.cards.disc. The mod's "fusions" is the game's own list of rules (notes/gameplay-tables.md).
-- Reads run in order, as the game applies them: a with rule sets its pair (null: never), a
-- remove takes a result's recipes away, a remove of all takes the disc's table away.

-- The disc's fusions of this test's cards: 1 + 2 = 3, 2 + 4 = 5, and 3 + 4 = 5 under two records.
local DISC_FUSIONS = {{1, 2, 3}, {2, 4, 5}, {3, 4, 5}, {3, 4, 5}}
local function disc_fusions(limit)
    local out = {}
    for i = 1, math.min(#DISC_FUSIONS, limit or #DISC_FUSIONS) do out[i] = DISC_FUSIONS[i] end
    return out
end

-- A project of this test's cards, with the disc's fusions (and no pools: fusions need none).
local function fused(manifest)
    local cards_with_fusions = {count = game.count, disc = game.disc, fusions = disc_fusions}
    return Project.new(cards_with_fusions, Names, "mods/x", "x", manifest)
end

local function row_of(p, a, b)
    for _, each in ipairs(p:fusion_rows()) do
        if each.a == a and each.b == b then return each end
    end
end

local function fusion_tests()
    local p = fused()
    assert(#p:fusion_rows() == 3, "the disc's pairs, one row each")
    local row = p:fusion_rows()[1]
    assert(row.a == 1 and row.b == 2 and row.result == 3 and not row.mod, "a disc row: its cards and what it makes")
    assert(p:fusion_name(1) == "Blue-eyes White Dragon", "a card by its name")

    -- A mod's rule over the disc's: the same pair, what it makes now; another is forbidden.
    local q = fused({fusions = {{with = {2, 1}, result = 5}, {with = {"kuriboh", 4}, result = false}}})
    local changed = row_of(q, 1, 2)
    assert(changed and changed.result == 5 and changed.mod, "the mod's rule takes the disc's pair, either order")
    assert(q:fusion_changed(1, 2), "and the row says so")
    local forbidden = row_of(q, 2, 4)
    assert(forbidden and forbidden.result == nil and forbidden.mod, "a forbidden fusion is a row of its own")
    assert(q:fusion_changed(2, 4), "and a change")

    -- Save writes only what differs from the disc: the two rules, the rest of the file's left as it is.
    local rules = q:fusion_edits()
    assert(#rules == 2, "two rules: the pair changed and the one forbidden")
    assert(rules[2].result == nil, "the forbidden one is null")

    -- A remove of a result the disc makes is written as the result (the rule the game reads).
    local r = fused({fusions = {{remove = 5}}})
    assert(#r:fusion_rows() == 1 and row_of(r, 1, 2), "the disc's pairs that make 5 are gone")
    local removes = r:fusion_edits()
    assert(#removes == 1 and removes[1].remove == 5, "and the remove is written")
    -- A remove of all, as the file has it, is not shown: the rows are the mod's and the disc's off.
    local all = fused({fusions = {{remove = "all"}}})
    assert(#all:fusion_rows() == 0 and #all:fusion_edits() == 0, "a remove of all is the file's, not written again")

    -- A rule the editor cannot read stays in the file: it is not shown, and not written again.
    local s = fused({fusions = {{with = {1, 2}, result = 99}, {with = {1}, result = 2}, "text"}})
    assert(row_of(s, 1, 2).result == 3, "a rule naming a card the disc lacks is not shown")
    assert(#s:fusion_edits() == 0, "and nothing is written for a file the editor did not change")

    -- A mod's new pair, added through the screen: it is written.
    s:set_fusion(1, 4, 5)
    assert(s:fusion_changed(1, 4), "a new pair is a change")
    local edits = s:fusion_edits()
    assert(#edits == 1 and edits[1].with[1] == 1 and edits[1].with[2] == 4 and edits[1].result == 5, "written")

    -- Save hands them to write(), and they are then the file's.
    local writes = {}
    s:save(function(folder, name, cards, drops, fusions)
        writes[#writes + 1] = {folder, name, cards, drops, fusions}
        return true
    end)
    assert(writes[1][5] and writes[1][5][1].with[2] == 4, "the fusions go with the cards")
    assert(not s:unsaved(), "after a save nothing is unsaved")
    assert(#s:fusion_edits() == 0, "and nothing is written again")

    -- A remove only takes the disc's answer away: a with rule of the mod's before it still
    -- fuses (tables.c read_fusion logs the removal, and Tables_Fusion is asked first).
    local u = fused({fusions = {{with = {1, 2}, result = 5}, {remove = 5}}})
    local kept = row_of(u, 1, 2)
    assert(kept and kept.result == 5 and kept.mod, "A + B still fuses under a remove of its result")
    assert(row_of(u, 2, 4) == nil, "the disc's other recipes of 5 are gone")
    for _, rule in ipairs(u:fusion_edits()) do
        assert(not (rule.with and rule.with[1] == 1 and rule.result == nil), "Save does not rewrite A + B as null")
    end

    -- Two results whose every recipe a remove takes away: each is written as its own remove.
    local v = fused({fusions = {{remove = 3}, {remove = 5}}})
    assert(#v:fusion_rows() == 0, "every disc pair is gone")
    local two = {}
    for _, rule in ipairs(v:fusion_edits()) do
        if rule.remove then two[#two + 1] = rule.remove end
    end
    assert(#two == 2 and two[1] == 3 and two[2] == 5, "every fully removed result is written")

    -- Taking a pair back to the disc's is no change.
    s:set_fusion(1, 4, nil)
    assert(not s:fusion_changed(1, 4) and row_of(s, 1, 4) == nil, "as on the disc again")

    -- A rule with no "result" member is one the game drops (tables.c read_fusion notes it and
    -- returns): the disc's answer stands, and the rule is kept in the file as it is, not
    -- rewritten as a forbid.
    local n = fused({fusions = {{with = {1, 2}}}})
    local disc_pair = row_of(n, 1, 2)
    assert(disc_pair and disc_pair.result == 3 and not disc_pair.mod, "a with rule with no result changes nothing")
    assert(#n:fusion_edits() == 0, "and Save writes nothing for it")
end

for _, test in ipairs({test1, test2, test3, test4, test5, test6, test7, test8, test9}) do test() end
if pools_path then drops_tests() end
if fusion_path then fusion_tests() end
print("editor project: ok")
