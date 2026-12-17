-- One mod being edited: the disc's cards with the mod's changes over them, the opponents' drops, and what Save
-- writes. It knows nothing of the screen; tests/pc/editor_project_test.lua runs it without the game.
local Project = {}
Project.__index = Project

-- The fields that are plain numbers, here and in mod.json.
local NUMBERS = {"attack", "defense", "level"}

-- The opponents' pools, in the drops screen's order.
Project.DROP_POOLS = {"pow", "bcd", "tec"}
local DROP_POOLS = Project.DROP_POOLS

-- A deck is 40 cards, at most 3 of each: the game needs 14 different ones (tables.c DECK_POOL_MIN_CARDS).
Project.DECK_MIN_CARDS = 14

-- The names a pool may be written as (the game's own short and long ones).
local POOL_SPELLINGS = {
    pow = {"pow", "sa-pow", "s/a-pow"},
    bcd = {"bcd", "b-c-d", "b/c/d"},
    tec = {"tec", "sa-tec", "s/a-tec"},
}

-- A name the game would show: text that is not UTF-8 it leaves out.
local function is_text(value) return type(value) == "string" and value ~= "" and utf8.len(value) ~= nil end

-- Whether `table_[name]` was a JSON null in the file: it reaches Lua as false, as JSON false does, and the file's
-- metatable keeps the nulls' names (`__null`, editor_data.c push_json). A table made by a script has none.
local function is_null(table_, name)
    local meta = getmetatable(table_)
    return type(meta) == "table" and type(meta.__null) == "table" and meta.__null[name] == true
end

-- "Blue-Eyes" is "blueeyes": names are compared as the game compares them, by their letters and digits.
local function letters(text)
    if type(text) ~= "string" then return "" end
    return (text:lower():gsub("[%p%s]", ""))
end

-- The number of a type, an attribute or a star given by number or name; a name the disc does not have (another mod's)
-- stays as written, and what is neither a number nor a name is `fallback`.
local function index_of(names, value, fallback)
    if math.type(value) == "integer" then return value >= 0 and value < 1000 and value or fallback end
    if type(value) == "string" then
        for i, name in pairs(names) do
            if letters(name) == letters(value) then return i end
        end
        local number = math.tointeger(tonumber(value))
        if number then return number >= 0 and number < 1000 and number or fallback end
        if letters(value) == "none" then return 0 end
        return utf8.len(value) and value or fallback
    end
    return fallback
end

-- The settings a mod declares in its own mod.json (mods.c setting_value reads a mod's "settings", each with
-- its "key"): the ones an entry's "setting" may name.
local function declared_settings(manifest)
    local out = {}
    for _, spec in ipairs(type(manifest) == "table" and type(manifest.settings) == "table" and manifest.settings or {}) do
        local key = type(spec) == "table" and spec.key
        if type(key) == "string" then out[key] = true end
    end
    return out
end

-- The monster types a mod declares in its own mod.json ("card_types": {"types": [{"id":, "name":}]},
-- cards.c: each name is the name of its id, so [letters(name)] = id, as type_names[id] is there): the game
-- knows a name as a monster type's only for a monster type id (Cards_IsMonsterType: 0..19, or 24..255 with
-- a name). The first magic type id ends the monsters (names.lua first_magic). The first declaration of a
-- name counts (Cards_TypeNamed returns the first match).
local function declared_types(manifest, first_magic)
    local out, seen = {}, {}
    local section = type(manifest) == "table" and manifest.card_types
    local types = type(section) == "table" and section.types
    for _, spec in ipairs(type(types) == "table" and types or {}) do
        local id, name = type(spec) == "table" and spec.id, type(spec) == "table" and spec.name
        if math.type(id) == "integer" and id >= 0 and id < 256 and
           (id < first_magic or id > first_magic + 3) and type(name) == "string" and name ~= "" and not seen[letters(name)] then
            seen[letters(name)] = true
            out[letters(name)] = id
        end
    end
    return out
end

-- `game` is yfm.cards, `names` names.lua, `pools` the pools the editor works with (main.lua joins yfm.pools and
-- pools.lua: names, count, disc, apply, edit_for, same). `folder` is where the mod is or will be, `manifest` its
-- mod.json as yfm.project.read gives it, or nil for a new one.
function Project.new(game, names, folder, name, manifest, pools)
    local self = setmetatable({game = game, names = names, folder = folder, name = name, touched = {}, written = {}, entries = {},
                               changed = {}, disc_cards = {}, by_name = nil, is_new = manifest == nil,
                               pools = pools, disc_pools = {}, drop_pools = {}, drop_written = {}, file_edits = {}, fixed = {},
                               fixed_cards = {}, fixed_entry = {}, fixed_used_entry = {},
                               fusion_file = {}, fusion_screen = {}, fusion_written = {}, fusion_unread = {},
                               equip_file = {}, equip_screen = {}, equip_written = {}, card_effects = {},
                               declared = declared_settings(manifest),
                               monster_types = declared_types(manifest, names.first_magic or 20)}, Project)
    if manifest then
        self.name = is_text(manifest.name) and manifest.name or name
        for _, entry in ipairs(type(manifest.cards) == "table" and manifest.cards or {}) do
            local id = type(entry) == "table" and entry.replace ~= nil and self:number_of(entry.replace)
            if id then self:read_entry(id, entry) end
        end
        self:read_drops(manifest.drops)
        self:read_fusions(manifest.fusions)
        self:read_decks(manifest.decks)
        self:read_equips(manifest.equips)
    end
    return self
end

function Project:disc(id)
    local card = self.disc_cards[id]
    if not card then
        card = self.game.disc(id)
        self.disc_cards[id] = card
    end
    return card
end

-- The disc card a "replace" names: its number, or its name. As Cards_Named reads one (cards.c): a number as
-- it is, a text only when it is all digits (" 4 ", "+4", "0x4" and "4.0" name no card).
function Project:number_of(value)
    if type(value) == "number" then
        local id = math.tointeger(value)
        return id and id >= 1 and id <= self.game.count and id or nil
    end
    if type(value) ~= "string" then return nil end
    if value:match("^%d+$") then
        local id = math.tointeger(tonumber(value))
        return id and id >= 1 and id <= self.game.count and id or nil
    end
    if not self.by_name then
        self.by_name = {}
        for i = self.game.count, 1, -1 do self.by_name[letters(self:disc(i).name)] = i end
    end
    return self.by_name[letters(value)]
end

function Project:read_entry(id, entry)
    local card, disc = self:edit(id), self:disc(id)
    if is_text(entry.name) then card.name = entry.name end
    for _, key in ipairs(NUMBERS) do
        local value = math.tointeger(tonumber(entry[key]))
        if value and value >= 0 and value < 1000000 then card[key] = value end
    end
    card.type = index_of(self.names.types, entry.type, card.type)
    -- The card it plays as (Cards_EffectId): what the equip rules read it for too (Tables_Equip). A
    -- card's name counts, as the game reads it (Cards_Reference). Kept apart from the card's fields:
    -- the Cards tab edits none of it (ModProject_Fields), so "As on the disc" of the card keeps it, and
    -- differs() does not mark an effect-only entry as a change of the card.
    local effect = self:number_of(entry.effect)
    if effect then self.card_effects[id] = effect end
    card.attribute = index_of(self.names.attributes, entry.attribute, card.attribute)
    if type(entry.stars) == "table" then
        card.star1 = index_of(self.names.stars, entry.stars[1] or 0, card.star1)
        card.star2 = index_of(self.names.stars, entry.stars[2] or 0, card.star2)
    end
    if type(entry.description) == "string" then card.description = entry.description end
    self.changed[id] = self:differs(card, disc) or nil
end

-- The card as the mod has it (not to be changed: set does that).
function Project:card(id) return self.entries[id] or self:disc(id) end

function Project:edit(id)
    local card = self.entries[id]
    if not card then
        card = {}
        for key, value in pairs(self:disc(id)) do card[key] = value end
        self.entries[id] = card
    end
    return card
end

function Project:differs(card, disc)
    if card.description ~= nil then return true end
    for key, value in pairs(disc) do
        if card[key] ~= value then return true end
    end
    return false
end

local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for key, value in pairs(a) do
        if not same(value, b[key]) then return false end
    end
    for key in pairs(b) do
        if a[key] == nil then return false end
    end
    return true
end

-- The fields whose change can change an equip answer: the type (type_of, kind_changed: a card made an
-- Equip or no more). What else feeds an equip answer is not a card's field the screen sets: the card it plays
-- as ("effect") is read from the entry, never set; base is the disc's ("base": base_of reads self:disc, never
-- a mod's card); a name is no target the game matches (number_of and type_named read the disc's names, not a
-- mod's); and attack, defense, level, attribute and stars are read by no equip answer.
local EQUIP_FIELDS = {type = true}

-- Runs `change` on a card: what is then unsaved is told from what the mod's file holds.
-- `equip` says the change can change an equip answer -- a field of EQUIP_FIELDS -- and then the equips are
-- read again: the file's entries against the mod's cards (one of a card that is no equip any more is not read,
-- one of a card made an equip is: read_equips), and the tables and what Save would write (equip_touched).
-- Otherwise they are left as they are: a name or attack typed in is no reason to re-read them all.
function Project:touch(id, change, equip)
    self.written[id] = self.written[id] or self:fields(id)
    change()
    self.changed[id] = self.entries[id] and self:differs(self.entries[id], self:disc(id)) or nil
    self.touched[id] = not same(self:fields(id), self.written[id]) or nil
    if equip then
        self.equip_reads = (self.equip_reads or 0) + 1
        self:read_equips(self.equip_items)
        self:equip_touched()
    end
end

function Project:set(id, key, value)
    if self:card(id)[key] == value then return end
    self:touch(id, function() self:edit(id)[key] = value end, EQUIP_FIELDS[key] == true)
end

-- The card back as the disc has it.
function Project:reset(id)
    self:touch(id, function() self.entries[id] = nil end, true)
end

function Project:is_changed(id) return self.changed[id] == true end
function Project:unsaved() return next(self.touched) ~= nil or next(self.drop_pools) ~= nil or #self:fusion_edits() > 0 or
    #self:equip_edits() > 0 end

local function named(names, value) return names[value] or value end

-- A star as the FM Editor writes it: none is 0.
local function star(names, value) return value == 0 and 0 or named(names, value) end

-- What mod.json holds for a card: the fields that are not the disc's.
function Project:fields(id)
    local card, disc, out = self:card(id), self:disc(id), {}
    if card.name ~= disc.name then out.name = card.name end
    out.description = card.description
    for _, key in ipairs(NUMBERS) do
        if card[key] ~= disc[key] then out[key] = card[key] end
    end
    if card.type ~= disc.type then out.type = named(self.names.types, card.type) end
    if card.attribute ~= disc.attribute then out.attribute = named(self.names.attributes, card.attribute) end
    -- A card made a monster without "stars" would get default ones in the game: written, they stay as shown.
    local made = card.type ~= disc.type and self:is_monster(card) and not self:is_monster(disc)
    if made or card.star1 ~= disc.star1 or card.star2 ~= disc.star2 then
        out.stars = {star(self.names.stars, card.star1), star(self.names.stars, card.star2)}
    end
    return out
end

function Project:is_monster(card)
    return math.type(card.type) ~= "integer" or card.type < self.names.first_magic or card.type > 23
end

-- --- the opponents' drops ---------------------------------------------------
--
-- The pools of each opponent as the mod makes them: Pools.apply over the disc's row, from the pools written in the
-- manifest (or set here). `disc_pools[opponent][pool]` is the disc's, `drop_pools["opponent/pool"]` what the mod has
-- for it when it differs from the disc's, and `drop_written` what the file held when the mod was opened or saved.

local function key_of(opponent, pool) return opponent .. "/" .. pool end

function Project:opponents() return self.pools.count or 0 end
function Project:opponent_name(opponent) return (self.pools.names or {})[opponent] or tostring(opponent) end

-- The opponent a name or number means, as the game reads a name; nil for none.
function Project:opponent_of(value)
    if math.type(value) == "integer" then
        return value >= 1 and value <= self:opponents() and value or nil
    end
    if type(value) ~= "string" then return nil end
    local number = math.tointeger(tonumber(value))
    if number then return self:opponent_of(number) end
    for id = 1, self:opponents() do
        if letters(self:opponent_name(id)) == letters(value) then return id end
    end
    return nil
end

function Project:disc_pool(opponent, pool)
    local rows = self.disc_pools[opponent]
    if not rows then
        rows = {}
        self.disc_pools[opponent] = rows
    end
    if rows[pool] == nil then rows[pool] = self.pools.disc(opponent, pool) or {} end
    return rows[pool]
end

-- The mod's edits of an opponent's pools, {pool = {[card] = weight, replace =, shown =, replace_shown = }}, as the
-- file or the screen has them: `shown` is the pool the file's entries made so far, as the loader works it out, and
-- `replace_shown` whether an entry before them listed cards, which the game then scales the pool to 2048 after
-- (tables.c apply: given >= POOL_TOTAL or no rest).
function Project:edits(opponent)
    self.drop_entries = self.drop_entries or {}
    self.drop_entries[opponent] = self.drop_entries[opponent] or {}
    return self.drop_entries[opponent]
end

-- What the file and the screen together say of one pool.
function Project:pool_edits(opponent, pool)
    return self:edits(opponent)[pool] or {replace = nil}
end

-- Whether a deck's entry is the whole deck by copies, a fixed deck.
function Project:is_fixed_deck(entry) return type(entry) == "table" and entry.fixed ~= nil end

-- Why a fixed deck entry is not used by the game, or nil when it is: the "fixed" that is not true (tables.c
-- read_deck_entry: a number other than 0 is, a text is not), and the copies that are not the 40 cards of a deck
-- (read_fixed_deck: every card the game can name counts, a count of 0 too, while a count past 40 or below 0 is left
-- out). A fixed deck the game uses is the whole deck, and no weighted edit of it is used.
function Project:fixed_why_of(entry)
    local fixed = entry.fixed
    if not (fixed == true or (math.type(fixed) == "integer" and fixed ~= 0)) then
        return "\"fixed\" is not true"
    end
    local total = 0
    for card, copies in pairs(entry) do
        if card ~= "fixed" and card ~= "replace" and math.type(copies) == "integer" and copies >= 0 and copies <= 40 then
            total = total + copies
        end
    end
    if total ~= 40 then return "it is " .. total .. " cards, not 40" end
    return nil
end

function Project:fixed_why(opponent)
    local entry = self.fixed_entry[opponent]
    return entry and self:fixed_why_of(entry) or nil
end

-- The fixed deck the game deals, if any: the latest fixed entry of the duelist that read_fixed_deck
-- keeps (40 cards, "fixed" true). A later fixed entry of under 40 cards is left out whole, and does
-- not unset it; the weighted entries of the duelist wait under it (Tables_FixedDeck).
function Project:fixed_kept(opponent) return self.fixed_used_entry[opponent] end

-- Whether a fixed deck is used by the game: the pool is then only shown (a deck fixed is no weighted one).
function Project:fixed_used(opponent) return self:fixed_kept(opponent) ~= nil end

-- Whether the pool is one the screen only shows: a fixed deck the game uses.
function Project:pool_read_only(opponent, pool) return pool == "deck" and self:fixed_used(opponent) end

function Project:deck_read_only(opponent) return self:pool_read_only(opponent, "deck") end

-- A weight as the game keeps it: a pool's weights are 16 bits, so 65535 at most (tables.c read_pool, 0xFFFF).
local function capped(weight) return math.min(weight, 0xFFFF) end

-- The disc's pool with every weight the game's 16 bits hold.
function Project:disc_pool_capped(opponent, pool)
    local out = {}
    for card, weight in pairs(self:disc_pool(opponent, pool)) do out[card] = capped(weight) end
    return out
end

-- What the game deals from one pool: the disc's pool with the mod's entries applied in turn, as Tables_PoolFor
-- does. `saved` is what the file holds for the pool, when Save is to write it. The game keeps a deck edit that
-- leaves fewer than 14 cards as the deck was (tables.c apply).
function Project:shown_pool(opponent, pool, saved)
    local now = self:disc_pool_capped(opponent, pool)
    local edit = self:edits(opponent)[pool]
    local listed = {}
    if edit then
        if edit.shown then return edit.shown, edit.replace_shown ~= nil and true or false end
        for card, weight in pairs(edit) do
            -- A string key is a card the disc lacks, kept for the file: it is no weight of this pool.
            if math.type(card) == "integer" then listed[card] = capped(weight) end
        end
        local replace = edit.replace == true or nil
        now = self.pools.apply(now, listed, replace, pool == "deck") or now
        return now, replace
    end
    if pool == "deck" and saved then
        for card, weight in pairs(saved) do
            if math.type(card) == "integer" then listed[card] = capped(weight) end
        end
        now = self.pools.apply(now, listed, saved.replace == true, true) or now
    end
    return now, false
end

-- The pool as the screen shows it: what the game deals from it (a fixed deck the game uses is that deck).
function Project:pool(opponent, pool)
    if self:pool_read_only(opponent, pool) then return self.fixed_cards[opponent] or self:disc_pool(opponent, pool) end
    local edit = self:edits(opponent)[pool]
    if edit and edit.shown then return edit.shown end
    return (self:shown_pool(opponent, pool, self.drop_written[key_of(opponent, pool)]))
end

-- Whether a pool is not the disc's. A fixed deck is no weighted pool: it is never changed here.
function Project:pool_changed(opponent, pool)
    if self:pool_read_only(opponent, pool) then return false end
    return not self.pools.same(self:pool(opponent, pool), self:disc_pool(opponent, pool))
end

function Project:opponent_changed(opponent)
    for _, pool in ipairs(DROP_POOLS) do
        if self:pool_changed(opponent, pool) then return true end
    end
    return self:deck_changed(opponent)
end

function Project:deck_changed(opponent) return self:pool_changed(opponent, "deck") end

-- Whether the deck has fewer different cards than the game deals one from: it then keeps the old deck, whole.
-- The screen says so; it does not stop the edit, which the game's own refusal would leave unwritten anyway.
function Project:deck_warning(opponent)
    if self:deck_read_only(opponent) then return false end
    local tried, refused = self:deck_tried(opponent)
    return refused or #self:cards_of(tried) < Project.DECK_MIN_CARDS
end

-- The deck the game would try for a duelist: the file's entries, then the screen's edit, applied in turn as the
-- loader does (tables.c read_pool_table, apply). `refused` when the last one was: the game then keeps the deck as
-- it was (under 14 cards).
function Project:deck_tried(opponent)
    local now, refused = self:disc_pool_capped(opponent, "deck"), false
    local entries = {}
    for _, entry in ipairs(self.file_edits[key_of(opponent, "deck")] or {}) do entries[#entries + 1] = entry end
    local edit = self:edits(opponent).deck
    if edit then entries[#entries + 1] = edit end
    for _, entry in ipairs(entries) do
        local listed = {}
        for card, weight in pairs(entry) do
            if math.type(card) == "integer" then listed[card] = capped(weight) end
        end
        local after = self.pools.apply(now, listed, entry.replace == true, true)
        refused = after == nil
        if after then now = after end
    end
    return now, refused
end

-- The cards of a pool with a weight, the heaviest first (the lower id first between equals).
function Project:cards_of(weights)
    local out = {}
    for card, weight in pairs(weights) do
        if weight ~= 0 then out[#out + 1] = card end
    end
    table.sort(out, function(a, b)
        if weights[a] ~= weights[b] then return weights[a] > weights[b] end
        return a < b
    end)
    return out
end

-- This pool's cards and weights, by card, the heaviest first (the lower id first between equals).
function Project:pool_cards(opponent, pool)
    local out, weights = {}, self:pool(opponent, pool)
    for card in pairs(weights) do out[#out + 1] = card end
    table.sort(out, function(a, b)
        if weights[a] ~= weights[b] then return weights[a] > weights[b] end
        return a < b
    end)
    return out
end

-- A card's chance in a pool, in percent of 2048, as a text: "1.9%".
function Project:chance(opponent, pool, card)
    local weight = self:pool(opponent, pool)[card] or 0
    return string.format("%.1f%%", weight * 100 / 2048)
end

-- The cards whose name or number has `wanted` in it (all 722 when it is empty).
function Project:search(wanted)
    wanted = wanted:lower()
    local out = {}
    for id = 1, self.game.count do
        if wanted == "" or self:disc(id).name:lower():find(wanted, 1, true) or tostring(id) == wanted then
            out[#out + 1] = id
        end
    end
    return out
end

-- --- fusions --------------------------------------------------------------
--
-- The disc's fusion table (yfm.cards.fusions: {low, high, result} rows, a pair's first record
-- winning) with the mod's "fusions" rules over it, in the order the game applies them
-- (src/pc/cards/tables.c read_fusion): {"with": [A, B], "result": C} sets the pair (C null or 0
-- forbids it), {"remove": C} takes every recipe of C away, {"remove": "all"} the whole table.
-- `fusion_file` is the file's rules as the editor reads them, `fusion_screen` what the screen
-- set since the mod was opened or saved, and `fusion_written` the rules Save wrote.
--
-- Save writes what the mod's table differs from the disc's by. A result whose every recipe is
-- taken away is written as one {"remove": C}, as the game reads it; the other pairs as
-- {"with": [A, B], "result": C} (C nil: forbidden). A rule the editor cannot read is left in the
-- file, untouched.
--
-- The disc's table is thousands of rows and the editor is drawn every frame, so its rows are
-- read once, kept by pair in `fusion_disc_at`, and the table and the rules to write are worked
-- out once per change (`fusion_cache`, `fusion_edit_cache`).

-- A pair's key: the two card ids, the smaller first, as text "a:b". The game's card ids go to CARD_ID_LIMIT
-- (0x7FFF, notes/more-cards.md), so no packing into one number is collision-free for them all.
local function pair_key(a, b) return (a < b and a or b) .. ":" .. (a < b and b or a) end

-- A rule to write, read back as one of the file's: {a, b, result}, {remove = C}.
local function as_read(rule)
    if rule.remove then return {remove = rule.remove} end
    local a, b = rule.with[1], rule.with[2]
    return {a = math.min(a, b), b = math.max(a, b), result = rule.result}
end

-- Whether two fusion rules read from a file are the same rule.
local function same_rule(one, other)
    if one.remove ~= other.remove or one.result ~= other.result then return false end
    if (one.with == nil) ~= (other.with == nil) then return false end
    return not one.with or (one.with[1] == other.with[1] and one.with[2] == other.with[2])
end

-- A rule of the file read into {a, b, result}, {remove = C} or {all = true}: nil when the editor
-- cannot show it (it stays in the file, untouched).
function Project:read_fusion(rule)
    if type(rule) ~= "table" then return nil end
    if rule.remove ~= nil then
        if type(rule.remove) == "string" and letters(rule.remove) == "all" and self:number_of(rule.remove) == nil then
            return {all = true}
        end
        local card = self:number_of(rule.remove)
        return card and {remove = card} or nil
    end
    if type(rule.with) ~= "table" or #rule.with ~= 2 then return nil end
    -- Read as the game reads it (src/pc/cards/tables.c read_fusion): a rule with
    -- no "result" member at all, or one that is not a card (a boolean), is one
    -- it notes and drops, so the disc's answer stands; "result": null (or 0) is
    -- the one that forbids the pair.
    local a, b = self:number_of(rule.with[1]), self:number_of(rule.with[2])
    if not a or not b then return nil end
    local result = rule.result
    if result == nil or (result == false and not is_null(rule, "result")) then
        -- Not a rule the game keeps either: the pair's last rule the editor can read stays its answer.
        return nil
    elseif is_null(rule, "result") or result == 0 then
        -- A null (or a 0) is the forbid.
        result = nil
    else
        result = self:number_of(result)
        if not result then
            -- A card the editor cannot name, which the game may: its rule still answers for the pair
            -- (the last one in the file, which this one may be: fusion_unread, read_fusions).
            self.fusion_unread[pair_key(a, b)] = true
            return nil
        end
    end
    self.fusion_unread[pair_key(a, b)] = nil -- a rule read after it is the pair's answer
    return {a = math.min(a, b), b = math.max(a, b), result = result}
end

function Project:read_fusions(fusions)
    if type(fusions) ~= "table" then return end
    for _, rule in ipairs(fusions) do
        local read = self:read_fusion(rule)
        if read then self.fusion_file[#self.fusion_file + 1] = read end
    end
end

-- The disc's fusion rows, read once: {a, b, result}, one per pair, and by pair in fusion_disc_at.
-- yfm.cards.fusions allocates for the limit it is given (the most is DISC_FUSION_LIST_MAX,
-- 262144 rows: 3 MB), so it is asked without one and gives every row the disc has.
function Project:disc_fusion_rows()
    if self.fusion_rows_disc then return self.fusion_rows_disc end
    local rows, at = {}, {}
    local source = self.game.fusions
    for _, row in ipairs(source and source() or {}) do
        local a, b, result = row[1], row[2], row[3]
        local k = a and b and pair_key(a, b)
        if k and result and not at[k] then
            at[k] = result
            rows[#rows + 1] = {a = math.min(a, b), b = math.max(a, b), result = result}
        end
    end
    self.fusion_rows_disc, self.fusion_disc_at = rows, at
    return rows
end

-- The disc's result of a pair, if it has one.
function Project:disc_result(a, b)
    self:disc_fusion_rows()
    return self.fusion_disc_at[pair_key(a, b)]
end

-- Something changed: what was worked out from the rules is worked out again.
function Project:fusion_touched() self.fusion_cache, self.fusion_rows_cache, self.fusion_edit_cache = nil, nil, nil end

-- The table as the mod makes it: the disc's rows, the file's rules, then the screen's. Each is
-- {a, b, result (nil: forbidden), mod (a mod's rule), gone (a remove took it), all (a remove of all)}.
function Project:fusion_table()
    if self.fusion_cache then return self.fusion_cache end
    local list, at, disc = {}, {}, {}
    for _, row in ipairs(self:disc_fusion_rows()) do disc[pair_key(row.a, row.b)] = row.result end
    local function entry(a, b)
        local k = pair_key(a, b)
        if not at[k] then
            at[k] = {a = math.min(a, b), b = math.max(a, b)}
            list[#list + 1] = at[k]
        end
        return at[k]
    end
    local function put(a, b, result, mod)
        local e = entry(a, b)
        e.result, e.mod, e.gone, e.all = result, mod, false, nil
    end
    for _, row in ipairs(self:disc_fusion_rows()) do put(row.a, row.b, row.result, false) end
    -- A remove takes the disc's answer away, not the mod's rules before it: the game asks the
    -- mods' table first (Tables_Fusion) and filters the disc's only when no row matched
    -- (Tables_FilterFusion). So a pair a rule of the mod's set keeps fusing, as it does there.
    for _, rule in ipairs(self.fusion_file) do
        if rule.all then
            for _, e in ipairs(list) do if not e.mod and not e.gone then e.gone, e.all = true, true end end
        elseif rule.remove then
            for _, e in ipairs(list) do
                if not e.mod and not e.gone and e.result == rule.remove then e.gone = true end
            end
        else
            put(rule.a, rule.b, rule.result, true)
        end
    end
    for _, edit in ipairs(self.fusion_screen) do
        if edit.disc then
            -- As the disc has it: a pair it does not fuse is taken out of the table altogether.
            local e, result = entry(edit.a, edit.b), disc[pair_key(edit.a, edit.b)]
            e.result, e.mod, e.gone, e.all = result, false, result == nil, nil
        else
            put(edit.a, edit.b, edit.result, true)
        end
    end
    self.fusion_cache = list
    return list
end

-- The fusions shown: the mod's table, the disc's rows and the mod's, in its order. A pair the
-- disc does not fuse and the mod only forbids is not a fusion, so not a row. Kept until a rule
-- changes (fusion_touched): the screens ask for it on every draw.
function Project:fusion_rows()
    if self.fusion_rows_cache then return self.fusion_rows_cache end
    local rows = {}
    for _, e in ipairs(self:fusion_table()) do
        if not e.gone and not (e.result == nil and self:disc_result(e.a, e.b) == nil) then
            rows[#rows + 1] = {a = e.a, b = e.b, result = e.result, mod = e.mod}
        end
    end
    self.fusion_rows_cache = rows
    return rows
end

function Project:fusion_name(id) return self:disc(id).name end

function Project:fusion_of(a, b)
    for _, row in ipairs(self:fusion_rows()) do
        if row.a == math.min(a, b) and row.b == math.max(a, b) then return row end
    end
end

-- Whether a pair is not as the disc has it.
function Project:fusion_changed(a, b)
    local row = self:fusion_of(a, b)
    return (row and row.mod or false) or (row and row.result) ~= self:disc_result(a, b)
end

-- Sets a pair: its result, nil to forbid it, or "disc" for as the disc has it.
function Project:set_fusion(a, b, result)
    a, b = math.min(a, b), math.max(a, b)
    -- One edit per pair: the last one made is the one the screen shows.
    for i = #self.fusion_screen, 1, -1 do
        if self.fusion_screen[i].a == a and self.fusion_screen[i].b == b then table.remove(self.fusion_screen, i) end
    end
    self.fusion_screen[#self.fusion_screen + 1] = {a = a, b = b, result = result, disc = result == "disc"}
    self:fusion_touched()
end

-- The rules Save writes: what the mod's table differs from the disc's by, the rules the file
-- last read or written has left out.
function Project:fusion_edits()
    if self.fusion_edit_cache then return self.fusion_edit_cache end
    local eff, order = {}, {}
    for _, e in ipairs(self:fusion_table()) do
        local k = pair_key(e.a, e.b)
        eff[k] = e
        order[#order + 1] = k
    end
    local disc = self:disc_fusion_rows()
    local groups = {}
    for _, row in ipairs(disc) do
        groups[row.result] = groups[row.result] or {}
        table.insert(groups[row.result], pair_key(row.a, row.b))
    end
    -- The results whose every recipe is gone, and not by a "remove": "all".
    local removed, taken = {}, {}
    for result, keys in pairs(groups) do
        local gone = true
        for _, k in ipairs(keys) do
            local e = eff[k]
            if not e or not e.gone or e.all then gone = false end
        end
        if gone then removed[#removed + 1] = result end
    end
    table.sort(removed)
    for _, result in ipairs(removed) do taken[result] = true end
    local out = {}
    -- One remove rule is enough to take every recipe of a result away; the file's others stay.
    for _, result in ipairs(removed) do out[#out + 1] = {remove = result} end
    -- What the file says of a pair, in the shape of an edit's result: its last rule wins, as the
    -- game reads the rules in order (tables.c read_fusion).
    local file_result, file_named = {}, {}
    for _, rule in ipairs(self.fusion_file) do
        if rule.a then
            local k = pair_key(rule.a, rule.b)
            file_result[k], file_named[k] = rule.result, true
        end
    end
    -- A result the editor cannot name (a mod's card by name, a card past the disc) makes its rule
    -- unreadable (read_fusion): the game still reads it for the pair, so the pair's answer is not the
    -- file's last rule the editor could read (fusion_unread, read_fusions).
    local function written(k, result)
        return file_named[k] == true and not self.fusion_unread[k] and file_result[k] == result
    end
    for _, row in ipairs(disc) do
        local k, e = pair_key(row.a, row.b), eff[pair_key(row.a, row.b)]
        if e.gone then
            if not e.all and not taken[row.result] then out[#out + 1] = {with = {row.a, row.b}} end
        elseif e.result ~= row.result and not written(k, e.result) then
            out[#out + 1] = {with = {row.a, row.b}, result = e.result}
        end
    end
    -- The pairs the disc does not fuse: a result the mod sets, and a rule of the file's taken back.
    local named = {}
    for _, rule in ipairs(self.fusion_file) do
        if rule.a then named[pair_key(rule.a, rule.b)] = true end
    end
    for _, k in ipairs(order) do
        local e = eff[k]
        if not self:disc_result(e.a, e.b) then
            if e.gone then
                if named[k] and not e.all then out[#out + 1] = {with = {e.a, e.b}} end
            elseif e.result ~= nil and not written(k, e.result) then
                out[#out + 1] = {with = {e.a, e.b}, result = e.result}
            end
        end
    end
    -- What was written last time is not written again: a rule already in the file that is the
    -- one the game reads for its pair (the last) is taken from the written list; an older rule
    -- of a pair the file names again is not.
    local written, kept = {}, {}
    for i, rule in ipairs(self.fusion_written) do written[i] = rule end
    local last_written = {}
    for i, rule in ipairs(self.fusion_written) do
        if rule.a then last_written[pair_key(rule.a, rule.b)] = i end
    end
    for _, rule in ipairs(out) do
        local read = as_read(rule)
        local had = false
        if read.a then
            local i = last_written[pair_key(read.a, read.b)]
            if i and written[i] and same_rule(written[i], read) then
                written[i], had = nil, true
            end
        else
            for i = 1, #written do
                if written[i] and same_rule(written[i], read) then
                    written[i], had = nil, true
                    break
                end
            end
        end
        if not had then kept[#kept + 1] = rule end
    end
    self.fusion_edit_cache = kept
    return kept
end

-- The rules Save wrote are the file's now, and the screen's edits are in them.
function Project:fusion_saved(rules)
    for _, rule in ipairs(rules) do
        local read = self:read_fusion(rule)
        if read then
            local had = false
            for _, other in ipairs(self.fusion_file) do had = had or same_rule(other, read) end
            if not had then self.fusion_file[#self.fusion_file + 1] = read end
        end
    end
    self.fusion_screen = {}
    self.fusion_written = {}
    for _, rule in ipairs(self.fusion_file) do self.fusion_written[#self.fusion_written + 1] = rule end
    self:fusion_touched()
end

-- --- equips ---------------------------------------------------------------
--
-- The disc's equip table (yfm.cards.equips: {equip, monster} pairs, a record's
-- first equip winning) with the mod's "equips" entries over it, in the order the
-- game applies them (src/pc/cards/tables.c read_equips): an entry's {"card": E}
-- names the equip, "replace": true makes it fit every monster, "add" and "remove"
-- list cards or monster types. Each entry is one order; within it a card is surer
-- than a type, and a type than "replace", the latest entry that says anything
-- deciding (Tables_Equip). `equip_file` is the file's entries as the editor reads
-- them, `equip_screen` what the screen set since the mod was opened or saved, and
-- `equip_written` the entries Save wrote.
--
-- Save writes what the mod's table differs from the disc's by, as entries the
-- game reads: each equip's fitting monsters, a card at a time or a whole type,
-- and the disc monsters it no longer fits, taken out. An entry the editor cannot
-- read, or one with a "setting", is left in the file, untouched.

-- A target's key in the tables: a card as "c<id>", a monster type as "t<id>".
local function target_key(kind, value) return (kind == "type" and "t" or "c") .. value end

-- The disc's types by number (names.lua), and the names the game reads a target's
-- type by: the editor's own, with the first that matches a name, as Cards_TypeNamed;
-- then a monster type the mod declares (declared_types).
local function type_named(names, text, monster_types)
    text = letters(text)
    for i = 0, names.first_magic - 1 do
        local name = names.types[i]
        if name and letters(name) == text then return i end
    end
    for i = names.first_magic, 23 do
        local name = names.types[i]
        if name and letters(name) == text then return i end
    end
    return (monster_types or {})[text]
end

-- A target of a rule, as the game reads one (tables.c target): {kind = "type"|"card", value =}.
-- nil when it names no card of the disc. A type the mod declares is its name (type_of reads it).
function Project:read_target(value)
    if type(value) == "string" then
        local type = type_named(self.names, value, self.monster_types)
        if type and not self:number_of(value) then return {kind = "type", value = type} end
    end
    local card = self:number_of(value)
    return card and {kind = "card", value = card} or nil
end

-- Whether an entry is under a mod setting the game reads as a gate (mods.c entry_used, setting_value): its
-- "setting" names one this mod declares in its own mod.json, and its "value" is absent or a number (the
-- choice of a "choice" setting). In every other case the game warns and USES the entry (an empty or no
-- "setting", one the mod does not declare, a "value" that is not a number), so it is an ordinary entry.
function Project:entry_gated(entry)
    if type(entry) ~= "table" then return false end
    local setting = entry.setting
    if type(setting) ~= "string" or setting == "" or not self.declared[setting] then return false end
    if entry.value ~= nil and math.type(entry.value) ~= "integer" then return false end
    return true
end

-- One entry of the file's "equips" read into {card =, replace =, targets = {{kind =, value =, allow =}}, setting =,
-- raw = (the entry as the file has it)}: nil when the editor cannot show it (it stays in the file, untouched). A card
-- it cannot name, or one that is not an equip card, is one the game leaves out.
function Project:read_equip(entry)
    if type(entry) ~= "table" then return nil end
    local card = self:number_of(entry.card)
    if not card or self:type_of(card) ~= self.names.equip_type then return nil end
    -- A gate (a rule under a mod setting, entry_gated) is no answer of the screen: the game
    -- applies it only while the setting has its value, which the editor cannot read. Any entry
    -- with a "setting" key is hand-written, never the editor's own -- a gate or not.
    if self:entry_gated(entry) then return {setting = true, card = card, gated = entry.setting, raw = entry} end
    local read = {card = card, replace = entry.replace == true or
                  (type(entry.replace) == "number" and entry.replace ~= 0), targets = {}, raw = entry}
    -- The adds first, then the removes, as the game reads them (tables.c read_equips).
    for _, pass in ipairs({{key = "add", allow = true}, {key = "remove", allow = false}}) do
        local list = entry[pass.key]
        if type(list) == "table" then
            for _, value in ipairs(list) do
                local target = self:read_target(value)
                if target then
                    target.allow = pass.allow
                    read.targets[#read.targets + 1] = target
                end
            end
        end
    end
    return read
end

-- A "equips" list read from its start: each entry the editor can show, at its real place (`at`).
function Project:read_equip_list(equips)
    local out = {}
    if type(equips) ~= "table" then return out end
    for at, entry in ipairs(equips) do
        local read = self:read_equip(entry)
        if read then
            read.at = at
            out[#out + 1] = read
        end
    end
    return out
end

-- The mod's "equips" read: `equip_file` (each entry's real place `at`), and `equip_items` keeps the list's
-- entries themselves, for Save to rebuild it.
function Project:read_equips(equips)
    self.equip_items = type(equips) == "table" and equips or nil
    self.equip_file = self:read_equip_list(equips)
end

-- The disc's equip pairs, read once: {equip = {monster = true}}, and the list in the table's order.
-- yfm.cards.equips allocates for the limit it is given (the most is DISC_EQUIP_LIST_MAX).
function Project:disc_equip_table()
    if self.equip_disc then return self.equip_disc end
    local at, list = {}, {}
    local source = self.game.equips
    for _, row in ipairs(source and source() or {}) do
        local equip, monster = row[1], row[2]
        if equip and monster then
            at[equip] = at[equip] or {}
            if not at[equip][monster] then
                at[equip][monster] = true
                list[#list + 1] = {equip, monster}
            end
        end
    end
    self.equip_disc, self.equip_disc_list = at, list
    return at
end

-- Whether the disc lets an equip fit a monster, as CardRules_Equip reads it when no mod rule matched
-- (src/game/duel_scene.c): the disc's table is looked up by base ids -- of the equip, or of the effect id when the
-- card is an equip and plays as a disc equip -- and by the monster's base id, and a card the mod changed the kind of
-- is out of it (Cards_KindChanged), the equip's and the monster's alike.
function Project:disc_equips(equip, monster)
    -- as = (the card's type now is Equip and the disc type of its effect card is Equip) ? effect : 0
    local effect, as = self:effect_of(equip), 0
    local plays = self:disc(effect)
    if self:type_of(equip) == self.names.equip_type and plays and plays.type == self.names.equip_type then
        as = effect
    end
    -- fits = (as or not kind_changed(a)) and not kind_changed(b) and disc_table[as or base(a)][base(b)]
    if not (as ~= 0 or not self:kind_changed(equip)) or self:kind_changed(monster) then return false end
    local at = self:disc_equip_table()[as ~= 0 and as or self:base_of(equip)]
    return at ~= nil and at[self:base_of(monster)] == true
end

-- Something changed: what was worked out from the entries is worked out again. The disc's table is the disc's,
-- so it stays; the rest reads the mod's cards and the file's entries with the screen's over them, and what Save
-- would write.
function Project:equip_touched()
    self.equip_cache, self.equip_rows_cache, self.equip_edit_cache, self.equip_cards_cache, self.equip_projected_cache =
        nil, nil, nil, nil, nil
    self.equip_monsters_cache, self.equip_by_base, self.equip_file_by_card = nil, nil, nil
end

-- A rule's rank in its entry: a card is surer than a type, and a type than "replace" (Tables_Equip).
local function rule_rank(rule) return rule.kind == "card" and 2 or rule.kind == "type" and 1 or 0 end

-- What an entry makes of one pair: true, false or nil (nothing of it matched), as equip_rule reads it -- the
-- highest kind wins (a card over a type, a type over "replace"), and the last among equals (a remove after an add
-- of the same kind), whatever the file's order of them. A card rule matches the monster or its base id.
local function entry_answer(entry, monster, monster_type, base_monster)
    local best
    local rules = {}
    if entry.replace then rules[#rules + 1] = {kind = "any", target = 0, allow = false} end
    for _, target in ipairs(entry.targets or {}) do
        rules[#rules + 1] = {kind = target.kind, target = target.value, allow = target.allow}
    end
    for _, rule in ipairs(rules) do
        local fits = rule.kind == "any" or (rule.kind == "type" and rule.target == monster_type) or
                     (rule.kind == "card" and (rule.target == monster or rule.target == base_monster))
        local rank = rule_rank(rule)
        if fits and (not best or rank >= best.rank) then best = {rank = rank, allow = rule.allow} end
    end
    return best and best.allow
end

-- A card's base id: what a rule for a card is read for too (tables.c Tables_Equip, Cards_BaseId). The
-- editor's yfm.cards.disc gives it as "base".
function Project:base_of(card)
    local read = self:disc(card)
    return read and read.base or card
end

-- The type number of a card as the mod makes it, or of a disc card when it says none. A type the mod
-- gives as text is the id of that name -- a disc type's or one the mod declares (type_named, cards.c
-- type_choice) -- and -1 when nothing has that name: no type, not the disc's (cards.c keeps a mod's type
-- over the disc's, and a name nothing knows is no monster type).
function Project:type_of(id)
    local card = self:card(id)
    local type_ = card and card.type
    if math.type(type_) == "integer" then return type_ end
    if type_ ~= nil then return type_named(self.names, type_, self.monster_types) or -1 end
    local disc = self:disc(id)
    return disc and disc.type or -1
end

-- The card it plays as (Cards_EffectId): the mod's "effect" when its entry states one, else the disc's "effect".
function Project:effect_of(card)
    local effect = self.card_effects[card]
    if effect then return effect end
    return self:disc(card) and self:disc(card).effect or self:base_of(card)
end

-- Whether the mod changed the card's kind (Cards_KindChanged): its type is not of the kind its disc base has.
-- A monster is every monster type; the others are their own kind.
local function kind(type, names)
    if type == nil then return nil end
    if math.type(type) ~= "integer" or type < names.first_magic or type > 23 then return "monster" end
    return type
end
function Project:kind_changed(card)
    local base = self:disc(self:base_of(card))
    if not base then return false end -- a card the disc lacks is not one it can have changed
    local now, was = kind(self:type_of(card), self.names), kind(base.type, self.names)
    return now ~= nil and was ~= nil and now ~= was
end

-- The ids a card's rules may be written for: itself, its base, and the card it plays as (Tables_Equip
-- reads a rule for the equip, its base and its effect; effect_of is the mod's "effect").
function Project:equip_ids(equip)
    local out = {equip}
    local function add(id)
        if id and id ~= 0 then
            for _, each in ipairs(out) do if each == id then return end end
            out[#out + 1] = id
        end
    end
    -- base_of and effect_of read the disc, and the disc reads the mod's cards of the equips' graph: no more
    -- than the list needs, each added once.
    local base = self:base_of(equip)
    add(base)
    add(self:effect_of(equip))
    return out
end

-- The disc's pairs seeded in `out` for every equip, as the disc's answer is read: the monsters of the card it
-- plays as -- as when it plays as a disc equip, else of its base -- each for the monsters the disc reads that
-- id for (a monster's base id too, disc_equips), from 1 to count, so that a rule for a card is shown for the
-- equip that reads it.
function Project:equip_seed(out)
    local disc = self:disc_equip_table()
    local by_base = {}
    for monster = 1, self.game.count do
        local base = self:base_of(monster)
        by_base[base] = by_base[base] or {}
        by_base[base][#by_base[base] + 1] = monster
    end
    for equip = 1, self.game.count do
        local effect, as = self:effect_of(equip), 0
        local plays = self:disc(effect)
        if self:type_of(equip) == self.names.equip_type and plays and plays.type == self.names.equip_type then
            as = effect
        end
        local monsters = disc[as ~= 0 and as or self:base_of(equip)]
        if monsters then
            out[equip] = out[equip] or {}
            -- The disc's answer as the game gives it (base ids, a changed kind): the same one the file's answer
            -- and the screen's read (disc_equips).
            for monster in pairs(monsters) do
                out[equip][monster] = self:disc_equips(equip, monster) or false
                for _, each in ipairs(by_base[monster] or {}) do
                    if each ~= monster then out[equip][each] = self:disc_equips(equip, each) or false end
                end
            end
        end
    end
end

-- The table as the mod makes it: {equip = {monster = allow (true, false, or nil: nothing said)}}
-- for every equip of the disc's table or the file's, as Tables_Equip answers. An entry is one
-- order; within it a card beats a type beats "replace", the last of equals (entry_answer); the
-- latest order that matched decides.
function Project:equip_table()
    if self.equip_cache then return self.equip_cache end
    local out, decided = {}, {}
    self:equip_seed(out)
    -- The entries as the game applies them, in order: the list Save would write (equip_projected), read with the
    -- reader opening the mod uses, so the screen shows what Save writes (each order one entry, its card one of
    -- the ids it is read for; read_equips and equip_rule).
    -- A gated entry (a rule under a mod setting: entry_gated) applies only while the setting has its
    -- value (mods.c entry_used), which the editor cannot read: it is no answer of the table, and
    -- when it comes after the shown answer of its equip, the screen notes it (equip_note).
    local entries = {}
    local projected = self:equip_projected()
    -- A change Save refuses (equip_edits) is not the file's: the table is the file's entries, as they are.
    if not projected then projected = self.equip_items or {} end
    for order, entry in ipairs(self:read_equip_list(projected)) do
        entry.order = order
        entries[#entries + 1] = entry
    end
    -- The cards each entry is read for: a rule of entry E is the rule of every equip Q whose own id, base or
    -- effect id is E.card (Tables_Equip reads a rule for the equip, its base and its effect), so a rule for 2 is
    -- 4's when 4's base is 2, and a rule for 4 is not 2's.
    local by_card = {}
    for _, entry in ipairs(entries) do
        by_card[entry.card] = by_card[entry.card] or {}
        by_card[entry.card][#by_card[entry.card] + 1] = entry
    end
    for equip = 1, self.game.count do
        for _, id in ipairs(self:equip_ids(equip)) do
            for _, entry in ipairs(by_card[id] or {}) do
                entry.speaks = entry.speaks or {}
                entry.speaks[equip] = true
            end
        end
    end
    -- The types of the monsters, and the monsters of each type, once.
    local types, by_type = {}, {}
    for monster = 1, self.game.count do
        local type = self:type_of(monster)
        types[monster] = type
        if type ~= nil then
            by_type[type] = by_type[type] or {}
            by_type[type][#by_type[type] + 1] = monster
        end
    end
    -- The gate noted for an equip: the setting of the latest entry speaking for it, when that entry is a
    -- gated one (an ordinary entry after it clears the note, as in the Rituals tab). Each entry's rules are
    -- applied in their file order, a card target looked up directly (the monster and those whose base it is),
    -- a type target through the monsters of that type, and "replace" over all of them -- no table made per
    -- monster and entry, only the answer kept by the latest entry that said it (tables.c equip_rule).
    local note, by_base = {}, self:monsters_by_base()
    local function apply(equip, entry, rule)
        local at = out[equip] or {}
        out[equip] = at
        local seen = decided[equip] or {}
        decided[equip] = seen
        local function say(monster)
            at[monster], seen[monster] = rule.allow, true
        end
        if rule.kind == "any" then
            for monster = 1, self.game.count do say(monster) end
        elseif rule.kind == "type" then
            for _, monster in ipairs(by_type[rule.target] or {}) do say(monster) end
        else
            if rule.target >= 1 and rule.target <= self.game.count then say(rule.target) end
            for _, monster in ipairs(by_base[rule.target] or {}) do
                if monster ~= rule.target then say(monster) end
            end
        end
    end
    for _, entry in ipairs(entries) do
        for equip in pairs(entry.speaks or {}) do
            if entry.gated then
                note[equip] = entry.gated
            else
                note[equip] = nil
                -- Within an entry a card is surer than a type, and a type than "replace", the last of
                -- equals winning (equip_rule): so its rules are applied in that order, each rank over the
                -- ones before it -- not in the file's order.
                if entry.replace then apply(equip, entry, {kind = "any", allow = false}) end
                for _, pass in ipairs({{kind = "type"}, {kind = "card"}}) do
                    for _, target in ipairs(entry.targets) do
                        if target.kind == pass.kind then
                            apply(equip, entry, {kind = target.kind, target = target.value, allow = target.allow})
                        end
                    end
                end
            end
        end
    end
    self.equip_cache, self.equip_decided, self.equip_gated = out, decided, note
    return out
end

-- The monsters by base id: {base = {monster, ...}}, made once per change.
function Project:monsters_by_base()
    if self.equip_by_base then return self.equip_by_base end
    local out = {}
    for monster = 1, self.game.count do
        local base = self:base_of(monster)
        out[base] = out[base] or {}
        out[base][#out[base] + 1] = monster
    end
    self.equip_by_base = out
    return out
end

-- The note of an equip whose answer shown is not always the game's: a gated entry after it (a rule under a
-- mod setting, which applies only while the setting has its value: mods.c entry_used) takes over then. nil
-- when there is none.
function Project:equip_note(equip)
    self:equip_table()
    local setting = self.equip_gated[equip]
    if not setting then return nil end
    return "Another rule takes over while " .. tostring(setting) .. " is set"
end

-- Whether a mod entry decided a pair's answer: what the rows mark "mod" by.
function Project:equip_decided_by_mod(equip, monster)
    self:equip_table()
    local at = self.equip_decided[equip]
    return at ~= nil and at[monster] == true
end

-- The pairs shown: every (equip, monster) the mod's table fits, the disc's and the mod's, in the disc's
-- order then the mod's, each {equip =, monster =, mod = (a mod entry decided it)}. Kept until an entry
-- changes (equip_touched): the screens ask for it on every draw.
function Project:equip_rows()
    if self.equip_rows_cache then return self.equip_rows_cache end
    local table_, rows, seen = self:equip_table(), {}, {}
    local function put(equip, monster, mod)
        local key = equip .. "/" .. monster
        if seen[key] then return end
        seen[key] = true
        rows[#rows + 1] = {equip = equip, monster = monster, mod = mod}
    end
    for _, pair in ipairs(self.equip_disc_list) do
        if table_[pair[1]][pair[2]] ~= false then
            put(pair[1], pair[2], self:equip_decided_by_mod(pair[1], pair[2]))
        end
    end
    local equips = {}
    for equip in pairs(table_) do equips[#equips + 1] = equip end
    table.sort(equips)
    for _, equip in ipairs(equips) do
        local monsters = {}
        for monster in pairs(table_[equip]) do monsters[#monsters + 1] = monster end
        table.sort(monsters)
        for _, monster in ipairs(monsters) do
            if table_[equip][monster] == true then put(equip, monster, self:equip_decided_by_mod(equip, monster)) end
        end
    end
    self.equip_rows_cache = rows
    return rows
end

function Project:equip_name(id) return self:disc(id).name end

-- The equip cards the editor works with: every card whose type in the mod is Equip (Cards_Type, not the
-- disc's), sorted.
function Project:equip_cards()
    if self.equip_cards_cache then return self.equip_cards_cache end
    local out = {}
    for id = 1, self.game.count do
        if self:type_of(id) == self.names.equip_type then out[#out + 1] = id end
    end
    self.equip_cards_cache = out
    return out
end

-- The disc's pairs as a list, in the table's order.
function Project:disc_equip_list()
    self:disc_equip_table()
    return self.equip_disc_list
end

-- The monsters an equip fits now, by number. Kept per equip until an entry changes (equip_touched): the
-- screens ask for it on every draw, and a frame sorts nothing.
function Project:equip_monsters(equip)
    self.equip_monsters_cache = self.equip_monsters_cache or {}
    local kept = self.equip_monsters_cache[equip]
    if kept then return kept end
    local at, monsters = self:equip_table()[equip], {}
    for monster in pairs(at or {}) do
        if at[monster] == true then monsters[#monsters + 1] = monster end
    end
    table.sort(monsters)
    self.equip_monsters_cache[equip] = monsters
    return monsters
end

-- Whether a pair is not as the disc has it.
function Project:equip_changed(equip, monster)
    local at = self:equip_table()[equip]
    local now = at and at[monster]
    return (now == true) ~= self:disc_equips(equip, monster)
end

-- Sets whether an equip fits a monster, or nil for as the disc has it: when the file's entries changed the
-- pair, the screen gets an entry restoring the disc's answer (a later entry wins, tables.c equip_rule).
function Project:set_equip(equip, monster, fits)
    for i = #self.equip_screen, 1, -1 do
        local edit = self.equip_screen[i]
        if edit.card == equip then
            local kept = {}
            for _, target in ipairs(edit.targets) do
                if not (target.kind == "card" and target.value == monster) then kept[#kept + 1] = target end
            end
            edit.targets = kept
            -- An edit with no target left (all its pairs set back) is no edit: it would be read as saying
            -- nothing.
            if #kept == 0 and not edit.replace then table.remove(self.equip_screen, i) end
        end
    end
    -- nil is "as the disc has it", kept as it is: Save resolves it when it writes (equip_entries), against the
    -- disc as it is then -- a card that is no Equip now writes nothing (its change is kept), and the answer
    -- resolved now would be the wrong one once the type is given back.
    -- The change is the screen's, the pair as it was set. The screen reads the projected list (what Save
    -- writes), so it shows at once the answer the change gives -- the wanted one when it can be written, the
    -- real one when it cannot (a change Save refuses, a pair a card it reads as answers otherwise): it never
    -- shows more than the file will have. Nothing is written for a pair already answered as wanted
    -- (equip_edits); Save writes the card's entry after every entry that can speak for it (equip_order).
    self.equip_edit_cache = nil
    self.equip_projected_cache = nil
    local edit = self:equip_edit_for(equip)
    edit.targets[#edit.targets + 1] = {kind = "card", value = monster, allow = fits}
    self:equip_touched()
end

-- The screen's entry for an equip, made when it has none.
function Project:equip_edit_for(equip)
    for _, edit in ipairs(self.equip_screen) do
        if edit.card == equip then return edit end
    end
    local edit = {card = equip, replace = false, targets = {}, order = #self.equip_screen + 1}
    self.equip_screen[#self.equip_screen + 1] = edit
    return edit
end

-- The members of an object as the file has them, duplicates too: push_json keeps every name in the
-- metatable's `__order` (a table made by a script has none, so its pairs are its members).
local function members_of(entry)
    local meta, out, seen = getmetatable(entry), {}, {}
    local order = type(meta) == "table" and meta.__order
    if type(order) == "table" then
        for _, name in ipairs(order) do out[#out + 1], seen[name] = name, true end
        for name in pairs(entry) do
            if not seen[name] then out[#out + 1] = name end
        end
        return out
    end
    for name in pairs(entry) do out[#out + 1] = name end
    table.sort(out, function(a, b) return tostring(a) < tostring(b) end)
    return out
end

-- Whether a list of an entry is one collect_equips writes: a list of whole numbers, each a card of the disc.
local function is_card_list(list, count)
    if type(list) ~= "table" then return false end
    for key, value in pairs(list) do
        if math.type(key) ~= "integer" or key < 1 then return false end
        if math.type(value) ~= "integer" or value < 1 or value > count then return false end
    end
    return true
end

-- Whether an entry of the file is one the editor wrote, exactly: its members, duplicates included, are "card",
-- "add" and "remove" -- what editor_data.c's collect_equips builds -- its card is a whole number the disc has, and
-- each list is a list of card numbers. Anything else (a "bonus", a "setting", a type or a name in a list, a card in
-- quotes, a key written twice) is hand-written, and stays as it is.
function Project:is_editor_equip(entry)
    if not entry.targets or entry.replace then return false end
    local raw, has = entry.raw or {}, {}
    for _, key in ipairs(members_of(raw)) do
        if key ~= "card" and key ~= "add" and key ~= "remove" then return false end
        if has[key] then return false end -- a key written twice: the game reads one, the screen another
        has[key] = true
    end
    return has.card == true and has.add == true and has.remove == true and math.type(raw.card) == "integer" and
        is_card_list(raw.add, self.game.count) and is_card_list(raw.remove, self.game.count)
end

-- Whether the equip, or one of the ids it is read for (its base, its effect: Tables_Equip), is `id`: what a
-- later entry of `id` says is a later entry of the equip's too.
function Project:equip_reads_as(equip, id)
    for _, each in ipairs(self:equip_ids(equip)) do if each == id then return true end end
    return false
end

-- The file's readable entries by card, each list in the file's order (its `at`): the same entries,
-- indexed once per change, so a question reads the card's only, not every entry.
function Project:equip_file_index()
    if self.equip_file_by_card then return self.equip_file_by_card end
    local out = {}
    for _, entry in ipairs(self.equip_file) do
        if entry.targets then
            out[entry.card] = out[entry.card] or {}
            out[entry.card][#out[entry.card] + 1] = entry
        end
    end
    self.equip_file_by_card = out
    return out
end

-- The entries of the ids the equip is read for (equip_ids), in the file's order, as one list: the
-- lists of the index joined by `at`.
function Project:equip_entries_for(equip, index)
    local ids = self:equip_ids(equip)
    if #ids == 1 then return (index or self:equip_file_index())[ids[1]] or {} end
    local wanted, out = {}, {}
    for _, id in ipairs(ids) do
        for _, entry in ipairs((index or self:equip_file_index())[id] or {}) do wanted[entry.at] = entry end
    end
    for _, entry in ipairs(self.equip_file) do
        if wanted[entry.at] then out[#out + 1] = entry end
    end
    return out
end

-- What the file's entries make of one pair, over the disc: true or false, as Tables_Equip answers (the latest
-- entry that says anything deciding, of any id the equip is read for: itself, its base, its effect).
function Project:equip_file_answer(equip, monster)
    local answer, monster_type = self:disc_equips(equip, monster), self:type_of(monster)
    local base_monster = self:base_of(monster)
    for _, entry in ipairs(self:equip_entries_for(equip)) do
        local said = entry_answer(entry, monster, monster_type, base_monster)
        if said ~= nil then answer = said end
    end
    return answer
end

-- Where the editor's own entry of an equip is in the file (its place, 1-based, of every entry), or nil when
-- there is none. An entry is the own one only if is_editor_equip reads it, and no later entry can speak for the
-- equip: not one of the equip, nor of its base or effect id, whatever it is (gated, unreadable, unknown keys) --
-- the game reads the latest entry that says anything, so an old own entry could not speak for the equip any more.
-- A later entry speaks for the equip in either direction: of a card the equip reads as, or of a card that reads
-- as the equip.
function Project:written_equip(equip)
    local at
    for _, entry in ipairs(self.equip_file) do
        if entry.card == equip and self:is_editor_equip(entry) then at = entry.at end
    end
    if not at then return nil end
    -- Every later entry of the file, as the file has it: one the editor cannot show (a gate, an unknown key, a
    -- list it does not read) still speaks for the card the game reads it for.
    local items = self.equip_items or {}
    for i = at + 1, #items do
        local entry = items[i]
        local card = type(entry) == "table" and self:number_of(entry.card)
        -- A later entry of a card that is no disc card (a mod's copy) may speak for the equip too: it
        -- reads as its base or its effect, either of which may be this one (defect 4 of review 3).
        if card then
            if self:equip_reads_as(equip, card) or self:equip_reads_as(card, equip) then return nil end
        elseif type(entry) == "table" and entry.card ~= nil then
            return nil
        end
    end
    return at
end

-- The read entry at a place in the file, or nil.
function Project:equip_at(at)
    for _, read in ipairs(self.equip_file) do
        if read.at == at then return read end
    end
end

-- What an entry read from the file says of one pair, as the game reads it: true, false or nil.
local function read_entry_answer(entry, monster, monster_type, base_monster)
    return entry_answer(entry, monster, monster_type, base_monster)
end

-- What the file says of a pair without the editor's own entry of the card (at `own`): its other entries, then
-- the disc. An entry is skipped by its real place, not by where it stands among the readable ones.
function Project:equip_answer_without(equip, monster, own, entries)
    local answer, monster_type = self:disc_equips(equip, monster), self:type_of(monster)
    local base_monster = self:base_of(monster)
    -- The entries of the equip's ids, indexed by card (a list given instead is read as it is, in its order).
    local list = entries or self:equip_entries_for(equip)
    for at, entry in ipairs(list) do
        local place = entry.at or at
        if place ~= own then
            local said = read_entry_answer(entry, monster, monster_type, base_monster)
            if said ~= nil then answer = said end
        end
    end
    return answer
end

-- The equips the screen touched, in the order Save writes them: an equip after every edited card it reads as
-- (its own ids: itself, its base, the card it plays as -- Tables_Equip reads a rule for all of them), so that its
-- entry is the later one and wins for it. A card that is no Equip any more is left out (its pending change is
-- kept, not written, equip_saved). Ties (a cycle: cards that read as each other) go by id, and the ids are
-- sorted first, so the order is the same every time (no pairs() order).
function Project:equip_order()
    local touched = {}
    for _, edit in ipairs(self.equip_screen) do
        if self:type_of(edit.card) == self.names.equip_type then touched[edit.card] = true end
    end
    local equips = {}
    for equip in pairs(touched) do equips[#equips + 1] = equip end
    table.sort(equips)
    -- after[card] = the most edited cards that must come before it, a chain of them long. Worked out once per
    -- card: the most of a card is 1 + the most of the cards it reads as. In a cycle a card being read is met
    -- again: it says nothing more, its chain is read or being read (no exponential walk).
    local ids_cache, after, reading = {}, {}, {}
    local function ids(card)
        ids_cache[card] = ids_cache[card] or self:equip_ids(card)
        return ids_cache[card]
    end
    local function depth(card)
        if after[card] then return after[card] end
        if reading[card] then return 0 end
        reading[card] = true
        local most = 0
        for _, id in ipairs(ids(card)) do
            if id ~= card and touched[id] then
                local down = depth(id) + 1
                if down > most then most = down end
            end
        end
        reading[card] = nil
        after[card] = most
        return most
    end
    for _, equip in ipairs(equips) do depth(equip) end
    table.sort(equips, function(a, b)
        if after[a] ~= after[b] then return after[a] < after[b] end
        return a < b
    end)
    return equips
end

-- The answer of a list of entries read (read_equip_list) for one pair: the disc's, then the game's rule (the
-- latest entry that says anything deciding), of the ids the equip reads as. `answer` is what came before the
-- list, when the caller read it already (the disc's answer otherwise).
function Project:equip_answer_in(list, equip, monster, answer)
    local type_m, base_m = self:type_of(monster), self:base_of(monster)
    if answer == nil then answer = self:disc_equips(equip, monster) end
    local ids = {}
    for _, id in ipairs(self:equip_ids(equip)) do ids[id] = true end
    for _, entry in ipairs(list) do
        -- The ids first: an entry of another card says nothing, and its rules are not read (entry_answer).
        if ids[entry.card] then
            -- The game reads no entry of a card that is not an Equip (read_equips, "card" is not an equip card).
            if math.type(entry.card) == "integer" and self:type_of(entry.card) == self.names.equip_type then
                local said = entry_answer(entry, monster, type_m, base_m)
                if said ~= nil then answer = said end
            end
        end
    end
    return answer
end

-- The pairs the screen changed of one equip, {[monster] = fits}, a nil rule resolved as Save resolves it (the
-- disc's answer now: the card is an Equip).
function Project:equip_screen_pairs(equip)
    local out = {}
    for _, edit in ipairs(self.equip_screen) do
        if edit.card == equip then
            local resolved = {replace = edit.replace, targets = {}}
            for _, target in ipairs(edit.targets or {}) do
                local allow = target.allow
                if allow == nil then allow = self:disc_equips(equip, target.value) end
                resolved.targets[#resolved.targets + 1] = {kind = target.kind, value = target.value, allow = allow}
            end
            for monster = 1, self.game.count do
                local said = entry_answer(resolved, monster, self:type_of(monster), self:base_of(monster))
                if said ~= nil then out[monster] = said end
            end
        end
    end
    return out
end

-- The entries Save writes for one order of the touched cards (`order`, equip_order): MERGE(old, screen) of each
-- card, its pairs read on the file's entries less the old own entries of every rewritten card, then the entries
-- made before it, then its own so far.
function Project:equip_entries(order)
    local out = {}
    -- The entries Save writes before the one being made, in this order: a card after them is read with them, as
    -- the game reads the list.
    local made = {}
    -- The old own entries of the cards being rewritten: Save leaves every one of them out, so each card's
    -- entry is computed against the list as Save will write it, not with a later card's old entry still in it.
    local rewritten = {}
    for _, equip in ipairs(order) do
        local own = self:written_equip(equip)
        if own then rewritten[own] = true end
    end
    -- The file's entries Save keeps: all but the old own entries of the rewritten cards.
    local replaced_list = {}
    for i, item in ipairs(type(self.equip_items) == "table" and self.equip_items or {}) do
        if not rewritten[i] then replaced_list[#replaced_list + 1] = item end
    end
    local projected = self:read_equip_list(replaced_list)
    for _, equip in ipairs(order) do
        -- A card the mod no longer makes an Equip (a type changed on the Cards tab) has no rule the game
        -- reads: nothing of it is written. Its change is kept for a type given back.
        if self:type_of(equip) == self.names.equip_type then
            local own = self:written_equip(equip)
            local old = own and self:equip_at(own) or nil
            local merged, keys = {}, {}
            if old then
                for _, target in ipairs(old.targets) do
                    local key = target_key(target.kind, target.value)
                    if merged[key] == nil then keys[#keys + 1] = key end
                    merged[key] = target.allow
                end
            end
            for _, edit in ipairs(self.equip_screen) do
                if edit.card == equip then
                    -- The person's rules, in their order: the last of a target is the one kept. A nil rule is
                    -- "as the disc has it", resolved here -- when Save writes -- and not when it was made.
                    for _, target in ipairs(edit.targets or {}) do
                        local key = target_key(target.kind, target.value)
                        if merged[key] == nil then keys[#keys + 1] = key end
                        merged[key] = target.allow
                        if target.allow == nil then merged[key] = self:disc_equips(equip, target.value) end
                    end
                end
            end
            local add, remove = {}, {}
            local extras
            -- The list before this entry, once: the file's entries, then the entries made before it. What it
            -- answers is the same from one question to the next, only this entry's own rules change (its adds
            -- then its removes): read once for a monster, it is now's answer with this entry read after it.
            local before, starting = {}, {}
            for _, entry in ipairs(projected) do before[#before + 1] = entry end
            for _, entry in ipairs(made) do before[#before + 1] = entry end
            local function now(value)
                if starting[value] == nil then starting[value] = self:equip_answer_in(before, equip, value) end
                local read = {card = equip, targets = {}}
                for _, v in ipairs(add) do read.targets[#read.targets + 1] = {kind = "card", value = v, allow = true} end
                for _, v in ipairs(remove) do read.targets[#read.targets + 1] = {kind = "card", value = v, allow = false} end
                return self:equip_answer_in({read}, equip, value, starting[value])
            end
            -- The adds first, then the removes: the game reads an entry's adds before its removes, and a
            -- remove of the same rank wins (read_equips, equip_rule), so a remove is decided against the
            -- adds -- a copy wanted out, its base wanted in, is removed after the add of its base.
            for _, key in ipairs(keys) do
                if merged[key] == true then
                    local value = tonumber(key:sub(2))
                    if now(value) ~= true then add[#add + 1] = value end
                end
            end
            for _, key in ipairs(keys) do
                if merged[key] ~= true then
                    local value = tonumber(key:sub(2))
                    if now(value) ~= false then remove[#remove + 1] = value end
                end
            end
            -- A pair this entry cannot hold any more (a remove it reads after an add of the same rank, or a
            -- rule of a card it reads as written after it) is a change Save cannot write: refused, and the
            -- pair is left out of the entry (the file's answer for it stays).
            local refuses
            for _, key in ipairs(keys) do
                local value = tonumber(key:sub(2))
                if merged[key] ~= now(value) then
                    refuses = refuses or {}
                    refuses[#refuses + 1] = value
                end
            end
            if refuses then
                local kept_add, kept_remove = {}, {}
                for _, value in ipairs(add) do
                    local bad = false
                    for _, refused in ipairs(refuses) do
                        if refused == value then bad = true end
                    end
                    if not bad then kept_add[#kept_add + 1] = value end
                end
                for _, value in ipairs(remove) do
                    local bad = false
                    for _, refused in ipairs(refuses) do
                        if refused == value then bad = true end
                    end
                    if not bad then kept_remove[#kept_remove + 1] = value end
                end
                add, remove = kept_add, kept_remove
                -- The refused pairs in an entry of their own, after this one: an entry says one answer a pair,
                -- and a remove of a card is a rule for the monsters whose base it is too -- but another entry
                -- after it says the refused pair last, so the pair the person wanted is the one the game
                -- reads. (A pair refused with no rule of its own would change nothing, so only those wanted.)
                extras = {}
                local extra_add, extra_remove = {}, {}
                for _, value in ipairs(refuses) do
                    if merged[target_key("card", value)] == true then extra_add[#extra_add + 1] = value
                    else extra_remove[#extra_remove + 1] = value end
                end
                if #extra_add + #extra_remove > 0 then
                    table.sort(extra_add)
                    table.sort(extra_remove)
                    extras[1] = {card = equip, add = extra_add, remove = extra_remove}
                end
            end
            table.sort(add)
            table.sort(remove)
            -- Nothing left and no own entry to take away: no entry.
            if #add > 0 or #remove > 0 or own then
                out[#out + 1] = {card = equip, add = add, remove = remove, own_at = own or 0}
            end
            -- The entry as the game reads it, for the cards after it (now).
            if #add > 0 or #remove > 0 then
                local read = {card = equip, targets = {}}
                for _, v in ipairs(add) do read.targets[#read.targets + 1] = {kind = "card", value = v, allow = true} end
                for _, v in ipairs(remove) do read.targets[#read.targets + 1] = {kind = "card", value = v, allow = false} end
                made[#made + 1] = read
            end
            -- The refused pairs' entry after this one, as the game reads it too.
            for _, extra in ipairs(extras or {}) do
                out[#out + 1] = extra
                local read = {card = equip, targets = {}}
                for _, v in ipairs(extra.add) do read.targets[#read.targets + 1] = {kind = "card", value = v, allow = true} end
                for _, v in ipairs(extra.remove) do read.targets[#read.targets + 1] = {kind = "card", value = v, allow = false} end
                made[#made + 1] = read
            end
        end
    end
    return out
end

-- The entries Save writes, of the order Save writes the touched cards in (equip_order). A rule has `own_at`:
-- the real place of the own entry it replaces (0 for none), which the writer leaves out. A rule with nothing
-- left writes no entry.
function Project:equip_edits()
    if self.equip_edit_cache then return self.equip_edit_cache end
    local out = self:equip_entries(self:equip_order())
    self.equip_edit_cache = out
    return out
end

-- The file's "equips" as Save would write it, and Save reads it: the file's items without the own entries the
-- pending changes replace (own_at), plus the entries Save would write, in the writer's order (mod_project.c
-- add_equips: the file's entries in place, then the edits). What the Equips screen shows is read from this list
-- with the same reader opening the mod uses, so the screen shows what Save writes.
-- A pending change Save cannot write yet (its card is no Equip now) is not the file's: it stays the screen's,
-- out of this list, so that Save keeps it (equip_saved).
function Project:equip_projected()
    if self.equip_projected_cache then return self.equip_projected_cache end
    local edits, why = self:equip_edits()
    if not edits then return nil, why end
    self.equip_projected_cache = self:equip_list_with(edits)
    return self.equip_projected_cache
end

-- The file's entries as Save would write them with `edits`: the own entries they replace (own_at) left out,
-- `skip_at` too, then the edits with something to write, in their order.
function Project:equip_list_with(edits, skip_at)
    local replaced, out = {}, {}
    for _, entry in ipairs(edits) do
        if entry.own_at and entry.own_at > 0 then replaced[entry.own_at] = true end
    end
    for i, item in ipairs(type(self.equip_items) == "table" and self.equip_items or {}) do
        if not replaced[i] and i ~= skip_at then out[#out + 1] = item end
    end
    for _, entry in ipairs(edits) do
        if #(entry.add or {}) + #(entry.remove or {}) > 0 then
            out[#out + 1] = {card = entry.card, add = entry.add or {}, remove = entry.remove or {}}
        end
    end
    return out
end

-- The entries Save wrote are the file's now: the file it wrote is the projected list (equip_projected), read
-- again with read_equips, and the screen cleared, so that the project equals one opened on the saved mod.
-- A change Save could not write (a card that is no Equip now) is still the screen's: it stays, and only it.
function Project:equip_saved()
    local projected = self:equip_projected()
    local pending = {}
    for _, edit in ipairs(self.equip_screen) do
        if self:type_of(edit.card) ~= self.names.equip_type then pending[#pending + 1] = edit end
    end
    self.equip_screen = pending
    self:read_equips(projected or {})
    self.equip_written = {}
    for _, entry in ipairs(self.equip_file) do self.equip_written[#self.equip_written + 1] = entry end
    self:equip_touched()
end

-- The cards a pool's file names that the disc does not have (a mod's cards, which the game may know by name:
-- tables.c read_pool, Cards_Named): what the screen cannot show, and Save keeps as the file had them.
function Project:kept_cards(opponent, pool)
    local kept, edit = {}, self:edits(opponent)[pool]
    for card, weight in pairs(edit or {}) do
        if type(card) == "string" and card ~= "replace" and card ~= "shown" and card ~= "replace_shown" then
            kept[card] = weight
        end
    end
    return kept
end
-- What Save writes of a pool: the shortest edit of the disc's pool to what the game deals, or nil when they are
-- the same.
function Project:drop_edit(opponent, pool)
    return self.pools.edit_for(self:disc_pool_capped(opponent, pool), self:shown_pool(opponent, pool), pool == "deck")
end

-- What the game deals from a pool once `edit` is applied after what comes before it: the disc's pool, scaled to
-- 2048 by `replace_shown`, then the edit as the game applies it (tables.c apply).
function Project:after_shown(opponent, pool, edit, replace_shown)
    local before = self:disc_pool_capped(opponent, pool)
    if replace_shown then before = self.pools.scaled(before) or before end
    local listed = {}
    for card, weight in pairs(edit or {}) do
        if math.type(card) == "integer" then listed[card] = capped(weight) end
    end
    return self.pools.apply(before, listed, edit and edit.replace == true, pool == "deck")
end

-- A shown pool written so that the game's scaling to 2048 gives it back: the weights times what they need, the
-- largest ones first when a share is not exact. `pool` itself when the game would not scale it. Every weight is
-- kept in the game's 16 bits (tables.c read_pool, 0xFFFF): a padded one past that would be read smaller, and the
-- pool would not deal what was shown.
function Project:padded(pool)
    local total = 0
    for _, weight in pairs(pool) do total = total + weight end
    if total == 0 or total >= 2048 then return pool end
    local factor, out = 2048 // total, {}
    for card, weight in pairs(pool) do out[card] = capped(weight * factor) end
    -- What is left over goes to the largest weights (the game's shares round down, then by remainder).
    local left = 2048 - total * factor
    for _, card in ipairs(self:cards_of(pool)) do
        if left == 0 then break end
        out[card] = out[card] + 1
        left = left - 1
    end
    return out
end

-- What the file is to have of a pool: an edit that, applied after what the file has before it, deals exactly what
-- the screen shows; with the cards the disc lacks as the file had them. nil when there is nothing of it.
function Project:written_edit(opponent, pool)
    local kept, shown = self:kept_cards(opponent, pool), self:pool(opponent, pool)
    local _, replace_shown = self:shown_pool(opponent, pool)
    -- The file's entries before this pool's last one stay in the file (Save keeps them), so a pool they left
    -- scaled is scaled before what is written now.
    local saved = self.drop_written[key_of(opponent, pool)]
    if saved and saved.replace == true then replace_shown = true end
    local edit = self:drop_edit(opponent, pool) or (next(kept) and {} or nil)
    -- After an entry before this one applied to the pool, the game deals from what that left, not from the disc:
    -- the shortest edit, made against the disc, would not give the shown weights back. So the shown pool is then
    -- written whole, scaled up first so that the game's scaling to 2048 gives it back (a deck too: a deck edit is
    -- a pool edit like the drops', refused whole when it leaves under 14 cards, which the warning says).
    if edit and replace_shown then
        edit = {replace = true}
        for card, weight in pairs(self:padded(shown)) do edit[card] = capped(weight) end
    end
    if not edit then return nil end
    for card, weight in pairs(kept) do edit[card] = weight end
    return edit
end

-- This pool's edit, rewritten to say what the pool now is: {} takes away what the file had of it.
function Project:settle(opponent, pool)
    local key, had = key_of(opponent, pool), self.drop_written[key]
    if self:pool_read_only(opponent, pool) then
        self.drop_pools[key] = nil -- a fixed deck the game uses is kept as written
        return
    end
    local edit = self:written_edit(opponent, pool)
    if not edit or (had and self.pools.same(edit, had)) then
        self.drop_pools[key] = nil
        return
    end
    self.drop_pools[key] = edit
end

function Project:set_weight(opponent, pool, card, weight)
    if self:pool_read_only(opponent, pool) then return end
    local edit = {}
    for kept, kept_weight in pairs(self:kept_cards(opponent, pool)) do edit[kept] = kept_weight end
    for each, each_weight in pairs(self:edits(opponent)[pool] or {}) do
        if math.type(each) == "integer" then edit[each] = each_weight end
    end
    edit[card] = weight -- the screen's weight over the pool now
    -- A pool the file's entries left scaled (an entry before them replaced) stays so for the next edit: the
    -- edit written for it is judged against that.
    self:edits(opponent)[pool] = edit
    self:settle(opponent, pool)
end

function Project:take_out(opponent, pool, card)
    self:set_weight(opponent, pool, card, 0)
end

-- The pool back as the disc has it.
function Project:reset_pool(opponent, pool)
    -- The cards the disc lacks are not the screen's to take away: they stay as the file has them.
    local edit, kept = {}, self:kept_cards(opponent, pool)
    for card, weight in pairs(kept) do edit[card] = weight end
    local previous = self:edits(opponent)[pool]
    if next(edit) == nil and previous and previous.replace_shown then
        edit.replace_shown = true -- the file's entries before it stay, and they scale first
    end
    self:edits(opponent)[pool] = next(edit) and edit or nil
    self:settle(opponent, pool)
end

local function pool_spelling(name)
    for pool, spellings in pairs(POOL_SPELLINGS) do
        for _, spelling in ipairs(spellings) do
            if letters(spelling) == letters(name) then return pool end
        end
    end
end

-- The pools of a pool body, as the game reads one: {card = weight, replace =}. nil when it is not a pool the
-- editor can show (not an object). A card the disc lacks is kept under its name (the game may know it:
-- tables.c read_pool, Cards_Named), a weight the game cannot use is left out.
function Project:read_pool(opponent, pool, body)
    if type(body) ~= "table" then return nil end
    local edit = {}
    if body.replace == true then edit.replace = true end
    for card, weight in pairs(body) do
        if card ~= "replace" and math.type(weight) == "integer" and weight >= 0 then
            local kept = capped(weight) -- the game's weights are 16 bits (tables.c read_pool, 0xFFFF)
            if math.type(card) == "integer" then edit[card] = kept -- a card by its number
            else
                local id = self:number_of(card)
                if id then edit[id] = kept
                elseif is_text(card) then edit[card] = kept end
            end
        end
    end
    return edit
end

-- The manifest's "drops", as far as the editor reads it: what it cannot read stays in the file and is not shown.
-- The game's loader applies every entry in turn, the "all" one to every opponent and the others in the file's
-- order, so the screen folds them the same way (tools/pc/fm_editor/manifest.py read_pools): what it shows is what
-- the game will use. Only the pools it read are rewritten by Save; the rest of the file stays as it is.
-- "decks" is read after: a deck is one pool of the duelist, {card = weight}, or a fixed deck, {fixed = true,
-- card = copies}, which is the whole 40 cards and is kept as written (read-only here). A "decks" that names a
-- file is not read either, as in the FM Editor: its table stays a name.
function Project:read_drops(drops)
    if type(drops) ~= "table" then return end
    -- In the file's order, as the game reads it: Json keeps the members' order (json.c parse_container), and yfm
    -- gives it to Lua in the table's metatable (names_in_order).
    for _, name in ipairs(self:names_in_order(drops)) do
        local pools = drops[name]
        local opponents = self:opponents_of(name)
        if type(pools) == "table" then
            -- The pools in the file's order too: two spellings of one pool ("pow" and "S/A-POW") apply one
            -- after the other, as the game applies them.
            for _, pool_name in ipairs(self:names_in_order(pools)) do
                local body = pools[pool_name]
                local pool = pool_spelling(pool_name)
                for _, opponent in ipairs(opponents) do
                    local edit = pool and self:read_pool(opponent, pool, body)
                    if edit then self:apply_drop(opponent, pool, edit) end
                end
            end
        end
    end
end

-- A table's names in the order the game reads them: the file's, first to last (Json_At walks the members as the
-- file has them). Lua's table does not keep that order, so yfm.project.read gives it in the table's metatable
-- (`__order`, editor_data.c push_json). A table made by a script has none: its names are sorted, "all" first as
-- the FM Editor writes it.
function Project:names_in_order(table_)
    local names, ordered = {}, true
    for name in pairs(table_) do names[#names + 1] = name end
    table.sort(names)
    for i, name in ipairs(names) do if name ~= i then ordered = false end end
    if ordered then return names end -- 1, 2, 3...: an array, in its order
    local meta = getmetatable(table_)
    local file = type(meta) == "table" and meta.__order
    if type(file) == "table" then
        -- The file's order for the names it has; one added since goes after them, sorted.
        local out, had = {}, {}
        for _, name in ipairs(file) do
            if table_[name] ~= nil and not had[name] then
                out[#out + 1] = name
                had[name] = true
            end
        end
        for _, name in ipairs(names) do if not had[name] then out[#out + 1] = name end end
        return out
    end
    table.sort(names, function(a, b)
        local all_a, all_b = letters(a) == "all", letters(b) == "all"
        if all_a ~= all_b then return all_a end
        return a < b
    end)
    return names
end

-- Whether a "fixed" member is one the game reads: true, false or a number (tables.c read_deck_entry). One it is
-- not (a null, a text) drops the whole entry, its cards too, so the editor applies nothing of it either.
function Project:fixed_read(entry)
    local fixed = entry.fixed
    if is_null(entry, "fixed") then return false end
    return fixed == nil or type(fixed) == "boolean" or math.type(fixed) == "integer"
end

-- The manifest's "decks": each opponent's deck, as the loader reads it, in the file's order.
function Project:read_decks(decks)
    if type(decks) ~= "table" then return end
    for _, name in ipairs(self:names_in_order(decks)) do
        local entry = decks[name]
        local opponents = self:opponents_of(name)
        if type(entry) == "table" then
            -- A "fixed" member, true or not, is a fixed deck entry (tables.c read_deck_entry), read by
            -- read_fixed_deck or, when the game does not use it, as the weighted pool the game deals from instead.
            -- One the game does not read at all is no entry: its cards are not applied.
            local fixed = self:is_fixed_deck(entry)
            for _, opponent in ipairs(opponents) do
                if not self:fixed_read(entry) then
                    -- The game drops the whole entry (tables.c read_deck_entry returns): nothing of it is
                    -- applied, and nothing read before it is taken away (Tables_FixedDeck keeps the latest
                    -- fixed deck it read). The screen says why, of the entry: only when it is the entry
                    -- the opponent's fixed deck is (a later one, read, is the one the game has).
                    if self.fixed[opponent] == nil then self.fixed_entry[opponent] = entry end
                elseif fixed then
                    -- The whole deck, by copies: not a pool the screen weighs. Kept as written (the screen shows it,
                    -- read-only, when the game uses it, and says why not when it does not).
                    self.fixed[opponent] = true
                    self.fixed_entry[opponent] = entry
                    if self:fixed_why_of(entry) == nil then
                        self.fixed_used_entry[opponent] = entry
                        self.fixed_cards[opponent] = self:fixed_deck(entry)
                        -- read_deck_entry reads the fixed deck instead of its pool: nothing of the entry is weights.
                    elseif entry.fixed == true or (math.type(entry.fixed) == "integer" and entry.fixed ~= 0) then
                        -- read_fixed_deck left it out (not 40 cards): the whole entry has no effect, and the fixed
                        -- deck read before it stays the game's (Tables_FixedDeck keeps the latest).
                    else
                        -- "fixed": false (or 0): read_deck_entry reads the entry as a weighted pool.
                        local edit = self:read_pool(opponent, "deck", entry)
                        if edit then self:apply_drop(opponent, "deck", edit) end
                    end
                else
                    local edit = self:read_pool(opponent, "deck", entry)
                    if edit then self:apply_drop(opponent, "deck", edit) end
                end
            end
        end
    end
end

-- A fixed deck's cards and their copies, as the game reads it (tables.c read_fixed_deck): {card: copies}. A card
-- the disc lacks or a count the game cannot use is left out; a count of 0 is no card of the deck (the screen
-- shows only the cards with copies), while the game adds it to the 40 it checks.
function Project:fixed_deck(entry)
    local out = {}
    for card, copies in pairs(entry) do
        if card ~= "fixed" and card ~= "replace" and math.type(copies) == "integer" and copies >= 1 and copies <= 40 then
            local id = math.type(card) == "integer" and card or self:number_of(card)
            if id and id >= 1 and id <= self.game.count then out[id] = copies end
        end
    end
    return out
end

-- The opponents a table's entry is for: "all" is every one of them, a name is its opponent, and another is none.
function Project:opponents_of(name)
    local out = {}
    if letters(name) == "all" then
        for id = 1, self:opponents() do out[#out + 1] = id end
    elseif self:opponent_of(name) then
        out[1] = self:opponent_of(name)
    end
    return out
end

-- One pool's entry applied over what the file had before it, as the loader applies it.
function Project:apply_drop(opponent, pool, edit)
    local before, previous = self:pool(opponent, pool), self:edits(opponent)[pool]
    local listed = {}
    for card, weight in pairs(edit) do
        if math.type(card) == "integer" then listed[card] = weight end
    end
    local key = key_of(opponent, pool)
    self.file_edits[key] = self.file_edits[key] or {}
    self.file_edits[key][#self.file_edits[key] + 1] = edit
    local after = self.pools.apply(before, listed, edit.replace, pool == "deck")
    if not after then return end -- the port refuses it and keeps the pool as it was
    -- What the loader made of the pool so far, and the cards it could not name, kept for the file. The pool's
    -- own cards are not the edit's: a later entry lists over them as it lists over the disc's.
    local now = {shown = after}
    if edit.replace == true or (previous and previous.replace_shown) then now.replace_shown = true end
    for card, weight in pairs(edit) do
        local id = type(card) == "string" and card ~= "replace" and self:number_of(card)
        if not id and type(card) == "string" and card ~= "replace" then now[card] = weight end
    end
    if previous then
        for card, weight in pairs(previous) do
            if type(card) == "string" and card ~= "replace" and card ~= "shown" and card ~= "replace_shown" and
                now[card] == nil then
                now[card] = weight
            end
        end
    end
    self:edits(opponent)[pool] = now
    if self.drop_written[key] == nil then
        -- What the file made of this pool, from the disc: what Save writes back only if the screen changed it.
        self.drop_written[key] = self:written_edit(opponent, pool)
    end
end

-- Writes the cards, drops and fusions changed since the mod was opened or saved: true, or nil
-- and why.
function Project:save(write)
    local cards, drops = {}, {}
    for id in pairs(self.touched) do cards[id] = self:fields(id) end
    for key, edit in pairs(self.drop_pools) do
        local opponent, pool = key:match("^(%d+)/(%a+)$")
        opponent = tonumber(opponent)
        drops[opponent] = drops[opponent] or {}
        drops[opponent][pool] = edit
    end
    local fusions = self:fusion_edits()
    local equips, why_equips = self:equip_edits()
    if not equips then return nil, why_equips end
    local ok, why = write(self.folder, self.is_new and self.name or nil, cards, drops, fusions, equips)
    if not ok then return nil, why end
    self.touched, self.written, self.is_new, self.drop_pools = {}, {}, false, {}
    for key in pairs(self.drop_written) do
        local opponent, pool = key:match("^(%d+)/(%a+)$")
        self.drop_written[key] = self:written_edit(tonumber(opponent), pool)
    end
    self:fusion_saved(fusions)
    self:equip_saved()
    return true
end

return Project
