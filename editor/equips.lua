-- The equips of the mod open: the equip card chosen on the left, the monsters it fits on the right (the disc's
-- table with the mod's entries over it), and what changes a pair below them.
return function(app)
    local ui, w = app.ui, app.w
    local equip, search = nil, ""
    local selected = nil                 -- the monster chosen in the list
    local picking, pick_search = false, ""
    local screen = {}

    function screen.shown()
        equip, search, selected, picking, pick_search = nil, "", nil, false, ""
    end

    -- Escape leaves the picker, then the screen.
    function screen.back()
        if not picking then return false end
        picking = false
        return true
    end

    local function name(id) return id and app.project:disc(id).name or "" end

    -- The rows of the right side: every monster the equip fits now, the disc's pairs and the mod's, with
    -- those the mod changed marked. Kept until the table changes (the project caches it).
    local row_cache = {}
    local function rows()
        local table_ = app.project:equip_table()
        if row_cache.table == table_ and row_cache.equip == equip and row_cache.search == search then return row_cache.out end
        local out, wanted = {}, search:lower()
        if equip then
            for _, monster in ipairs(app.project:equip_monsters(equip)) do
                local text = name(monster)
                if wanted == "" or text:lower():find(wanted, 1, true) or tostring(monster) == wanted then
                    out[#out + 1] = {equip = equip, monster = monster, changed = app.project:equip_changed(equip, monster)}
                end
            end
        end
        row_cache = {table = table_, equip = equip, search = search, out = out}
        return out
    end

    local function row_of(list, pair)
        if not pair then return nil end
        for i, row in ipairs(list) do
            if row.equip == pair.equip and row.monster == pair.monster then return i end
        end
    end

    local function equip_at(card)
        local list = app.project:equip_cards()
        for i, each in ipairs(list) do if each == card then return i end end
    end

    -- The picker: a search and the disc's cards it finds.
    local function draw_picker(x, y, room, height, gap)
        local u = ui.unit
        local tag = ui.text_width("Search") + 8 * u
        local cancel = ui.text_width("Cancel") + 24 * u
        local found = app.project:search(pick_search)
        w:label(x, y, tag, "Search", app.colors.muted)
        w:field("pick_search", x + tag, y, room - tag - cancel - gap, pick_search,
                {max = 30, keeps = true, placeholder = "A name or number"})
        w:button("cancel_pick", x + room - cancel, y, cancel, "Cancel")
        y = y + w.row + gap // 2
        w:list("pick_found", x, y, room, math.max(height - y - gap, w.row), #found, function(i)
            return string.format("%03d  %s", found[i], app.project:disc(found[i]).name)
        end, #found > 0 and 1 or nil)
    end

    function screen.draw(top, width, height)
        local u, gap = ui.unit, 12 * ui.unit
        local x, room = gap, width - 2 * gap
        local y = top + gap // 2
        local tag = ui.text_width("Search") + 8 * u
        w:label(x, y, tag, "Search", app.colors.muted)
        w:field("search", x + tag, y, room - tag, search, {max = 30, keeps = true, placeholder = "Monster name or number"})
        y = y + w.row + gap // 2
        if picking then return draw_picker(x, y, room, height, gap) end
        local left = width * 2 // 5
        -- The equips on the left, the monsters it fits on the right.
        w:list("equips", x, y, left - gap, math.max(height - y - gap, w.row), #app.project:equip_cards(),
               function(i)
                   local card = app.project:equip_cards()[i]
                   local fits = #app.project:equip_monsters(card)
                   return string.format("%03d  %s", card, name(card)), fits > 0 and tostring(fits) or nil
               end, equip_at(equip))
        local right = left + 2 * gap
        local right_room = width - left - 3 * gap
        local list = rows()
        -- The chosen row may be gone since (a pair no longer fits): the buttons then act on nothing.
        if selected and not row_of(list, selected) then selected = nil end
        local at = row_of(list, selected)
        w:list("monsters", right, y, right_room, math.max(height - y - 3 * (w.row + gap), w.row), #list, function(i)
            local row = list[i]
            return string.format("%03d  %s", row.monster, name(row.monster)), row.changed and "mod" or nil
        end, at)
        -- A gated rule of the mod after the answer shown: the game applies it only while its setting is
        -- set (mods.c entry_used), which the editor cannot read.
        local note = equip and app.project:equip_note(equip)
        if note then w:label(right, height - 3 * (w.row + gap), right_room, note, app.colors.muted) end
        y = height - 2 * (w.row + gap)
        local button = (right_room - gap) // 2
        w:button("add_monster", right, y, button, "Add a monster", {disabled = equip == nil})
        w:button("take_out", right + button + gap, y, button, "Take it out", {disabled = at == nil})
        y = y + w.row + gap
        w:button("reset", right, y, button, "As on the disc",
                 {disabled = not (selected and app.project:equip_changed(selected.equip, selected.monster))})
    end

    function screen.act(action)
        local key = action.id
        if yfm.log then yfm.log(string.format("equips: %s %s row %s text %s", key, action.kind or "", tostring(action.row), tostring(action.text))) end
        if key == "search" then
            if action.kind == "change" then search = action.text end
        elseif key == "pick_search" then
            if action.kind == "change" then pick_search = action.text end
        elseif key == "equips" and action.row then
            equip, selected = app.project:equip_cards()[action.row], nil
        elseif key == "monsters" and action.row then
            local row = rows()[action.row]
            if row then selected = {equip = row.equip, monster = row.monster} end
        elseif key == "add_monster" then
            picking, pick_search = true, ""
        elseif key == "cancel_pick" then
            picking = false
        elseif key == "pick_found" and action.row then
            local found = app.project:search(pick_search)
            if equip and found[action.row] then
                app.project:set_equip(equip, found[action.row], true)
                selected = {equip = equip, monster = found[action.row]}
            end
            picking = false
        elseif key == "take_out" and selected then
            app.project:set_equip(selected.equip, selected.monster, false)
            -- A pair the disc does not fit is not shown once taken out: nothing is chosen any more.
            if not row_of(rows(), selected) then selected = nil end
        elseif key == "reset" and selected then
            app.project:set_equip(selected.equip, selected.monster, nil)
            if not row_of(rows(), selected) then selected = nil end
        end
    end

    return screen
end
