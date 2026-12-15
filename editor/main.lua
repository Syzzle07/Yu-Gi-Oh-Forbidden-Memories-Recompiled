-- The in-game editor (Game > Editor...): the functions the game calls (src/pc/platform/editor_window.h), the bar at
-- the top and which screen is under it. notes/in-game-editor.md.
local ui = yfm.ui
local W = ui.include("widgets.lua")

local app = {
    ui = ui,
    w = W.new(ui),
    colors = W.colors,
    names = ui.include("names.lua"),
    Project = ui.include("project.lua"),
    project = nil,   -- the mod open now
    message = "",    -- one line at the bar's middle
    asking = nil,    -- the question up: "leave" or "play"
    -- The card the game shows behind the editor, read once as it opens (cards_on_screen.h): the first
    -- mod opened starts on it, and is the last to.
    on_screen = yfm.cards.on_screen,
}
local screens = {mods = ui.include("mods.lua")(app), cards = ui.include("cards.lua")(app)}
local screen = "mods"

function app.show(name)
    screen = name
    app.w:focus(nil)
    if screens[name].shown then screens[name].shown() end
end

function app.save()
    local ok, why = app.project:save(yfm.project.save)
    app.message = ok and "Saved." or why
    return ok
end

-- Leaves the mod, or the editor from the list of mods. Asks first when something is not saved.
local function leave(discard)
    if app.project and app.project:unsaved() and not discard then
        app.asking = "leave"
        return
    end
    app.asking, app.message = nil, ""
    if app.project then
        app.project = nil
        app.show("mods")
    else
        ui.close()
    end
end

-- The card the first mod opened starts on: the one the game showed, then none.
local start_card = app.on_screen
function app.start_card()
    local card = start_card
    start_card = nil
    return card
end

local function bar(width)
    local w, u = app.w, ui.unit
    local h, gap = w.row, 8 * u
    local button = ui.text_width("Keep editing") + 24 * u
    local right = width - gap
    ui.fill(0, 0, width, h + 2 * gap, app.colors.panel)
    local function put(id, text, options)
        right = right - button
        w:button(id, right, gap, button, text, options)
        right = right - gap
    end
    if app.asking == "play" then
        put("keep", "Cancel")
        put("play_now", "Restart", {accent = true})
        w:label(2 * gap, gap, right - 2 * gap, "The game restarts with this mod on. What you did not save in it is lost.",
                app.colors.text)
    elseif app.asking then
        put("keep", "Keep editing")
        put("discard", "Discard")
        put("save_leave", "Save", {accent = true})
        w:label(2 * gap, gap, right - 2 * gap, "This mod has changes that are not saved.", app.colors.text)
    else
        put("leave", app.project and "Back" or "Close")
        if app.project then
            local unsaved = app.project:unsaved()
            put("play", "Play it", {disabled = app.project.is_new and not unsaved})
            put("save", "Save", {accent = unsaved, disabled = not unsaved})
        end
        local title = app.project and app.project.name or "Editor"
        local room = math.min(ui.text_width(title) + 2 * gap, right // 2)
        w:label(2 * gap, gap, room, title, app.colors.text)
        w:label(2 * gap + room, gap, right - room - 2 * gap, app.message, app.colors.muted)
    end
end

function draw(width, height)
    app.w:begin()
    screens[screen].draw(app.w.row + 16 * ui.unit, width, height)
    if app.asking then app.w:shut() end
    bar(width)
    app.w:finish()
end

local function act(action)
    if not action then return end
    act(action.before)
    local id = action.id
    if id == "leave" then leave(false)
    elseif id == "keep" then app.asking = nil
    elseif id == "play" then app.asking = "play"
    elseif id == "play_now" then
        app.asking = nil
        if not app.project:unsaved() or app.save() then
            local _, why = yfm.project.play(app.project.folder)
            app.message = why
        end
    elseif id == "discard" then leave(true)
    elseif id == "save" then app.save()
    elseif id == "save_leave" then
        app.asking = nil
        if app.save() then leave(false) end
    else screens[screen].act(action) end
end

function event(e)
    if e.type == "key" and e.key == "escape" then
        if app.asking then app.asking = nil
        elseif app.w:focused() then
            act(app.w:focus(nil)) -- what was typed counts
        elseif not (screens[screen].back and screens[screen].back()) then leave(false) end
        return true
    end
    local action, redraw = app.w:event(e)
    act(action)
    return redraw or action ~= nil
end

function grabs(x, y) return app.w:grabs(x, y) end
function text_focus() return app.w:focused() ~= nil end

-- The window's close button: 1 closes now.
function request_close()
    if app.project and app.project:unsaved() then
        app.asking = "leave"
        return false
    end
    return true
end
