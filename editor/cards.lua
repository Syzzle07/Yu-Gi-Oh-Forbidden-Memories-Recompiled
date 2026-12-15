-- The cards of the mod open: the disc's 722 on the left, the one chosen on the right.
return function(app)
    local ui, w, names = app.ui, app.w, app.names
    local search, rows, row = "", {}, 1
    local choosing = nil  -- the field whose value is being picked from a list
    local typed = {}      -- a field as it is being typed, which may not be a value yet (an empty name)
    local screen = {}

    local CHOICES = {
        type = {title = "Type", names = names.types},
        attribute = {title = "Attribute", names = names.attributes},
        star1 = {title = "Guardian star 1", names = names.stars},
        star2 = {title = "Guardian star 2", names = names.stars},
    }
    local LIMITS = {attack = 5110, defense = 5110, level = 12}

    local function filter()
        local wanted = search:lower()
        local chosen = rows[row]
        rows, row = {}, 1
        for id = 1, yfm.cards.count do
            if wanted == "" or app.project:card(id).name:lower():find(wanted, 1, true) or tostring(id) == wanted then
                rows[#rows + 1] = id
                if id == chosen then row = #rows end
            end
        end
        w:scroll_to("cards", row)
    end

    function screen.shown()
        search, rows, row, choosing, typed = "", {}, 1, nil, {}
        filter()
        -- The first mod opened starts on the card the game showed, and the bar says which it is.
        -- A card a mod added is not on the disc: yfm.cards.disc has nothing for it, and the
        -- rows are then left at the first card.
        local card = app.start_card()
        local disc = card and card >= 1 and card <= yfm.cards.count and yfm.cards.disc(card)
        if disc then
            for i, id in ipairs(rows) do
                if id == card then row = i end
            end
            w:scroll_to("cards", row)
            app.message = disc.name .. " is on the screen: open or name a mod to change it."
        end
    end

    function screen.back()
        if not choosing then return false end
        choosing = nil
        return true
    end

    local function value_name(list, value) return list[value] or tostring(value) end

    local function draw_choices(x, y, width, height, card)
        local choice = CHOICES[choosing]
        local button = ui.text_width("Cancel") + 24 * ui.unit
        w:label(x, y, width - button, choice.title, app.colors.text)
        w:button("cancel", x + width - button, y, button, "Cancel")
        y = y + w.row + 8 * ui.unit
        w:list("choices", x, y, width, height - w.row - 8 * ui.unit, #choice.names + 1, function(i)
            return choice.names[i - 1]
        end, math.type(card[choosing]) == "integer" and card[choosing] + 1 or nil)
    end

    -- The lines of a card, each a function that draws it at y. While a finger's keyboard covers the lower half of the
    -- screen, the line being typed in comes first.
    local function draw_card(x, y, width, id, card)
        local u = ui.unit
        local gap = math.max(6 * u, 2)
        local half = (width - 2 * gap) // 2
        local tag = ui.text_width("Attribute") + 8 * u
        local focused, first = w:focused(), 1
        local lines = {}
        local function line(keys, draw)
            lines[#lines + 1] = draw
            if ui.touch > 0 and keys[focused] then first = #lines end
        end
        local function field(column, key, title, options)
            local at = x + column * (half + 2 * gap)
            w:label(at, y, tag, title, app.colors.muted)
            w:field(key, at + tag, y, half - tag, typed[key] or tostring(card[key]), options)
        end
        local function choice(column, key, title)
            local at = x + column * (half + 2 * gap)
            w:label(at, y, tag, title, app.colors.muted)
            w:button(key, at + tag, y, half - tag, value_name(CHOICES[key].names, card[key]))
        end

        line({card_name = true}, function()
            local reset = ui.text_width("As on the disc") + 24 * u
            w:label(x, y, tag, "Name", app.colors.muted)
            w:field("card_name", x + tag, y, width - tag - reset - gap, typed.card_name or card.name, {max = 40})
            w:button("reset", x + width - reset, y, reset, "As on the disc",
                     {disabled = not app.project:is_changed(id)})
        end)
        if app.project:is_monster(card) then
            line({attack = true, defense = true}, function()
                field(0, "attack", "ATK", {digits = true, max = 4})
                field(1, "defense", "DEF", {digits = true, max = 4})
            end)
            line({level = true}, function()
                field(0, "level", "Level", {digits = true, max = 2})
                choice(1, "attribute", "Attribute")
            end)
            line({}, function()
                choice(0, "star1", "Star 1")
                choice(1, "star2", "Star 2")
            end)
        end
        line({}, function() choice(0, "type", "Type") end)
        for i = first, #lines do
            lines[i]()
            y = y + w.row + gap
        end
    end

    function screen.draw(top, width, height)
        local gap = 12 * ui.unit
        local left = width * 2 // 5
        top = top + gap
        w:field("search", gap, top, left - gap, search, {max = 30, placeholder = "Search a name or number", keeps = true})
        local y = top + w.row + gap // 2
        w:list("cards", gap, y, left - gap, height - y - gap, #rows, function(i)
            local id = rows[i]
            return string.format("%03d  %s", id, app.project:card(id).name), app.project:is_changed(id) and "changed" or nil
        end, #rows > 0 and row or nil)
        local id = rows[row]
        if not id then return end
        local card, x = app.project:card(id), left + 2 * gap
        if choosing then
            draw_choices(x, top, width - x - gap, height - top - gap, card)
        else
            draw_card(x, top, width - x - gap, id, card)
        end
    end

    -- What was typed as the field holds it: ATK and DEF go in tens, as the disc's records keep them.
    local function number(key, text)
        local value = math.min(math.tointeger(tonumber(text)) or 0, LIMITS[key])
        if key ~= "level" then value = value - value % 10 end
        return value
    end

    function screen.act(action)
        local id = rows[row]
        local key = action.id
        if key == "search" then
            if action.kind == "change" then
                search = action.text
                filter()
            end
        elseif key == "cards" then
            row, choosing, typed = action.row, nil, {}
        elseif key == "cancel" then
            choosing = nil
        elseif key == "choices" then
            app.project:set(id, choosing, action.row - 1)
            -- A row chosen with the keys moves the light; a press is the choice made.
            if not action.keys then choosing = nil end
        elseif key == "reset" then
            app.project:reset(id)
            typed = {}
        elseif key == "card_name" then
            -- An emptied name is the one it had before the typing.
            typed.old_name = typed.old_name or app.project:card(id).name
            app.project:set(id, "name", action.text ~= "" and action.text or typed.old_name)
            typed.card_name = action.kind == "change" and action.text or nil
            if action.kind == "done" then typed.old_name = nil end
        elseif LIMITS[key] then
            app.project:set(id, key, number(key, action.text))
            typed[key] = action.kind == "change" and action.text or nil
        elseif CHOICES[key] then
            choosing = key
            w:keys_to("choices")
            w:scroll_to("choices", (math.type(app.project:card(id)[key]) == "integer" and app.project:card(id)[key] or 0) + 1)
        end
    end

    return screen
end
