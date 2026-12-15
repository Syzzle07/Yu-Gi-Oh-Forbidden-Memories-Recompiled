#ifndef MEMORIES_PC_EDITOR_DATA_H
#define MEMORIES_PC_EDITOR_DATA_H
/* `yfm.cards` and `yfm.project`: the game's data and the mods the player
 * edits, for the in-game editor's scripts only (editor_window.h).
 *
 *   yfm.cards.count                 the disc's cards: 722
 *   yfm.cards.disc(id)              {id, name, attack, defense, level, type, attribute, star1, star2} as the disc has
 *                                   it, whatever mods this run has; types, attributes and stars are numbers
 *   yfm.cards.on_screen             the card the game shows as the editor opens (1 to 722, a mod's card by its
 *                                   base), or nil for none (cards_on_screen.h)
 *   yfm.project.list()              the mods in the player's own mods folder: {{id =, name =, folder =}, ...}
 *   yfm.project.id_used(id)         whether a mod of this run, the player's or the game's own, has that id
 *   yfm.project.read(folder)        a mod's mod.json as tables and values, or nil and why
 *   yfm.project.save(folder, name, cards)
 *                                   writes the cards into the mod's mod.json (mod_project.h), making the mod when there
 *                                   is none (`name` is then needed; nil keeps the one it has): `cards` is {[id] = {field = value}}, all the fields the mod is to have
 *                                   for each card named. true, or nil and why
 *
 *   yfm.project.play(folder)        turns the mod on and restarts the game with it. Does not return when it does; nil and
 *                                   why when it cannot
 *
 * A folder is one name under the player's mods folder: letters, digits, "-"
 * and "_". Nothing outside it is ever read or written. */
#include "pc/third_party/lua/lua.h"

/* A lua_CFunction (MemoriesLua_Extend). */
int EditorData_Install(lua_State *L);
#endif
