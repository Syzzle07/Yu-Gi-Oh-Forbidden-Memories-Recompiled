-- The fusions of the mod open: the disc's table with the mod's rules over it, on one list, and
-- the three cards of a rule added below it.
return function(app)
    local ui, w = app.ui, app.w
    local chosen, picking = {}, nil      -- the cards picked for a new rule; the one being picked
    local search, pick_search = "", ""
    local selected = nil                -- the pair chosen in the list
    local screen = {}

    local TITLES = {{key = "first", title = "First card"}, {key = "second", title = "Second card"},
                    {key = "result", title = "Result card"}}

    function screen.shown()
        chosen, picking, search, pick_search, selected = {}, nil, "", "", nil
    end

    -- Escape leaves the picker, then the screen.
    function screen.back()
        if not picking then return false end
        picking = nil
        return true
    end

    local function name(id) return id and app.project:fusion_name(id) or "" end

    -- What the list shows: every fusion of the mod's table whose cards' names (or numbers) have the
    -- search in them. The table is thousands of rows and this runs on every draw, so the list is
    -- worked out once per search and table (the project keeps one table until a rule changes).
    local row_cache = {}
    local function rows()
        local table_rows = app.project:fusion_rows()
        if row_cache.rows == table_rows and row_cache.search == search then return row_cache.out end
        local out, wanted = {}, search:lower()
        for _, row in ipairs(table_rows) do
            local text = name(row.a) .. " " .. name(row.b) .. " " .. (row.result and name(row.result) or "")
            if wanted == "" or text:lower():find(wanted, 1, true) or tostring(row.a) == wanted or
               tostring(row.b) == wanted or (row.result and tostring(row.result) == wanted) then
                out[#out + 1] = row
            end
        end
        row_cache = {rows = table_rows, search = search, out = out}
        return out
    end

    local function row_of(list, pair)
        if not pair then return nil end
        for i, row in ipairs(list) do
            if row.a == pair.a and row.b == pair.b then return i end
        end
    end

    local function changed(pair)
        return pair ~= nil and app.project:fusion_changed(pair.a, pair.b)
    end

    -- The cards picked so far, as one line.
    local function picked_line()
        if not (chosen.first or chosen.second or chosen.result) then return "Pick the two cards and the result" end
        return string.format("%s + %s = %s", name(chosen.first), name(chosen.second), name(chosen.result))
    end

    -- The picker of one card: a search and the disc's cards it finds.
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
        w:field("search", x + tag, y, room - tag, search, {max = 30, keeps = true, placeholder = "Card name or number"})
        y = y + w.row + gap // 2
        if picking then return draw_picker(x, y, room, height, gap) end
        local button = (room - 2 * gap) // 3
        for i, each in ipairs(TITLES) do
            w:button("pick_" .. each.key, x + (i - 1) * (button + gap), y, button, each.title,
                     {accent = chosen[each.key] ~= nil})
        end
        y = y + w.row + gap // 2
        w:label(x, y, room, picked_line(), app.colors.muted)
        y = y + w.row + gap // 2
        w:button("add", x, y, button, "Add fusion",
                 {disabled = not (chosen.first and chosen.second and chosen.result)})
        w:button("take_out", x + button + gap, y, button, "Take out", {disabled = selected == nil})
        w:button("reset", x + 2 * (button + gap), y, button, "As on the disc", {disabled = not changed(selected)})
        y = y + w.row + gap // 2
        local list = rows()
        -- The list is the disc's fusions with this mod's rules over them: another installed mod's are not shown.
        w:label(x, y, room, "The disc's fusions with this mod's rules; other mods' are not shown", app.colors.muted)
        y = y + w.row + gap // 2
        -- The chosen row may be gone since (a Take out hides a pair the disc does not
        -- fuse): the buttons then act on nothing, not on a row no longer shown.
        if selected and not row_of(list, selected) then selected = nil end
        w:list("fusions", x, y, room, math.max(height - y - gap, w.row), #list, function(i)
            local row = list[i]
            local result = row.result and string.format("%03d  %s", row.result, name(row.result)) or "never"
            return string.format("%03d  %s + %s", row.a, name(row.a), name(row.b)), (row.mod and "mod " or "") .. result
        end, row_of(list, selected))
    end

    function screen.act(action)
        local key = action.id
        if yfm.log then yfm.log(string.format("fusions: %s %s %s row %s text %s", key, action.kind or "", picking or "-", tostring(action.row), tostring(action.text))) end
        if key == "search" then
            if action.kind == "change" then search = action.text end
        elseif key == "pick_search" then
            if action.kind == "change" then pick_search = action.text end
        elseif key == "pick_first" or key == "pick_second" or key == "pick_result" then
            picking, pick_search = key:sub(6), ""
        elseif key == "cancel_pick" then
            picking = nil
        elseif key == "pick_found" and action.row then
            local found = app.project:search(pick_search)
            if picking and found[action.row] then chosen[picking] = found[action.row] end
            picking = nil
        elseif key == "add" then
            if yfm.log then yfm.log(string.format("fusions: add chosen %s %s %s", tostring(chosen.first), tostring(chosen.second), tostring(chosen.result))) end
            if chosen.first and chosen.second and chosen.result then
                app.project:set_fusion(chosen.first, chosen.second, chosen.result)
                selected = {a = math.min(chosen.first, chosen.second), b = math.max(chosen.first, chosen.second)}
                chosen = {}
            end
        elseif key == "take_out" and selected then
            app.project:set_fusion(selected.a, selected.b, nil)
            -- A pair the disc does not fuse is not shown once taken out: nothing is chosen any more.
            if not row_of(rows(), selected) then selected = nil end
        elseif key == "reset" and selected then
            app.project:set_fusion(selected.a, selected.b, "disc")
            if not row_of(rows(), selected) then selected = nil end
        elseif key == "fusions" and action.row then
            local row = rows()[action.row]
            if row then selected = {a = row.a, b = row.b} end
        end
    end

    return screen
end
