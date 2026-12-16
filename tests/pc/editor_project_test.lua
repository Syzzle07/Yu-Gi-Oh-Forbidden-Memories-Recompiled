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

for _, test in ipairs({test1, test2, test3, test4, test5, test6, test7, test8, test9}) do test() end
if pools_path then drops_tests() decks_tests() end
if fusion_path then fusion_tests() end
print("editor project: ok")
