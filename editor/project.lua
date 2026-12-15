-- One mod being edited: the disc's cards with the mod's changes over them, the opponents' drops, and what Save
-- writes. It knows nothing of the screen; tests/pc/editor_project_test.lua runs it without the game.
local Project = {}
Project.__index = Project

-- The fields that are plain numbers, here and in mod.json.
local NUMBERS = {"attack", "defense", "level"}

-- The opponents' pools, in the drops screen's order.
Project.DROP_POOLS = {"pow", "bcd", "tec"}
local DROP_POOLS = Project.DROP_POOLS

-- The names a pool may be written as (the game's own short and long ones).
local POOL_SPELLINGS = {
    pow = {"pow", "sa-pow", "s/a-pow"},
    bcd = {"bcd", "b-c-d", "b/c/d"},
    tec = {"tec", "sa-tec", "s/a-tec"},
}

-- A name the game would show: text that is not UTF-8 it leaves out.
local function is_text(value) return type(value) == "string" and value ~= "" and utf8.len(value) ~= nil end

-- "Blue-Eyes" is "blueeyes": names are compared as the game compares them, by their letters and digits.
local function letters(text)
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

-- `game` is yfm.cards, `names` names.lua, `pools` the pools the editor works with (main.lua joins yfm.pools and
-- pools.lua: names, count, disc, apply, edit_for, same). `folder` is where the mod is or will be, `manifest` its
-- mod.json as yfm.project.read gives it, or nil for a new one.
function Project.new(game, names, folder, name, manifest, pools)
    local self = setmetatable({game = game, names = names, folder = folder, name = name, touched = {}, written = {}, entries = {},
                               changed = {}, disc_cards = {}, by_name = nil, is_new = manifest == nil,
                               pools = pools, disc_pools = {}, drop_pools = {}, drop_written = {}}, Project)
    if manifest then
        self.name = is_text(manifest.name) and manifest.name or name
        for _, entry in ipairs(type(manifest.cards) == "table" and manifest.cards or {}) do
            local id = type(entry) == "table" and entry.replace ~= nil and self:number_of(entry.replace)
            if id then self:read_entry(id, entry) end
        end
        self:read_drops(manifest.drops)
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

-- The disc card a "replace" names: its number, or its name.
function Project:number_of(value)
    local id = math.tointeger(tonumber(value))
    if id then return id >= 1 and id <= self.game.count and id or nil end
    if type(value) ~= "string" then return nil end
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

-- Runs `change` on a card: what is then unsaved is told from what the mod's file holds.
function Project:touch(id, change)
    self.written[id] = self.written[id] or self:fields(id)
    change()
    self.changed[id] = self.entries[id] and self:differs(self.entries[id], self:disc(id)) or nil
    self.touched[id] = not same(self:fields(id), self.written[id]) or nil
end

function Project:set(id, key, value)
    if self:card(id)[key] == value then return end
    self:touch(id, function() self:edit(id)[key] = value end)
end

-- The card back as the disc has it.
function Project:reset(id)
    self:touch(id, function() self.entries[id] = nil end)
end

function Project:is_changed(id) return self.changed[id] == true end
function Project:unsaved() return next(self.touched) ~= nil or next(self.drop_pools) ~= nil end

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

-- The mod's edits of an opponent's pools, {pool = {[card] = weight, replace = }}, as the file or the screen has them.
function Project:edits(opponent)
    self.drop_entries = self.drop_entries or {}
    self.drop_entries[opponent] = self.drop_entries[opponent] or {}
    return self.drop_entries[opponent]
end

-- What the file and the screen together say of one pool.
function Project:pool_edits(opponent, pool)
    return self:edits(opponent)[pool] or {replace = nil}
end

-- The pool as the mod makes it: Pools.apply over the disc's, or the disc's when the edit leaves nothing.
function Project:pool(opponent, pool)
    local disc, edit = self:disc_pool(opponent, pool), self:edits(opponent)[pool]
    if not edit then return disc end
    if edit.pool then return edit.pool end -- what the file's entries made of it, as the loader applies them
    local listed = {}
    for card, weight in pairs(edit) do
        if card ~= "replace" and card ~= "pool" then listed[card] = weight end
    end
    return self.pools.apply(disc, listed, edit.replace, pool == "deck") or disc
end

-- Whether a pool is not the disc's.
function Project:pool_changed(opponent, pool)
    return not self.pools.same(self:pool(opponent, pool), self:disc_pool(opponent, pool))
end

function Project:opponent_changed(opponent)
    for _, pool in ipairs(DROP_POOLS) do
        if self:pool_changed(opponent, pool) then return true end
    end
    return false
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


-- What Save writes of a pool: the shortest edit, or nil when it is the disc's.
function Project:drop_edit(opponent, pool)
    return self.pools.edit_for(self:disc_pool(opponent, pool), self:pool(opponent, pool), pool == "deck")
end

-- This pool's edit, rewritten to say what the pool now is: {} takes away what the file had of it.
function Project:settle(opponent, pool)
    local key, had = key_of(opponent, pool), self.drop_written[key]
    local edit = self:drop_edit(opponent, pool) or (had and {} or nil)
    if not edit or (had and self.pools.same(edit, had)) then
        self.drop_pools[key] = nil
        return
    end
    self.drop_pools[key] = edit
end

function Project:set_weight(opponent, pool, card, weight)
    local edit = self:edits(opponent)[pool]
    if not edit then
        edit = {}
        self:edits(opponent)[pool] = edit
    end
    edit.pool = nil -- the screen's weight over the pool now
    edit[card] = weight
    self:settle(opponent, pool)
end

function Project:take_out(opponent, pool, card)
    self:set_weight(opponent, pool, card, 0)
end

-- The pool back as the disc has it.
function Project:reset_pool(opponent, pool)
    self:edits(opponent)[pool] = nil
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
-- editor can show (not an object), and a card it cannot name is left out.
function Project:read_pool(opponent, pool, body)
    if type(body) ~= "table" then return nil end
    local edit = {replace = body.replace == true or nil}
    for card, weight in pairs(body) do
        local id = card ~= "replace" and self:number_of(card)
        if id and math.type(weight) == "integer" and weight >= 0 then edit[id] = weight end
    end
    return edit
end

-- The manifest's "drops", as far as the editor reads it: what it cannot read stays in the file and is not shown.
-- The game's loader applies every entry in turn, the "all" one to every opponent and the others in the file's
-- order, so the screen folds them the same way (tools/pc/fm_editor/manifest.py read_pools): what it shows is what
-- the game will use. Only the pools it read are rewritten by Save; the rest of the file stays as it is.
function Project:read_drops(drops)
    if type(drops) ~= "table" then return end
    local names = {}
    for name in pairs(drops) do names[#names + 1] = name end
    -- "all" first, then the others by name: an order of its own, as the file's order is not kept in the table.
    table.sort(names, function(a, b)
        local all_a, all_b = letters(a) == "all", letters(b) == "all"
        if all_a ~= all_b then return all_a end
        return a < b
    end)
    for _, name in ipairs(names) do
        local pools = drops[name]
        local all = letters(name) == "all"
        local opponents = {}
        if all then
            for id = 1, self:opponents() do opponents[#opponents + 1] = id end
        elseif self:opponent_of(name) then
            opponents[1] = self:opponent_of(name)
        end
        if type(pools) == "table" then
            for pool_name, body in pairs(pools) do
                local pool = pool_spelling(pool_name)
                for _, opponent in ipairs(opponents) do
                    local edit = pool and self:read_pool(opponent, pool, body)
                    if edit then self:apply_drop(opponent, pool, edit) end
                end
            end
        end
    end
end

-- One pool's entry applied over what the file had before it, as the loader applies it.
function Project:apply_drop(opponent, pool, edit)
    local before = self:pool(opponent, pool)
    local listed = {}
    for card, weight in pairs(edit) do
        if card ~= "replace" then listed[card] = weight end
    end
    local after = self.pools.apply(before, listed, edit.replace, pool == "deck")
    if not after then return end -- the port refuses it and keeps the pool as it was
    self:edits(opponent)[pool] = {pool = after}
    local key = key_of(opponent, pool)
    if self.drop_written[key] == nil then
        -- What the file made of this pool, from the disc: what Save writes back only if the screen changed it.
        self.drop_written[key] = self:drop_edit(opponent, pool)
    end
end

-- Writes the cards and drops changed since the mod was opened or saved: true, or nil and why.
function Project:save(write)
    local cards, drops = {}, {}
    for id in pairs(self.touched) do cards[id] = self:fields(id) end
    for key, edit in pairs(self.drop_pools) do
        local opponent, pool = key:match("^(%d+)/(%a+)$")
        opponent = tonumber(opponent)
        drops[opponent] = drops[opponent] or {}
        drops[opponent][pool] = edit
    end
    local ok, why = write(self.folder, self.is_new and self.name or nil, cards, drops)
    if not ok then return nil, why end
    self.touched, self.written, self.is_new, self.drop_pools = {}, {}, false, {}
    for key in pairs(self.drop_written) do
        local opponent, pool = key:match("^(%d+)/(%a+)$")
        self.drop_written[key] = self:drop_edit(tonumber(opponent), pool)
    end
    return true
end

return Project
