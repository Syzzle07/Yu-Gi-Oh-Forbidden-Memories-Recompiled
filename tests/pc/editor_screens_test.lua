-- Drives the in-game editor's screens as a player does, without the game.
-- The folder of the editor's Lua files comes as `...`:
--     luatest tests/pc/editor_screens_test.lua editor/
local folder = ...
local press

local texts = {}        -- what the last draw wrote: {x = , middle = , text = }
local fills = {}        -- what it filled: {x = , y = , w = , h = , color = }
local closed = false
local saved = {}        -- every yfm.project.save call: {folder = , name = , cards = , drops = }
local played = {}       -- every yfm.project.play call's folder
local save_fails = false
local mods = {}         -- what yfm.project.list gives
local manifests = {}    -- what yfm.project.read gives, by folder
local on_screen = nil   -- the card the game shows, yfm.cards.on_screen

local ui = {unit = 1, touch = 0}
function ui.text_width(text) return 8 * (utf8.len(text) or 0) end
function ui.fill(x, y, w, h, color) fills[#fills + 1] = {x = x, y = y, w = w, h = h, color = color} end
function ui.clip() end
function ui.text(x, middle, text) texts[#texts + 1] = {x = x, middle = middle, text = text} end
function ui.close() closed = true end
function ui.include(name) return dofile(folder .. name) end

local cards = {count = 30, on_screen = nil}
local card_types = {}   -- the type of some cards, the disc's otherwise: card 4 is an equip
function cards.disc(id)
    return {id = id, name = id == 7 and "Kuriboh" or "Card " .. id, attack = 1000, defense = 500,
            level = 4, type = card_types[id] or 3, attribute = 1, star1 = 1, star2 = 2}
end
card_types[4] = dofile(folder .. "names.lua").equip_type

-- Two opponents, their pools small, so an edit of one can be worked out exactly. Simon Muran's deck has the
-- 16 cards the game deals one from; Teana's 10, under its 14, which the screen warns of.
local retail_deck = {}
for card = 1, 16 do retail_deck[card] = 128 end
local disc_pools = {
    [1] = {pow = {[1] = 1024, [2] = 1024}, bcd = {[1] = 2048}, tec = {[2] = 2048}, deck = retail_deck},
    [2] = {pow = {[7] = 2048}, bcd = {[7] = 2048}, tec = {[7] = 2048},
           deck = {[1] = 204, [2] = 204, [3] = 204, [4] = 204, [5] = 204, [6] = 204, [7] = 204, [8] = 204,
                   [9] = 204, [10] = 208}},
}
local pools = {count = 2, names = {[1] = "Simon Muran", [2] = "Teana"}}
function pools.disc(opponent, pool) return (disc_pools[opponent] or {})[pool] end

-- The disc's fusion table, as yfm.cards.fusions gives it: rows {low, high, result}.
local disc_fusions = {{1, 2, 3}, {1, 3, 4}, {2, 3, 4}, {7, 8, 9}}
function cards.fusions(limit)
    local out = {}
    for i = 1, math.min(#disc_fusions, limit or #disc_fusions) do out[i] = disc_fusions[i] end
    return out
end

-- The disc's equip table, as yfm.cards.equips gives it: pairs {equip, monster}. Card 4 is an equip.
local disc_equips = {{4, 1}, {4, 2}, {4, 3}, {4, 5}}
function cards.equips(limit)
    local out = {}
    for i = 1, math.min(#disc_equips, limit or #disc_equips) do out[i] = disc_equips[i] end
    return out
end

local project = {}
function project.list() return mods end
function project.id_used() return false end
function project.read(name)
    local manifest = manifests[name]
    if manifest then return manifest end
    return nil, "cannot read " .. name
end
function project.save(name, title, changed, drops, fusions, equips)
    if save_fails then return nil, "disk full" end
    saved[#saved + 1] = {folder = name, name = title, cards = changed, drops = drops, fusions = fusions, equips = equips}
    return true
end
function project.play(name)
    played[#played + 1] = name
    return nil, "no restart"
end

yfm = {ui = ui, cards = cards, project = project, pools = pools}

-- A fresh editor, drawn once; `options` may give the mods and their manifests.
local function start(options)
    texts, closed, saved, played, save_fails = {}, false, {}, {}, false
    mods, manifests = {}, {}
    cards.on_screen = options and options.on_screen or nil
    if options then
        mods = options.mods or {}
        manifests = options.manifests or {}
    end
    dofile(folder .. "main.lua")
    draw(960, 720)
    -- A mod already there is opened by pressing its row.
    if options and options.open then press(options.open) end
end

local function show()
    texts, fills = {}, {}
    draw(960, 720)
end

local function has(text)
    for _, t in ipairs(texts) do
        if t.text == text then return t end
    end
end

-- The first text that begins with `start`: a long line is cut to its room, with "...".
local function starts(start)
    for _, t in ipairs(texts) do
        if t.text:sub(1, #start) == start then return t end
    end
end

-- The button of a text: what was filled under it, its colour, and whether it was drawn disabled.
local function button_of(text)
    local t = has(text)
    assert(t, "no button: " .. tostring(text))
    local found
    for _, f in ipairs(fills) do
        if f.y <= t.middle and t.middle < f.y + f.h and f.x <= t.x and t.x < f.x + f.w then found = f end
    end
    return found
end

function press(text)
    local t = has(text)
    assert(t, "no text to press: " .. tostring(text))
    event({type = "down", x = t.x, y = t.middle, button = 1})
    event({type = "up", x = t.x, y = t.middle, button = 1})
    show()
end

local function type(text)
    event({type = "text", text = text})
    show()
end

local function key(name)
    event({type = "key", key = name})
    show()
end

local checks = {}
local function check(name, f) checks[#checks + 1] = {name = name, f = f} end

-- The text drawn right after `label`: a label's value on the card, or a list's rows after Cancel.
local function after(label)
    for i, t in ipairs(texts) do
        if t.text == label then return texts[i + 1] and texts[i + 1].text end
    end
end

-- A new mod named `title`, its cards open.
local function create_mod(title)
    press("A new mod's name")
    type(title)
    press("Create")
end

check("1. a new mod opens its cards, nothing is written and Save is off", function()
    start()
    create_mod("My Mod 2!")
    assert(has("My Mod 2!"), "the bar shows the mod's name")
    assert(has("Search a name or number"), "the cards screen")
    assert(#saved == 0, "nothing is written yet")
    press("Save")
    assert(#saved == 0, "Save is off until something changes")
end)

check("3. a change is saved by card, and only what changed since", function()
    start()
    create_mod("My Mod 2!")
    press("Search a name or number")
    type("kuri")
    assert(has("007  Kuriboh"), "the list has Kuriboh")
    assert(not has("001  Card 1"), "and only Kuriboh")
    press("007  Kuriboh")
    press("1000") -- ATK
    type("2055")
    press("Save")
    assert(#saved == 1, "saved once")
    assert(saved[1].folder == "my-mod-2" and saved[1].name == "My Mod 2!")
    assert(saved[1].cards[7] and saved[1].cards[7].attack == 2050, "ATK in tens")
    assert(next(saved[1].cards, next(saved[1].cards)) == nil, "only card 7")
    press("kuri")
    key("end")
    for _ = 1, 4 do key("backspace") end
    press("001  Card 1")
    press("1000")
    type("1500")
    press("Save")
    assert(#saved == 2)
    assert(saved[2].cards[1] and saved[2].cards[1].attack == 1500)
    assert(next(saved[2].cards, next(saved[2].cards)) == nil, "only card 1, the other is saved")
    assert(saved[2].name == nil, "no name once it exists")
end)

check("2. a name with no letters, and a folder already used", function()
    start()
    press("A new mod's name")
    type("!!!")
    press("Create")
    assert(has("Give the new mod a name with letters or digits."), "the bar says why")
    assert(has("!!!") and not has("Search a name or number"), "and it stays on the mods screen")
    start({mods = {{name = "Other", folder = "my-mod-2"}}})
    create_mod("My Mod 2!")
    assert(has("There is a mod in the folder my-mod-2 already: open it below, or use another name."),
           "the bar says the folder is used")
    assert(has("My Mod 2!") and not has("Search a name or number"), "and it stays")
end)

-- The rows of the list open after `cancel`: the choice list under Cancel.
local function choices_after(cancel)
    local out, seen = {}, false
    for _, t in ipairs(texts) do
        if seen then out[#out + 1] = t.text
        elseif t.text == cancel then seen = true end
    end
    return out
end

check("4. a choice is written by its name, and Escape leaves it as it was", function()
    start()
    create_mod("My Mod 2!")
    press("001  Card 1")
    local current = after("Type")
    assert(current, "the type's name")
    press(current)
    assert(has("Cancel"), "the choices are open")
    local other
    for _, text in ipairs(choices_after("Cancel")) do
        if text ~= current then other = text break end
    end
    assert(other, "another type")
    press(other)
    assert(after("Type") == other, "the type is " .. other)
    press(other)
    key("escape")
    assert(not has("Cancel"), "Escape closes the choices")
    assert(after("Type") == other, "without a change")
end)

-- A mod with one card's ATK changed, ready to leave.
local function changed_mod()
    start()
    create_mod("My Mod 2!")
    press("001  Card 1")
    press("1000")
    type("1500")
end

check("5. leaving with changes asks, and each answer does its part", function()
    changed_mod()
    press("Back")
    assert(has("This mod has changes that are not saved."), "the bar asks")
    press("Keep editing")
    assert(has("Search a name or number"), "still here")
    press("Back")
    press("Discard")
    assert(has("Create") and not has("Search a name or number"), "back at the mods")
    assert(#saved == 0, "nothing written")
    changed_mod()
    press("Back")
    press("Save")
    assert(#saved == 1 and has("Create"), "saved and gone")
    changed_mod()
    save_fails = true
    press("Back")
    press("Save")
    assert(has("Search a name or number") and has("disk full"), "stayed, and says why")
end)

check("6. Escape gives back the old name, then leaves, then closes", function()
    start()
    create_mod("My Mod 2!")
    press("001  Card 1")
    local name = after("Name")
    press(name)
    key("end")
    for _ = 1, #name do key("backspace") end
    assert(not has(name), "the name is emptied")
    key("escape")
    assert(has(name), "the old name again")
    key("escape")
    assert(has("Create") and not has("Search a name or number"), "left the mod")
    key("escape")
    assert(closed, "the editor is closed")
end)

check("6b. the keys to another card leave what was typed on the one it was typed for", function()
    start()
    create_mod("My Mod 2!")
    press("001  Card 1")
    press("1000")
    type("2500")
    key("down")
    assert(after("Name") == "Card 2" and has("1000"), "card 2, as the disc has it")
    type("9")
    key("enter")
    press("Save")
    assert(saved[1].cards[1].attack == 2500 and not saved[1].cards[2], "card 1 alone changed")
end)

check("6c. a question holds what is behind it", function()
    changed_mod()
    press("Back")
    press("003  Card 3")
    key("down")
    assert(after("Name") == "Card 1", "still card 1")
    key("escape")
    press("003  Card 3")
    assert(after("Name") == "Card 3", "answering again")
end)

check("7. playing asks, saves first, then plays and says why it could not", function()
    changed_mod()
    press("Play it")
    assert(has("The game restarts with this mod on. What you did not save in it is lost."), "the bar asks")
    press("Restart")
    assert(#saved == 1 and saved[1].folder == "my-mod-2", "saved first")
    assert(played[1] == "my-mod-2", "played that folder")
    assert(has("no restart"), "and the reason")
end)

check("8. an existing mod shows its changed card, and As on the disc resets it", function()
    start({mods = {{name = "Old", folder = "old"}}, manifests = {old = {name = "Old", cards = {{replace = 2, attack = 3000}}}}})
    press("Old")
    assert(has("Search a name or number"), "the cards are open")
    assert(after("002  Card 2") == "changed" and after("001  Card 1") ~= "changed", "card 2 is changed")
    press("002  Card 2")
    assert(has("3000"), "with the mod's ATK")
    press("As on the disc")
    press("Save")
    assert(#saved == 1 and saved[1].cards[2], "card 2 written")
    assert(next(saved[1].cards[2]) == nil, "with no fields")
end)

check("8b. values no card can have are left alone and do not stop the editor", function()
    start({mods = {{name = "Odd", folder = "odd"}}, manifests = {odd = {name = "Odd", cards = {
        {replace = 2, type = {}, attribute = false, stars = {{}, 5000000000}, description = false, level = 3,
         name = "\255"}, "text", {replace = {}}}}}})
    press("Odd")
    press("002  Card 2")
    press("1000")
    type("1200")
    press("Save")
    local fields = saved[1].cards[2]
    assert(fields.attack == 1200 and fields.level == 3 and not fields.type and not fields.stars and not fields.name)
end)

check("8c. the first mod opened starts on the card the game shows, and says so", function()
    start({on_screen = 7})
    create_mod("My Mod 2!")
    assert(has("Kuriboh is on the screen: open or name a mod to change it."), "the bar says which card")
    assert(after("Name") == "Kuriboh", "and it is the card shown")
    press("Back")
    create_mod("Again!")
    assert(not has("Kuriboh is on the screen: open or name a mod to change it."), "only the first mod")
    assert(after("Name") == "Card 1", "the second starts at card 1")
end)

-- The bar's message keeps its room beside the title and the buttons, at every width: the tabs are a row of their own.
check("8e. the bar shows its whole message, at 960 and at 640 wide", function()
    for _, width in ipairs({960, 640}) do
        start({mods = {{name = "Old", folder = "old"}}, manifests = {old = {name = "Old", cards = {{replace = 2, attack = 3000}}}}})
        press("Old")
        press("002  Card 2")
        press("3000")
        type("1500")
        press("Save")
        texts = {}
        draw(width, 720)
        assert(has("Saved."), width .. ": \"Saved.\" is shown whole")
        save_fails = true
        press("002  Card 2")
        press("1500")
        type("1600")
        press("Save")
        texts = {}
        draw(width, 720)
        assert(has("disk full"), width .. ": the reason is shown whole")
        save_fails = false
    end
end)

-- The tab of the screen shown looks chosen: the accent colour, its text as usual, not greyed; the other is a
-- normal button, and pressing the chosen one does nothing.
check("8f. the current tab looks chosen, and pressing it does nothing", function()
    local colors = dofile(folder .. "widgets.lua").colors
    start()
    create_mod("My Mod 2!")
    local function tab(title, chosen)
        local button = button_of(title)
        assert(button, title .. " is a button")
        if chosen then
            assert(button.color == colors.accent, title .. " is drawn in the accent colour")
            assert(button.color ~= colors.disabled, title .. " is not drawn disabled")
        else
            assert(button.color == colors.button, title .. " is a normal button")
        end
    end
    tab("Cards", true)
    tab("Drops", false)
    tab("Fusions", false)
    press("Cards")   -- the one shown: nothing happens
    assert(has("Search a name or number"), "still on the cards")
    press("Drops")
    tab("Drops", true)
    tab("Cards", false)
    assert(has("S/A-POW"), "the drops screen")
    press("Fusions")
    tab("Fusions", true)
    tab("Drops", false)
end)

-- --- fusions --------------------------------------------------------------

-- Picks a card in the picker the Fusions screen opens for one of a fusion's three.
local function pick(which, id)
    press(which)
    press("A name or number")
    type("card " .. id)
    press(string.format("%03d  Card %d", id, id))
end

check("8g. a fusion of two cards that do not fuse is added through the screen and saved", function()
    start()
    create_mod("My Mod 2!")
    press("Fusions")
    assert(has("001  Card 1 + Card 2"), "the disc's fusions are listed")
    pick("First card", 20)
    pick("Second card", 21)
    pick("Result card", 22)
    press("Add fusion")
    assert(has("020  Card 20 + Card 21"), "the new fusion is listed")
    press("Save")
    assert(#saved == 1, "saved once")
    local rules = saved[1].fusions
    assert(rules and #rules == 1, "one rule written")
    assert(rules[1].with[1] == 20 and rules[1].with[2] == 21 and rules[1].result == 22, "the pair and its result")
    assert(not saved[1].drops or next(saved[1].drops) == nil, "nothing else written")
end)

check("8i. taking out a mod-added pair lets go of it: the buttons act on nothing", function()
    local colors = dofile(folder .. "widgets.lua").colors
    start()
    create_mod("My Mod 2!")
    press("Fusions")
    -- 20 + 21 is no disc fusion, so once taken out its row is gone from the list.
    pick("First card", 20)
    pick("Second card", 21)
    pick("Result card", 22)
    press("Add fusion")
    assert(has("020  Card 20 + Card 21"), "the new fusion is listed")
    press("020  Card 20 + Card 21")
    press("Take out")
    assert(not has("020  Card 20 + Card 21"), "the row is gone")
    assert(button_of("Take out").color == colors.disabled, "Take out is off: nothing is chosen")
    assert(button_of("As on the disc").color == colors.disabled, "As on the disc is off too")
end)

check("8h. the fusions screen draws whole at 960 and at 640", function()
    for _, width in ipairs({960, 640}) do
        start()
        create_mod("My Mod 2!")
        press("Fusions")
        draw(width, 720)
        for _, text in ipairs({"Cards", "Drops", "Fusions", "First card", "Second card", "Result card",
                              "Add fusion", "Take out", "As on the disc", "Save", "001  Card 1 + Card 2"}) do
            assert(has(text), width .. ": " .. text .. " is drawn whole")
        end
    end
end)

-- --- equips ---------------------------------------------------------------

-- The Equips tab: an equip card chosen on the left, the monsters it fits on the right.
check("8j. an equip card gains a monster it does not fit, and loses one, through the screen and saved", function()
    local colors = dofile(folder .. "widgets.lua").colors
    start()
    create_mod("My Mod 2!")
    press("Equips")
    press("004  Card 4")                     -- the equip card
    assert(has("001  Card 1"), "the disc's monsters are listed")
    press("Add a monster")
    press("A name or number")
    type("card 6")
    press("006  Card 6")
    assert(has("006  Card 6"), "the new monster is listed")
    press("001  Card 1")
    press("Take it out")
    assert(not has("001  Card 1"), "the disc monster is gone")
    assert(button_of("Take it out").color == colors.disabled, "Take it out is off: nothing is chosen")
    press("Save")
    assert(#saved == 1, "saved once")
    local entries = saved[1].equips
    assert(entries and #entries == 1 and entries[1].card == 4, "one entry")
    assert(#entries[1].add == 1 and entries[1].add[1] == 6, "the added monster")
    assert(#entries[1].remove == 1 and entries[1].remove[1] == 1, "the removed one")
    assert(not saved[1].fusions or next(saved[1].fusions) == nil, "nothing else written")
end)

check("8k. the equips screen draws whole at 960 and at 640", function()
    for _, width in ipairs({960, 640}) do
        start()
        create_mod("My Mod 2!")
        press("Equips")
        press("004  Card 4")
        draw(width, 720)
        for _, text in ipairs({"Cards", "Drops", "Fusions", "Equips", "Add a monster", "Take it out",
                              "As on the disc", "Save", "001  Card 1"}) do
            assert(has(text), width .. ": " .. text .. " is drawn whole")
        end
    end
end)

check("8d. with no card on the screen, or one the disc lacks, card 1", function()
    start()
    create_mod("My Mod 2!")
    assert(after("Name") == "Card 1", "card 1")
    start({on_screen = 99})
    create_mod("My Mod 2!")
    assert(after("Name") == "Card 1", "a card the disc lacks is card 1")
end)

check("8e. a card the disc lacks is not named, and nothing is asked of it", function()
    -- yfm.cards.disc gives nothing past the disc's cards: a mod's card is not a row here.
    local disc = cards.disc
    cards.disc = function(id) return id <= cards.count and disc(id) or nil end
    start({on_screen = 7})
    create_mod("My Mod 2!")
    assert(has("Kuriboh is on the screen: open or name a mod to change it."), "a disc card is named")
    press("Back")
    start({on_screen = 31})   -- one past the 30 the test's yfm.cards.count has
    create_mod("My Mod 2!")
    assert(after("Name") == "Card 1", "a card the disc lacks leaves card 1")
    assert(not has("Card 31 is on the screen: open or name a mod to change it."), "and is not named")
    cards.disc = disc
end)

check("9. request_close is true with nothing unsaved and false otherwise", function()
    start()
    assert(request_close() == true, "nothing open")
    create_mod("My Mod 2!")
    assert(request_close() == true, "nothing changed")
    press("001  Card 1")
    press("1000")
    type("1500")
    assert(request_close() == false, "a change")
end)

-- --- drops ----------------------------------------------------------------

local Pools = dofile(folder .. "pools.lua")

-- Enters a card into the pool shown with `weight`: "Add a card", its name searched, then the weight.
local function give(id, weight)
    press("Add a card")
    press("A name or number")
    type("card " .. id)
    press(string.format("%03d  Card %d", id, id))
    press("1")
    type(tostring(weight))
end

-- The proof: from a new mod, drop-missing-cards' drops for Simon Muran entered through the Drops screen.
check("10. drop-missing-cards' Simon Muran drops are entered through the screen and saved", function()
    start()
    create_mod("My Mod 2!")
    press("Drops")
    press("S/A-POW")
    give(20, 40)
    give(21, 30)
    give(22, 20)
    press("B/C/D")
    give(20, 20)
    give(21, 20)
    press("Save")
    assert(#saved == 1, "saved once")
    local drops = saved[1].drops
    assert(drops and drops[1], "the drops of opponent 1")
    local want = {pow = {[20] = 40, [21] = 30, [22] = 20}, bcd = {[20] = 20, [21] = 20}}
    for pool, weights in pairs(want) do
        local edit = drops[1][pool]
        assert(edit, pool .. " written")
        local listed = {}
        for card, weight in pairs(edit) do
            if card ~= "replace" then listed[card] = weight end
        end
        local applied = Pools.apply(disc_pools[1][pool], listed, edit.replace)
        assert(applied, pool .. " applies")
        local total = 0
        for _, weight in pairs(applied) do total = total + weight end
        assert(total == 2048, pool .. " adds up to 2048")
        for card, weight in pairs(weights) do
            assert(applied[card] == weight, pool .. " card " .. card .. " is " .. tostring(applied[card]))
        end
    end
    assert(not saved[1].drops[2] or next(saved[1].drops[2]) == nil, "nothing of another opponent")
end)

-- --- decks ----------------------------------------------------------------

check("11. the Decks tab shows the opponents' decks, and an edit of one is saved as its deck", function()
    start()
    create_mod("My Mod 2!")
    press("Decks")
    assert(has("Simon Muran"), "the opponents are listed")
    assert(has("Weight"), "the deck's weights are shown, as the drops'")
    give(20, 300)
    press("Save")
    assert(#saved == 1 and saved[1].drops and saved[1].drops[1], "the deck is written under the opponent")
    local edit = saved[1].drops[1].deck
    assert(edit and edit[20] == 300, "with the card's weight")
    assert(saved[1].drops[2] == nil, "and nothing of the other opponent")
    -- And it is a valid edit: the game applies it to the retail deck and deals a deck from it, the card added
    -- and every weight of the deck kept.
    local after = Pools.apply(retail_deck, {[20] = 300}, edit.replace == true, true)
    assert(after, "the deck the game makes from the written edit is a deck")
    assert(after[20] == 300 and Pools.total(after) == 2048, "the card added, the deck scaled to its 2048")
    for card = 1, 16 do assert(after[card] and after[card] > 0, "and the retail deck's cards kept") end
end)

check("12. a deck under 14 cards is warned of, not stopped", function()
    start()
    create_mod("My Mod 2!")
    press("Decks")
    press("Teana")
    assert(has("The game keeps the old deck under 14 cards."), "the warning")
    press("005  Card 5")
    assert(has("Weight") and has("204"), "the card is chosen, its weight the disc's share")
    texts = {}
    draw(960, 720)
    assert(has("The game keeps the old deck under 14 cards."), "still warned while it is under 14")
    press("Save")
    assert(#saved == 0, "nothing changed, nothing written")
    -- A weight that would leave one card is refused by the game's rules, not by the screen: the pool stays.
    press("204")
    type("2048")
    key("return")
    assert(has("Add a card") and has("The game keeps the old deck under 14 cards."), "the screen goes on")
    press("Save")
    assert(#saved == 0, "and the refused deck is written nowhere")
end)

check("13. a fixed deck is shown read-only, and kept as it was", function()
    start({mods = {{name = "Old", folder = "old"}},
           manifests = {old = {name = "Old", decks = {Teana = {fixed = true, [7] = 40}}}}})
    press("Old")
    press("Decks")
    press("Teana")
    assert(starts("This deck is fixed by the mod"), "why it is read-only")
    assert(not has("Add a card"), "nothing is offered to change it")
    -- The deck shown is the fixed one itself, not the disc's retail deck.
    assert(has("007  Kuriboh") and has("40"), "its own cards and copies")
    assert(not has("001  Card 1"), "nothing of the disc's deck")
    assert(starts("a fixed deck: edit it in mod.json"), "where it is edited")
    press("Save")
    assert(#saved == 0, "and nothing is written")
end)

check("13b. a fixed deck the game does not use is said so, with why, and the weighted deck is shown", function()
    -- 39 copies: the game leaves the fixed deck out (tables.c read_fixed_deck).
    start({mods = {{name = "Old", folder = "old"}},
           manifests = {old = {name = "Old", decks = {Teana = {fixed = true, [7] = 39}}}}})
    press("Old")
    press("Decks")
    press("Teana")
    assert(starts("The fixed deck is not used: it is 39 cards, not 40"), "why it is not used")
    assert(not starts("This deck is fixed by the mod"), "so it is not shown as the deck")
    assert(has("Add a card"), "the weighted deck is the one edited")
    -- "fixed" in quotes is no fixed deck either (tables.c read_deck_entry).
    start({mods = {{name = "Old", folder = "old"}},
           manifests = {old = {name = "Old", decks = {Teana = {fixed = "true", [7] = 40}}}}})
    press("Old")
    press("Decks")
    press("Teana")
    assert(starts("The fixed deck is not used: \"fixed\" is not true"), "a \"fixed\" in quotes is not used")
end)

-- The tabs keep the bar's message its room at every width (8e), and the Decks screen fits too.
check("14. the Decks screen draws at 960 and at 640 wide without clipping", function()
    for _, width in ipairs({960, 640}) do
        start()
        create_mod("My Mod 2!")
        press("Decks")
        texts = {}
        draw(width, 720)
        local right = 0
        for _, t in ipairs(texts) do right = math.max(right, t.x + 8 * (utf8.len(t.text) or 0)) end
        assert(right <= width, width .. ": nothing is drawn past the right edge")
        assert(not has("S/A-POW"), width .. ": the drops' pool buttons are not here")
        assert(has("Weight"), width .. ": the deck's weight field is")
    end
end)

for _, c in ipairs(checks) do
    local ok, why = pcall(c.f)
    if not ok then error(c.name .. ": " .. tostring(why), 0) end
end
print("editor screens: ok")
