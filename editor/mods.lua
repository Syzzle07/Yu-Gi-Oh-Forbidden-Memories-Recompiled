-- The first screen: the player's mods, and a new one.
return function(app)
    local ui, w = app.ui, app.w
    local list, name, row = {}, "", nil
    local screen = {}

    function screen.shown()
        row = nil
        list = yfm.project.list()
        for _, mod in ipairs(list) do
            if not utf8.len(mod.name) then mod.name = mod.folder end
        end
        table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)
    end

    -- "My Mod 2!" is kept in the folder my-mod-2, which is its id too.
    local function folder_of(text)
        return (text:lower():gsub("[^%w]+", "-"):gsub("^%-+", ""):gsub("%-+$", "")):sub(1, 40)
    end

    local function open(folder, title, manifest)
        app.project = app.Project.new(yfm.cards, app.names, folder, title, manifest, app.pools())
        app.message = ""
        app.show("cards")
    end

    local function create()
        local folder = folder_of(name)
        if folder == "" then
            app.message = "Give the new mod a name with letters or digits."
            return
        end
        for _, mod in ipairs(list) do
            if mod.folder:lower() == folder then
                app.message = "There is a mod in the folder " .. folder .. " already: open it below, or use another name."
                return
            end
        end
        if yfm.project.id_used(folder) then
            app.message = "Another mod has the id " .. folder .. " already: use another name."
            return
        end
        open(folder, name, nil)
        name = ""
    end

    function screen.draw(top, width, height)
        local u = ui.unit
        local gap = 12 * u
        local button = ui.text_width("Create") + 32 * u
        w:field("name", gap, top + gap, width - button - 3 * gap, name, {max = 60, placeholder = "A new mod's name"})
        w:button("create", width - button - gap, top + gap, button, "Create", {accent = true, disabled = name == ""})
        top = top + w.row + 2 * gap
        if #list == 0 then
            w:label(gap, top, width - 2 * gap, "No mods of yours yet. Name one above to start.", app.colors.muted)
            return
        end
        w:list("mods", gap, top, width - 2 * gap, height - top - gap, #list, function(i)
            return list[i].name, list[i].folder
        end, row)
    end

    function screen.act(action)
        if action.id == "name" then
            name = action.text
            if action.kind == "done" and action.enter then create() end
        elseif action.id == "create" then
            create()
        elseif action.id == "mods" and action.keys then
            row = action.row -- Enter opens it
        elseif action.id == "mods" and list[action.row] then
            local mod = list[action.row]
            local manifest, why = yfm.project.read(mod.folder)
            if manifest then open(mod.folder, mod.name, manifest) else app.message = why end
        end
    end

    screen.shown()
    return screen
end
