-- Tests editor/project.lua without the game:
-- ./tmp/luatest.exe tests/pc/editor_project_test.lua editor/project.lua editor/names.lua editor/pools.lua
local paths = {...}
local project_path, names_path, pools_path, fusion_path, equip_path, random_path = ...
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
local function size(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end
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

-- The disc's decks have the 16 cards a deck test needs to stay over the game's 14, but Jono's has 10 only.
local RETAIL_DECK = {}
for card = 1, 16 do RETAIL_DECK[card] = 128 end
local DISC_POOLS = {
    [1] = {pow = {[1] = 1000, [2] = 1048}, bcd = {[2] = 2048}, tec = {[3] = 2048}, deck = RETAIL_DECK},
    [2] = {pow = {[4] = 2048}, bcd = {[5] = 1024, [6] = 1024}, tec = {[5] = 1024, [6] = 1024}, deck = RETAIL_DECK},
    [3] = {pow = {[1] = 2048}, bcd = {[1] = 2048}, tec = {[1] = 2048}, deck = {[1] = 204, [2] = 204, [3] = 204,
        [4] = 204, [5] = 204, [6] = 204, [7] = 204, [8] = 204, [9] = 204, [10] = 208}},
}
local disc_reads = 0
local pools = pools_path and {count = 3, names = {[1] = "Simon Muran", [2] = "Teana", [3] = "Jono"},
    apply = Pools.apply, edit_for = Pools.edit_for, same = Pools.same, scaled = Pools.scaled,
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

    -- A weight past 16 bits is what the game keeps: 65535 (tables.c read_pool, 0xFFFF), then scaled as it does.
    local big = pooled({drops = {["SIMON MURAN"] = {pow = {[1] = 70000, [2] = 30000}}}})
    local capped_pool = Pools.apply(p:disc_pool(1, "pow"), {[1] = 65535, [2] = 30000}, false, false)
    assert(Pools.same(big:pool(1, "pow"), capped_pool), "a weight of 70000 is the 65535 the game keeps")
    assert(not Pools.same(big:pool(1, "pow"), Pools.apply(p:disc_pool(1, "pow"), {[1] = 70000, [2] = 30000}, false, false)),
           "not the number as it is written")

    -- A written pool padded to 2048 keeps the game's 16 bits (tables.c read_pool, 0xFFFF): a weight past that
    -- would be read smaller, and the pool would not deal what was shown. 203 adds up to 203, padded by 10.
    local padded = p:padded({[1] = 200, [2] = 2, [3] = 1})
    assert(padded[2] >= 20 and padded[3] >= 10, "the small weights padded: 203 is 2048 in 10.09...")
    assert(padded[1] >= 2000, "and 200 by it: 2000 at least")
    -- The cap is a guard: a weight is no more than the pool's total, so a padded one is never past 2048 (below).
    local small = {}
    for card = 1, 3 do small[card] = card * 100 end
    local small_padded, sum = p:padded(small), 0
    for card, weight in pairs(small_padded) do
        sum = sum + weight
        assert(weight <= 65535, "a padded weight is in the game's 16 bits")
    end
    assert(sum <= 2048, "and the padded pool is at most what the game scales to")

    -- The loader applies every entry in turn, in the file's order (tables.c read_pool_table, Json_At): "all" is no
    -- earlier than a named entry written before it. yfm.project.read gives that order in the table's metatable
    -- (editor_data.c push_json), as Lua's table does not keep it.
    local in_file_order = setmetatable(
        {["SIMON MURAN"] = {pow = {replace = true, [1] = 2048}}, all = {pow = {[2] = 512}}},
        {__order = {"SIMON MURAN", "all"}})
    local ordered = pooled({drops = in_file_order})
    -- The named entry first: card 1 alone at 2048; then "all" gives card 2 512, and card 1 the rest.
    assert(ordered:pool(1, "pow")[2] == 512 and ordered:pool(1, "pow")[1] == 1536,
           "the file's order, not \"all\" first")
    local sorted = pooled({drops = {["SIMON MURAN"] = {pow = {replace = true, [1] = 2048}},
                                    all = {pow = {[2] = 512}}}})
    assert(sorted:pool(1, "pow")[2] == nil and sorted:pool(1, "pow")[1] == 2048,
           "while a table without the file's order reads \"all\" first")
    -- Within one opponent's object too: "pow" and "S/A-POW" are one pool, applied in the file's order
    -- (tables.c read_pool_table reads each member in turn, the pool named by its spelling).
    local spelled = setmetatable(
        {["SIMON MURAN"] = setmetatable({["S/A-POW"] = {replace = true, [1] = 2048}, pow = {[2] = 512}},
                                        {__order = {"S/A-POW", "pow"}})}, {__order = {"SIMON MURAN"}})
    local in_order = pooled({drops = spelled})
    -- "S/A-POW" first: card 1 alone at 2048; then "pow" gives card 2 512, and card 1 the rest.
    assert(in_order:pool(1, "pow")[2] == 512 and in_order:pool(1, "pow")[1] == 1536,
           "two spellings of one pool apply in the file's order")
    local other_order = pooled({drops = {["SIMON MURAN"] = setmetatable(
        {["S/A-POW"] = {replace = true, [1] = 2048}, pow = {[2] = 512}}, {__order = {"pow", "S/A-POW"}})}})
    assert(other_order:pool(1, "pow")[2] == nil and other_order:pool(1, "pow")[1] == 2048,
           "and the other way round when the file has them so")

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

    -- The game applies the file's entries in turn ("all", then the named one: tables.c read_pool_table and
    -- Tables_PoolFor), so what Save writes for a duelist must, applied after what comes before it, give
    -- exactly what the screen showed.
    local s = pooled({drops = {all = {pow = {replace = true, [1] = 2048}}, ["SIMON MURAN"] = {pow = {[2] = 300}}}})
    s:set_weight(1, "pow", 3, 400)
    local shown = {}
    for card, weight in pairs(s:pool(1, "pow")) do shown[card] = weight end
    local written
    s:save(function(folder, name, cards, drops) written = drops return true end)
    local again = pooled({drops = {all = {pow = {replace = true, [1] = 2048}}, ["SIMON MURAN"] = {pow = written[1].pow}}})
    assert(same(again:pool(1, "pow"), shown), "the written entry gives what was shown, after \"all\"")

    -- A card the disc lacks (a mod's card): the game may know it by name (tables.c read_pool, Cards_Named) and
    -- this editor cannot, so it is kept, not dropped: Save writes it back as the file had it.
    local kept = pooled({drops = {["SIMON MURAN"] = {pow = {["New Card"] = 100, [2] = 512}}}})
    assert(kept:pool(1, "pow")[2] ~= nil and kept:pool(1, "pow")["New Card"] == nil,
           "a card the disc lacks is not in the pool")
    local kept_writes = {}
    kept:set_weight(1, "pow", 2, 700)
    kept:save(function(folder, name, cards, drops) kept_writes[#kept_writes + 1] = drops return true end)
    assert(kept_writes[1][1] and kept_writes[1][1].pow, "the pool is written")
    assert(kept_writes[1][1].pow["New Card"] == 100, "and the card the disc lacks with it")
    -- Untouched, it writes nothing; put back as the disc has it, it is still kept.
    local untouched = pooled({drops = {["SIMON MURAN"] = {pow = {["New Card"] = 100}}}})
    local untouched_writes = {}
    untouched:save(function(folder, name, cards, drops) untouched_writes[#untouched_writes + 1] = drops return true end)
    assert(next(untouched_writes[1]) == nil, "a pool only of a card the disc lacks is not written again")
    untouched = pooled({drops = {["SIMON MURAN"] = {pow = {["New Card"] = 100, [2] = 512}}}})
    untouched:set_weight(1, "pow", 2, 0)
    untouched:reset_pool(1, "pow")
    untouched:save(function(folder, name, cards, drops) untouched_writes[#untouched_writes + 1] = drops return true end)
    assert(untouched_writes[2][1].pow["New Card"] == 100, "as on the disc again, the card the disc lacks stays")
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

    -- A mod's rule over the disc's: the same pair, what it makes now; another is forbidden (a null
    -- result: a false is a boolean, which the game drops, tested below). A null reaches Lua as false,
    -- its name kept in the rule's metatable (editor_data.c push_json), as the test makes it by hand.
    local null_rule = setmetatable({with = {"kuriboh", 4}, result = false}, {__null = {result = true}})
    local q = fused({fusions = {{with = {2, 1}, result = 5}, null_rule}})
    local changed = row_of(q, 1, 2)
    assert(changed and changed.result == 5 and changed.mod, "the mod's rule takes the disc's pair, either order")
    assert(q:fusion_changed(1, 2), "and the row says so")
    local forbidden = row_of(q, 2, 4)
    assert(forbidden and forbidden.result == nil and forbidden.mod, "a forbidden fusion is a row of its own")
    assert(q:fusion_changed(2, 4), "and a change")

    -- Save writes only what differs from the disc, and not a rule the file already says: both
    -- rules are the file's own (1+2 is 5, 2+4 is forbidden), so neither is written again.
    local rules = q:fusion_edits()
    assert(#rules == 0, "nothing to write: the file says both rules already")

    -- A null result in the file is the forbid the game reads (tables.c read_fusion: no "result"
    -- at all is a rule it drops, a null one is the forbid). Read as one, it is not written again.
    local qn = fused({fusions = {setmetatable({with = {1, 2}, result = false}, {__null = {result = true}})}})
    local forbidden_disc = row_of(qn, 1, 2)
    assert(forbidden_disc and forbidden_disc.result == nil and forbidden_disc.mod,
           "a null result forbids the disc's pair")
    assert(#qn:fusion_edits() == 0, "and the file's own forbid is not written again")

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

    -- A result the editor cannot name (a mod's card, by name) is a rule it does not show, but the game
    -- reads it: the file's answer for the pair is not the older rule the editor did read, so the
    -- screen's own is written rather than taken for the same.
    local unread = fused({fusions = {{with = {1, 2}, result = 5}, {with = {1, 2}, result = "Other Mod Card"}}})
    unread:set_fusion(1, 2, 5)
    local unread_edits = unread:fusion_edits()
    assert(#unread_edits == 1 and unread_edits[1].result == 5,
           "the file's last rule names a card the editor cannot, so the 5 is written: " .. #unread_edits)
    -- But the pair's answer is its LAST rule, in the file's order: a readable rule after the unreadable
    -- one is the game's answer, and nothing is written for it.
    local back = fused({fusions = {{with = {1, 2}, result = "Other Mod Card"}, {with = {1, 2}, result = 5}}})
    back:set_fusion(1, 2, 5)
    assert(#back:fusion_edits() == 0, "an unreadable rule, then a readable 5: nothing to write: " .. #back:fusion_edits())
    local back_writes = 0
    assert(back:save(function() back_writes = back_writes + 1 return true end) == true, "the save writes")
    assert(not back:unsaved(), "and nothing is left unsaved")
    assert(#back:fusion_edits() == 0, "nor written again")

    -- A "result": false is a JSON boolean, not a null: the game's card() fails on it, so read_fusion
    -- drops the rule (tables.c: "result" is a card, or null to forbid), and the disc's answer stands.
    local boolean = fused({fusions = {{with = {1, 2}, result = false}}})
    local boolean_pair = row_of(boolean, 1, 2)
    assert(boolean_pair and boolean_pair.result == 3 and not boolean_pair.mod,
           "a false result is a rule the game drops: the disc's pair")
    assert(#boolean:fusion_edits() == 0, "and nothing is written for it")

    -- The last rule of a pair is the one the game reads (tables.c read_fusion, rules in order): the
    -- file makes 1+2 = 5 and then forbids it (a null). The screen at 5 is what the game has, so nothing
    -- is written; a reader that stopped at the first rule (5) would skip it and leave the forbid.
    local null_result = setmetatable({with = {1, 2}, result = false}, {__null = {result = true}})
    local last = fused({fusions = {{with = {1, 2}, result = 5}, null_result}})
    last:set_fusion(1, 2, 5)
    assert(row_of(last, 1, 2).result == 5, "the file's last rule for the pair forbids it; the screen makes it 5")
    local last_edits = last:fusion_edits()
    assert(#last_edits == 1 and last_edits[1].with[1] == 1 and last_edits[1].with[2] == 2 and last_edits[1].result == 5,
           "the screen at 5 over the file's forbid: the 5 is written, once")

    -- A pair's key is its two card ids: with card mods (ids past 1023), (1, 1030) and (2, 6) are two pairs, not
    -- one (they would share 1 * 1024 + 1030 = 2 * 1024 + 6).
    local many = {count = 1100, disc = function(id) return {name = "Card " .. id} end,
                  fusions = function() return {{1, 1030, 7}, {2, 6, 8}} end}
    local big = Project.new(many, Names, "mods/x", "x")
    assert(#big:fusion_rows() == 2, "two pairs of a card mod's ids are two rows: " .. #big:fusion_rows())
    assert(big:disc_result(1, 1030) == 7 and big:disc_result(2, 6) == 8, "each keeps its own result")
end

-- --- decks ----------------------------------------------------------------

local function decks_tests()
    local p = pooled({decks = {all = {[1] = 512}, ["SIMON MURAN"] = {[2] = 512, [1] = 0}}})
    assert(p:pool(1, "deck")[2] == 512 and p:pool(1, "deck")[1] == nil,
           "a decks entry: all scales every deck, then the named one's cards apply")
    assert(p:pool(2, "deck")[1] == 512, "all reaches every opponent's deck")
    assert(p:pool_changed(1, "deck") and p:deck_changed(1), "a deck change is shown")
    assert(not p:pool_changed(1, "pow") and p:opponent_changed(1), "the opponent is marked changed by its deck")

    -- A file-name table is not read: the deck stays the disc's, and nothing of it is written.
    local f = pooled({decks = "my-decks.json"})
    assert(not f:pool_changed(1, "deck") and not f:unsaved(), "a decks table given as a file is not read")

    -- A fixed deck is not a weighted pool: it is kept as written and shown read-only, its own cards and copies.
    local fixed = pooled({decks = {Teana = {fixed = true, [3] = 40}}})
    assert(not fixed:unsaved(), "a fixed deck is left untouched")
    assert(fixed:pool(2, "deck")[3] == 40 and next(fixed:pool(2, "deck"), 3) == nil,
           "the fixed deck's own cards are shown, not the disc's")
    assert(fixed:deck_read_only(2), "and its deck is read-only")
    assert(not fixed:deck_read_only(1), "another opponent's is not")
    fixed:set_weight(2, "deck", 1, 1)  -- what the screen does not offer, but a caller might
    assert(not fixed:pool_changed(2, "deck"), "a fixed deck takes no weight")

    -- A fixed deck the game does not use is no fixed deck to it: the weighted pool is what it deals, and the
    -- screen says why the fixed one is not used (tables.c read_fixed_deck: 40 cards; read_deck_entry: "fixed" true).
    local short = pooled({decks = {Teana = {fixed = true, [3] = 39}}})
    assert(short:fixed_why(2) == "it is 39 cards, not 40", "a fixed deck of 39 cards is not used")
    assert(not short:deck_read_only(2), "so the deck is the weighted pool")
    -- read_fixed_deck returns before read_pool is called (tables.c read_deck_entry): the entry is left out
    -- whole, its cards too, and the deck stays the disc's.
    assert(same(short:pool(2, "deck"), DISC_POOLS[2].deck), "and its cards are not applied: the disc's deck")
    local quoted = pooled({decks = {Teana = {fixed = "true", [3] = 40}}})
    assert(quoted:fixed_why(2) == "\"fixed\" is not true", "a \"fixed\" in quotes is not used either")
    -- The game drops the whole entry, its cards too (tables.c read_deck_entry): the deck stays the disc's.
    assert(not quoted:deck_read_only(2) and same(quoted:pool(2, "deck"), DISC_POOLS[2].deck),
           "the entry left out, so the disc's deck")
    -- A "fixed": false is no fixed deck: read_deck_entry reads the entry as a weighted pool.
    local false_fixed = pooled({decks = {Teana = {fixed = false, [3] = 40}}})
    assert(false_fixed:fixed_why(2) == "\"fixed\" is not true", "a \"fixed\": false is not a fixed deck")
    assert(same(false_fixed:pool(2, "deck"), Pools.apply(DISC_POOLS[2].deck, {[3] = 40}, false, true)),
           "a \"fixed\": false is the weighted pool the game deals")
    -- A "fixed": null is not: the game drops the whole entry (tables.c read_deck_entry), so it is no pool either.
    -- Lua gets a null as false, so the reader marks it in the object's metatable (editor_data.c push_json): the
    -- same metatable here, by hand.
    local null_entry = setmetatable({fixed = false, [3] = 40}, {__null = {fixed = true}})
    local null_fixed = pooled({decks = {Teana = null_entry}})
    assert(null_fixed:fixed_why(2) == "\"fixed\" is not true", "a null \"fixed\"")
    assert(same(null_fixed:pool(2, "deck"), DISC_POOLS[2].deck), "the whole entry dropped: the disc's deck")
    assert(not null_fixed:unsaved(), "and nothing of it to save")
    -- But a dropped entry takes nothing of an earlier one away: the game applies the entries in turn, and
    -- keeps the latest fixed deck it read (tables.c read_deck_entry returns, Tables_FixedDeck keeps it).
    local then_null = setmetatable(
        {all = {fixed = true, [3] = 40}, Teana = setmetatable({fixed = false, [4] = 512}, {__null = {fixed = true}})},
        {__order = {"all", "Teana"}})
    local kept_fixed = pooled({decks = then_null})
    assert(kept_fixed:fixed_used(2) and kept_fixed:pool(2, "deck")[3] == 40,
           "\"all\" made Teana's fixed deck, and the dropped entry after it leaves it: " ..
           tostring(kept_fixed["fixed"][2]) .. " " .. tostring(kept_fixed:pool(2, "deck")[3]))
    assert(kept_fixed:fixed_why(2) == nil, "the dropped entry is no fixed deck, so none says why not")
    assert(fixed:fixed_why(2) == nil and fixed:fixed_used(2), "a fixed deck of 40 is used")
    -- A card with no copies is not a card of the deck shown (tables.c read_fixed_deck skips it)...
    local zero = pooled({decks = {Teana = {fixed = true, [3] = 40, [4] = 0}}})
    assert(zero:pool(2, "deck")[3] == 40 and zero:pool(2, "deck")[4] == nil, "a card of 0 copies is not shown")
    -- ...but the game counts it in the 40, so this deck is used (read_fixed_deck adds every count, a 0 too).
    assert(zero:fixed_why(2) == nil and zero:deck_read_only(2), "and it is still the 40 the game uses")

    -- "fixed": false is no fixed deck for the game: read_deck_entry scales it as a weighted pool like any other.
    local off = pooled({decks = {Teana = {fixed = false, [4] = 512}}})
    assert(off:fixed_why(2) == "\"fixed\" is not true", "a \"fixed\": false is not a fixed deck")
    assert(not off:deck_read_only(2), "so the weighted pool is shown")
    assert(same(off:pool(2, "deck"), Pools.apply(DISC_POOLS[2].deck, {[4] = 512}, false, true)),
           "the entry's card applied over the disc's deck, as the game applies it")
    -- An invalid fixed deck (39 cards) is no fixed deck: read_fixed_deck returns before read_pool, so the
    -- whole entry is left out and the deck stays the disc's.
    local forty = {fixed = true}
    for card = 1, 10 do forty[card] = 4 end
    forty[1] = 3   -- 39
    local invalid = pooled({decks = {Teana = forty}})
    assert(invalid:fixed_why(2) == "it is 39 cards, not 40", "39 cards is no fixed deck")
    assert(same(invalid:pool(2, "deck"), DISC_POOLS[2].deck), "and the entry is left out whole: the disc's deck")

    -- The game keeps the latest fixed deck it read: a later weighted entry of the same duelist does
    -- not unset it (Tables_FixedDeck), so the fixed deck is what it deals, and the screen shows it.
    local then_weighted = pooled({decks = {all = {fixed = true, [3] = 40}, Teana = {[4] = 512}}})
    assert(then_weighted:fixed_used(2), "a weighted entry after a fixed one does not unset it")
    assert(then_weighted:pool(2, "deck")[3] == 40 and then_weighted:pool(2, "deck")[4] == nil,
           "so the fixed deck is shown, not the weighted pool")

    -- A fixed deck whose total is not 40 is no deck to the game, and the entry is left out whole:
    -- a later one does not unset an earlier fixed deck either.
    local then_short = pooled({decks = {all = {fixed = true, [3] = 40}, Teana = {fixed = true, [4] = 39}}})
    assert(then_short:fixed_used(2) and then_short:pool(2, "deck")[3] == 40,
           "a 39-card fixed deck after a 40-card one leaves the 40-card one")

    -- An edit leaving fewer than 14 cards is refused whole by the game: the screen warns, and the pool stays
    -- as it was.
    local few = pooled({decks = {Jono = {[1] = 0}}})
    assert(few:deck_warning(3), "a deck under 14 cards is warned of")
    assert(#few:pool_cards(3, "deck") == 10, "the edit is refused whole: the deck stays as it was")
    local many = pooled()
    assert(#many:pool_cards(1, "deck") == 16 and not many:deck_warning(1), "16 cards are enough")
    -- The game refuses an entry leaving under 14 cards: once one lists cards enough to reach 2048 (tables.c
    -- apply, given >= POOL_TOTAL), the listed cards are the deck, and one card is not a deck.
    local thin = pooled({decks = {all = {[1] = 2048}}})
    assert(thin:deck_warning(1), "a deck the game would refuse is warned of")
    assert(#thin:pool_cards(1, "deck") == 16, "and what it deals is the deck as it was")

    -- What the file made of a deck is not written again; what the screen changes is, for that duelist only.
    p:set_weight(1, "deck", 2, 1024)
    assert(p:unsaved() and p:deck_changed(1), "a deck edited in the screen is unsaved")
    local writes = {}
    p:save(function(folder, name, cards, drops) writes[#writes + 1] = {folder, name, cards, drops} return true end)
    assert(writes[1][4][1] and writes[1][4][1].deck, "the deck is written in the drops' third argument")
    -- And it is the weight the screen shows: the game, applying it, deals that deck (not a scaled one).
    local written = writes[1][4][1].deck
    assert(written[2] == p:pool(1, "deck")[2], "the card's weight as shown: " .. tostring(written[2]))
    assert(Pools.same(Pools.apply(DISC_POOLS[1].deck, written, written.replace == true, true), p:pool(1, "deck")),
           "the written deck, as the game applies it, is the one shown")
    assert(writes[1][4][2] == nil, "and a duelist changed nothing else is not written")
    assert(not p:unsaved(), "after a save nothing is unsaved")

    -- A deck whose file already has an entry that applied, like a drop's: the shown deck is written whole,
    -- replace, so that the game, applying it after that entry, deals what was shown.
    local earlier = {replace = true}
    for card = 1, 14 do earlier[card] = 146 end   -- 14 cards the game scales to 2048
    local after = pooled({decks = {all = earlier}})
    assert(after:pool(1, "deck")[15] == nil, "the file's replace entry is the deck")
    after:set_weight(1, "deck", 2, 512)
    local after_shown = {}
    for card, weight in pairs(after:pool(1, "deck")) do after_shown[card] = weight end
    local after_writes = {}
    after:save(function(folder, name, cards, drops) after_writes[#after_writes + 1] = drops return true end)
    assert(after_writes[1][1].deck.replace == true, "a deck after an applied entry is written whole, replace")
    local after_again = pooled({decks = {all = earlier, ["SIMON MURAN"] = after_writes[1][1].deck}})
    assert(same(after_again:pool(1, "deck"), after_shown), "and deals what was shown")
end

-- --- equips ---------------------------------------------------------------
--
-- The disc's equip table is yfm.cards.equips, rows {equip, monster}; the mod's "equips" is
-- the game's own list of entries (notes/gameplay-tables.md). Of this test's cards, 4 (Dark
-- Hole) is an equip card: the others are monsters.

local EQUIP_CARD = 4
local DISC_EQUIPS = {{4, 1}, {4, 2}, {4, 3}, {4, 5}}
local function disc_equips(limit)
    local out = {}
    for i = 1, math.min(#DISC_EQUIPS, limit or #DISC_EQUIPS) do out[i] = DISC_EQUIPS[i] end
    return out
end

-- The test's cards with 4 an equip; `kinds` names others by type (a number) for a test of types, `bases`
-- a card's base id (what Tables_Equip reads a card rule for too), and `pairs` the disc's equip table
-- ({{equip, monster}, ...}) when a test needs another than DISC_EQUIPS.
local function equipped(manifest, kinds, bases, pairs)
    local function disc(id)
        local card = game.disc(id)
        -- A number is the card's type here (a type of a target's test); the disc's own card is not changed.
        local base = bases and bases[id]
        if id == EQUIP_CARD then return {name = card.name, type = Names.equip_type, base = base or id}
        elseif kinds and kinds[id] then return {name = card.name, type = kinds[id], base = base or id}
        elseif base then return {name = card.name, type = card.type, base = base}
        end
        return card
    end
    local source = {count = game.count + 5, disc = disc, equips = pairs and function() return pairs end or disc_equips}
    return Project.new(source, Names, "mods/x", "x", manifest)
end

local function equip_fits(p, equip, monster) return p:equip_table()[equip] and p:equip_table()[equip][monster] end

local function equip_tests()
    local p = equipped()
    assert(#p:equip_rows() == 4, "a row per disc pair, a repeated one once")
    assert(equip_fits(p, 4, 1) == true and equip_fits(p, 4, 2) == true and equip_fits(p, 4, 3) == true and
           equip_fits(p, 4, 5) == true, "each disc pair")
    assert(equip_fits(p, 4, 6) == nil, "a pair the disc does not have is not said to fit")
    assert(p:equip_name(1) == "Blue-eyes White Dragon", "a card by its name")
    -- A row is "mod" only when a mod entry decided its answer: the disc's own pairs are not the mod's.
    for _, row in ipairs(p:equip_rows()) do assert(not row.mod, "a disc pair the mod says nothing of: not mod") end

    -- A pair the mod adds is its (marked), a disc pair it takes out no longer fits (so is no row), but the
    -- removal is the mod's decision too.
    local m = equipped({equips = {{card = 4, add = {6}, remove = {2}}}})
    local marked = {}
    for _, row in ipairs(m:equip_rows()) do marked[row.equip .. "/" .. row.monster] = row.mod end
    assert(marked["4/6"] == true, "a pair the mod added is marked mod")
    assert(marked["4/1"] == nil or marked["4/1"] == false, "a disc pair the mod left alone is not")
    assert(marked["4/2"] == nil, "a pair the mod removed no longer fits, so is no row")
    assert(m:equip_decided_by_mod(4, 2), "yet its answer is the mod's")
    assert(not m:equip_decided_by_mod(4, 1), "and the untouched pair's is the disc's")

    -- The mod says a disc pair fits again: the row is back, and marked.
    local again = equipped({equips = {{card = 4, add = {2}}}})
    local again_mod
    for _, row in ipairs(again:equip_rows()) do if row.monster == 2 then again_mod = row.mod end end
    assert(again_mod == true, "a disc pair the mod answers again is marked mod")

    -- An add of a card the disc does not fit, a remove of one it does.
    local q = equipped({equips = {{card = 4, add = {6}}}})
    q:set_equip(4, 1, false)
    assert(equip_fits(q, 4, 6) == true and equip_fits(q, 4, 1) == false, "the entry decides the pair")
    assert(q:equip_changed(4, 6) and q:equip_changed(4, 1), "and the rows say so")
    assert(not q:equip_changed(4, 2), "a pair it does not name is the disc's")
    local edits = q:equip_edits()
    assert(#edits == 1 and edits[1].card == 4, "one entry")
    -- The file's own add of 6 is kept as it is, so the editor's entry holds only 1, taken out.
    assert(#edits[1].add == 0 and #edits[1].remove == 1 and edits[1].remove[1] == 1,
           "the removed card, the file's add of 6 left alone")

    -- The entry the file already has is not written again: a mod just opened has nothing unsaved.
    local same = equipped({equips = {{card = 4, add = {6}, remove = {1}}}})
    assert(equip_fits(same, 4, 6) == true and equip_fits(same, 4, 1) == false, "the file's entry is the table")
    assert(#same:equip_edits() == 0 and not same:unsaved(), "and nothing is written for it")

    -- replace true fits only what the entry's add names, and a named card there is surer than it.
    local r = equipped({equips = {{card = 4, replace = true, add = {1, 3}, remove = {2}}}})
    assert(equip_fits(r, 4, 1) == true and equip_fits(r, 4, 2) == false and equip_fits(r, 4, 3) == true and
           equip_fits(r, 4, 5) == false, "replace fits what is added, less the card named")
    assert(#r:equip_rows() == 2, "two pairs fit")

    -- A type is read by the game's own order, and within an entry a card is surer than a type.
    local t = equipped({equips = {{card = 4, add = {"Warrior"}, remove = {1}}}}, {[1] = Names.types[3]})
    assert(equip_fits(t, 4, 1) == false, "a card named beats the type of the same entry")

    -- The latest entry that says anything decides, a type of a later entry over an earlier card.
    local u = equipped({equips = {{card = 4, add = {2}}, {card = 4, add = {"Warrior"}}}}, {[3] = 3})
    assert(equip_fits(u, 4, 2) == true and equip_fits(u, 4, 3) == true, "the later type entry decides")

    -- An entry the editor cannot read stays in the file: not shown, and not written again.
    local s = equipped({equips = {{card = "no such card", add = {2}}, {setting = "x", card = 4}}})
    assert(#s:equip_edits() == 0, "nothing is written for a file the editor did not change")

    -- The screen: a pair set and saved.
    s:set_equip(4, 6, true)
    assert(s:equip_changed(4, 6), "a new pair is a change")
    assert(s:unsaved(), "and unsaved")
    local writes = {}
    s:save(function(folder, name, cards, drops, fusions, equips)
        writes[#writes + 1] = {folder, name, cards, drops, fusions, equips}
        return true
    end)
    assert(writes[1][6] and writes[1][6][1].card == 4 and writes[1][6][1].add[1] == 6, "the equips go with the cards")
    assert(not s:unsaved() and #s:equip_edits() == 0, "after a save nothing is written again")

    -- Taking a pair back to the disc's: the screen's entry gives the disc's answer (a later entry wins over the
    -- saved one, which still adds 6), so the pair is the disc's at once.
    s:set_equip(4, 6, nil)
    assert(not s:equip_changed(4, 6), "the screen's entry gives the disc's answer")
    -- Save: the own entry's add of 6 is overridden by the screen, and without that entry the disc already says 6
    -- does not fit, so the pair is dropped: the own entry is emptied and taken away (defect 3).
    local s_writes = {}
    s:save(function(folder, name, cards, drops, fusions, equips) s_writes[#s_writes + 1] = equips return true end)
    assert(#s_writes[1] == 1 and s_writes[1][1].card == 4 and #s_writes[1][1].add == 0 and
           #s_writes[1][1].remove == 0, "the pair dropped from the editor's entry")
    assert(not s:equip_changed(4, 6), "the entry written is the file's")
    assert(#s:equip_edits() == 0, "and nothing more is written for it")
    assert(s:written_equip(4) == nil, "the emptied own entry is gone from the file")
    local s_again = {}
    s:save(function(folder, name, cards, drops, fusions, equips) s_again[#s_again + 1] = equips return true end)
    assert(#s_again[1] == 0, "a second Save writes the same file: nothing")

    -- The own entry shrinks but stays: it holds two pairs, and one is taken back to the disc's.
    local shrink = equipped({equips = {{card = 4, add = {6, 8}, remove = {}}}})
    assert(equip_fits(shrink, 4, 6) == true and equip_fits(shrink, 4, 8) == true, "the own entry adds 6 and 8")
    shrink:set_equip(4, 8, nil)
    local shrink_edits = shrink:equip_edits()
    assert(#shrink_edits == 1 and #shrink_edits[1].add == 1 and shrink_edits[1].add[1] == 6 and
           #shrink_edits[1].remove == 0, "one pair left, the other dropped (the disc says 8 does not fit)")
    shrink:save(function() return true end)
    assert(equip_fits(shrink, 4, 6) == true and equip_fits(shrink, 4, 8) ~= true, "after Save: 6 fits, 8 does not")
    assert(#shrink:equip_edits() == 0, "a second Save writes the same file: nothing more")

    -- A rule matches the monster's base id too, and a rule of the equip's base or effect id is the equip's
    -- (tables.c equip_rule, Tables_Equip): the editor reads them alike (defect 4).
    local nb = equipped({equips = {{card = 4, add = {5}}}}, nil, {[6] = 5, [4] = 2})
    assert(equip_fits(nb, 4, 6) == true, "a card rule matches the monster's base id")
    assert(equip_fits(nb, 4, 6) == true, "and a rule of the equip is the equip's")
    -- The rule speaks for the equip whose base it is, not for the base itself: a rule for 2 is 4's when 4's
    -- base is 2, and a rule for 4 is not 2's (Tables_Equip reads a rule of the equip, its base and its effect).
    assert(equip_fits(nb, 2, 6) == nil, "a rule of the equip is not its base's")
    local nb2 = equipped({equips = {{card = 2, add = {6}}}}, {[2] = Names.equip_type}, {[4] = 2})
    assert(equip_fits(nb2, 4, 6) == true, "a rule of the equip's base id is the equip's")
    assert(equip_fits(nb2, 2, 6) == true, "and is its base's own")
    -- The three readers agree for every pair: the table, the file's answer and the file's without the own entry.
    for _, pair in ipairs({{4, 6}, {2, 6}, {4, 1}, {2, 1}, {4, 5}, {2, 5}}) do
        local equip, monster = pair[1], pair[2]
        local fits = equip_fits(nb2, equip, monster) == true
        assert(fits == nb2:equip_file_answer(equip, monster),
               "the table and the file agree on " .. equip .. "/" .. monster)
        assert(fits == nb2:equip_answer_without(equip, monster, 0),
               "the table and the file without the own entry agree on " .. equip .. "/" .. monster)
    end

    -- The mod's type of a card is the one read, not the disc's (Cards_Type): a card the mod makes an
    -- equip is read as an equip, and a type rule matches the type the mod gives the monster (fix 4).
    local made_equip = equipped({cards = {{replace = 2, type = "Equip"}}, equips = {{card = 2, add = {6}}}})
    assert(equip_fits(made_equip, 2, 6) == true, "a card the mod makes an equip is an equip")
    local made_type = equipped({cards = {{replace = 6, type = "Insect"}}, equips = {{card = 4, add = {"Insect"}}}},
                               {[6] = Names.types[3]})
    assert(equip_fits(made_type, 4, 6) == true, "a type rule matches the type the mod gives the monster")

    -- The disc's answer is CardRules_Equip's formula (fix 5), one test for each branch of it:
    --   as   = (a's type now is Equip and the disc type of its effect card is Equip) ? effect : 0
    --   fits = (as or not kind_changed(a)) and not kind_changed(b) and disc_table[as or base(a)][base(b)]
    local by_base = equipped(nil, {[2] = Names.equip_type}, {[2] = 4})
    assert(by_base:disc_equips(2, 1) == true, "as = 0, 2 unchanged: the disc's table by base ids (4 fits 1)")
    assert(by_base:disc_equips(2, 6) == false, "and no for a monster the table does not hold")
    assert(by_base:equip_file_answer(2, 1) == true and by_base:equip_answer_without(2, 1, 0) == true,
           "and the file's readers agree with it")
    -- 2 is a monster on the disc, so its kind changed too: as alone is enough ("as or not kind_changed(a)").
    local by_effect = equipped({cards = {{replace = 2, type = "Equip", effect = 4}}})
    assert(by_effect:disc_equips(2, 5) == true, "as = 4: an equip playing as a disc equip fits what that one fits")
    -- as reads the disc's type of the effect card (Cards_RetailType), not the mod's: 4 made a Magic stays an equip
    -- for it.
    local effect_changed = equipped({cards = {{replace = 2, type = "Equip", effect = 4}, {replace = 4, type = "Magic"}}})
    assert(effect_changed:disc_equips(2, 5) == true, "as reads the disc's type of the effect card")
    local changed_kind = equipped(nil, {[2] = Names.types[3]}, {[2] = 4})
    assert(changed_kind:disc_equips(2, 1) == false, "as = 0 and 2's kind changed: out of the disc's table")
    local changed_monster = equipped({cards = {{replace = 1, type = "Magic"}}})
    assert(changed_monster:disc_equips(4, 1) == false, "the monster's kind changed: out of it too")
    assert(changed_monster:disc_equips(4, 5) == true, "another monster is not")
    local changed_as_monster = equipped({cards = {{replace = 2, type = "Equip", effect = 4},
                                                 {replace = 1, type = "Magic"}}})
    assert(changed_as_monster:disc_equips(2, 1) == false, "with as too, a changed monster is out")

    -- A file entry the editor does not change is kept, and the game's answer for it is shown.
    local v = equipped({equips = {{card = 4, add = {"Dragon"}}}})
    local rows = v:equip_rows()
    assert(#rows >= 3, "the disc's pairs are still there")

    -- A type entry is not the editor's own: a Save that changes nothing else writes nothing for it (item 1).
    local w = equipped({equips = {{card = 4, add = {"Dragon"}}}})
    assert(#w:equip_edits() == 0, "a type entry is no edit")

    -- An entry is the editor's own only if it has exactly card, add and remove, the card a number, and every
    -- item of both lists a card number: a type entry, or one whose card is a text, is hand-written and stays.
    local typed = equipped({equips = {{card = 4, add = {"Warrior"}, remove = {}}}})
    assert(typed:written_equip(4) == nil, "a type entry is not the editor's own entry")
    typed:set_equip(4, 6, true)
    local typed_edits = typed:equip_edits()
    assert(#typed_edits == 1 and #typed_edits[1].add == 1 and typed_edits[1].add[1] == 6,
           "the type is not merged in as card 3: the new pair alone")
    local text_card = equipped({equips = {{card = "4", add = {6}, remove = {}}}})
    assert(text_card:written_equip(4) == nil, "a card written as a text is not the editor's own entry")
    text_card:set_equip(4, 7, true)
    local text_card_edits = text_card:equip_edits()
    assert(#text_card_edits == 1 and #text_card_edits[1].add == 1 and text_card_edits[1].add[1] == 7,
           "the hand-written add of 6 is not merged into: the new pair alone")
    local odd = equipped({equips = {{card = 4, add = {0}, remove = {}}}})
    assert(odd:written_equip(4) == nil, "a list item that is not a card is not the editor's own entry")
    -- A key written twice (the file keeps both in __order) is never the editor's own entry: the game reads one,
    -- the screen the other.
    local twice = {card = 4, add = {2}, remove = {}}
    setmetatable(twice, {__order = {"card", "add", "add", "remove"}})
    twice.add = {3}
    local doubled = equipped({equips = {twice}})
    assert(doubled:written_equip(4) == nil, "an entry with a key twice is not the editor's own entry")

    -- The own entry is the editor's only while it is the latest entry that can speak for the equip: a later one
    -- of the same card, of its base or of its effect id -- whatever it is -- makes it no own entry (the game
    -- reads the latest that says anything).
    local late = equipped({equips = {{card = 4, add = {6}, remove = {}}, {card = 4, replace = true}}})
    assert(late:written_equip(4) == nil, "a later entry of the card: no own entry")
    local gated = equipped({settings = {{key = "x"}},
                            equips = {{card = 4, add = {6}, remove = {}}, {card = 4, setting = "x", add = {7}}}})
    assert(gated:written_equip(4) == nil, "a later gated entry: no own entry")
    local unread = equipped({equips = {{card = 4, add = {6}, remove = {}}, {card = 4, bogus = 1}}})
    assert(unread:written_equip(4) == nil, "a later entry of unknown keys: no own entry")
    local other = equipped({equips = {{card = 4, add = {6}, remove = {}}, {card = 5, add = {7}}}})
    assert(other:written_equip(4) == 1, "a later entry of another equip: still the own entry")
    local based = equipped({equips = {{card = 4, add = {6}, remove = {}}, {card = 2, add = {7}}}}, nil, {[4] = 2})
    assert(based:written_equip(4) == nil, "a later entry of the equip's base id: no own entry")
    -- The real place: an unreadable entry first keeps its own, so the own entry is the 2nd of the file.
    local placed = equipped({equips = {{bogus = 1}, {card = 4, add = {6}, remove = {}}}})
    assert(placed:written_equip(4) == 2, "the own entry's place is the file's: " .. tostring(placed:written_equip(4)))
    assert(placed.equip_file[1].at == 2, "and the readable entry keeps its real place")

    -- Taking out a pair only the file added: the file's add stays, and a remove after it takes the pair away
    -- (item 2). The entry is written with the pair in "remove", since adds are read first.
    local y = equipped({equips = {{card = 4, add = {6}}}})
    assert(equip_fits(y, 4, 6) == true, "the file adds 6")
    y:set_equip(4, 6, false)
    assert(equip_fits(y, 4, 6) == false, "the screen takes it out")
    local y_edits = y:equip_edits()
    local said = {}
    for _, e in ipairs(y_edits) do said[#said + 1] = e.card .. " add " .. table.concat(e.add, ",") .. " remove " .. table.concat(e.remove, ",") end
    assert(#y_edits == 1 and #y_edits[1].add == 0 and #y_edits[1].remove == 1 and y_edits[1].remove[1] == 6,
           "written as a remove of 6: " .. table.concat(said, " "))
    y:save(function() return true end)
    local y_again = equipped({equips = {{card = 4, add = {6}}, y_edits[1]}})
    assert(equip_fits(y_again, 4, 6) == false, "after Save and re-open the pair does not fit")

    -- As on the disc of a pair the file changed: the disc's answer is written back (item 2).
    local z = equipped({equips = {{card = 4, remove = {1}}}})
    assert(equip_fits(z, 4, 1) == false, "the file removes 1, which the disc fits")
    z:set_equip(4, 1, nil)
    assert(equip_fits(z, 4, 1) == true, "the screen puts it back")
    local z_edits = z:equip_edits()
    assert(#z_edits == 1 and #z_edits[1].add == 1 and z_edits[1].add[1] == 1 and #z_edits[1].remove == 0,
           "written as an add of 1")
    z:save(function() return true end)
    local z_again = equipped({equips = {{card = 4, remove = {1}}, z_edits[1]}})
    assert(equip_fits(z_again, 4, 1) == true, "after Save and re-open the disc's answer")

    -- A bonus-only entry is kept when its card is edited (item 3): nothing of it is rewritten.
    local b = equipped({equips = {{card = 4, bonus = 300}}})
    b:set_equip(4, 6, true)
    local b_edits = b:equip_edits()
    assert(#b_edits == 1 and #b_edits[1].add == 1 and b_edits[1].add[1] == 6, "one entry, the new pair")
    assert(b:equip_file_answer(4, 1) == true, "the bonus entry says nothing of a fit: the disc's answer stays")

    -- Within one entry of equal rank the last rule wins, as the game reads it (item 4): a card rule then a type
    -- rule, for a monster of that type, is a remove.
    local k = equipped({equips = {{card = 4, add = {6}, remove = {6}}}}, {[6] = Names.types[3]})
    assert(equip_fits(k, 4, 6) == false, "the last of equals wins: does not fit")
    -- The discriminating case: a type add and a card remove of the same entry, for a monster of the type -- the
    -- card is the greater kind, so it wins whichever comes first.
    local k2 = equipped({equips = {{card = 4, add = {"Warrior"}, remove = {6}}}}, {[6] = Names.types[3]})
    assert(equip_fits(k2, 4, 6) == false, "the card remove wins over the type add")

    -- A "replace" is rank 0 of its entry: a type or card of the same entry wins over it whatever the file's
    -- order (review 3, defect 1: a card beats a type beats "replace").
    local rank_replace = equipped({equips = {{card = 4, replace = true, add = {6}, remove = {"Warrior"}}}})
    assert(equip_fits(rank_replace, 4, 6) == true and equip_fits(rank_replace, 4, 1) == false,
           "a card add beats the replace, a replace beats the disc")
    local rank_type = equipped({equips = {{card = 4, add = {6}, remove = {"Warrior"}}}}, {[6] = Names.types[3]})
    assert(equip_fits(rank_type, 4, 6) == true, "a card add beats a type remove of the same entry, in either order")
    local rank_type_first = equipped({equips = {{card = 4, remove = {"Warrior"}, add = {6}}}}, {[6] = Names.types[3]})
    assert(equip_fits(rank_type_first, 4, 6) == true, "the same, the type first in the file")

    -- A mod's "card_types" are types by id (review 3, defect 2): a declared type is read as its id, in a
    -- target and as a card's type -- id 24, or an id the disc has, renamed.
    local own_id = equipped({card_types = {types = {{id = 24, name = "Yokai"}}}, cards = {{replace = 6, type = "Yokai"}},
                             equips = {{card = 4, add = {"Yokai"}}}})
    assert(own_id:type_of(6) == 24 and equip_fits(own_id, 4, 6) == true, "a declared type is its id, in a card and a target")
    local renamed_id = equipped({card_types = {types = {{id = 0, name = "Wyrm"}}}, equips = {{card = 4, add = {"Wyrm"}}}})
    assert(renamed_id:type_of(1) == 0 and equip_fits(renamed_id, 4, 1) == true, "a renamed type is the disc id it renames")

    local g = equipped({settings = {{key = "x"}}, equips = {{setting = "x", card = 4}}})
    assert(#g:equip_edits() == 0, "a setting entry is no edit")
    g:set_equip(4, 6, true)
    local g_edits = g:equip_edits()
    assert(#g_edits == 1 and g_edits[1].card == 4, "the edit is the editor's")
    g:save(function() return true end)
    assert(#g:equip_edits() == 0, "and is not written again")

    -- A "setting" entry is a gate only as the game reads one (mods.c entry_used): a setting the mod declares
    -- in its own mod.json, with no "value" or a number one. The four forms of review 2's defect 5.
    local declares = {settings = {{key = "hard", type = "toggle"}}}
    local function under(entry, extra)
        local manifest = {settings = declares.settings, equips = {entry}}
        for key, value in pairs(extra or {}) do manifest[key] = value end
        return equipped(manifest)
    end
    -- 1. A "setting" the mod does not declare: the game warns and USES the entry, so it is read.
    local undeclared = under({card = 4, add = {6}, setting = "no_such_setting"})
    assert(equip_fits(undeclared, 4, 6) == true, "a setting the mod does not declare: the entry is used")
    assert(undeclared:equip_note(4) == nil, "and it is no gate to note")
    -- 2. An empty "setting": no gate either.
    local empty = under({card = 4, add = {6}, setting = ""})
    assert(equip_fits(empty, 4, 6) == true, "an empty setting: the entry is used")
    -- 3. A "value" that is not a number: the game warns and uses it too.
    local true_value = under({card = 4, add = {6}, setting = "hard", value = true})
    assert(equip_fits(true_value, 4, 6) == true, "a value that is not a number: the entry is used")
    -- 4. A declared setting whose "value" is a number: a gate, so its rule is not the table's, and the answer
    -- shown before it (the disc's here) is noted.
    local gate = under({card = 4, add = {6}, setting = "hard", value = 1})
    assert(equip_fits(gate, 4, 6) ~= true, "a declared setting with a number value: gated, not applied")
    assert(gate:equip_note(4) == "Another rule takes over while hard is set",
           "and noted: " .. tostring(gate:equip_note(4)))
    -- A gate before the shown answer is no note: the later entry wins anyway.
    local gate_before = equipped({settings = declares.settings,
                                  equips = {{card = 4, add = {6}, setting = "hard"}, {card = 4, remove = {6}}}})
    assert(gate_before:equip_note(4) == nil, "a gate before the answer: no note")
    -- A gate is never the editor's own entry, even when the game reads it as a gate: any entry with a "setting".
    assert(gate:written_equip(4) == nil, "a gated entry is not the editor's own")
    assert(undeclared:written_equip(4) == nil, "nor one with a setting that is no gate")
    -- The null "setting" (push_json gives it as false, which is ~= nil) is no gate either: the game uses it.
    local null_setting = under({card = 4, add = {6}, setting = false})
    assert(equip_fits(null_setting, 4, 6) == true, "a null setting (false in Lua): the entry is used")

    -- Idempotent: Save twice gives the same bytes (item 7). The file's add of 6 is kept as it is, so a Save that
    -- changes nothing in the screen writes nothing of the equips.
    local twice = equipped({equips = {{card = 4, add = {6}}}})
    local writes = {}
    local function save_twice()
        twice:save(function(folder, name, cards, drops, fusions, equips)
            writes[#writes + 1] = equips
            return true
        end)
        return writes[#writes]
    end
    assert(#save_twice() == 0, "nothing changed, nothing written")
    -- The pair the screen takes out is written once, and not again by the next Save.
    twice:set_equip(4, 6, false)
    local first = save_twice()
    assert(#first == 1 and first[1].remove[1] == 6 and first[1].card == 4, "the pair taken out")
    assert(#save_twice() == 0, "and nothing the second time")
    -- The file the first Save made has the old entry and the editor's.
    local reopened = equipped({equips = {{card = 4, add = {6}}, first[1]}})
    assert(#reopened:equip_edits() == 0, "nothing more to write after a Save")

    -- --- review 2: which card speaks for which ---
    -- A mod card's "effect" is read as a card (number_of): a name counts, as the game reads it
    -- (Cards_Reference), and it is one of the ids the card's rules are read for (effect_of, Tables_Equip).
    local effect_name = equipped({cards = {{replace = 2, type = "Equip", effect = "Dark Hole"}},
                                  equips = {{card = 4, add = {6}}}})
    assert(effect_name:effect_of(2) == 4, "a mod \"effect\" by name is card 4: " ..
           tostring(effect_name:effect_of(2)))
    assert(equip_fits(effect_name, 2, 6) == true, "a rule of the card it plays as is its rule")
    local effect_number = equipped({cards = {{replace = 2, type = "Equip", effect = 4}},
                                    equips = {{card = 4, add = {6}}}})
    assert(equip_fits(effect_number, 2, 6) == true, "a rule of the mod's effect id is its rule")

    -- The own entry is the latest that can speak for the equip in either direction: a later entry of a
    -- card that reads as the equip speaks for it too.
    local back = equipped({cards = {{replace = 2, type = "Equip", effect = 4}},
                           equips = {{card = 4, add = {6}, remove = {}}, {card = 2, remove = {1}}}})
    assert(back:written_equip(4) == nil, "a later entry of a card that reads as the equip: no own entry")
    -- A later entry of a card the disc does not have (a mod's copy) may read as the equip too: no own entry.
    local copy_late = equipped({cards = {{copy = 4, key = "sword2"}},
                                equips = {{card = 4, add = {6}, remove = {}}, {card = "x:sword2", remove = {6}}}})
    assert(copy_late:written_equip(4) == nil, "a later entry of a mod's copy: no own entry")
    -- A pair inherited from an equip edited in the same session can be taken out: 2 plays as 4, and when the
    -- screen takes 4's pair out, a pair 2 inherited from it can be taken out of 2 too (defect 5).
    local inherit = equipped({cards = {{replace = 2, type = "Equip", effect = 4}}, equips = {}})
    assert(equip_fits(inherit, 2, 1) == true, "2 plays as 4: it inherits 4's pair of 1")
    inherit:set_equip(4, 1, false)
    assert(equip_fits(inherit, 2, 1) == false, "4's pair taken out, 2 no longer has it")
    inherit:set_equip(2, 1, false)
    assert(equip_fits(inherit, 2, 1) == false, "and 2's can be taken out too")
    local inherit_edits = inherit:equip_edits()
    local inherit_file = {}
    for i, entry in ipairs(inherit_edits) do inherit_file[i] = {card = entry.card, add = entry.add, remove = entry.remove} end
    local inherit_again = equipped({cards = {{replace = 2, type = "Equip", effect = 4}}, equips = inherit_file})
    assert(equip_fits(inherit_again, 2, 1) == false, "after Save and re-open 2 does not fit 1: " .. #inherit_edits)

    -- The disc's pairs are seeded for every equip through disc_equips' rule: a card playing as another
    -- lists that one's monsters, and a monster is seeded for its base id too.
    local played = equipped({cards = {{replace = 2, type = "Equip", effect = 4}}})
    assert(equip_fits(played, 2, 1) == true, "an equip playing as 4 is seeded with 4's monsters")
    local base_monster = equipped(nil, nil, {[6] = 5})
    assert(equip_fits(base_monster, 4, 6) == true, "a monster is seeded for the base id the disc reads")

    -- A card changed on the Cards tab: the file's entries are read again, so an entry of a card that is
    -- no equip any more is no longer applied, and one of a card made an equip is.
    local recard = equipped({equips = {{card = 4, add = {6}, remove = {}}}})
    assert(equip_fits(recard, 4, 6) == true, "the file's entry fits 6")
    recard:set(4, "type", Names.types[3])
    assert(#recard.equip_file == 0, "an entry of a card that is no equip any more is not read")
    assert(equip_fits(recard, 4, 6) ~= true, "and does not fit")
    local made = equipped({equips = {{card = 2, add = {6}, remove = {}}}})
    assert(#made.equip_file == 0, "an entry of a card that is no equip is not read")
    made:set(2, "type", Names.equip_type)
    assert(#made.equip_file == 1, "a card made an Equip: its entry is read again")
    assert(equip_fits(made, 2, 6) == true, "and it fits")

    -- A change pending for a card that stops being an Equip is not written and not shown, but kept:
    -- the type given back brings it back.
    local pending = equipped()
    pending:set_equip(4, 6, true)
    assert(equip_fits(pending, 4, 6) == true, "the change is shown while the card is an equip")
    pending:set(4, "type", Names.types[3])
    assert(equip_fits(pending, 4, 6) ~= true, "a card that is no equip shows none of its changes")
    assert(#pending:equip_edits() == 0, "and none of it is written")
    assert(#pending.equip_screen == 1, "but the change is kept")
    pending:set(4, "type", Names.equip_type)
    assert(equip_fits(pending, 4, 6) == true, "the type given back brings it back")
    local pending_edits = pending:equip_edits()
    assert(#pending_edits == 1 and pending_edits[1].add[1] == 6, "and it is written then")
    -- The other way: a card that is no equip, made one, its change shown, then no equip again.
    local kept_back = equipped({equips = {{card = 4, add = {2}}}})
    kept_back:set_equip(4, 6, true)
    kept_back:set(4, "type", Names.types[3])
    kept_back:set(4, "type", Names.equip_type)
    assert(equip_fits(kept_back, 4, 6) == true, "the kept change is there after the type is given back")
    -- Save while it is no equip writes nothing of it, and the change is still pending after.
    local saved_none = equipped()
    saved_none:set_equip(4, 6, true)
    saved_none:set(4, "type", Names.types[3])
    local none_writes = {}
    saved_none:save(function(folder, name, cards_, drops, fusions, equips_)
        none_writes[#none_writes + 1] = equips_
        return true
    end)
    assert(#(none_writes[1] or {}) == 0, "Save writes nothing of a card that is no equip")
    assert(#saved_none.equip_screen == 1, "and the change is still pending")

    -- The equip cards are every card whose type in the mod is Equip, not only the disc table's.
    local listed = equipped({cards = {{replace = 2, type = "Equip"}, {replace = 3, type = "Equip"}}})
    local has_card = {}
    for _, id in ipairs(listed:equip_cards()) do has_card[id] = true end
    assert(has_card[2] and has_card[3] and has_card[4], "every card whose type in the mod is Equip is listed")
    assert(not has_card[1], "a card that is not an Equip is not")

    -- --- review 2: the forms the game reads ---
    -- "replace" is true for any number but 0, as Json_Bool reads it (tables.c: Json_Bool(..., 0)).
    local replace_one = equipped({equips = {{card = 4, replace = 1, add = {6}}}})
    assert(equip_fits(replace_one, 4, 1) == false, "replace: 1 is true, so a disc pair it does not add does not fit")
    assert(equip_fits(replace_one, 4, 6) == true, "and what it adds does")
    local replace_zero = equipped({equips = {{card = 4, replace = 0, add = {6}}}})
    assert(equip_fits(replace_zero, 4, 1) == true, "replace: 0 is false, the disc pair stays")
    -- A card written as text is a number only if it is all digits (Cards_Named, cards.c): no spaces,
    -- signs, hex or decimals.
    local text_card = equipped({equips = {{card = " 4 ", add = {6}}}})
    assert(#text_card.equip_file == 0, "\" 4 \" names no card")
    for _, text in ipairs({"+4", "0x4", "4.0", "4e0"}) do
        local odd = equipped({equips = {{card = text, add = {6}}}})
        assert(#odd.equip_file == 0, "\"" .. text .. "\" names no card")
    end
    local digits = equipped({equips = {{card = "4", add = {"5"}}}})
    assert(#digits.equip_file == 1, "\"4\" names card 4")
    -- A type target and a card's type resolve the mod's own types too ("card_types", cards.c), as
    -- the Rituals tab's do (declared_types, type_of).
    local own_type = equipped({card_types = {types = {{id = 24, name = "Yokai"}}},
                               equips = {{card = 4, add = {"Yokai"}}}})
    local fits_own = {}
    for _, monster in ipairs(own_type:equip_monsters(4)) do fits_own[monster] = true end
    assert(next(fits_own) ~= nil, "a type the mod declares is read in a target")
    local renamed = equipped({card_types = {types = {{id = 0, name = "Wyrm"}}}, equips = {{card = 4, add = {"Wyrm"}}}})
    assert(#renamed:equip_monsters(4) > 0, "a renamed type is read by its new name")
    local not_monster = equipped({card_types = {types = {{id = 22, name = "Odd"}}},
                                 equips = {{card = 4, add = {"Odd"}}}})
    assert(#not_monster:equip_monsters(4) == #equipped():equip_monsters(4), "a declared name of a non-monster type id is no type")
    -- A type text the mod declares is that type's id (defect 2 of review 3: "Yokai" is 24), so a card
    -- given it is of that type, and a text nothing has is no type at all.
    local declared_text = equipped({card_types = {types = {{id = 24, name = "Yokai"}}}, cards = {{replace = 4, type = "Yokai"}}})
    assert(declared_text:type_of(4) == 24, "a declared type text is its id: " .. tostring(declared_text:type_of(4)))
    assert(#declared_text:equip_cards() == 0, "so the card is no equip")
    local unresolved = equipped({cards = {{replace = 4, type = "Nothing"}}})
    assert(unresolved:type_of(4) == -1, "an unresolved type text is no type: " .. tostring(unresolved:type_of(4)))
    assert(#unresolved:equip_cards() == 0, "so the card is no equip")

    -- Only a change that can change an equip answer re-reads the equips (Project:touch): a name or attack typed
    -- in does not, a type does.
    local cheap = equipped({equips = {{card = 4, add = {6}}}})
    cheap:equip_edits()
    local reads = cheap.equip_reads or 0
    cheap:set(4, "name", "Renamed")
    cheap:set(4, "attack", 1234)
    cheap:set(4, "level", 7)
    assert((cheap.equip_reads or 0) == reads, "a name or attack change re-reads the equips")
    cheap:set(4, "type", Names.types[3])
    assert((cheap.equip_reads or 0) == reads + 1, "a type change does not re-read the equips")

    -- The mixed file again, with the forms the game reads: replace as a number, targets by name.
    local mixed_forms = equipped(
        {card_types = {types = {{id = 24, name = "Yokai"}}},
         equips = (function()
             local list = {}
             for i = 1, 60 do
                 local kind = i % 5
                 if kind == 0 then list[i] = {card = 4, add = {i % 10 + 1}}
                 elseif kind == 1 then list[i] = {card = 4, replace = i % 3, add = {"Warrior"}}
                 elseif kind == 2 then list[i] = {card = 3, replace = true}
                 elseif kind == 3 then list[i] = {card = 2, add = {"Yokai"}}
                 else list[i] = {card = 3, remove = {i % 10 + 1}} end
             end
             return list
         end)(), [61] = {card = 6, add = {1}}},
        {[1] = 1, [2] = 2, [5] = 1}, {[2] = 1, [5] = 4})
    local function plain_forms(p, value)
        if type(value) == "string" then
            for i = 0, 23 do
                if Names.types[i] and Names.types[i]:lower() == value:lower() then return "type", i end
            end
            for _, spec in ipairs((p.manifest_types or {})) do
                if spec.name:lower() == value:lower() then return "type", spec.id end
            end
        end
        return "card", value
    end
    mixed_forms.manifest_types = {{id = 24, name = "Yokai"}}
    local function slow_forms(p, equip, monster)
        local best
        local ids = {equip, p:base_of(equip), p:effect_of(equip)}
        local monster_type, base_monster = p:card(monster).type, p:base_of(monster)
        for order, entry in ipairs(p.equip_items or {}) do
            -- read_equips leaves out an entry whose card is not an equip card (equips[].card).
            local mine = p:type_of(entry.card) == Names.equip_type
            local of = false
            for _, id in ipairs(ids) do if entry.card == id then of = true end end
            if mine and of then
                local rules = {}
                local replace = entry.replace
                if type(replace) == "number" and replace ~= 0 then replace = true end
                if replace == true then rules[#rules + 1] = {kind = "any", allow = false} end
                for _, pass in ipairs({{key = "add", allow = true}, {key = "remove", allow = false}}) do
                    for _, value in ipairs(entry[pass.key] or {}) do
                        local kind, target = plain_forms(p, value)
                        rules[#rules + 1] = {kind = kind, target = target, allow = pass.allow}
                    end
                end
                for _, rule in ipairs(rules) do
                    local matches = rule.kind == "any" or (rule.kind == "type" and rule.target == monster_type) or
                                    (rule.kind == "card" and (rule.target == monster or rule.target == base_monster))
                    local rank = rule.kind == "card" and 2 or rule.kind == "type" and 1 or 0
                    if matches and (not best or order > best.order or (order == best.order and rank >= best.rank)) then
                        best = {order = order, rank = rank, allow = rule.allow}
                    end
                end
            end
        end
        return best and best.allow
    end
    for equip = 1, mixed_forms.game.count do
        for monster = 1, mixed_forms.game.count do
            local slow_answer = slow_forms(mixed_forms, equip, monster)
            if slow_answer ~= nil then
                assert(equip_fits(mixed_forms, equip, monster) == slow_answer,
                       "the forms agree with the slow one on " .. equip .. "/" .. monster)
            end
        end
    end

    -- written plainly here -- the latest entry that says anything decides; within it a card is surer than a
    -- type, and a type than "replace", the last of equals (src/pc/cards/tables.c equip_rule). A rule of a card
    -- is the rule of every equip that reads it (itself, its base, its effect: Tables_Equip).
    local mixed = equipped(
        {cards = {{replace = 3, type = "Equip"}, {replace = 2, type = "Equip", effect = 4}},
         equips = (function()
             local list = {}
             for i = 1, 120 do
                 local kind = i % 6
                 if kind == 0 then list[i] = {card = 4, add = {i % 10 + 1}}
                 elseif kind == 1 then list[i] = {card = 4, add = {"Warrior"}, remove = {2}}
                 elseif kind == 2 then list[i] = {card = 3, replace = true}
                 elseif kind == 3 then list[i] = {card = 4, replace = true, add = {1}}
                 elseif kind == 4 then list[i] = {card = 2, add = {3}}
                 else list[i] = {card = 3, add = {Names.types[1]}, remove = {i % 10 + 1}} end
             end
             return list
         end)()},
        {[1] = 1, [2] = 2, [5] = 1}, {[2] = 1, [5] = 4})
    local function plain_target(value)
        if type(value) == "string" then
            for i = 0, 23 do
                if Names.types[i] and Names.types[i]:lower() == value:lower() then return "type", i end
            end
        end
        return "card", value
    end
    -- What the mixed file says of a pair, the slow way: every entry, every rule, no index.
    local function slow(p, equip, monster)
        local best
        local ids = {equip, p:base_of(equip), p:effect_of(equip)}
        local monster_type, base_monster = p:card(monster).type, p:base_of(monster)
        for order, entry in ipairs(p.equip_items or {}) do
            local mine = false
            for _, id in ipairs(ids) do if entry.card == id then mine = true end end
            if mine then
                local rules = {}
                if entry.replace == true then rules[#rules + 1] = {kind = "any", allow = false} end
                for _, pass in ipairs({{key = "add", allow = true}, {key = "remove", allow = false}}) do
                    for _, value in ipairs(entry[pass.key] or {}) do
                        local kind, target = plain_target(value)
                        rules[#rules + 1] = {kind = kind, target = target, allow = pass.allow}
                    end
                end
                for _, rule in ipairs(rules) do
                    local matches = rule.kind == "any" or (rule.kind == "type" and rule.target == monster_type) or
                                    (rule.kind == "card" and (rule.target == monster or rule.target == base_monster))
                    local rank = rule.kind == "card" and 2 or rule.kind == "type" and 1 or 0
                    if matches and (not best or order > best.order or (order == best.order and rank >= best.rank)) then
                        best = {order = order, rank = rank, allow = rule.allow}
                    end
                end
            end
        end
        return best and best.allow
    end
    local said = 0
    for equip = 1, mixed.game.count do
        for monster = 1, mixed.game.count do
            local fast, slow_answer = equip_fits(mixed, equip, monster), slow(mixed, equip, monster)
            if slow_answer ~= nil then
                said = said + 1
                assert(mixed:equip_decided_by_mod(equip, monster), "a rule of the slow read is a mod answer: " ..
                       equip .. "/" .. monster)
                assert(fast == slow_answer, "the fast table is the slow one on " .. equip .. "/" .. monster .. ": " ..
                       tostring(fast) .. " " .. tostring(slow_answer))
            else
                assert(not mixed:equip_decided_by_mod(equip, monster), "no rule of the slow read, no mod answer: " ..
                       equip .. "/" .. monster)
            end
        end
    end
    assert(said > 0, "the mixed file says something")

    -- --- review 5 ---
    -- D1: a copy wanted out and its base wanted in, the copy first: the game reads an entry's adds before its
    -- removes (tables.c read_equips), so the remove of the copy must be decided after the add of its base.
    -- 7's base is 6: a card rule for 6 is a rule for 7 too.
    local both = equipped({equips = {}}, nil, {[7] = 6})
    assert(equip_fits(both, 4, 6) ~= true and equip_fits(both, 4, 7) ~= true, "neither 6 nor 7 fits at first")
    both:set_equip(4, 7, false)
    both:set_equip(4, 6, true)
    local both_edits = both:equip_edits()
    assert(#both_edits == 1 and #both_edits[1].add == 1 and both_edits[1].add[1] == 6 and
           #both_edits[1].remove == 1 and both_edits[1].remove[1] == 7,
           "the add of 6 and the remove of 7, which reads it: " .. #both_edits .. " entries")
    local both_writes = {}
    both:save(function(folder, name, cards, drops, fusions, equips)
        both_writes[#both_writes + 1] = equips
        return true
    end)
    local both_again = equipped({equips = both_writes[1]}, nil, {[7] = 6})
    assert(equip_fits(both_again, 4, 6) == true and equip_fits(both_again, 4, 7) == false,
           "both hold after Save: 6 fits, 7 does not")

    -- D2: a cycle with a stale own entry. 1 plays as 2 and 2 plays as 1, and the file has an own entry of 2
    -- adding 4. 1 is edited first (4 in), then 2 (4 too): 2's entry is rewritten, so its old one is gone from
    -- the list Save writes. Computing 1's entry while 2's OLD entry is still in the list reads 4 as already
    -- there, and then 2's entry -- the only one left saying 4 -- is emptied: 4 stops fitting.
    local cycle = equipped({cards = {{replace = 1, effect = 2}, {replace = 2, effect = 1}},
                           equips = {{card = 2, add = {4}, remove = {}}}}, {[2] = Names.equip_type}, nil, {{1, 4}})
    assert(equip_fits(cycle, 1, 4) == true and equip_fits(cycle, 2, 4) == true, "the file's entry of 2 adds 4")
    cycle:set_equip(1, 4, true)
    cycle:set_equip(2, 4, true)
    local cycle_writes = {}
    cycle:save(function(folder, name, cards, drops, fusions, equips)
        cycle_writes[#cycle_writes + 1] = equips
        return true
    end)
    local cycle_again = equipped({cards = {{replace = 1, effect = 2}, {replace = 2, effect = 1}},
                                  equips = cycle_writes[1]}, {[2] = Names.equip_type}, nil, {{1, 4}})
    assert(equip_fits(cycle_again, 1, 4) == true and equip_fits(cycle_again, 2, 4) == true,
           "both still fit 4 after Save: 2's entry says it: " .. #(cycle_writes[1] or {}) .. " entries")

    -- D2 again, the ids: 3 and 6 read as each other (6's base is 3): ids(3) is {3}, ids(6) is {6,3}. 3's add of
    -- 6 is written first, and then 6's entry must see it -- 6 reads as 3, so 3's entry is 6's too: a remove of 6
    -- in 6's entry is read after it, and 6 does not fit, while 3 still does (3 reads as 3, not 6).
    local ids_cycle = equipped({equips = {}}, {[3] = Names.equip_type, [6] = Names.equip_type}, {[6] = 3})
    assert(#ids_cycle:equip_ids(3) == 1 and ids_cycle:equip_ids(3)[1] == 3, "ids(3) is {3}")
    assert(#ids_cycle:equip_ids(6) == 2 and ids_cycle:equip_ids(6)[1] == 6 and ids_cycle:equip_ids(6)[2] == 3,
           "ids(6) is {6, 3}")
    ids_cycle:set_equip(3, 6, true)
    ids_cycle:set_equip(6, 6, false)
    local ids_writes = {}
    ids_cycle:save(function(folder, name, cards, drops, fusions, equips)
        ids_writes[#ids_writes + 1] = equips
        return true
    end)
    local ids_again = equipped({equips = ids_writes[1]}, {[3] = Names.equip_type, [6] = Names.equip_type}, {[6] = 3})
    assert(equip_fits(ids_again, 3, 6) == true and equip_fits(ids_again, 6, 6) == false,
           "after Save 3 fits 6, 6 does not: " .. #(ids_writes[1] or {}) .. " entries")

    -- D3 is a limit, not a fix: a 3-cycle of cards that read as each other (1 plays as 2, 2 as 3, 3 as 1) has
    -- no order of entries that holds every edit -- each entry is the later one for the next card, and the last
    -- is the first's. The order search is gone. What the screen shows is the real answer of the file Save
    -- writes, at once: before Save the projected file's, after Save the reopened project's, the same one. No
    -- pair is lost silently.
    local function three_cards()
        return {{replace = 1, effect = 2}, {replace = 2, effect = 3}, {replace = 3, effect = 1}}
    end
    local three_kinds = {[1] = Names.equip_type, [2] = Names.equip_type, [3] = Names.equip_type}
    local function same_answers(a, b)
        for equip = 1, #a do
            for monster = 1, #a[equip] do if a[equip][monster] ~= b[equip][monster] then return false end end
        end
        return true
    end
    local function answers(p)
        local out = {}
        for equip = 1, p.game.count do
            out[equip] = {}
            for monster = 1, p.game.count do out[equip][monster] = equip_fits(p, equip, monster) == true end
        end
        return out
    end
    local three = equipped({cards = three_cards(), equips = {}}, three_kinds)
    three:set_equip(1, 1, true)
    three:set_equip(2, 1, false)
    three:set_equip(3, 1, false)
    local shown = answers(three)
    assert(same_answers(shown, answers(equipped({cards = three_cards(), equips = three:equip_projected()}, three_kinds))),
           "the screen shows the file's answer before Save")
    local three_writes = {}
    three:save(function(folder, name, cards, drops, fusions, equips)
        three_writes[#three_writes + 1] = equips
        return true
    end)
    local three_again = equipped({cards = three_cards(), equips = three_writes[1]}, three_kinds)
    assert(same_answers(shown, answers(three_again)), "and after Save the reopened project's, the same")
    assert(not (equip_fits(three_again, 1, 1) == true and equip_fits(three_again, 2, 1) == false and
                equip_fits(three_again, 3, 1) == false),
           "the cycle does not hold all three edits: a documented limit")

    -- The order Save writes is the same every time: two Saves of the same edits on fresh projects write the
    -- same entries, in the same order (equip_order sorts its ids, never pairs()' order).
    local function cycle_entries()
        local each = equipped({cards = three_cards(), equips = {}}, three_kinds)
        each:set_equip(1, 1, true)
        each:set_equip(2, 1, false)
        each:set_equip(3, 1, false)
        local writes = {}
        each:save(function(folder, name, cards, drops, fusions, equips)
            writes[#writes + 1] = equips
            return true
        end)
        return writes[1]
    end
    local function entries_text(entries)
        local out = {}
        for i, entry in ipairs(entries or {}) do
            out[i] = entry.card .. " +" .. table.concat(entry.add, ",") .. " -" .. table.concat(entry.remove, ",")
        end
        return table.concat(out, " ")
    end
    local first_text, second_text = entries_text(cycle_entries()), entries_text(cycle_entries())
    assert(first_text == second_text, "two Saves of the same edits write the same: " .. first_text .. " / " .. second_text)

    -- A nil edit is kept nil, and Save resolves it: the disc's answer when it writes, not when it was made.
    -- Disc equip 1 fits 4; 1 made a Dragon, 4 set back to the disc (nil), then an Equip again: at Save the pair
    -- is the disc's, so nothing is written and 1 fits 4. Resolved at the edit, the nil was the Dragon's answer
    -- (false), and a remove of 4 was written.
    local late = equipped({equips = {}}, {[1] = Names.equip_type}, nil, {{1, 4}})
    assert(equip_fits(late, 1, 4) == true, "the disc equip 1 fits 4")
    late:set(1, "type", "Dragon")
    late:set_equip(1, 4, nil)
    late:set(1, "type", Names.equip_type)
    local late_writes = {}
    late:save(function(folder, name, cards, drops, fusions, equips)
        late_writes[#late_writes + 1] = equips
        return true
    end)
    assert(#(late_writes[1] or {}) == 0, "nothing is written: the nil is the disc's answer at Save")
    assert(equip_fits(late, 1, 4) == true, "and 1 fits 4")
end

for _, test in ipairs({test1, test2, test3, test4, test5, test6, test7, test8, test9}) do test() end
if pools_path then drops_tests() decks_tests() end
if fusion_path then fusion_tests() end
if equip_path then equip_tests() end
print("editor project: ok")
-- The random comparison, in this same run (dofile: same folder). It finds its file by this one's.
if random_path then dofile(random_path)(Project, Names) end
