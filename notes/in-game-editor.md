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
- **The fusions**, under the Fusions button: the disc's fusion table with the mod's rules over it (this mod's:
  another installed mod's rules are not shown, as on Drops), as one list (card A + card B, and what it makes,
  "never" for a forbidden pair, "mod" for a pair the mod changed), with a search by card name or number. Above it,
  a new rule: **First card**, **Second card** and **Result card** open a picker (a search and the disc's cards it
  finds), and **Add fusion** sets the pair. **Take out** forbids the chosen pair, **As on the disc** puts it back as
  the disc has it; a pair taken out that the disc does not fuse leaves the list, and nothing is chosen any more.
- **Save** writes the mod. **Play it** saves, turns the mod on and restarts the game with it.
- **The decks**, under the Decks button: the same screen as the drops, with the deck alone (the pool the game deals an
  opponent's 40 cards from). Its cards are shown by weight with their chance; a weight edit or **Add a card** writes
  the opponent's `"decks"` entry. A deck of fewer than 14 different cards is warned of ("The game keeps the old deck
  under 14 cards."): the game refuses such a pool whole and keeps the old deck, so the edit is not stopped, but it
  changes nothing in play. A **fixed** deck (`{"fixed": true, "Kuriboh": 40}`, the whole 40 cards written down) and a
  deck given as a file (`"decks": "my-decks.json"`) are shown read-only: the fixed deck's own cards and copies, with
  "a fixed deck: edit it in mod.json" (a file's is not read at all). A fixed deck the game does not use (its copies
  are not 40, or `"fixed"` is not true) is not shown as the deck: the weighted deck the game really deals is, with a
  line saying why the fixed one is not used. Its entry is kept as written.
- The entries of `"drops"` and `"decks"` are read in the file's order, as the game reads them (so an "all" entry
  written after a duelist's applies after it), and so are the pools of one opponent's object (a "pow" and an
  "S/A-POW" are one pool, applied one after the other). Lua's table does not keep that order: `yfm.project.read`
  puts it in the table's metatable (`__order`, a list of the names, memory kept for the life of the table), and
  `editor/project.lua` reads it.
- **Save** can fail (the folder is not writable, the body refused): the bar says what happened ("Not saved: ...")
  and the editor keeps the mod as it is, with the change still unsaved.
- The game is paused while the editor is open. Escape (Back on a phone) goes back one step, and asks first when
  something is not saved.

Saving changes only what this editor knows of a mod: those fields of its `"replace"` entries, the pools the Drops
screen changed, and the fusion rules the Fusions screen changed. Every other key, entry and file of the mod stays as it
was. Comments in a `mod.json` written by hand are lost, as with the FM Editor.

## The Fusions tab

What it does, and what it writes:

- It shows the disc's fusion table (what the game answers a pair with) with the mod's `"fusions"` rules applied over
  it, in the order the game applies them (`src/pc/cards/tables.c` `read_fusions`): `{"with": [A, B], "result": C}`
  sets the pair (a `null` result forbids it), `{"remove": C}` takes every recipe of C away, `{"remove": "all"}` the
  whole table.
- A remove only takes the disc's answer away, as in the game: `Duel_CheckFusion` asks the mods' table first
  (`Tables_Fusion`) and filters the disc's result only when no mod rule matched (`Tables_FilterFusion`,
  `src/game/duel_scene.c`). So a pair a mod's own `{"with": ...}` sets keeps fusing under a `{"remove": C}` of its
  result, and the screen shows it still fusing, marked "mod". The line above the list says what it shows: the disc's
  fusions with this mod's rules, not another installed mod's (as on the Drops screen).
- A `{"with": [A, B]}` with no `"result"` member is a rule the game notes and drops (`read_fusion`): the disc's
  answer stands, the editor does not show it, and Save keeps it in the file exactly as it is -- it is never rewritten
  as `"result": null`, which is what forbids the pair.
- **Take out** on a disc pair writes `{"with": [A, B], "result": null}` for that pair (it forbids the pair, not the
  result); **As on the disc** takes that rule back.
- The disc's table is read as `Duel_CheckFusion` reads it (`src/pc/cards/disc_fusions.c`): a pair is kept under the
  smaller card, and the first record naming it wins, even when that record's result is no card -- a later record is
  never reached.
- Save writes what the mod's table differs from the disc's by: the pairs whose result changed as
  `{"with": [A, B], "result": C}` (or without a result, forbidden), and each result whose every recipe was taken away
  as its own `{"remove": C}` (several are written, one per result). A rule of the file's that still fuses is kept as
  it is, even under a remove of its result.
- Kept untouched, as the file has them: `{"remove": "all"}` (the screen shows the mod's rows only, and does not write
  it again), the `"setting"` entry, and the file-name tables the editor does not show (a rule naming a file the editor
  cannot read stays in the file as it is).
- Limits: `DISC_FUSION_LIST_MAX` (262144 rows, `src/pc/cards/disc_fusions.h`) is the most the disc's table can be;
  the disc has 5297 rows. `yfm.cards.fusions` allocates for the rows the disc has, not for the limit. A rule the editor
  cannot read (a card not on the disc, a malformed `"with"`) is left in the file and not shown.

## The Equips tab

What it does, and what it writes:

- It shows the disc's equip table with the mod's `"equips"` entries applied over it, as the game does: on the left
  the equip cards (`yfm.cards.equips`, `src/pc/cards/disc_equips.c`, plus any card the mod's entries name), each with
  how many monsters it fits, and a search by monster name or number; on the right the monsters the chosen equip fits,
  each pair a mod entry decided marked "mod" (a disc pair the mod says nothing of is not). **Add a monster** opens a
  picker (a search and the disc's cards it finds), **Take it out** stops the chosen equip fitting the chosen monster,
  and **As on the disc** takes the mod's change to that pair back.
- The rule order is `Tables_Equip`'s (`src/pc/cards/tables.c`): each entry is one order, and within it a card rule is
  surer than a type rule, and a type rule than `"replace"`; the latest entry that says anything about a pair decides.
  An entry's `"add"` rules are read before its `"remove"` ones, as `read_equips` reads them. `"replace": true` makes an
  equip fit every monster.
- The disc's table is read as `Duel_CheckEquip` reads it: `{u16 equip, u16 count, u16 monsters[count]}` records until
  an equip of 0, the first record of an equip winning (a later one is never reached), monsters past the disc's cards
  dropped.
- Other mods' rules are not shown: the tab is this mod's table over the disc's, not every installed mod's (as on Drops
  and Fusions).
- Save never rewrites or removes an entry the file has: they stay as they are, byte for byte. The screen's changes go
  into one own entry per equip card, `{"card": E, "add": [monsters], "remove": [monsters]}`, placed after every
  other entry of that card: a later entry wins (`Tables_Equip`), so it is the one that decides.
- That entry is the card's old own entry -- the last entry of the card with exactly `"card"`, `"add"` and `"remove"`,
  written by an earlier Save or by hand -- with the screen's changes merged into it. A pair wanted to fit goes in
  `"add"`, one wanted not to fit in `"remove"` (an entry's adds are read before its removes, so a remove is how a pair
  another entry added is taken out). Pairs the other entries and the disc already answer as wanted are dropped. When
  nothing is left, the own entry is removed.
- An entry counts as the editor's own (so Save replaces it, and its pairs are the ones the screen merges into) only
  when it is exactly what the editor writes: its members are `"card"`, `"add"` and `"remove"`, each once, its card is
  a plain card number (not a name or a string), and each of the two lists holds plain card numbers only. And no
  later entry may speak for the card: not one of the card itself, nor of its base id or of the card it plays as
  (`Tables_Equip` reads a rule for all of them), whatever that entry is -- gated, unreadable, with unknown keys --
  since the game takes the latest entry that says anything. Anything else stays as the file has it.
- A card the mod turns into an equip counts as an equip card too (`Cards_Type`, not the disc's type): its entry is
  read as an equip's, as the game reads it, and the tab lists it.
- A rule under one of the mod's settings (`"setting"`, with no `"value"` or a number one the mod declares in its
  `mod.json`) is a gate: the game applies it only while the setting has its value, which the editor cannot read, so
  it is not shown as an answer, and the equip it comes after is noted ("Another rule takes over while ... is set").
- The mod's own types count: a `"card_types"` name of a monster type id is read as a type, in a target and as a
  card's type, as the game knows it (`Cards_TypeNamed`).
- A card's `"effect"` (the card it plays as, `Cards_EffectId`) is kept apart from the card's fields: the tab reads
  it for the equip's rules and base table, but the Cards tab's "As on the disc" and its changed mark ignore it,
  since the Cards tab edits none of it.
- Save writes the own entries in an order that makes the screen's answers hold: an equip that plays as another
  edited one comes after it, so its entry is the later and wins.
- A Save writes nothing for a card that is no Equip any more (its type changed on the Cards tab), and the tab
  shows nothing of it then, but the change is kept: giving the type back brings it back. What a Save leaves is
  the file's entries as they were, less the own entries it replaced, plus one own entry per equip card with a
  change (none for a card that is no Equip).
- Kept byte for byte, as the file has them: every entry of `"equips"` that is not the editor's own (a type entry, one
  with a `"setting"`, a bare bonus entry, a hand-written add, one naming a card the editor cannot place), an
  `"equips"` given as a file name, a second `"equips"` member, and every other key of `mod.json`.

Proved end to end on the built game (offscreen window, the editor driven by `MEMORIES_SDL_SCRIPT`): the script made a
mod, opened Equips, picked Legendary Sword (301), took out Swamp Battleguard (12) and added Kuriboh (58) through the
picker, and saved. `mod.json`:

```
{
    "id": "my-mod",
    "name": "My Mod",
    "version": "1.0",
    "cards": [],
    "equips": [{"card": 301, "add": [58], "remove": [12]}]
}
```

Then a duel through the control channel with that mod and without it, the monster on the field and the equip in hand,
played on it, its ATK and DEF read before and after (`gone` is the equip taking the monster off the field, which is
what the game does when the pairing is refused; `-` is the monster never found):

```
equip 301 (Legendary Sword) played on:
   58 Kuriboh              without it  : ATK 300 -> gone  DEF 200 -> gone  (equip modifier +0)
   58 Kuriboh              with the mod: ATK 300 -> 800  DEF 200 -> 700  (equip modifier +500)
   12 Swamp Battleguard    without it  : ATK 1800 -> 2300  DEF 1500 -> 2000  (equip modifier +500)
   12 Swamp Battleguard    with the mod: ATK 1800 -> gone  DEF 1500 -> gone  (equip modifier +0)
```

With the mod the added pairing raises ATK by the disc's +500 and the taken-out one does not; without it, the reverse.

## The plan

Each step ends with the FM Editor still working and able to open what this one saves.

1. **Cards**: the disc's cards, as above. Done.
2. **Touch a card to edit it**: from a screen of the game that shows a card, the editor opens on that card. Its first
   part is done: the editor reads the card on screen (the viewer's, the Library's, Build Deck's, the duel's cursor) as
   it opens and starts the first mod on it. A touch on the card itself, opening the editor from it, is what is left.
3. **Drops**: the opponents' pools. The proof is our own `mods/drop-missing-cards`, made again with this editor alone.
   Done: Drops is a second screen, `editor/drops.lua` (`yfm.pools` in `editor_data.h`).
4. **Fusions, equips, rituals and the opponents' decks**, then the duelists. Fusions, equips and the decks are done
   (`editor/fusions.lua` and `editor/equips.lua`, below; the decks are `editor/drops.lua` with `kind = "decks"`: the
   deck is one pool, weighted or fixed, shown and saved as the drops are); rituals and the duelists are what is left.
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
| `editor/mods.lua`, `editor/cards.lua`, `editor/drops.lua`, `editor/fusions.lua`, `editor/equips.lua` | the screens (Decks is `drops.lua` with `kind = "decks"`) |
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
- `pc_editor_save` is Save end to end: the real `editor/project.lua` reads a mod.json, a pool is changed, and the
  save goes through the real C writer (`yfm.project.save`, `src/pc/platform/editor_data.c`) and `ModProject_Merge`.
- In the game, a script of input (`MEMORIES_SDL_SCRIPT`, where `+300:` is 300 ms after the event before it, since a
  paused game's frames stand still) opens the editor, makes a mod, changes a card, saves and restarts with it. The
  Decks screen was checked the same way: its edit of Simon Muran's deck was saved, and a duel then dealt him the
  cards of the mod.json written (a weighted pool of 21 cards, Kuriboh 3 of them, against 20 without the mod).
- The Fusions tab was proved end to end: the same script added Kuriboh (58) + Dark Hole (336) = Blue-eyes White Dragon
  (1) through the pickers and saved `"fusions": [{"with": [58, 336], "result": 1}]`; a duel with that mod, the two cards
  in hand, fused them into card 1 on the field, where without the mod the fusion made nothing.
- Taking one out was proved too: the screen took out Jellyfish (71) + Yamatano Dragon Scroll (122), which the disc
  fuses into Spike Seadra (448), and saved `"fusions": [{"with": [71, 122], "result": null}]`; the duel with those two
  in hand and the mod on fused nothing (Yamatano Dragon Scroll stayed on the field), and without the mod made 448.
- The bar draws its buttons from the right: with Back rightmost, the Save is the leftmost (298-403 at 640 wide). A
  script of clicks that takes the rightmost for the Save presses Back instead, and the editor asks whether to save.
