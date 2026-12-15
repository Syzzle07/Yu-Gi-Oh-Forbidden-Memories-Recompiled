# The in-game editor

**Game > Editor...** edits mods from inside the game, on every platform, phones included. It is to replace the desktop
FM Editor (`tools/pc/fm_editor`): the game is the best place to see what a change does, one editor that runs where the
game runs cannot fall behind it, and what it needs from Lua is what script mods can be given next.

Today it makes and changes mods that change the disc's cards. For everything else the FM Editor is still the tool, and
each opens what the other saved.

## Using it

- The first screen lists the mods in your own mods folder. Press one to open it, or name a new one and press **Create**
  (or Enter). The folder and id of "My Mod 2!" are `my-mod-2`.
- **The cards.** The disc's 722 on the left, with a search by name or number; the one chosen on the right: name, ATK,
  DEF, level, attribute, guardian stars and type. ATK and DEF go in tens, up to 5110, which is what the disc's records
  hold. **As on the disc** takes the mod's changes to that card away.
- The first mod you open starts on the card the game showed behind the editor, and the bar says so ("Kuriboh is on the
  screen: open or name a mod to change it.").
- **The drops**, under the Drops button: the opponents on the left, changed ones marked; on the right one of their pools
  (S/A-POW, B/C/D or S/A-TEC) as the mod makes it, its cards by weight with their chance in percent of 2048. A card's
  weight is typed in the field, **Add a card** searches the disc's 722 for one, **Take out** removes the chosen card and
  **As on the disc** puts the pool back as the disc has it.
- **Save** writes the mod. **Play it** saves, turns the mod on and restarts the game with it.
- The game is paused while the editor is open. Escape (Back on a phone) goes back one step, and asks first when
  something is not saved.

Saving changes only what this editor knows of a mod: those fields of its `"replace"` entries. Every other key, entry
and file of the mod stays as it was. Comments in a `mod.json` written by hand are lost, as with the FM Editor.

## The plan

Each step ends with the FM Editor still working and able to open what this one saves.

1. **Cards**: the disc's cards, as above. Done.
2. **Touch a card to edit it**: from a screen of the game that shows a card, the editor opens on that card. Its first
   part is done: the editor reads the card on screen (the viewer's, the Library's, Build Deck's, the duel's cursor) as
   it opens and starts the first mod on it. A touch on the card itself, opening the editor from it, is what is left.
3. **Drops**: the opponents' pools. The proof is our own `mods/drop-missing-cards`, made again with this editor alone.
   Done: Drops is a second screen, `editor/drops.lua` (`yfm.pools` in `editor_data.h`).
4. **Fusions, equips, rituals and the opponents' decks**, then the duelists.
5. **New cards and pictures**.
6. **The map**, edited on the map.
7. **The desktop editor goes** once every screen of it has its place here. Its checks and its importer of modded discs
   stay as command line tools, and as the tests' second opinion on what this editor writes.

Until then the FM Editor gets fixes, not new screens. What this editor needs of Lua that is safe for any mod (buttons,
lists, fields) is to be offered to script mods once it has settled here.

## How it is built

The editor is a panel (`src/pc/platform/panel.h`), as the Mods window is on a phone: it has the pointer, a finger, the
keys and the on-screen keyboard, and the game stands still behind it. Its screens are the program's own Lua scripts:

| File | What it is |
|---|---|
| `editor/main.lua` | the functions the game calls, the bar at the top, the questions |
| `editor/mods.lua`, `editor/cards.lua`, `editor/drops.lua` | the screens |
| `editor/project.lua` | one mod being edited: the disc's cards with its changes over them |
| `editor/widgets.lua` | buttons, lists and text fields |
| `editor/names.lua` | the disc's names of types, attributes and stars |
| `src/pc/platform/editor_window.c` | runs the scripts in a Lua state of their own |
| `src/pc/platform/editor_ui.c` | `yfm.ui`: what they draw with |
| `src/pc/platform/editor_data.c` | `yfm.cards` and `yfm.project`: the disc's cards, and the player's mods |
| `src/pc/mods/mod_project.c`, `json_write.c` | a mod.json with some cards changed, laid out as the FM Editor does |

The scripts are read each time the editor opens, so a change to one shows the next time, with no build. A build copies
them to `editor/` beside the game (in the APK and the macOS app too). A script's error is shown on the panel with its
file and line, and a Close button; the game goes on.

`yfm.ui`, `yfm.cards` and `yfm.project` are given to these scripts only (`MemoriesLua_Extend`): a mod's script cannot
read or write another mod. They themselves can write one file, `mods/<folder>/mod.json` in the player's folder, through
`ModProject_Merge`, which takes only the card fields it knows.

## Checked

- `pc_editor_widgets`, `pc_editor_project` and `pc_editor_screens` (which presses and types as a player does) run the Lua that needs no game (`tests/pc/lua_script_test.c`);
  `pc_json_write` and `pc_mod_project` check the file it writes; `pc_lua_runtime` the calls with arguments.
- In the game, a script of input (`MEMORIES_SDL_SCRIPT`, where `+300:` is 300 ms after the event before it, since a
  paused game's frames stand still) opens the editor, makes a mod, changes a card, saves and restarts with it.
