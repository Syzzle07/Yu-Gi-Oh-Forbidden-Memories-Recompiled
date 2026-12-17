/* yfm.cards and yfm.project (editor_data.h). */
#include "editor_data.h"
#include "paths.h"
#include "platform.h"
#include "pc/cards/cards.h"
#include "pc/cards/cards_on_screen.h"
#include "pc/cards/disc_equips.h"
#include "pc/cards/disc_fusions.h"
#include "pc/cards/disc_pools.h"
#include "pc/cards/tables.h"
#include "pc/compat/fs.h"
#include "pc/compat/posix.h" /* fsync, and a rename() that replaces, on Windows too */
#include "pc/debug/log.h"
#include "pc/debug/recorder.h"
#include "pc/free_duel/duelists.h"
#include "pc/mods/json.h"
#include "pc/mods/json_write.h"
#include "pc/mods/mod_project.h"
#include "pc/mods/mods.h"
#include "settings.h"
#include "pc/third_party/lua/lauxlib.h"
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define FOLDER_MAX 64
#define MODS_LISTED 1000
#define PATH_SIZE 1200
/* The fusion rules one Save writes: a pair at most per card of the disc. */
#define FUSION_EDITS_MAX DISC_FUSION_LIST_MAX
/* The equip entries one Save writes: an entry at most per equip card of the disc. */
#define EQUIP_EDITS_MAX CARD_COUNT

/* --- yfm.cards --------------------------------------------------------- */

static void set_integer(lua_State *L, const char *name, int value)
{
    lua_pushinteger(L, value);
    lua_setfield(L, -2, name);
}

static int cards_disc(lua_State *L)
{
    int id = (int)luaL_checkinteger(L, 1);
    CardDiscFacts facts;
    char name[256];
    if (!Cards_DiscFacts(id, &facts) || !Cards_DiscNameUtf8(id, name, sizeof(name))) return 0;
    lua_createtable(L, 0, 11);
    set_integer(L, "id", id);
    lua_pushstring(L, name);
    lua_setfield(L, -2, "name");
    set_integer(L, "attack", facts.attack);
    set_integer(L, "defense", facts.defense);
    set_integer(L, "level", facts.level);
    set_integer(L, "type", facts.type);
    set_integer(L, "attribute", facts.attribute);
    set_integer(L, "star1", facts.star1);
    set_integer(L, "star2", facts.star2);
    /* The ids a card's rules may be written for too (tables.c Tables_Equip): a replaced card's
     * base, and the card it plays as. The disc's own cards are their own: gCard_awBaseId and
     * effect_ids hold what the mods on in this run say (cards.c), and a mod active must not leak
     * into the mod being edited. */
    set_integer(L, "base", id);
    set_integer(L, "effect", id);
    return 1;
}

/* --- yfm.pools --------------------------------------------------------- */

/* The disc's pool names as mods write them, in the disc's order. */
static const struct {
    const char *name;
    int pool;
} pool_names[] = {{"pow", DISC_POOL_POW}, {"bcd", DISC_POOL_BCD}, {"tec", DISC_POOL_TEC}, {"deck", DISC_POOL_DECK}};

static int pool_of(const char *name)
{
    for (size_t i = 0; i < sizeof(pool_names) / sizeof(pool_names[0]); i++) {
        if (strcmp(name, pool_names[i].name) == 0) return pool_names[i].pool;
    }
    return -1;
}

/* The disc's pool of an opponent: {[card id] = weight}, no zeros, or nil. */
static int pools_disc(lua_State *L)
{
    int duelist = (int)luaL_checkinteger(L, 1);
    int pool = pool_of(luaL_checkstring(L, 2));
    const unsigned short *row = pool < 0 ? NULL : DiscPools_Row(duelist, pool);
    if (!row) {
        lua_pushnil(L);
        return 1;
    }
    lua_createtable(L, 0, 32);
    for (int id = 1; id <= CARD_COUNT; id++) {
        if (row[id - 1]) {
            lua_pushinteger(L, row[id - 1]);
            lua_rawseti(L, -2, id);
        }
    }
    return 1;
}

/* --- yfm.cards.fusions ------------------------------------------------- */

/* The disc's fusion table: a list of {low, high, result}, `limit` rows at most (all when nil),
 * as DiscFusions_List gives them. Empty when the disc cannot be read. The buffer is made for
 * the rows the disc has, not for the limit: the most (DISC_FUSION_LIST_MAX rows) is 3 MB for
 * the disc's few thousand. */
static int fusions_disc(lua_State *L)
{
    lua_Integer limit = luaL_optinteger(L, 1, DISC_FUSION_LIST_MAX);
    int have = DiscFusions_Count();
    int max = limit < 0 ? 0 : limit > have ? have : (int)limit;
    /* The buffer is a userdata of Lua's, so that it is freed even if Lua raises while the table is
     * made (a table over a megabyte). The table comes after it, and is what is returned: the top. */
    int *rows = max > 0 ? lua_newuserdatauv(L, (size_t)max * 3 * sizeof(*rows), 0) : NULL;
    int count = 0;
    lua_newtable(L);
    if (rows) {
        count = DiscFusions_List(rows, max);
        for (int i = 0; i < count; i++) {
            lua_createtable(L, 3, 0);
            for (int j = 0; j < 3; j++) {
                lua_pushinteger(L, rows[i * 3 + j]);
                lua_rawseti(L, -2, j + 1);
            }
            lua_rawseti(L, -2, i + 1);
        }
    }
    return 1;
}

/* --- yfm.cards.equips -------------------------------------------------- */

/* The disc's equip table: a list of {equip, monster}, `limit` rows at most (all when nil),
 * as DiscEquips_List gives them. Empty when the disc cannot be read. */
static int equips_disc(lua_State *L)
{
    lua_Integer limit = luaL_optinteger(L, 1, DISC_EQUIP_LIST_MAX);
    int have = DiscEquips_Count();
    int max = limit < 0 ? 0 : limit > have ? have : (int)limit;
    /* A userdata of Lua's, as in fusions_disc: nothing leaks if Lua raises. */
    int *rows = max > 0 ? lua_newuserdatauv(L, (size_t)max * 2 * sizeof(*rows), 0) : NULL;
    int count = 0;
    lua_newtable(L);
    if (rows) {
        count = DiscEquips_List(rows, max);
        for (int i = 0; i < count; i++) {
            lua_createtable(L, 2, 0);
            for (int j = 0; j < 2; j++) {
                lua_pushinteger(L, rows[i * 2 + j]);
                lua_rawseti(L, -2, j + 1);
            }
            lua_rawseti(L, -2, i + 1);
        }
    }
    return 1;
}

/* --- JSON and Lua ------------------------------------------------------ */

/* A null is false, in an object as in a list: a member the game reads as there, with no value (tables.c read_fusion
 * reads a rule's "result": null as the one that forbids the pair, where no "result" member at all is a rule it drops).
 * An object's members keep their file order in its metatable's `__order` (a list of their names): Lua's table does
 * not, and the game reads them in that order (tables.c read_pool_table, Json_At). The names whose value was a null
 * are in its metatable's `__null` (a set), since false is also how JSON false reaches Lua, and the game reads the
 * two differently (tables.c read_deck_entry: "fixed": false is a pool, a null drops the entry). Both are read by
 * editor/project.lua. A member written twice keeps the first one's value and null mark, as Json_Member gives the
 * first; `__order` lists the name each time it is written. */
static void push_json(lua_State *L, const JsonValue *value)
{
    const JsonValue *child;
    lua_Integer at = 0, named = 0;
    luaL_checkstack(L, 5, "mod.json is nested too deep");
    switch (Json_TypeOf(value)) {
    case JSON_STRING: lua_pushstring(L, Json_String(value, "")); return;
    case JSON_NUMBER: lua_pushinteger(L, Json_Number(value, 0)); return;
    case JSON_BOOL: lua_pushboolean(L, Json_Bool(value, 0)); return;
    case JSON_NULL: lua_pushboolean(L, 0); return;
    default: break;
    }
    lua_newtable(L);
    for (child = Json_At(value, 0); child; child = Json_Next(child)) {
        if (Json_TypeOf(value) == JSON_ARRAY) {
            push_json(L, child);
            lua_rawseti(L, -2, ++at);
        } else {
            /* A member written twice: the game's Json_Member gives the FIRST one, so the later
             * ones are not put over it. */
            lua_pushstring(L, Json_Name(child));
            lua_rawget(L, -2);
            if (lua_isnil(L, -1)) {
                lua_pop(L, 1);
                push_json(L, child);
                lua_setfield(L, -2, Json_Name(child));
                named++;
            } else {
                lua_pop(L, 1);
            }
        }
    }
    if (Json_TypeOf(value) == JSON_OBJECT && named > 0) {
        lua_newtable(L); /* the metatable */
        lua_newtable(L); /* __order: the names, in the file's order, a repeated one too */
        at = 0;
        for (child = Json_At(value, 0); child; child = Json_Next(child)) {
            lua_pushstring(L, Json_Name(child));
            lua_rawseti(L, -2, ++at);
        }
        lua_setfield(L, -2, "__order");
        lua_newtable(L); /* __null: the names whose value is a null */
        lua_newtable(L); /* the names put already: the first one of a name is the game's */
        for (child = Json_At(value, 0); child; child = Json_Next(child)) {
            lua_pushstring(L, Json_Name(child));
            lua_rawget(L, -2);
            if (!lua_isnil(L, -1)) {
                lua_pop(L, 1);
                continue;
            }
            lua_pop(L, 1);
            lua_pushboolean(L, 1);
            lua_setfield(L, -2, Json_Name(child)); /* put[name] = true */
            if (Json_TypeOf(child) != JSON_NULL) continue;
            lua_pushboolean(L, 1);
            lua_setfield(L, -3, Json_Name(child)); /* __null[name] = true */
        }
        lua_pop(L, 1); /* put */
        lua_setfield(L, -2, "__null");
        lua_setmetatable(L, -2);
    }
}

static int push_document(lua_State *L)
{
    push_json(L, lua_touserdata(L, 1));
    return 1;
}

/* A field's value as JSON: a number, a text, or a list of those (the stars). */
static void add_value(lua_State *L, JsonText *out, int index, const char *field)
{
    index = lua_absindex(L, index);
    if (lua_isinteger(L, index)) JsonText_Number(out, (long)lua_tointeger(L, index));
    else if (lua_type(L, index) == LUA_TSTRING) JsonText_String(out, lua_tostring(L, index));
    else if (lua_istable(L, index)) {
        lua_Integer count = (lua_Integer)lua_rawlen(L, index);
        JsonText_Add(out, "[");
        for (lua_Integer i = 1; i <= count; i++) {
            if (i > 1) JsonText_Add(out, ", ");
            lua_rawgeti(L, index, i);
            if (lua_istable(L, -1)) luaL_error(L, "a card's \"%s\" holds a list in a list", field);
            add_value(L, out, -1, field);
            lua_pop(L, 1);
        }
        JsonText_Add(out, "]");
    } else luaL_error(L, "a card's \"%s\" is a number, a text or a list of them", field);
}

/* --- yfm.project -------------------------------------------------------- */

static int folder_valid(const char *folder)
{
    size_t length = strlen(folder);
    return length && length < FOLDER_MAX &&
           strspn(folder, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_") == length;
}

/* mods/<folder>/mod.json in the player's own folder: 1, or 0 with nil and why for the script. */
static int manifest_path(lua_State *L, char *out, const char *folder)
{
    char relative[FOLDER_MAX + 32];
    if (folder_valid(folder)) {
        snprintf(relative, sizeof(relative), "mods/%s/mod.json", folder);
        if (!Paths_User(out, PATH_SIZE, relative)) return 1;
    }
    lua_pushnil(L);
    lua_pushstring(L, folder_valid(folder) ? "the mods folder cannot be used"
                                           : "a mod's folder is letters, digits, - and _, at most 63");
    return 0;
}

static int project_list(lua_State *L)
{
    typedef struct Found { char id[200], name[200], folder[FOLDER_MAX]; } Found;
    char root[PATH_SIZE], path[PATH_SIZE], error[200];
    struct dirent *entry;
    int count = 0;
    DIR *directory;
    Found *found = lua_newuserdatauv(L, MODS_LISTED * sizeof(*found), 0); /* Lua may raise: nothing is C's then */
    lua_newtable(L);
    if (Paths_User(root, sizeof(root), "mods") || !(directory = opendir(root))) return 1;
    while (count < MODS_LISTED && (entry = readdir(directory)) != NULL) {
        JsonDocument *document;
        const JsonValue *manifest;
        Found *mod = &found[count];
        if (!folder_valid(entry->d_name) ||
            snprintf(path, sizeof(path), "%s/%s/mod.json", root, entry->d_name) >= (int)sizeof(path) ||
            !(document = Json_ParseFile(path, error, sizeof(error))))
            continue;
        manifest = Json_Root(document);
        if (Json_TypeOf(manifest) == JSON_OBJECT) {
            snprintf(mod->id, sizeof(mod->id), "%s", Json_String(Json_Member(manifest, "id"), entry->d_name));
            snprintf(mod->name, sizeof(mod->name), "%s", Json_String(Json_Member(manifest, "name"), mod->id));
            snprintf(mod->folder, sizeof(mod->folder), "%s", entry->d_name);
            count++;
        }
        Json_Free(document);
    }
    closedir(directory);
    for (int i = 0; i < count; i++) {
        lua_createtable(L, 0, 3);
        lua_pushstring(L, found[i].id);
        lua_setfield(L, -2, "id");
        lua_pushstring(L, found[i].name);
        lua_setfield(L, -2, "name");
        lua_pushstring(L, found[i].folder);
        lua_setfield(L, -2, "folder");
        lua_rawseti(L, -2, i + 1);
    }
    return 1;
}

static int project_id_used(lua_State *L)
{
    const char *id = luaL_checkstring(L, 1);
    int used = 0;
    for (int i = 0; i < Mods_Count() && !used; i++) used = !strcmp(Mods_Id(i), id);
    lua_pushboolean(L, used);
    return 1;
}

static int project_read(lua_State *L)
{
    const char *folder = luaL_checkstring(L, 1);
    char path[PATH_SIZE], error[200];
    JsonDocument *document;
    int status;
    if (!manifest_path(L, path, folder)) return 2;
    document = Json_ParseFile(path, error, sizeof(error));
    if (!document) {
        lua_pushnil(L);
        lua_pushstring(L, error);
        return 2;
    }
    if (Json_TypeOf(Json_Root(document)) != JSON_OBJECT) {
        Json_Free(document);
        lua_pushnil(L);
        lua_pushstring(L, "mod.json does not hold a mod: it is not an object");
        return 2;
    }
    lua_pushcfunction(L, push_document);
    lua_pushlightuserdata(L, (void *)(uintptr_t)Json_Root(document));
    status = lua_pcall(L, 1, 1, 0);
    Json_Free(document);
    return status == LUA_OK ? 1 : lua_error(L);
}

static int card_named(const char *name)
{
    int id = Cards_Named(name);
    return id >= 1 && id <= CARD_COUNT ? id : 0;
}

static char *read_whole(const char *path)
{
    FILE *file = fopen(path, "rb");
    char *text = NULL;
    long size;
    if (!file) return NULL;
    if (!fseek(file, 0, SEEK_END) && (size = ftell(file)) >= 0 && !fseek(file, 0, SEEK_SET) &&
        (text = malloc((size_t)size + 1)) != NULL) {
        if (fread(text, 1, (size_t)size, file) == (size_t)size) text[size] = '\0';
        else {
            free(text);
            text = NULL;
        }
    }
    fclose(file);
    return text;
}

/* The whole text, or the file as it was (and why): written beside it and renamed over it. */
static int write_whole(const char *path, const JsonText *text, char *why, size_t why_size)
{
    char temporary[PATH_SIZE + 8];
    FILE *file;
    int ok;
    snprintf(temporary, sizeof(temporary), "%s.tmp", path);
    Paths_WriteBegin();
    if (!(file = fopen(temporary, "wb"))) {
        Paths_WriteReason(why, why_size, path);
        return 0;
    }
    ok = fwrite(text->text, 1, text->length, file) == text->length;
    ok = !fflush(file) && !fsync(fileno(file)) && ok; /* on the disk before it takes the old one's place */
    ok = !fclose(file) && ok;
    if (ok && !rename(temporary, path)) {
        Paths_WriteDone(path);
        return 1;
    }
    Paths_WriteReason(why, why_size, path);
    remove(temporary);
    return 0;
}

/* function(request, cards): each card's fields as one JSON text, into the request's list. Protected, so that what C
 * holds is freed whatever a script hands over. */
typedef struct SaveRequest {
    ModProjectCard *cards;
    JsonText *fields;
    int count, room;
} SaveRequest;

/* A drop edit as the script gives it: {[card id] = weight, replace = true|nil}. */
typedef struct SavePool {
    ModProjectPool pool;
    const char *duelist;
    char *body;
    int present;
} SavePool;

typedef struct SavePools {
    SavePool *pools; /* DUELISTS * 4, by (opponent - 1) * 4 + pow/bcd/tec/deck */
    JsonText *texts;
    int count, room;
} SavePools;

/* A drop's pools, and the deck (a "decks" entry: the duelist's whole value). */
static const char *const drop_pools[] = {"pow", "bcd", "tec", "deck"};

/* The fusion rules the script changed: {with = {A, B}, result = C or nil}, and the removes,
 * one per result the table no longer makes. */
typedef struct SaveFusions {
    ModProjectFusion *edits;
    int count, room;
    int *removed; /* the results the screen took away, -1 for every rule */
    int removed_count, removed_room;
} SaveFusions;

/* One equip entry the script changed: its card, the place of its own entry in the file's list
 * (`own_at`, 0 for none), and the entry to write as JSON text ("{}" with `present` 0: no entry
 * for it). */
typedef struct SaveEquip {
    ModProjectEquip edit;
    JsonText body;
} SaveEquip;

typedef struct SaveEquips {
    SaveEquip *entries;
    int count, room;
} SaveEquips;

static int fusion_card(lua_State *L, int index, const char *what)
{
    lua_Integer id = lua_isinteger(L, index) ? lua_tointeger(L, index) : 0;
    if (id < 1 || id > CARD_COUNT) return luaL_error(L, "%s is not a card: %s", what, luaL_tolstring(L, index, NULL));
    return (int)id;
}

static int collect_fusions(lua_State *L)
{
    SaveFusions *fusions = lua_touserdata(L, 1);
    luaL_checktype(L, 2, LUA_TTABLE);
    for (lua_Integer i = 1; i <= (lua_Integer)lua_rawlen(L, 2); i++) {
        lua_rawgeti(L, 2, i);
        if (!lua_istable(L, -1)) return luaL_error(L, "a fusion rule is a table");
        lua_getfield(L, -1, "remove");
        if (!lua_isnil(L, -1)) {
            /* Several removes: one per result the table no longer makes (project.lua). */
            if (fusions->removed_count == fusions->removed_room) return luaL_error(L, "too many fusion removes");
            fusions->removed[fusions->removed_count++] = fusion_card(L, -1, "a fusion's remove");
            lua_pop(L, 2);
            continue;
        }
        lua_pop(L, 1);
        lua_getfield(L, -1, "with");
        if (!lua_istable(L, -1) || (lua_Integer)lua_rawlen(L, -1) != 2) return luaL_error(L, "a fusion's \"with\" names two cards");
        lua_rawgeti(L, -1, 1);
        lua_rawgeti(L, -2, 2);
        if (fusions->count == fusions->room) return luaL_error(L, "too many fusions");
        fusions->edits[fusions->count].a = fusion_card(L, -2, "a fusion's first card");
        fusions->edits[fusions->count].b = fusion_card(L, -1, "a fusion's second card");
        lua_pop(L, 3); /* the two cards and "with": the rule is what is left */
        lua_getfield(L, -1, "result");
        fusions->edits[fusions->count].result = lua_isnil(L, -1) ? 0 : fusion_card(L, -1, "a fusion's result");
        fusions->count++;
        lua_pop(L, 2);
    }
    return 0;
}

/* The cards of a JSON-ish Lua list, one number each, into `text`: "[a, b]". 0 when it is not a list. */
static int add_card_list(lua_State *L, int index, JsonText *text)
{
    int first = 1;
    if (!lua_istable(L, index)) return 0;
    JsonText_Add(text, "[");
    for (lua_Integer i = 1; i <= (lua_Integer)lua_rawlen(L, index); i++) {
        lua_rawgeti(L, index, i);
        if (!lua_isinteger(L, -1)) { lua_pop(L, 1); return 0; }
        if (!first) JsonText_Add(text, ", ");
        first = 0;
        JsonText_Number(text, (long)lua_tointeger(L, -1));
        lua_pop(L, 1);
    }
    JsonText_Add(text, "]");
    return 1;
}

/* The equips the script changed: {{card =, add = {cards}, remove = {cards}}, ...}, or an entry
 * with no add and no remove (it takes the file's entry for that card away). */
static int collect_equips(lua_State *L)
{
    SaveEquips *equips = lua_touserdata(L, 1);
    luaL_checktype(L, 2, LUA_TTABLE);
    for (lua_Integer i = 1; i <= (lua_Integer)lua_rawlen(L, 2); i++) {
        SaveEquip *entry;
        int present = 0;
        if (equips->count == equips->room) return luaL_error(L, "too many equips");
        entry = &equips->entries[equips->count];
        memset(entry, 0, sizeof(*entry));
        lua_rawgeti(L, 2, i);
        if (!lua_istable(L, -1)) return luaL_error(L, "an equip entry is a table");
        lua_getfield(L, -1, "card");
        entry->edit.card = fusion_card(L, -1, "an equip's card");
        lua_pop(L, 1);
        /* The place of the editor's own entry in the file's list (the script's own: it alone
         * decides which entry is its own), 0 for none. */
        lua_getfield(L, -1, "own_at");
        entry->edit.own_at = lua_isinteger(L, -1) ? (int)lua_tointeger(L, -1) : 0;
        if (entry->edit.own_at < 0) entry->edit.own_at = 0;
        lua_pop(L, 1);
        JsonText_Add(&entry->body, "{");
        lua_getfield(L, -1, "add");
        int wrote = 0;
        if (!lua_isnil(L, -1)) {
            JsonText_Add(&entry->body, "\"add\": ");
            if (!add_card_list(L, -1, &entry->body)) return luaL_error(L, "an equip's add is a list of cards");
            wrote = 1;
            present = present || lua_rawlen(L, -1) > 0;
        }
        lua_pop(L, 1);
        lua_getfield(L, -1, "remove");
        if (!lua_isnil(L, -1)) {
            if (wrote) JsonText_Add(&entry->body, ", ");
            JsonText_Add(&entry->body, "\"remove\": ");
            if (!add_card_list(L, -1, &entry->body)) return luaL_error(L, "an equip's remove is a list of cards");
            present = present || lua_rawlen(L, -1) > 0;
        }
        lua_pop(L, 1);
        JsonText_Add(&entry->body, "}");
        lua_pop(L, 1);
        if (entry->body.failed) return luaL_error(L, "not enough memory");
        /* No card in either list: the card's own entry is taken away, not written as
         * {"card": E, "add": [], "remove": []} (mod_project.c add_equips). */
        entry->edit.present = present;
        entry->edit.body = entry->body.text ? entry->body.text : "{}";
        equips->count++;
    }
    return 0;
}

/* A weight written by name when the name means only this card, else by number. */
static void add_card(lua_State *L, JsonText *text, int *first, int id)
{
    char name[256], written[16];
    int only = Cards_DiscNameUtf8(id, name, sizeof(name)) && Cards_Named(name) == id;
    if (!only) snprintf(written, sizeof(written), "%d", id);
    if (!*first) JsonText_Add(text, ", ");
    *first = 0;
    if (only) JsonText_String(text, name);
    else JsonText_Add(text, written);
    JsonText_Add(text, ": ");
    JsonText_Number(text, (long)lua_tointeger(L, -1));
}

/* A card kept by name, which the disc does not have (a mod's card): written as it is, by name. */
static void add_named_card(lua_State *L, JsonText *text, int *first)
{
    if (!*first) JsonText_Add(text, ", ");
    *first = 0;
    JsonText_String(text, lua_tostring(L, -2));
    JsonText_Add(text, ": ");
    JsonText_Number(text, (long)lua_tointeger(L, -1));
}

static int collect_pools(lua_State *L)
{
    SavePools *pools = lua_touserdata(L, 1);
    luaL_checktype(L, 2, LUA_TTABLE);
    for (lua_pushnil(L); lua_next(L, 2); lua_pop(L, 1)) {
        lua_Integer opponent = lua_tointeger(L, -2);
        if (!lua_isinteger(L, -2) || !lua_istable(L, -1)) return luaL_error(L, "drops are tables by their opponent");
        if (opponent < 1 || opponent > DUELISTS) return luaL_error(L, "opponent %d is not 1 to %d", (int)opponent, DUELISTS);
        for (lua_pushnil(L); lua_next(L, -2); lua_pop(L, 1)) {
            SavePool *pool;
            int which = -1, first = 1;
            JsonText *text;
            if (!lua_isstring(L, -2) || !lua_istable(L, -1)) return luaL_error(L, "a drop is a pool by its name");
            for (int i = 0; i < 4; i++) {
                if (!strcmp(lua_tostring(L, -2), drop_pools[i])) which = i;
            }
            if (which < 0) return luaL_error(L, "a drop is pow, bcd, tec or deck");
            if (pools->count == pools->room) return luaL_error(L, "too many drops");
            pool = &pools->pools[(size_t)(opponent - 1) * 4 + which];
            text = &pools->texts[pools->count];
            /* A deck is not a pool of "drops": a duelist's "decks" entry is its pool itself. */
            pool->pool.key = which == 3 ? "decks" : "drops";
            pool->pool.pool = which == 3 ? NULL : drop_pools[which];
            pool->duelist = Tables_DuelistNames[opponent];
            pool->pool.duelist = pool->duelist;
            pool->present = 1;
            JsonText_Add(text, "{");
            lua_getfield(L, -1, "replace");
            if (lua_toboolean(L, -1)) {
                JsonText_Add(text, "\"replace\": true");
                first = 0;
            }
            lua_pop(L, 1);
            for (lua_pushnil(L); lua_next(L, -2); lua_pop(L, 1)) {
                /* An integer is a disc card; a text is a card the disc lacks, kept by its name (a mod's
                 * card), which the game may know: it is written back as the file had it. */
                if (lua_type(L, -2) == LUA_TSTRING && lua_isinteger(L, -1)) {
                    add_named_card(L, text, &first);
                    continue;
                }
                if (!lua_isinteger(L, -2) || !lua_isinteger(L, -1))
                    return luaL_error(L, "a card is its number or name, and a whole weight");
                if (lua_tointeger(L, -2) < 1 || lua_tointeger(L, -2) > CARD_COUNT)
                    return luaL_error(L, "card %d is not 1 to %d", (int)lua_tointeger(L, -2), CARD_COUNT);
                if (lua_tointeger(L, -1) < 0) return luaL_error(L, "a weight is 0 or more");
                add_card(L, text, &first, (int)lua_tointeger(L, -2));
            }
            JsonText_Add(text, "}");
            if (text->failed) return luaL_error(L, "not enough memory");
            pool->pool.body = text->text;
            pools->count++;
        }
    }
    return 0;
}

static int collect_cards(lua_State *L)
{
    SaveRequest *request = lua_touserdata(L, 1);
    luaL_checktype(L, 2, LUA_TTABLE);
    for (lua_pushnil(L); lua_next(L, 2); lua_pop(L, 1)) {
        JsonText *text = &request->fields[request->count];
        int first = 1;
        if (!lua_isinteger(L, -2) || !lua_istable(L, -1)) return luaL_error(L, "cards are tables by their number");
        if (request->count == request->room) return luaL_error(L, "too many cards");
        JsonText_Add(text, "{");
        for (const char *const *field = ModProject_Fields; *field; field++) {
            lua_getfield(L, -1, *field);
            if (!lua_isnil(L, -1)) {
                if (!first) JsonText_Add(text, ", ");
                first = 0;
                JsonText_String(text, *field);
                JsonText_Add(text, ": ");
                add_value(L, text, -1, *field);
            }
            lua_pop(L, 1);
        }
        JsonText_Add(text, "}");
        request->cards[request->count].id = (int)lua_tointeger(L, -2);
        request->cards[request->count].fields = text->text;
        request->count++;
        if (text->failed) return luaL_error(L, "not enough memory");
    }
    return 0;
}

static int same_duelist(const char *written, const char *duelist)
{
    int id = Duelists_Named(written);
    return id > 0 && !strcmp(Duelists_Name(id), duelist);
}

static int project_save(lua_State *L)
{
    const char *folder = luaL_checkstring(L, 1), *name = luaL_optstring(L, 2, NULL);
    char path[PATH_SIZE], directory[PATH_SIZE], why[256] = "not enough memory";
    static ModProjectCard cards[CARD_COUNT];
    static JsonText fields[CARD_COUNT + 1];
    static SavePool pools[DUELISTS * 4];
    static JsonText bodies[DUELISTS * 4 + 1];
    static ModProjectPool edits[DUELISTS * 4];
    static ModProjectFusion fusion_edits[FUSION_EDITS_MAX];
    static int fusion_removed[FUSION_EDITS_MAX];
    /* One more than the edits, as `fields` and `bodies`: the entry under construction on an error. */
    static SaveEquip equip_entries[EQUIP_EDITS_MAX + 1];
    static ModProjectEquip equip_edits[EQUIP_EDITS_MAX];
    SaveRequest request = {cards, fields, 0, CARD_COUNT};
    SavePools drops = {pools, bodies, 0, DUELISTS * 4};
    SaveFusions fusions = {fusion_edits, 0, FUSION_EDITS_MAX, fusion_removed, 0, FUSION_EDITS_MAX};
    SaveEquips equips = {equip_entries, 0, EQUIP_EDITS_MAX};
    ModProject project = {.id = folder, .name = name, .cards = cards, .card_named = card_named,
                          .pools = edits, .same_duelist = same_duelist,
                          .fusions = fusion_edits, .fusion_removed = fusion_removed,
                          .equips = equip_edits};
    JsonText out = {0};
    FILE *there;
    char *old = NULL;
    int status, ok = 0;
    for (int i = 0; i < DUELISTS * 4; i++) pools[i].present = 0;
    if (!manifest_path(L, path, folder)) return 2;
    lua_settop(L, 6);
    lua_pushcfunction(L, collect_cards);
    lua_pushlightuserdata(L, &request);
    lua_pushvalue(L, 3);
    status = lua_pcall(L, 2, 0, 0);
    if (status == LUA_OK && !lua_isnil(L, 4)) {
        lua_pushcfunction(L, collect_pools);
        lua_pushlightuserdata(L, &drops);
        lua_pushvalue(L, 4);
        status = lua_pcall(L, 2, 0, 0);
    }
    if (status == LUA_OK && !lua_isnil(L, 5)) {
        lua_pushcfunction(L, collect_fusions);
        lua_pushlightuserdata(L, &fusions);
        lua_pushvalue(L, 5);
        status = lua_pcall(L, 2, 0, 0);
    }
    if (status == LUA_OK && !lua_isnil(L, 6)) {
        lua_pushcfunction(L, collect_equips);
        lua_pushlightuserdata(L, &equips);
        lua_pushvalue(L, 6);
        status = lua_pcall(L, 2, 0, 0);
    }
    if (status == LUA_OK) {
        int count = 0;
        for (int i = 0; i < DUELISTS * 4; i++) {
            if (pools[i].present) edits[count++] = pools[i].pool;
        }
        project.count = request.count;
        project.pools = edits;
        project.pool_count = count;
        project.same_duelist = same_duelist;
        project.fusions = fusions.edits;
        project.fusion_count = fusions.count;
        project.fusion_removed = fusions.removed;
        project.fusion_removed_count = fusions.removed_count;
        for (int i = 0; i < equips.count; i++) equip_edits[i] = equips.entries[i].edit;
        project.equips = equip_edits;
        project.equip_count = equips.count;
        there = fopen(path, "rb");
        if (there) fclose(there);
        if (there && !(old = read_whole(path))) snprintf(why, sizeof(why), "mod.json cannot be read");
        else if (ModProject_Merge(old, &project, &out, why, sizeof(why))) {
            snprintf(directory, sizeof(directory), "%s", path);
            *strrchr(directory, '/') = '\0';
            if (Paths_MakeDirs(directory)) snprintf(why, sizeof(why), "the mod's folder cannot be made");
            else ok = write_whole(path, &out, why, sizeof(why));
        }
    }
    for (int i = 0; i <= request.count; i++) JsonText_Free(&fields[i]);
    for (int i = 0; i <= drops.count; i++) JsonText_Free(&bodies[i]);
    for (int i = 0; i <= equips.count; i++) JsonText_Free(&equip_entries[i].body);
    JsonText_Free(&out);
    free(old);
    if (status != LUA_OK) return lua_error(L);
    if (ok) {
        lua_pushboolean(L, 1);
        return 1;
    }
    lua_pushnil(L);
    lua_pushstring(L, why);
    return 2;
}

/* Whether the mod can be on with those that are on now, as the Mods window asks; one made since the start is not known
 * yet, and the next start judges it. */
static int can_turn_on(const char *id, char *why, size_t why_size)
{
    static int wanted[MODS_MAX];
    int known = 0;
    for (int i = 0; i < Mods_Count(); i++) {
        const int this_one = !strcmp(Mods_Id(i), id);
        wanted[i] = this_one || Mods_Enabled(i);
        known |= this_one;
    }
    return !known || Mods_Validate(wanted, why, why_size);
}

static int project_play(lua_State *L)
{
    const char *folder = luaL_checkstring(L, 1);
    char id[200];
    char path[PATH_SIZE], key[220], why[300] = "the game could not restart: close it and open it again to play the mod";
    JsonDocument *document;
    if (!manifest_path(L, path, folder)) return 2;
    if (Mods_ReplayHeld()) snprintf(why, sizeof(why), "%s", Mods_ReplayLockMessage());
    else if ((document = Json_ParseFile(path, why, sizeof(why))) != NULL) {
        snprintf(id, sizeof(id), "%s", Json_String(Json_Member(Json_Root(document), "id"), folder));
        Json_Free(document);
        snprintf(key, sizeof(key), "mod.%s", id);
        if (can_turn_on(id, why, sizeof(why))) {
            Recorder_HostAction("Turning a mod on or off");
            Settings_SetNamed(key, 1);
            if (!Settings_Save()) snprintf(why, sizeof(why), "the settings could not be saved");
            else {
                snprintf(why, sizeof(why), "the game could not restart: close it and open it again to play the mod");
                Platform_RestartGame();
            }
        }
    }
    lua_pushnil(L);
    lua_pushstring(L, why);
    return 2;
}

static int install_pools(lua_State *L)
{
    static const luaL_Reg pools[] = {{"disc", pools_disc}, {NULL, NULL}};
    lua_createtable(L, 0, 1);
    lua_pushinteger(L, DUELISTS);
    lua_setfield(L, -2, "count");
    lua_newtable(L);
    for (int id = 1; id <= DUELISTS; id++) {
        lua_pushstring(L, Tables_DuelistNames[id]);
        lua_rawseti(L, -2, id);
    }
    lua_setfield(L, -2, "names");
    luaL_setfuncs(L, pools, 0);
    lua_setfield(L, -2, "pools");
    return 0;
}

int EditorData_Install(lua_State *L)
{
    static const luaL_Reg cards[] = {{"disc", cards_disc}, {"fusions", fusions_disc}, {"equips", equips_disc},
        {NULL, NULL}};
    static const luaL_Reg project[] = {
        {"id_used", project_id_used}, {"list", project_list}, {"play", project_play}, {"read", project_read}, {"save", project_save}, {NULL, NULL}
    };
    lua_getglobal(L, "yfm");
    luaL_newlib(L, cards);
    lua_pushinteger(L, CARD_COUNT);
    lua_setfield(L, -2, "count");
    /* Read once, as the editor opens: the screen behind it changes no more while it is up. */
    {
        int on_screen = Cards_OnScreen();
        LOG(LOG_MODS, "editor: card on screen %d", on_screen);
        if (on_screen > 0) lua_pushinteger(L, on_screen);
        else lua_pushnil(L);
        lua_setfield(L, -2, "on_screen");
    }
    lua_setfield(L, -2, "cards");
    install_pools(L);
    luaL_newlib(L, project);
    lua_setfield(L, -2, "project");
    return 0;
}
