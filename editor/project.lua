-- One mod being edited: the disc's cards with the mod's changes over them, and what Save writes.
-- It knows nothing of the screen; tests/pc/editor_project_test.lua runs it without the game.
local Project = {}
Project.__index = Project

-- The fields that are plain numbers, here and in mod.json.
local NUMBERS = {"attack", "defense", "level"}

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

-- `game` is yfm.cards, `names` names.lua. `folder` is where the mod is or will be, `manifest` its mod.json as
-- yfm.project.read gives it, or nil for a new one.
function Project.new(game, names, folder, name, manifest)
    local self = setmetatable({game = game, names = names, folder = folder, name = name, touched = {}, written = {}, entries = {},
                               changed = {}, disc_cards = {}, by_name = nil, is_new = manifest == nil}, Project)
    if manifest then
        self.name = is_text(manifest.name) and manifest.name or name
        for _, entry in ipairs(type(manifest.cards) == "table" and manifest.cards or {}) do
            local id = type(entry) == "table" and entry.replace ~= nil and self:number_of(entry.replace)
            if id then self:read_entry(id, entry) end
        end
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
function Project:unsaved() return next(self.touched) ~= nil end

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

-- Writes the cards changed since the mod was opened or saved: true, or nil and why.
function Project:save(write)
    local cards = {}
    for id in pairs(self.touched) do cards[id] = self:fields(id) end
    local ok, why = write(self.folder, self.is_new and self.name or nil, cards)
    if not ok then return nil, why end
    self.touched, self.written, self.is_new = {}, {}, false
    return true
end

return Project
