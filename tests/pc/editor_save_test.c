/* The in-game editor's Save, end to end: editor/project.lua reading a mod.json, changing a pool and
 * saving, through yfm.project.save (src/pc/platform/editor_data.c, the real C writer) and
 * ModProject_Merge (src/pc/mods/mod_project.c). The game's data and the player's folder are
 * stand-ins: the disc's cards are a few, and MEMORIES_USER_DIR is a folder made here.
 *
 *     memories_editor_save_test tests/pc/editor_save_test.c ... editor/   (the folder of the Lua) */
#include "pc/compat/fs.h" /* mkdir takes a mode on POSIX and not on Windows */
#include "pc/cards/disc_equips.h"
#include "pc/cards/disc_fusions.h"
#include "pc/mods/json.h"
#include "pc/mods/json_write.h"
#include "pc/mods/mod_project.h"
#include "pc/platform/editor_data.h"
#include "pc/third_party/lua/lauxlib.h"
#include "pc/third_party/lua/lua.h"
#include "pc/third_party/lua/lualib.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

/* --- the game, as far as the editor reads it --------------------------------- */

#define CARDS 722 /* the disc's cards (card_constants.h), which yfm.cards.count is */

int Cards_Named(const char *text)
{
    int id;
    if (!text || strncmp(text, "Card ", 5) != 0) return -1;
    id = atoi(text + 5);
    return id >= 1 && id <= CARDS ? id : -1;
}

/* The disc's cards are named "Card 1" to "Card 722", and Cards_Named knows those names only: "New
 * Card" is a mod's card, which the game knows when that mod is on and this editor never does. */
int Cards_DiscNameUtf8(int id, char *out, size_t size)
{
    if (id < 1 || id > CARDS) return 0;
    snprintf(out, size, "Card %d", id);
    return 1;
}

/* This test's equip card: the only card the disc stub below has as an equip. */
#define EQUIP_CARD 4

typedef struct CardDiscFacts {
    int attack, defense, level, type, attribute, star1, star2;
} CardDiscFacts;

int Cards_DiscFacts(int id, CardDiscFacts *facts)
{
    if (id < 1 || id > CARDS) return 0;
    memset(facts, 0, sizeof *facts);
    facts->attack = 1000;
    facts->type = id == EQUIP_CARD ? 23 : 1; /* an equip card (names.lua equip_type), or a monster */
    return 1;
}

int Cards_OnScreen(void) { return 0; }

/* The base and effect ids of a card (tables.c Tables_Equip reads a card rule for them too): in this test
 * every card is its own, as the disc has them (a mod's replace may give another). */
int Cards_BaseId(int id) { return id; }
int Cards_EffectId(int id) { return id; }

/* The disc, as far as disc_fusions.c and disc_equips.c ask for it (linked in for editor_data.c's
 * yfm.cards.fusions and yfm.cards.equips): one equip table record, Dark Hole (EQUIP_CARD) fitting monster
 * 1, and nothing else read. */
int Memories_DiscFileInfo(const char *path, int *lba, unsigned *size)
{
    if (strstr(path, "FUSION"))
    {
        /* The fusion table: one group, so that the disc has one pair (1 + 2 = 3), see below. */
        *lba = 0;
        *size = (unsigned)(DISC_FUSION_SECTOR + DISC_FUSION_SECTORS) * 2048u;
        return 0;
    }
    if (strstr(path, "WA_MRG"))
    {
        *lba = 0;
        *size = (unsigned)(DISC_EQUIP_SECTOR + DISC_EQUIP_SECTORS) * 2048u;
        return 0;
    }
    (void)lba, (void)size;
    return -1;
}
int Memories_DiscReadSectors(int lba, int sectors, void *out)
{
    unsigned char *block = out;
    (void)lba;
    memset(block, 0, (size_t)sectors * 2048u);
    if (sectors == DISC_FUSION_SECTORS)
    {
        /* The fusion table: card 1's record at 0x100, one pair: 2 + 1 = 3. */
        block[1 * 2] = 0x00;
        block[1 * 2 + 1] = 0x01;
        block[0x100] = 1;    /* one group */
        block[0x101] = 2;    /* partner */
        block[0x102] = 3;    /* result */
        return sectors;
    }
    if (sectors != DISC_EQUIP_SECTORS) return 0;
    /* {u16 equip, u16 count, u16 monsters[count]}, then an equip of 0 ends the table. */
    block[0] = EQUIP_CARD;
    block[2] = 1;
    block[4] = 1;
    return sectors;
}

const unsigned short *DiscPools_Row(int duelist, int pool)
{
    static unsigned short row[722]; /* the disc's CARD_COUNT weights, as the game reads it */
    (void)pool;
    if (duelist != 1) return NULL;
    memset(row, 0, sizeof row);
    /* 16 cards: a deck the game deals (under 14 it would refuse an edit whole). */
    for (int id = 1; id <= 16; id++) row[id - 1] = 128;
    return row;
}

int Duelists_Named(const char *name) { return strcmp(name, "Simon Muran") == 0 ? 1 : -1; }
const char *Duelists_Name(int duelist) { return duelist == 1 ? "Simon Muran" : "?"; }
/* 0 is no opponent, 1 to 39 the opponents (disc_pools.h DUELISTS is 39). */
const char *const Tables_DuelistNames[TABLES_DUELIST_COUNT] = { [1] = "Simon Muran", [2] = "Teana" };

int Mods_Count(void) { return 0; }
const char *Mods_Id(int mod) { (void)mod; return ""; }
int Mods_Enabled(int mod) { (void)mod; return 0; }
int Mods_Validate(const int *enabled, char *why, size_t size) { (void)enabled, (void)why, (void)size; return 1; }
int Mods_ReplayHeld(void) { return 0; }
const char *Mods_ReplayLockMessage(void) { return ""; }
void Settings_SetNamed(const char *key, int value) { (void)key, (void)value; }
int Settings_Save(void) { return 1; }
void Platform_RestartGame(void) {}
void Recorder_HostAction(const char *action) { (void)action; }
int Log_Wanted(int category) { (void)category; return 0; }
void Log_Printf(int category, const char *format, ...) { (void)category, (void)format; }

/* --- the test --------------------------------------------------------------- */

static int failures;

static void fail(const char *what, const char *why)
{
    printf("FAIL %s: %s\n", what, why ? why : "");
    failures++;
}

/* The whole text of a file, or NULL. */
static char *whole(const char *path)
{
    FILE *file = fopen(path, "rb");
    char *text;
    long size;
    if (!file) return NULL;
    fseek(file, 0, SEEK_END);
    size = ftell(file);
    fseek(file, 0, SEEK_SET);
    text = malloc((size_t)size + 1);
    if (text && fread(text, 1, (size_t)size, file) != (size_t)size) { free(text); text = NULL; }
    if (text) text[size] = '\0';
    fclose(file);
    return text;
}

static void write_file(const char *path, const char *text)
{
    FILE *file = fopen(path, "wb");
    if (!file) { perror(path); exit(2); }
    fputs(text, file);
    fclose(file);
}

/* Runs `script` with the editor's Lua installed over the real yfm (EditorData_Install), and says
 * whether it went through: on failure `what` and why are printed. */
static int run_script(const char *what, const char *script)
{
    lua_State *L = luaL_newstate();
    /* The libraries the port ships (it leaves out linit.c), as the editor's own state has them. */
    static const luaL_Reg libraries[] = {
        {LUA_GNAME, luaopen_base},          {LUA_STRLIBNAME, luaopen_string}, {LUA_TABLIBNAME, luaopen_table},
        {LUA_MATHLIBNAME, luaopen_math},    {LUA_UTF8LIBNAME, luaopen_utf8},  {LUA_COLIBNAME, luaopen_coroutine},
    };
    int ok;
    for (size_t i = 0; i < sizeof libraries / sizeof libraries[0]; i++) {
        luaL_requiref(L, libraries[i].name, libraries[i].func, 1);
        lua_pop(L, 1);
    }
    lua_getglobal(L, "yfm");
    if (!lua_istable(L, -1)) { lua_newtable(L); lua_setglobal(L, "yfm"); }
    lua_pop(L, 1);
    EditorData_Install(L);
    ok = luaL_dostring(L, script) == LUA_OK;
    if (!ok) fail(what, lua_tostring(L, -1));
    lua_close(L);
    return ok;
}

/* The entries of the saved file's "equips", parsed (the caller frees it); NULL for none. */
static const JsonValue *equips_in(const char *manifest, JsonDocument **keep)
{
    char error[256];
    *keep = Json_Parse(manifest, error, sizeof error);
    if (!*keep) { printf("the saved file does not parse: %s\n", error); return NULL; }
    return Json_Member(Json_Root(*keep), "equips");
}

/* A file's text parsed, or NULL: the same stand-in for the game's read of it as pool_in's. */
static JsonDocument *parse_json(const char *text)
{
    char error[256];
    return Json_Parse(text, error, sizeof error);
}

/* Whether two values are the same: a type, its value, and for an object or a list its members in order. */
static int same_json(const JsonValue *a, const JsonValue *b)
{
    const JsonValue *one, *other;
    if (Json_TypeOf(a) != Json_TypeOf(b)) return 0;
    switch (Json_TypeOf(a)) {
    case JSON_NULL: return 1;
    case JSON_BOOL: return Json_Bool(a, 0) == Json_Bool(b, 0);
    case JSON_NUMBER: return Json_Number(a, 0) == Json_Number(b, 0);
    case JSON_STRING: return strcmp(Json_String(a, ""), Json_String(b, "")) == 0;
    default: break;
    }
    if (Json_Count(a) != Json_Count(b)) return 0;
    for (one = Json_At(a, 0), other = Json_At(b, 0); one && other; one = Json_Next(one), other = Json_Next(other)) {
        const char *name = Json_Name(one), *other_name = Json_Name(other);
        if ((name == NULL) != (other_name == NULL)) return 0;
        if (name && strcmp(name, other_name) != 0) return 0;
        if (!same_json(one, other)) return 0;
    }
    return 1;
}

/* The pool `duelist` has in `table` of the saved file, parsed (the caller frees it); NULL for none. */
static const JsonValue *pool_in(const char *manifest, const char *table, const char *duelist, const char *pool,
                                JsonDocument **keep)
{
    char error[256];
    const JsonValue *written, *body;
    *keep = Json_Parse(manifest, error, sizeof error);
    if (!*keep) { printf("the saved file does not parse: %s\n", error); return NULL; }
    written = Json_Member(Json_Root(*keep), table);
    body = written ? Json_Member(written, duelist) : NULL;
    if (body && pool) body = Json_Member(body, pool);
    return body;
}

/* A script opened with the editor's Lua installed (`body` runs with `open` and `pools` in scope), or
 * `what` and why printed. `body` is the lines after the mod's own ones. */
static int equip_script(int argc, char **argv, const char *what, const char *body)
{
    char script[8192];
    lua_State *L;
    (void)argc;
    snprintf(script, sizeof script,
             "local folder = '%s'" "\n"
             "local Project = dofile(folder .. 'project.lua')" "\n"
             "local Names = dofile(folder .. 'names.lua')" "\n"
             "local Pools = dofile(folder .. 'pools.lua')" "\n"
             "local pools = {count = 2, names = {[1] = \"Simon Muran\", [2] = \"Teana\"},\n"
             "               apply = Pools.apply, edit_for = Pools.edit_for, same = Pools.same, scaled = Pools.scaled,\n"
             "               disc = function(opponent, pool) return yfm.pools.disc(opponent, pool) end}\n"
             "local function open()\n"
             "    return Project.new(yfm.cards, Names, \"test-mod\", \"Test\", yfm.project.read('test-mod'), pools)\n"
             "end\n"
             "%s", argv[1], body);
    L = luaL_newstate();
    {
        static const luaL_Reg libraries[] = {
            {LUA_GNAME, luaopen_base},          {LUA_STRLIBNAME, luaopen_string}, {LUA_TABLIBNAME, luaopen_table},
            {LUA_MATHLIBNAME, luaopen_math},    {LUA_UTF8LIBNAME, luaopen_utf8},  {LUA_COLIBNAME, luaopen_coroutine},
        };
        for (size_t i = 0; i < sizeof libraries / sizeof libraries[0]; i++) {
            luaL_requiref(L, libraries[i].name, libraries[i].func, 1);
            lua_pop(L, 1);
        }
    }
    lua_getglobal(L, "yfm");
    if (!lua_istable(L, -1)) { lua_newtable(L); lua_setglobal(L, "yfm"); }
    lua_pop(L, 1);
    EditorData_Install(L);
    if (luaL_dostring(L, script) != LUA_OK) fail(what, lua_tostring(L, -1));
    else { lua_close(L); return 1; }
    lua_close(L);
    return 0;
}

/* Runs `body` on a mod.json written from `manifest`, with `open`, `state` and `check` in scope: after every
 * Save, `check` compares the project with a freshly opened one -- the rows, the "mod" marks, the file's places
 * and the own entry of each equip, and the unsaved flag -- so that a Save leaves what closing and reopening
 * gives. */
static int equip_session(int argc, char **argv, const char *what, const char *path, const char *manifest,
                         const char *body)
{
    char script[16384];
    (void)argc;
    write_file(path, manifest);
    snprintf(script, sizeof script,
             "local folder = '%s'" "\n"
             "local Project = dofile(folder .. 'project.lua')" "\n"
             "local Names = dofile(folder .. 'names.lua')" "\n"
             "local Pools = dofile(folder .. 'pools.lua')" "\n"
             "local pools = {count = 2, names = {[1] = \"Simon Muran\", [2] = \"Teana\"},\n"
             "               apply = Pools.apply, edit_for = Pools.edit_for, same = Pools.same, scaled = Pools.scaled,\n"
             "               disc = function(opponent, pool) return yfm.pools.disc(opponent, pool) end}\n"
             "local function open()\n"
             "    return Project.new(yfm.cards, Names, 'test-mod', 'Test', yfm.project.read('test-mod'), pools)\n"
             "end\n"
             "local function dump(t, seen) seen = seen or {} if seen[t] then return '{...}' end seen[t] = true "
             "if type(t) ~= 'table' then return tostring(t) end "
             "local keys = {} for k in pairs(t) do keys[#keys + 1] = k end "
             "table.sort(keys, function(a, b) return tostring(a) < tostring(b) end) "
             "local parts = {} for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. '=' .. dump(t[k], seen) end "
             "return '{' .. table.concat(parts, ', ') .. '}' end\n"
             "-- What a project shows: its rows with their mod marks, the file's entries at their places, the own\n"
             "-- entry of each equip, and the unsaved flag.\n"
             "local function state(p)\n"
             "    local out = {rows = {}, file = {}, own = {}, unsaved = p:unsaved()}\n"
             "    for _, row in ipairs(p:equip_rows()) do\n"
             "        out.rows[#out.rows + 1] = dump({equip = row.equip, monster = row.monster, mod = row.mod})\n"
             "    end\n"
             "    for _, read in ipairs(p.equip_file) do\n"
             "        out.file[#out.file + 1] = read.at .. ':' .. tostring(read.card) .. ':' .. tostring(read.replace) ..\n"
             "            ':' .. #(read.targets or {}) .. ':' .. tostring(read.setting)\n"
             "    end\n"
             "    for _, card in ipairs(p:equip_cards()) do out.own[#out.own + 1] = card .. ':' .. tostring(p:written_equip(card)) end\n"
             "    return dump(out)\n"
             "end\n"
             "-- The rows and their mod marks, as the Equips screen shows them.\n"
             "local function shown(p)\n"
             "    local out = {}\n"
             "    for _, row in ipairs(p:equip_rows()) do\n"
             "        out[#out + 1] = dump({equip = row.equip, monster = row.monster, mod = row.mod})\n"
             "    end\n"
             "    return table.concat(out, ' ')\n"
             "end\n"
             "local function check(p, what)\n"
             "    local fresh = open()\n"
             "    assert(state(p) == state(fresh), what .. ': Save leaves what opening gives -- saved: ' .. state(p) ..\n"
             "           ' -- opened: ' .. state(fresh))\n"
             "    assert(not p:unsaved(), what .. ': nothing is unsaved after it')\n"
             "end\n"
             "%s", argv[1], body);
    return run_script(what, script);
}

int main(int argc, char **argv)
{
    char path[4096], mods[4096], folder[4096], script[8192], fusion_script[8192], nulls_script[8192];
    char fusion_folder[4096], fusion_path[4096];
    char null_folder[4096], null_path[4096];
    char deck_folder[4096], deck_path[4096], *deck_before;
    char *after, *before;
    JsonDocument *keep;
    lua_State *L;
    const JsonValue *pool;

    if (argc < 2) {
        fprintf(stderr, "usage: %s <the editor's Lua folder>\n", argv[0]);
        return 2;
    }
    snprintf(mods, sizeof mods, "%.4000s/mods", getenv("MEMORIES_USER_DIR") ? getenv("MEMORIES_USER_DIR") : ".");
    snprintf(folder, sizeof folder, "%.4000s/test-mod", mods);
    snprintf(path, sizeof path, "%.4000s/mod.json", folder);
    snprintf(fusion_folder, sizeof fusion_folder, "%.4000s/fusion-mod", mods);
    snprintf(fusion_path, sizeof fusion_path, "%.4000s/mod.json", fusion_folder);
    snprintf(null_folder, sizeof null_folder, "%.4000s/null-mod", mods);
    snprintf(null_path, sizeof null_path, "%.4000s/mod.json", null_folder);
    snprintf(deck_folder, sizeof deck_folder, "%.4000s/deck-mod", mods);
    snprintf(deck_path, sizeof deck_path, "%.4000s/mod.json", deck_folder);
    remove(path); /* each run starts from the mod.json written below */
    remove(fusion_path);
    remove(null_path);
    remove(deck_path);
    mkdir(getenv("MEMORIES_USER_DIR") ? getenv("MEMORIES_USER_DIR") : "", 0777);
    mkdir(mods, 0777);
    mkdir(folder, 0777);
    mkdir(fusion_folder, 0777);
    mkdir(null_folder, 0777);
    mkdir(deck_folder, 0777);

    /* The Fusions tab's file: a forbidden pair, as it writes it (result: null), a pair the
     * file makes 5, which the disc makes 3 too, and one whose result is false, which the game
     * drops (tables.c read_fusion: card() fails on a boolean), so the disc's 5 stands. */
    write_file(fusion_path,
               "{\n"
               "    \"id\": \"fusion-mod\",\n"
               "    \"name\": \"Fusion\",\n"
               "    \"fusions\": [{\"with\": [1, 2], \"result\": null}, {\"with\": [2, 4], \"result\": 5},"
               " {\"with\": [2, 4], \"result\": false}]\n"
               "}\n");

    /* Decks entries the game leaves out whole: a "fixed" that is null, and one in quotes
     * (tables.c read_deck_entry: neither a bool nor a number, so its cards go too). */
    write_file(deck_path,
               "{\n"
               "    \"id\": \"deck-mod\",\n"
               "    \"name\": \"Deck\",\n"
               "    \"decks\": {\"Teana\": {\"fixed\": null, \"4\": 512}, \"Simon Muran\": {\"fixed\": \"true\", \"4\": 512}}\n"
               "}\n");
    deck_before = whole(deck_path);

    /* Nulls in an object, as a modder may write them: a pool with a null weight, a deck whose
     * "fixed" is null, a card entry with null fields, an opponent with a null pools object. */
    write_file(null_path,
               "{\n"
               "    \"id\": \"null-mod\",\n"
               "    \"name\": \"Nulls\",\n"
               "    \"cards\": [{\"replace\": 1, \"attack\": null, \"name\": null}],\n"
               "    \"drops\": {\n"
               "        \"Simon Muran\": {\"pow\": {\"3\": 512, \"4\": null}, \"bcd\": null},\n"
               "        \"Teana\": null\n"
               "    },\n"
               "    \"decks\": {\"Teana\": {\"fixed\": null, \"4\": 512}}\n"
               "}\n");

    /* A mod whose S/A-POW pool has a card the disc lacks, by name, and a disc card. */
    write_file(path,
               "{\n"
               "    \"id\": \"test-mod\",\n"
               "    \"name\": \"Test\",\n"
               "    \"drops\": {\n"
               "        \"Simon Muran\": {\"pow\": {\"New Card\": 100, \"3\": 512}}\n"
               "    }\n"
               "}\n");

    /* The editor's own Lua: open the mod, change card 3's weight, save through yfm.project.save. */
    snprintf(script, sizeof script,
             "local folder = '%s'" "\n"
             "local Project = dofile(folder .. 'project.lua')" "\n"
             "local Names = dofile(folder .. 'names.lua')" "\n"
             "local Pools = dofile(folder .. 'pools.lua')" "\n"
             "local function dump(t, seen) seen = seen or {} if seen[t] then return '{...}' end seen[t] = true "
             "if type(t) ~= 'table' then return tostring(t) end "
             "local keys = {} for k in pairs(t) do keys[#keys + 1] = k end "
             "table.sort(keys, function(a, b) return tostring(a) < tostring(b) end) "
             "local parts = {} for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. '=' .. dump(t[k], seen) end "
             "return '{' .. table.concat(parts, ', ') .. '}' end "
             "local manifest = yfm.project.read('test-mod')\n"
             "assert(manifest, 'the mod.json is read')\n"
             "local pools = {count = 2, names = {[1] = \"Simon Muran\", [2] = \"Teana\"},\n"
             "               apply = Pools.apply, edit_for = Pools.edit_for, same = Pools.same, scaled = Pools.scaled,\n"
             "               disc = function(opponent, pool) return yfm.pools.disc(opponent, pool) end}\n"
             "local p = Project.new(yfm.cards, Names, \"test-mod\", \"Test\", manifest, pools)\n"
             "p:set_weight(1, \"pow\", 3, 700)\n"
             "assert(p:unsaved(), \"the change is unsaved\")\n"
             "local ok, why = p:save(yfm.project.save)\n"
             "if not ok then error('SAVE ' .. tostring(why) .. ' POOLS ' .. dump(p.drop_pools), 0) end\n"
             "assert(ok, \"the save writes: \" .. tostring(why))\n"
             "assert(not p:unsaved(), \"nothing is unsaved after it\")\n",
             argv[1]);

    /* The fusions: a mod.json's {"with": [A, B], "result": null} is a forbidden pair, as the game
     * reads it (tables.c read_fusion: a null result forbids), and a rule is written only when the
     * file does not already say what the screen makes. */
    snprintf(fusion_script, sizeof fusion_script,
             "local folder = '%s'" "\n"
             "local Project = dofile(folder .. 'project.lua')" "\n"
             "local Names = dofile(folder .. 'names.lua')" "\n"
             "local Pools = dofile(folder .. 'pools.lua')" "\n"
             "local function dump(t, seen) seen = seen or {} if seen[t] then return '{...}' end seen[t] = true "
             "if type(t) ~= 'table' then return tostring(t) end "
             "local keys = {} for k in pairs(t) do keys[#keys + 1] = k end "
             "table.sort(keys, function(a, b) return tostring(a) < tostring(b) end) "
             "local parts = {} for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. '=' .. dump(t[k], seen) end "
             "return '{' .. table.concat(parts, ', ') .. '}' end "
             "local pools = {count = 2, names = {[1] = \"Simon Muran\", [2] = \"Teana\"},\n"
             "               apply = Pools.apply, edit_for = Pools.edit_for, same = Pools.same, scaled = Pools.scaled,\n"
             "               disc = function(opponent, pool) return yfm.pools.disc(opponent, pool) end}\n"
             "local fusion = yfm.project.read('fusion-mod')\n"
             "assert(fusion, 'the fusion mod.json is read')\n"
             "local game = {count = yfm.cards.count, disc = yfm.cards.disc,\n"
             "              fusions = function() return {{1, 2, 3}, {2, 4, 5}} end}\n"
             "local function pair_of(project, a, b)\n"
             "    for _, row in ipairs(project:fusion_rows()) do\n"
             "        if row.a == a and row.b == b then return row end\n"
             "    end\n"
             "end\n"
             "local f = Project.new(game, Names, 'fusion-mod', 'Fusion', fusion)\n"
             "local row = pair_of(f, 1, 2)\n"
             "assert(row and row.result == nil and row.mod, 'a null result is the forbidden pair, not the disc s')\n"
             "f:set_fusion(2, 4, nil)\n"
             "assert(f:unsaved(), 'taking a pair out is unsaved')\n"
             "local ok2, why2 = f:save(yfm.project.save)\n"
             "if not ok2 then error('SAVE FUSIONS ' .. tostring(why2) .. ' ' .. dump(f:fusion_edits()), 0) end\n"
             "local again = yfm.project.read('fusion-mod')\n"
             "assert(again, 'the saved mod.json is read')\n"
             "local g = Project.new(game, Names, 'fusion-mod', 'Fusion', again)\n"
             "assert(pair_of(g, 1, 2) and pair_of(g, 1, 2).result == nil, 're-opened: the pair is still forbidden')\n"
             "assert(pair_of(g, 2, 4) and pair_of(g, 2, 4).result == nil, 're-opened: the taken out pair is forbidden')\n"
             "assert(not g:unsaved(), 're-opened: nothing is unsaved ' .. dump(g:fusion_edits()))\n"
             "assert(#g:fusion_edits() == 0, 're-opened: nothing to write')\n"
             /* A: a rule is skipped only when the file already says what the screen makes. The
              * file forbids 1+2; the screen makes it 5: 5 must be written. */
             "local h = Project.new(game, Names, 'fusion-mod', 'Fusion', fusion)\n"
             "h:set_fusion(1, 2, 5)\n"
             "local he = h:fusion_edits()\n"
             "assert(#he == 1 and he[1].with[1] == 1 and he[1].result == 5, 'forbid -> 5 is written: ' .. dump(he))\n"
             /* The file makes 2+4 = 5; the screen forbids it: the forbid must be written. */
             "local i = Project.new(game, Names, 'fusion-mod', 'Fusion', fusion)\n"
             "i:set_fusion(2, 4, nil)\n"
             "local ie = i:fusion_edits()\n"
             "assert(#ie == 1 and ie[1].with[1] == 2 and ie[1].result == nil, '5 -> forbid is written: ' .. dump(ie))\n"
             /* The file makes 2+4 = 5; the screen makes it 7: 7 must be written. */
             "local j = Project.new(game, Names, 'fusion-mod', 'Fusion', fusion)\n"
             "j:set_fusion(2, 4, 7)\n"
             "local je = j:fusion_edits()\n"
             "assert(#je == 1 and je[1].with[1] == 2 and je[1].result == 7, '5 -> 7 is written: ' .. dump(je))\n"
             /* The same rule twice in the file: the last one is what the game reads for the pair. */
             "local twice = {fusions = {{with = {1, 2}, result = null}, {with = {1, 2}, result = 5}}}\n"
             "local k = Project.new(game, Names, 'twice-mod', 'Twice', twice)\n"
             "assert(pair_of(k, 1, 2) and pair_of(k, 1, 2).result == 5, 'the last rule of a pair wins')\n"
             "assert(#k:fusion_edits() == 0, 'so the file s last rule for it is not written again: ' .. dump(k:fusion_edits()))\n"
             /* The pair's answer is its last rule in the file's order: an unreadable one is not sticky.
              * "Other Mod Card" is no card the disc has: the rule is not shown, but the 5 after it is. */
             "local back = Project.new(game, Names, 'twice-mod', 'Twice',\n"
             "    {fusions = {{with = {1, 2}, result = 'Other Mod Card'}, {with = {1, 2}, result = 5}}})\n"
             "back:set_fusion(1, 2, 5)\n"
             "assert(#back:fusion_edits() == 0, 'unreadable then 5: nothing to write: ' .. dump(back:fusion_edits()))\n"
             "assert(back:save(yfm.project.save) == true, 'the save writes')\n"
             "assert(not back:unsaved(), 'and nothing is left unsaved')\n"
             "assert(#back:fusion_edits() == 0, 'nor written again')\n",
             argv[1]);

    /* Nulls in the file, and the decks entries the game leaves out whole. */
    snprintf(nulls_script, sizeof nulls_script,
             "local folder = '%s'" "\n"
             "local Project = dofile(folder .. 'project.lua')" "\n"
             "local Names = dofile(folder .. 'names.lua')" "\n"
             "local Pools = dofile(folder .. 'pools.lua')" "\n"
             "local pools = {count = 2, names = {[1] = \"Simon Muran\", [2] = \"Teana\"},\n"
             "               apply = Pools.apply, edit_for = Pools.edit_for, same = Pools.same, scaled = Pools.scaled,\n"
             "               disc = function(opponent, pool) return yfm.pools.disc(opponent, pool) end}\n"
             "local function dump(t, seen) seen = seen or {} if seen[t] then return '{...}' end seen[t] = true "
             "if type(t) ~= 'table' then return tostring(t) end "
             "local keys = {} for k in pairs(t) do keys[#keys + 1] = k end "
             "table.sort(keys, function(a, b) return tostring(a) < tostring(b) end) "
             "local parts = {} for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. '=' .. dump(t[k], seen) end "
             "return '{' .. table.concat(parts, ', ') .. '}' end "
             /* A mod.json with null members, as a modder may write them: each is read as the game
              * reads it (the json.h header: a null member is a member with no value). */
             "local nulls = yfm.project.read('null-mod')\n"
             "assert(nulls and nulls.drops ~= nil and nulls.decks ~= nil and nulls.cards ~= nil, 'null-mod is read')\n"
             "assert(nulls.drops.Teana == false, 'a null member is there, as false')\n"
             "assert(nulls.drops['Simon Muran'].bcd == false, 'a null pool is there, as false')\n"
             "local np = Project.new(yfm.cards, Names, 'null-mod', 'Nulls', nulls, pools)\n"
             "assert(np:opponents() == 2, 'the nulls project has the pools')\n"
             "assert(not np:unsaved(), 'nothing of it is unsaved')\n"
             "assert(np:pool(1, 'pow')[3] and np:pool(1, 'pow')[3] > 0, 'a pool with a card and a null weight: the card')\n"
             "assert(np:fixed_why(2) == '\\\"fixed\\\" is not true', 'a null \"fixed\" is not a fixed deck: ' .. tostring(np:fixed_why(2)))\n"
             "local deck = np:pool(2, 'deck')\n"
             "assert(type(deck) == 'table', 'the deck of a \"fixed\": null entry is a table')\n"
             "assert(Pools.same(deck, np:disc_pool(2, 'deck')), 'a null \"fixed\" is no weighted pool either: the disc s deck')\n"
             /* B: a "fixed" that is neither true nor false nor a number drops the whole entry in
              * the game (tables.c read_deck_entry): the editor shows the disc's deck, not its cards. */
             "local decks = yfm.project.read('deck-mod')\n"
             "assert(decks, 'the deck mod.json is read')\n"
             "local dp = Project.new(yfm.cards, Names, 'deck-mod', 'Deck', decks, pools)\n"
             "assert(dp:fixed_why(2) == '\\\"fixed\\\" is not true', 'a null \"fixed\": ' .. tostring(dp:fixed_why(2)))\n"
             /* A null reaches Lua as false, as JSON false does (editor_data.c push_json): the entry's
              * metatable keeps the null's name, and fixed_read tells it from a false. A false is read. */
             "local read = yfm.project.read('null-mod')\n"
             "assert(read.decks.Teana.fixed == false, 'the null is false to Lua')\n"
             "assert(getmetatable(read.decks.Teana).__null.fixed == true, 'and its name is kept as a null')\n"
             "assert(dp:fixed_read(read.decks.Teana) == false, 'so it is not read')\n"
             "assert(dp:fixed_read({fixed = false}) == true, 'a false is read, as a weighted pool')\n"
             "assert(dp:fixed_why(1) == '\\\"fixed\\\" is not true', 'a quoted \"fixed\": ' .. tostring(dp:fixed_why(1)))\n"
             "assert(Pools.same(dp:pool(2, 'deck'), dp:disc_pool(2, 'deck')), 'the game leaves the entry out: the disc s deck')\n"
             "assert(Pools.same(dp:pool(1, 'deck'), dp:disc_pool(1, 'deck')), 'for the quoted one too')\n"
             "assert(not dp:pool_changed(2, 'deck') and not dp:pool_changed(1, 'deck'), 'so nothing of them is changed')\n"
             "assert(not dp:unsaved(), 'and nothing is unsaved')\n"
             "assert(dp:save(yfm.project.save) == true, 'the save writes nothing of them')\n",
             argv[1]);

    L = luaL_newstate();
    {
        /* The libraries the port ships (it leaves out linit.c), as the editor's own state has them. */
        static const luaL_Reg libraries[] = {
            {LUA_GNAME, luaopen_base},          {LUA_STRLIBNAME, luaopen_string}, {LUA_TABLIBNAME, luaopen_table},
            {LUA_MATHLIBNAME, luaopen_math},    {LUA_UTF8LIBNAME, luaopen_utf8},  {LUA_COLIBNAME, luaopen_coroutine},
        };
        for (size_t i = 0; i < sizeof libraries / sizeof libraries[0]; i++) {
            luaL_requiref(L, libraries[i].name, libraries[i].func, 1);
            lua_pop(L, 1);
        }
    }
    lua_getglobal(L, "yfm");
    if (!lua_istable(L, -1)) { lua_newtable(L); lua_setglobal(L, "yfm"); }
    lua_pop(L, 1);
    EditorData_Install(L);
    if (luaL_dostring(L, script) != LUA_OK) fail("the editor's Save", lua_tostring(L, -1));
    if (luaL_dostring(L, fusion_script) != LUA_OK) fail("the editor's fusions", lua_tostring(L, -1));
    if (luaL_dostring(L, nulls_script) != LUA_OK) fail("the editor's nulls and decks", lua_tostring(L, -1));
    lua_close(L);

    after = whole(path);
    if (!after) fail("the saved file", "it is gone");
    else {
        pool = pool_in(after, "drops", "Simon Muran", "pow", &keep);
        if (!pool) fail("the saved pool", "there is none");
        else {
            /* The card the disc lacks kept by name, and card 3's new weight, which 2048 is scaled from. */
            if (Json_Number(Json_Member(pool, "New Card"), -1) != 100)
                fail("the saved pool keeps the card the disc lacks", "New Card is not 100");
            if (Json_Number(Json_Member(pool, "Card 3"), -1) != 700)
                fail("the saved pool has the new weight", "Card 3 is not 700");
        }
        if (keep) Json_Free(keep);
    }
    /* B: the entries the game leaves out are kept as the file had them (Save writes nothing of them:
     * their cards are not the game's pools), value for value. Not byte for byte: the writer lays a
     * whole file out as _format does (json_write.c), and "decks" here is over 110 characters, so
     * it goes one entry a line. */
    after = whole(deck_path);
    if (!after || !deck_before) fail("the deck file", "it is gone");
    else {
        JsonDocument *was = parse_json(deck_before), *is = parse_json(after);
        if (!was || !is) fail("the deck mod.json", "it does not parse");
        else {
            const JsonValue *old_decks = Json_Member(Json_Root(was), "decks");
            const JsonValue *new_decks = Json_Member(Json_Root(is), "decks");
            if (!old_decks || !new_decks) fail("the deck mod.json", "there is no \"decks\"");
            else {
                if (Json_Count(new_decks) != Json_Count(old_decks))
                    fail("the deck mod.json", "an entry was dropped or added");
                for (const JsonValue *entry = Json_At(old_decks, 0); entry; entry = Json_Next(entry)) {
                    const JsonValue *kept = Json_Member(new_decks, Json_Name(entry));
                    if (!kept || !same_json(entry, kept)) fail("the deck mod.json", Json_Name(entry));
                }
            }
            Json_Free(is);
            Json_Free(was);
        }
    }
    free(deck_before);
    free(after);

    /* --- equips: the editor's equips through the real writer ------------------- */
    /* The disc has Dark Hole (4) fitting monster 1 only. The editor adds it to 2 and takes it from 1. */
    before = whole(path);
    snprintf(script, sizeof script,
             "local folder = '%s'" "\n"
             "local Project = dofile(folder .. 'project.lua')" "\n"
             "local Names = dofile(folder .. 'names.lua')" "\n"
             "local Pools = dofile(folder .. 'pools.lua')" "\n"
             "local manifest = yfm.project.read('test-mod')\n"
             "assert(manifest, 'the mod.json is read')\n"
             "local pools = {count = 2, names = {[1] = \"Simon Muran\", [2] = \"Teana\"},\n"
             "               apply = Pools.apply, edit_for = Pools.edit_for, same = Pools.same, scaled = Pools.scaled,\n"
             "               disc = function(opponent, pool) return yfm.pools.disc(opponent, pool) end}\n"
             "local p = Project.new(yfm.cards, Names, \"test-mod\", \"Test\", manifest, pools)\n"
             "p:set_equip(%d, 2, true)\n"
             "p:set_equip(%d, 1, false)\n"
             "assert(p:equip_changed(%d, 2) and p:equip_changed(%d, 1), \"the pairs are changed\")\n"
             "local edits = p:equip_edits()\n"
             "assert(#edits == 1 and edits[1].card == %d, \"one entry, of the equip card\")\n"
             "local ok, why = p:save(yfm.project.save)\n"
             "assert(ok, \"the save writes: \" .. tostring(why))\n"
             "assert(#p:equip_edits() == 0, \"nothing of the equips is written again\")\n"
             "assert(not p:unsaved(), \"nothing is unsaved after the equips are saved\")\n"
             "local again = Project.new(yfm.cards, Names, \"test-mod\", \"Test\", yfm.project.read('test-mod'), pools)\n"
             "local edits_again = again:equip_edits()\n"
             "local function dump_entry(e) return '{card=' .. tostring(e.card) .. ' add=' .. table.concat(e.add or {}, ',') ..\n"
             "    ' remove=' .. table.concat(e.remove or {}, ',') .. '}' end\n"
             "local said = {}\n"
             "for _, e in ipairs(edits_again) do said[#said + 1] = dump_entry(e) end\n"
             "assert(#edits_again == 0, \"the saved mod, opened again, has nothing of the equips to write: \" .. table.concat(said, ' '))\n"
             "assert(not again:unsaved(), \"and nothing unsaved\")\n",
             argv[1], EQUIP_CARD, EQUIP_CARD, EQUIP_CARD, EQUIP_CARD, EQUIP_CARD);
    L = luaL_newstate();
    {
        static const luaL_Reg libraries[] = {
            {LUA_GNAME, luaopen_base},          {LUA_STRLIBNAME, luaopen_string}, {LUA_TABLIBNAME, luaopen_table},
            {LUA_MATHLIBNAME, luaopen_math},    {LUA_UTF8LIBNAME, luaopen_utf8},  {LUA_COLIBNAME, luaopen_coroutine},
        };
        for (size_t i = 0; i < sizeof libraries / sizeof libraries[0]; i++) {
            luaL_requiref(L, libraries[i].name, libraries[i].func, 1);
            lua_pop(L, 1);
        }
    }
    lua_getglobal(L, "yfm");
    if (!lua_istable(L, -1)) { lua_newtable(L); lua_setglobal(L, "yfm"); }
    lua_pop(L, 1);
    EditorData_Install(L);
    if (luaL_dostring(L, script) != LUA_OK) fail("the editor's Save of an equip", lua_tostring(L, -1));
    lua_close(L);

    after = whole(path);
    if (!after) fail("the saved file after the equips", "it is gone");
    else {
        char error[256];
        JsonDocument *document = Json_Parse(after, error, sizeof error);
        const JsonValue *equips = document ? Json_Member(Json_Root(document), "equips") : NULL;
        const JsonValue *entry = equips ? Json_At(equips, 0) : NULL;
        const JsonValue *add = entry ? Json_Member(entry, "add") : NULL;
        const JsonValue *remove = entry ? Json_Member(entry, "remove") : NULL;
        if (!document) fail("the saved file parses after the equips", error);
        else if (!entry) fail("the saved equips", "there is no entry");
        else {
            if (Json_Number(Json_Member(entry, "card"), -1) != EQUIP_CARD)
                fail("the entry names its equip card", "the card is not Dark Hole's");
            if (Json_Number(Json_At(add, 0), -1) != 2 || Json_At(add, 1))
                fail("the added monster", "add is not [2]");
            if (Json_Number(Json_At(remove, 0), -1) != 1 || Json_At(remove, 1))
                fail("the removed monster", "remove is not [1]");
        }
        if (document) Json_Free(document);
    }
    free(before);
    free(after);

    /* --- equips: the own entry is merged, not replaced whole (defect 1) -------- */
    /* Save adds 6 for Dark Hole; opened again, only 1 is taken out; Save. 6 must still fit (the own entry
     * kept it, and only the pair the screen changed is overridden), and 1 must not -- in one session too. */
    write_file(path,
               "{\n    \"id\": \"test-mod\",\n    \"name\": \"Test\",\n    \"equips\": []\n}\n");
    if (equip_script(argc, argv, "the own entry is merged, not replaced",
                     "local p = open()\n"
                     "p:set_equip(4, 6, true)\n"
                     "assert(p:save(yfm.project.save), 'the first save writes')\n"
                     "local q = open()\n"
                     "assert(q:equip_table()[4][6] == true, '6 fits after the first Save')\n"
                     "q:set_equip(4, 1, false)\n"
                     "assert(q:save(yfm.project.save), 'the second save writes')\n"
                     "local r = open()\n"
                     "assert(r:equip_table()[4][6] == true, '6 still fits after the second Save')\n"
                     "assert(r:equip_table()[4][1] == false, 'and 1 does not')\n"
                     "r:set_equip(4, 2, true)\n"
                     "assert(r:save(yfm.project.save), 'a third save')\n"
                     "r:set_equip(4, 1, true)\n"
                     "assert(r:save(yfm.project.save), 'the second save of one session')\n"
                     "assert(r:equip_table()[4][2] == true and r:equip_table()[4][1] == true,\n"
                     "       'both Saves of the session are kept')\n"
                     "local s = open()\n"
                     "assert(s:equip_table()[4][6] == true and s:equip_table()[4][1] == true and\n"
                     "       s:equip_table()[4][2] == true, 'and re-opened they are all there')\n")) {
        after = whole(path);
        if (!after) fail("the saved file after the merge", "it is gone");
        else if (!equips_in(after, &keep)) fail("the saved equips after the merge", "there are none");
        else {
            const JsonValue *entries = Json_Member(Json_Root(keep), "equips"), *entry = Json_At(entries, 0);
            if (!entry || Json_Number(Json_Member(entry, "card"), -1) != EQUIP_CARD || Json_At(entries, 1))
                fail("one own entry of the card", "the file is not one entry of Dark Hole");
            else if (Json_Number(Json_At(Json_Member(entry, "add"), 0), -1) != 2 ||
                     Json_Number(Json_At(Json_Member(entry, "add"), 1), -1) != 6 || Json_At(Json_Member(entry, "add"), 2))
                fail("the own entry's adds", "add is not [2, 6]");
            else if (Json_At(Json_Member(entry, "remove"), 0)) fail("the own entry's removes", "remove is not empty");
            Json_Free(keep);
        }
        free(after);
    }

    /* --- equips: a hand-written own entry is merged too (defect 2) ------------ */
    /* The file ends with {"card": 4, "add": [6], "remove": [7]}, written by hand; the screen changes only 4-1.
     * After Save and re-open 6 fits, 7 does not (the disc's answer, since the own entry's remove of 7 is now
     * what the disc says), and 1 is changed. */
    write_file(path,
               "{\n    \"id\": \"test-mod\",\n    \"name\": \"Test\",\n"
               "    \"equips\": [{\"card\": 4, \"add\": [6], \"remove\": [7]}]\n}\n");
    if (equip_script(argc, argv, "a hand-written own entry is merged",
                     "local p = open()\n"
                     "assert(p:equip_table()[4][6] == true and p:equip_table()[4][7] == false,\n"
                     "       'the hand-written entry decides')\n"
                     "p:set_equip(4, 1, false)\n"
                     "assert(p:save(yfm.project.save), 'the save writes')\n"
                     "local q = open()\n"
                     "assert(q:equip_table()[4][6] == true, '6 still fits')\n"
                     "assert(q:equip_table()[4][7] ~= true, '7 does not')\n"
                     "assert(q:equip_table()[4][1] == false, 'and 1 is changed')\n")) {
        after = whole(path);
        if (!after) fail("the saved file after the hand-written entry", "it is gone");
        else if (!equips_in(after, &keep)) fail("the saved equips after the hand-written entry", "there are none");
        else {
            const JsonValue *entries = Json_Member(Json_Root(keep), "equips"), *entry = Json_At(entries, 0);
            if (!entry || Json_At(entries, 1) ||
                Json_Number(Json_At(Json_Member(entry, "add"), 0), -1) != 6 ||
                Json_Number(Json_At(Json_Member(entry, "remove"), 0), -1) != 1 ||
                Json_At(Json_Member(entry, "remove"), 1))
                fail("the merged entry", "the file is not one entry of 4, add [6], remove [1]");
            Json_Free(keep);
        }
        free(after);
    }

    /* --- equips: a type entry is not the editor's own (fix 1) ------------------ */
    /* The file's entry {"card": 4, "add": ["Warrior"], "remove": []} is hand-written: the editor's changes
     * go in a new own entry after it, and it stays byte for byte -- never read as a card 3 add. */
    write_file(path,
               "{\n    \"id\": \"test-mod\",\n    \"name\": \"Test\",\n"
               "    \"equips\": [{\"card\": 4, \"add\": [\"Warrior\"], \"remove\": []}]\n}\n");
    if (equip_script(argc, argv, "a type entry is not the editor's own",
                     "local p = open()\n"
                     "p:set_equip(4, 6, true)\n"
                     "assert(p:save(yfm.project.save), 'the save writes')\n"
                     "local q = open()\n"
                     "assert(#q:equip_edits() == 0 and not q:unsaved(), 'nothing more is written')\n")) {
        after = whole(path);
        if (!after) fail("the saved file after the type entry", "it is gone");
        else if (!equips_in(after, &keep)) fail("the saved equips after the type entry", "there are none");
        else {
            const JsonValue *entries = Json_Member(Json_Root(keep), "equips");
            const JsonValue *type_entry = Json_At(entries, 0), *own = Json_At(entries, 1);
            const JsonValue *type_add = type_entry ? Json_Member(type_entry, "add") : NULL;
            if (!type_entry || Json_Number(Json_Member(type_entry, "card"), -1) != EQUIP_CARD ||
                strcmp(Json_String(Json_At(type_add, 0), ""), "Warrior") != 0 || Json_At(type_add, 1) ||
                Json_Member(type_entry, "remove") == NULL || Json_At(Json_Member(type_entry, "remove"), 0))
                fail("the type entry stays byte for byte", "the first entry is not {\"card\": 4, \"add\": [\"Warrior\"], "
                     "\"remove\": []}");
            if (!own || Json_Number(Json_Member(own, "card"), -1) != EQUIP_CARD ||
                Json_Number(Json_At(Json_Member(own, "add"), 0), -1) != 6 || Json_At(Json_Member(own, "add"), 1) ||
                Json_At(entries, 2))
                fail("the editor's entry after it", "there is no last entry of Dark Hole adding 6");
            Json_Free(keep);
        }
        free(after);
    }

    /* --- equips: an entry with nothing left is taken away (defect 3) ---------- */
    /* A change undone leaves the own entry empty: it is removed from the file, not left as
     * {"card": 4, "add": [], "remove": []} -- the file's existing empty entry too. */
    write_file(path,
               "{\n    \"id\": \"test-mod\",\n    \"name\": \"Test\",\n"
               "    \"equips\": [{\"card\": 4, \"add\": [], \"remove\": []}]\n}\n");
    if (equip_script(argc, argv, "an emptied own entry is taken away",
                     "local p = open()\n"
                     "p:set_equip(4, 6, true)\n"
                     "assert(p:save(yfm.project.save), 'the change is saved')\n"
                     "local q = open()\n"
                     "assert(q:equip_table()[4][6] == true, 'the change is the file\\'s')\n"
                     "q:set_equip(4, 6, nil)\n"
                     "assert(q:save(yfm.project.save), 'the undo is saved')\n"
                     "local r = open()\n"
                     "assert(r:written_equip(4) == nil, 'no own entry of 4 is left')\n"
                     "assert(r:equip_table()[4][6] ~= true, 'and 6 is the disc\\'s answer again')\n")) {
        after = whole(path);
        if (!after) fail("the saved file after the undo", "it is gone");
        else {
            JsonDocument *document = parse_json(after);
            const JsonValue *entries = document ? Json_Member(Json_Root(document), "equips") : NULL;
            if (!document) fail("the saved file parses after the undo", "it does not");
            else if (entries && Json_At(entries, 0)) fail("the emptied entry is gone", "an entry of 4 is left");
            if (document) Json_Free(document);
        }
        free(after);
    }

    /* The saved mod.json now has the editor's entry for Dark Hole (add [2], remove [1]). A mod.json with
     * entries the editor does not own is written over it, and each check below saves once through the
     * real writer (editor/project.lua -> editor_data.c -> mod_project.c) and reads the file back. */
    write_file(path,
               "{\n"
               "    \"id\": \"test-mod\",\n"
               "    \"name\": \"Test\",\n"
               "    \"equips\": [\n"
               "        {\"card\": 4, \"add\": [\"Dragon\"]},\n"
               "        {\"card\": 5, \"bonus\": 300}\n"
               "    ]\n"
               "}\n");
    /* A type entry is not the editor's own: a Save that changes nothing writes nothing, and the
     * entry is the file's byte for byte. The editor's own entry of Dark Hole is written after it. */
    before = whole(path);
    snprintf(script, sizeof script,
             "local folder = '%s'" "\n"
             "local Project = dofile(folder .. 'project.lua')" "\n"
             "local Names = dofile(folder .. 'names.lua')" "\n"
             "local Pools = dofile(folder .. 'pools.lua')" "\n"
             "local pools = {count = 2, names = {[1] = \"Simon Muran\", [2] = \"Teana\"},\n"
             "               apply = Pools.apply, edit_for = Pools.edit_for, same = Pools.same, scaled = Pools.scaled,\n"
             "               disc = function(opponent, pool) return yfm.pools.disc(opponent, pool) end}\n"
             "local function open()\n"
             "    return Project.new(yfm.cards, Names, \"test-mod\", \"Test\", yfm.project.read('test-mod'), pools)\n"
             "end\n"
             "local p = open()\n"
             "assert(#p:equip_edits() == 0, 'a type entry is no edit')\n"
             "p:set_equip(%d, 2, true)\n"
             "local ok, why = p:save(yfm.project.save)\n"
             "assert(ok, 'the save writes: ' .. tostring(why))\n"
             "local again = open()\n"
             "assert(#again:equip_edits() == 0 and not again:unsaved(), 'the saved entry is not written again')\n",
             argv[1], EQUIP_CARD);
    if (run_script("the editor's Save with a type entry", script)) {
        after = whole(path);
        if (!after) fail("the saved file after the type entry", "it is gone");
        else if (!equips_in(after, &keep)) fail("the saved equips after the type entry", "there are none");
        else {
            const JsonValue *entries = Json_Member(Json_Root(keep), "equips");
            const JsonValue *type = Json_At(entries, 0), *bonus = Json_At(entries, 1), *own = Json_At(entries, 2);
            if (!type || Json_Number(Json_Member(type, "card"), -1) != EQUIP_CARD ||
                !Json_Member(type, "add") || Json_Member(type, "remove"))
                fail("a type entry stays byte for byte", "the first entry is not {\"card\": 4, \"add\": [\"Dragon\"]}");
            if (!bonus || Json_Number(Json_Member(bonus, "bonus"), -1) != 300)
                fail("and the bonus entry", "the second entry is not {\"card\": 5, \"bonus\": 300}");
            if (!own || Json_Number(Json_Member(own, "card"), -1) != EQUIP_CARD || Json_At(entries, 3))
                fail("the editor's entry after them", "there is no last entry of Dark Hole");
            Json_Free(keep);
        }
        free(after);
    }
    free(before);

    /* Taking out a pair only the file added: the file's add stays, and the editor's remove after it takes
     * the pair away -- after Save and re-open the pair does not fit. */
    write_file(path,
               "{\n    \"id\": \"test-mod\",\n    \"name\": \"Test\",\n"
               "    \"equips\": [{\"card\": 4, \"add\": [2]}]\n}\n");
    snprintf(script, sizeof script,
             "local folder = '%s'" "\n"
             "local Project = dofile(folder .. 'project.lua')" "\n"
             "local Names = dofile(folder .. 'names.lua')" "\n"
             "local Pools = dofile(folder .. 'pools.lua')" "\n"
             "local pools = {count = 2, names = {[1] = \"Simon Muran\", [2] = \"Teana\"},\n"
             "               apply = Pools.apply, edit_for = Pools.edit_for, same = Pools.same, scaled = Pools.scaled,\n"
             "               disc = function(opponent, pool) return yfm.pools.disc(opponent, pool) end}\n"
             "local function open()\n"
             "    return Project.new(yfm.cards, Names, \"test-mod\", \"Test\", yfm.project.read('test-mod'), pools)\n"
             "end\n"
             "local p = open()\n"
             "assert(p:equip_table()[%d][2] == true, 'the file adds 2')\n"
             "p:set_equip(%d, 2, false)\n"
             "local edits = p:equip_edits()\n"
             "assert(#edits == 1 and #edits[1].add == 0 and edits[1].remove[1] == 2, 'written as a remove of 2')\n"
             "local ok, why = p:save(yfm.project.save)\n"
             "assert(ok, 'the save writes: ' .. tostring(why))\n"
             "local again = open()\n"
             "assert(again:equip_table()[%d][2] == false, 'after Save and re-open the pair does not fit')\n",
             argv[1], EQUIP_CARD, EQUIP_CARD, EQUIP_CARD);
    run_script("the editor's Save of a pair taken out", script);

    /* As on the disc of a pair the file changed: the disc's answer is written back, and is the answer
     * after re-open. */
    write_file(path,
               "{\n    \"id\": \"test-mod\",\n    \"name\": \"Test\",\n"
               "    \"equips\": [{\"card\": 4, \"remove\": [1]}]\n}\n");
    snprintf(script, sizeof script,
             "local folder = '%s'" "\n"
             "local Project = dofile(folder .. 'project.lua')" "\n"
             "local Names = dofile(folder .. 'names.lua')" "\n"
             "local Pools = dofile(folder .. 'pools.lua')" "\n"
             "local pools = {count = 2, names = {[1] = \"Simon Muran\", [2] = \"Teana\"},\n"
             "               apply = Pools.apply, edit_for = Pools.edit_for, same = Pools.same, scaled = Pools.scaled,\n"
             "               disc = function(opponent, pool) return yfm.pools.disc(opponent, pool) end}\n"
             "local function open()\n"
             "    return Project.new(yfm.cards, Names, \"test-mod\", \"Test\", yfm.project.read('test-mod'), pools)\n"
             "end\n"
             "local p = open()\n"
             "assert(p:equip_table()[%d][1] == false, 'the file removes 1, which the disc fits')\n"
             "p:set_equip(%d, 1, nil)\n"
             "assert(p:equip_table()[%d][1] == true, 'the screen puts it back')\n"
             "local edits = p:equip_edits()\n"
             "assert(#edits == 1 and edits[1].add[1] == 1 and #edits[1].remove == 0, 'written as an add of 1')\n"
             "local ok, why = p:save(yfm.project.save)\n"
             "assert(ok, 'the save writes: ' .. tostring(why))\n"
             "local again = open()\n"
             "assert(again:equip_table()[%d][1] == true, 'after Save and re-open the disc answer')\n",
             argv[1], EQUIP_CARD, EQUIP_CARD, EQUIP_CARD, EQUIP_CARD);
    run_script("the editor's Save of a pair put back", script);

    /* A bonus entry is kept when its card is edited, and Save twice writes the same bytes. */
    write_file(path,
               "{\n    \"id\": \"test-mod\",\n    \"name\": \"Test\",\n"
               "    \"equips\": [{\"card\": 4, \"bonus\": 300}]\n}\n");
    snprintf(script, sizeof script,
             "local folder = '%s'" "\n"
             "local Project = dofile(folder .. 'project.lua')" "\n"
             "local Names = dofile(folder .. 'names.lua')" "\n"
             "local Pools = dofile(folder .. 'pools.lua')" "\n"
             "local pools = {count = 2, names = {[1] = \"Simon Muran\", [2] = \"Teana\"},\n"
             "               apply = Pools.apply, edit_for = Pools.edit_for, same = Pools.same, scaled = Pools.scaled,\n"
             "               disc = function(opponent, pool) return yfm.pools.disc(opponent, pool) end}\n"
             "local function open()\n"
             "    return Project.new(yfm.cards, Names, \"test-mod\", \"Test\", yfm.project.read('test-mod'), pools)\n"
             "end\n"
             "local p = open()\n"
             "p:set_equip(%d, 2, true)\n"
             "local ok, why = p:save(yfm.project.save)\n"
             "assert(ok, 'the save writes: ' .. tostring(why))\n"
             "local ok2, why2 = p:save(yfm.project.save)\n"
             "assert(ok2, 'the second save writes: ' .. tostring(why2))\n",
             argv[1], EQUIP_CARD);
    if (run_script("the editor's Save twice", script)) {
        after = whole(path);
        if (!after) fail("the saved file after a second Save", "it is gone");
        else if (!equips_in(after, &keep)) fail("the saved equips after a second Save", "there are none");
        else {
            const JsonValue *entries = Json_Member(Json_Root(keep), "equips");
            const JsonValue *bonus = Json_At(entries, 0), *own = Json_At(entries, 1);
            if (!bonus || Json_Number(Json_Member(bonus, "bonus"), -1) != 300 ||
                Json_Number(Json_Member(bonus, "card"), -1) != EQUIP_CARD)
                fail("the bonus entry of the edited card is kept",
                     "the first entry is not {\"card\": 4, \"bonus\": 300}");
            if (!own || Json_Number(Json_Member(own, "card"), -1) != EQUIP_CARD)
                fail("and the editor's after it", "there is no entry of Dark Hole after it");
            if (Json_At(entries, 2)) fail("Save twice writes one entry", "there is more than the file's and the editor's");
            Json_Free(keep);
        }
        free(after);
    }

    /* --- equips: the own entry is the latest that can speak for the card (own_at) --- */
    /* A file entry adds 7 for Dark Hole, and an entry after it removes 7; the screen makes 4/2 fit. 7 must
     * still not fit after Save and reopen: the own entry is the card's latest (a later entry of the card is no
     * own entry), and the editor's entry goes last, after both. */
    if (equip_session(argc, argv, "the own entry is the latest, not the first",
                      path, "{\n    \"id\": \"test-mod\",\n    \"name\": \"Test\",\n"
                      "    \"equips\": [{\"card\": 4, \"add\": [7], \"remove\": []}, {\"card\": 4, \"remove\": [7]}]\n}\n",
                      "local p = open()\n"
                      "assert(p:equip_table()[4][7] ~= true, 'the file removes 7 after it adds it')\n"
                      "p:set_equip(4, 2, true)\n"
                      "assert(p:save(yfm.project.save), 'the save writes')\n"
                      "check(p, 'save 1')\n"
                      "local q = open()\n"
                      "assert(q:equip_table()[4][7] ~= true, 'after Save and re-open 7 does not fit')\n"
                      "assert(q:equip_table()[4][2] == true, 'and 2 fits')\n"
                      "local file = yfm.project.read('test-mod').equips\n"
                      "assert(#file == 3, 'the two old entries and the editor\\'s: ' .. #file)\n"
                      "assert(#(file[1].add or {}) == 1 and file[1].add[1] == 7, 'the old add of 7 is still there: ' .. dump(file[1]))\n"
                      "assert(#(file[2].remove or {}) == 1 and file[2].remove[1] == 7, 'and the old remove of 7: ' .. dump(file[2]))\n"
                      "assert(p:written_equip(4) == #file, 'the own entry is the last: ' .. tostring(p:written_equip(4)))\n"))

    /* The same, the file's second entry under a setting: a gated entry is no answer, but it is an entry of the
     * card after the first, so the first is no own entry either. The mod declares the setting: a "setting" it
     * does not declare (or a "value" that is not a number) is warned of and the entry used (mods.c entry_used),
     * so it is no gate. */
    if (equip_session(argc, argv, "a gated later entry is no own entry",
                      path, "{\n    \"id\": \"test-mod\",\n    \"name\": \"Test\",\n"
                      "    \"settings\": [{\"key\": \"hard_only\", \"type\": \"bool\"}],\n"
                      "    \"equips\": [{\"card\": 4, \"add\": [7], \"remove\": []}, "
                      "{\"card\": 4, \"remove\": [7], \"setting\": \"hard_only\", \"value\": 1}]\n}\n",
                      "local p = open()\n"
                      "p:set_equip(4, 2, true)\n"
                      "assert(p:save(yfm.project.save), 'the save writes')\n"
                      "check(p, 'save 1')\n"
                      "local q = open()\n"
                      "assert(q:equip_table()[4][7] == true, 'after Save and re-open 7 still fits: the first entry stayed')\n"
                      "local file = yfm.project.read('test-mod').equips\n"
                      "assert(#(file[2].remove or {}) == 1 and file[2].setting == 'hard_only',\n"
                      "       'the gated entry is kept: ' .. dump(file[2]))\n"
                      "assert(p:written_equip(4) == #file, 'the own entry is the last: ' .. tostring(p:written_equip(4)))\n"))

    /* And with the file's second entry a "replace": no own entry is merged into, the replace stays before the
     * editor's entry, and after Save and reopen it says what it said (1 does not fit), the own entry after it. */
    if (equip_session(argc, argv, "a later replace entry is no own entry",
                      path, "{\n    \"id\": \"test-mod\",\n    \"name\": \"Test\",\n"
                      "    \"equips\": [{\"card\": 4, \"add\": [7], \"remove\": []}, {\"card\": 4, \"replace\": true}]\n}\n",
                      "local p = open()\n"
                      "assert(p:written_equip(4) == nil, 'no own entry before the replace')\n"
                      "p:set_equip(4, 2, true)\n"
                      "assert(p:save(yfm.project.save), 'the save writes')\n"
                      "check(p, 'save 1')\n"
                      "local q = open()\n"
                      "assert(q:equip_table()[4][1] ~= true, 'after Save and re-open 1 does not fit: the replace came first')\n"
                      "assert(q:equip_table()[4][2] == true, 'and 2 fits: the own entry is after it')\n"
                      "local file = yfm.project.read('test-mod').equips\n"
                      "assert(file[2].replace == true, 'the replace entry is kept: ' .. dump(file[2]))\n"
                      "assert(p:written_equip(4) == #file, 'the own entry is the last: ' .. tostring(p:written_equip(4)))\n"))

    /* A key written twice is never the editor's own entry: the game reads one, the screen another. The entry
     * stays in the file as it was (both "add"s are there), and the edit is a new own entry after it. */
    if (equip_session(argc, argv, "a key written twice is no own entry",
                      path, "{\n    \"id\": \"test-mod\",\n    \"name\": \"Test\",\n"
                      "    \"equips\": [{\"card\": 4, \"add\": [2], \"add\": [3], \"remove\": []}]\n}\n",
                      "local p = open()\n"
                      "assert(p:written_equip(4) == nil, 'the doubled entry is not the own one')\n"
                      "p:set_equip(4, 6, true)\n"
                      "assert(p:save(yfm.project.save), 'the save writes')\n"
                      "check(p, 'save 1')\n"
                      "local file = yfm.project.read('test-mod').equips\n"
                      "assert(#file == 2 and file[1].card == 4, 'the doubled entry is still first: ' .. dump(file))\n"
                      "local order = getmetatable(file[1]).__order\n"
                      "local adds = 0 for _, name in ipairs(order or {}) do if name == 'add' then adds = adds + 1 end end\n"
                      "assert(adds == 2, 'with both of its adds, as the file has them: ' .. tostring(adds))\n"
                      "assert(p:written_equip(4) == 2, 'the own entry is the last: ' .. tostring(p:written_equip(4)))\n"))

    /* Three Saves in a row in one session, an unreadable entry first: it keeps its place, and after each Save
     * the project is what opening gives -- with one own entry at the end, no more. */
    if (equip_session(argc, argv, "three Saves in one session",
                      path, "{\n    \"id\": \"test-mod\",\n    \"name\": \"Test\",\n"
                      "    \"equips\": [{\"bogus\": 1, \"card\": 4}, {\"card\": 4, \"add\": [5], \"remove\": []}]\n}\n",
                      "local p = open()\n"
                      "for i, change in ipairs({{4, 2, true}, {4, 1, false}, {4, 3, true}}) do\n"
                      "    p:set_equip(change[1], change[2], change[3])\n"
                      "    assert(p:save(yfm.project.save), 'save ' .. i)\n"
                      "    check(p, 'save ' .. i)\n"
                      "    local file = yfm.project.read('test-mod').equips\n"
                      "    assert(file[1].bogus == 1, 'the unreadable entry is first: ' .. dump(file[1]))\n"
                      "    local own = 0\n"
                      "    for _, entry in ipairs(file) do\n"
                      "        if entry.card == 4 and entry.add and entry.remove and not entry.setting then own = own + 1 end\n"
                      "    end\n"
                      "    assert(own == 1, 'one own entry of the editor, the hand-written one replaced: ' .. own)\n"
                      "    assert(p:written_equip(4) == #file, 'the own entry is the last: ' .. tostring(p:written_equip(4)))\n"
                      "end\n"
                      "assert(#p:equip_edits() == 0, 'and nothing more to write')\n"))

    /* Undo everything and Save: the own entry is gone, and nothing is written in its place. */
    if (equip_session(argc, argv, "undoing everything takes the own entry away",
                      path, "{\n    \"id\": \"test-mod\",\n    \"name\": \"Test\",\n    \"equips\": []\n}\n",
                      "local p = open()\n"
                      "p:set_equip(4, 6, true)\n"
                      "assert(p:save(yfm.project.save), 'the change is saved')\n"
                      "check(p, 'save 1')\n"
                      "assert(p:written_equip(4) ~= nil, 'the own entry is there')\n"
                      "p:set_equip(4, 6, nil)\n"
                      "assert(p:save(yfm.project.save), 'the undo is saved')\n"
                      "check(p, 'save 2')\n"
                      "assert(p:written_equip(4) == nil, 'no own entry of 4 is left')\n"
                      "local file = yfm.project.read('test-mod').equips\n"
                      "assert(file == nil or #file == 0, 'and nothing is written in its place: ' .. dump(file or {}))\n"))

    /* --- the screen shows what Save writes ------------------------------------ */
    /* For a set of mod files and clicks: the rows and their "mod" marks before Save are what Save leaves (and
     * what a freshly opened mod shows: check); nothing is unsaved after Save; a second Save writes the same
     * file. The clicks put the screen's answer back to what the disc says of a pair the own entry changed, so
     * the own entry is dropped and written no more -- yet before Save the old own entry still decided it. */
    if (equip_session(argc, argv, "the screen shows what Save writes",
                      path, "{\n    \"id\": \"test-mod\",\n    \"name\": \"Test\",\n"
                      "    \"equips\": [{\"card\": 4, \"add\": [6], \"remove\": [1]}]\n}\n",
                      "local p = open()\n"
                      "assert(p:equip_table()[4][1] == false and p:equip_table()[4][6] == true, 'the own entry decides')\n"
                      "p:set_equip(4, 1, nil)\n"
                      "local before = shown(p)\n"
                      "assert(p:save(yfm.project.save), 'the save writes')\n"
                      "check(p, 'save 1')\n"
                      "assert(shown(p) == before, 'the rows before Save are what Save leaves: before ' .. before ..\n"
                      "       ' after ' .. shown(p))\n"
                      "local file = dump(yfm.project.read('test-mod'))\n"
                      "assert(p:save(yfm.project.save), 'a second save writes')\n"
                      "assert(dump(yfm.project.read('test-mod')) == file, 'and writes the same file')\n"
                      "check(p, 'save 2')\n"
                      "assert(#p:equip_edits() == 0 and not p:unsaved(), 'nothing more is written')\n"))

    /* An entry with nothing left and no own entry is not emitted: a screen edit that ends where the
     * disc already is leaves no entry. */
    if (equip_session(argc, argv, "a screen edit that changes nothing writes no entry",
                      path, "{\n    \"id\": \"test-mod\",\n    \"name\": \"Test\",\n    \"equips\": []\n}\n",
                      "local p = open()\n"
                      "p:set_equip(4, 1, false)\n"
                      "assert(p:equip_table()[4][1] == false, 'the screen takes 1 out')\n"
                      "p:set_equip(4, 1, true)\n"
                      "assert(p:equip_table()[4][1] == true, 'and puts it back')\n"
                      "local edits = p:equip_edits()\n"
                      "assert(#edits == 0, 'no entry with nothing left: ' .. dump(edits))\n"
                      "assert(p:save(yfm.project.save), 'the save writes')\n"
                      "check(p, 'save 1')\n"))

    /* --- fusions: the editor's fusions through the real writer ----------------- */
    /* The disc fuses 1 + 2 = 3. The editor takes that away and fuses 1 + 3 = 5. */
    snprintf(script, sizeof script,
             "local folder = '%s'" "\n"
             "local Project = dofile(folder .. 'project.lua')" "\n"
             "local Names = dofile(folder .. 'names.lua')" "\n"
             "local Pools = dofile(folder .. 'pools.lua')" "\n"
             "local manifest = yfm.project.read('test-mod')\n"
             "assert(manifest, 'the mod.json is read')\n"
             "local pools = {count = 2, names = {[1] = \"Simon Muran\", [2] = \"Teana\"},\n"
             "               apply = Pools.apply, edit_for = Pools.edit_for, same = Pools.same, scaled = Pools.scaled,\n"
             "               disc = function(opponent, pool) return yfm.pools.disc(opponent, pool) end}\n"
             "local p = Project.new(yfm.cards, Names, \"test-mod\", \"Test\", manifest, pools)\n"
             "p:set_fusion(1, 2, nil)\n"
             "p:set_fusion(1, 3, 5)\n"
             "local edits = p:fusion_edits()\n"
             "assert(#edits > 0, \"the fusions are changed\")\n"
             "assert(p:unsaved(), \"the change is unsaved\")\n"
             "local ok, why = p:save(yfm.project.save)\n"
             "assert(ok, \"the save writes: \" .. tostring(why))\n"
             "assert(#p:fusion_edits() == 0, \"nothing of the fusions is written again\")\n"
             "assert(not p:unsaved(), \"nothing is unsaved after the fusions are saved\")\n",
             argv[1]);
    L = luaL_newstate();
    {
        static const luaL_Reg libraries[] = {
            {LUA_GNAME, luaopen_base},          {LUA_STRLIBNAME, luaopen_string}, {LUA_TABLIBNAME, luaopen_table},
            {LUA_MATHLIBNAME, luaopen_math},    {LUA_UTF8LIBNAME, luaopen_utf8},  {LUA_COLIBNAME, luaopen_coroutine},
        };
        for (size_t i = 0; i < sizeof libraries / sizeof libraries[0]; i++) {
            luaL_requiref(L, libraries[i].name, libraries[i].func, 1);
            lua_pop(L, 1);
        }
    }
    lua_getglobal(L, "yfm");
    if (!lua_istable(L, -1)) { lua_newtable(L); lua_setglobal(L, "yfm"); }
    lua_pop(L, 1);
    EditorData_Install(L);
    if (luaL_dostring(L, script) != LUA_OK) fail("the editor's Save of a fusion", lua_tostring(L, -1));
    lua_close(L);

    /* Re-opened: the saved file's entries are the mod's now, and nothing of them is written again. */
    snprintf(script, sizeof script,
             "local folder = '%s'" "\n"
             "local Project = dofile(folder .. 'project.lua')" "\n"
             "local Names = dofile(folder .. 'names.lua')" "\n"
             "local Pools = dofile(folder .. 'pools.lua')" "\n"
             "local pools = {count = 2, names = {[1] = \"Simon Muran\", [2] = \"Teana\"},\n"
             "               apply = Pools.apply, edit_for = Pools.edit_for, same = Pools.same, scaled = Pools.scaled,\n"
             "               disc = function(opponent, pool) return yfm.pools.disc(opponent, pool) end}\n"
             "local p = Project.new(yfm.cards, Names, \"test-mod\", \"Test\", yfm.project.read('test-mod'), pools)\n"
             "assert(#p:fusion_edits() == 0, \"the saved fusions are the file's, not written again\")\n",
             argv[1]);
    L = luaL_newstate();
    {
        static const luaL_Reg libraries[] = {
            {LUA_GNAME, luaopen_base},          {LUA_STRLIBNAME, luaopen_string}, {LUA_TABLIBNAME, luaopen_table},
            {LUA_MATHLIBNAME, luaopen_math},    {LUA_UTF8LIBNAME, luaopen_utf8},  {LUA_COLIBNAME, luaopen_coroutine},
        };
        for (size_t i = 0; i < sizeof libraries / sizeof libraries[0]; i++) {
            luaL_requiref(L, libraries[i].name, libraries[i].func, 1);
            lua_pop(L, 1);
        }
    }
    lua_getglobal(L, "yfm");
    if (!lua_istable(L, -1)) { lua_newtable(L); lua_setglobal(L, "yfm"); }
    lua_pop(L, 1);
    EditorData_Install(L);
    if (luaL_dostring(L, script) != LUA_OK) fail("the editor's Save of a fusion, opened again", lua_tostring(L, -1));
    lua_close(L);

    /* --- decks: the editor's decks through the real writer --------------------- */
    snprintf(script, sizeof script,
             "local folder = '%s'" "\n"
             "local Project = dofile(folder .. 'project.lua')" "\n"
             "local Names = dofile(folder .. 'names.lua')" "\n"
             "local Pools = dofile(folder .. 'pools.lua')" "\n"
             "local manifest = yfm.project.read('test-mod')\n"
             "assert(manifest, 'the mod.json is read')\n"
             "local pools = {count = 2, names = {[1] = \"Simon Muran\", [2] = \"Teana\"},\n"
             "               apply = Pools.apply, edit_for = Pools.edit_for, same = Pools.same, scaled = Pools.scaled,\n"
             "               disc = function(opponent, pool) return yfm.pools.disc(opponent, pool) end}\n"
             "local p = Project.new(yfm.cards, Names, \"test-mod\", \"Test\", manifest, pools)\n"
             "p:set_weight(1, \"deck\", 1, 64)\n"
             "assert(p:deck_changed(1), \"the deck is changed by the edit\")\n"
             "assert(p:unsaved(), \"the deck change is unsaved\")\n"
             "local ok, why = p:save(yfm.project.save)\n"
             "assert(ok, \"the save writes: \" .. tostring(why))\n"
             "assert(not p:unsaved(), \"nothing is unsaved after the deck is saved\")\n"
             "local again = Project.new(yfm.cards, Names, \"test-mod\", \"Test\", yfm.project.read('test-mod'), pools)\n"
             "assert(not again:unsaved(), \"nor when the saved mod is opened again\")\n",
             argv[1]);
    L = luaL_newstate();
    {
        static const luaL_Reg libraries[] = {
            {LUA_GNAME, luaopen_base},          {LUA_STRLIBNAME, luaopen_string}, {LUA_TABLIBNAME, luaopen_table},
            {LUA_MATHLIBNAME, luaopen_math},    {LUA_UTF8LIBNAME, luaopen_utf8},  {LUA_COLIBNAME, luaopen_coroutine},
        };
        for (size_t i = 0; i < sizeof libraries / sizeof libraries[0]; i++) {
            luaL_requiref(L, libraries[i].name, libraries[i].func, 1);
            lua_pop(L, 1);
        }
    }
    lua_getglobal(L, "yfm");
    if (!lua_istable(L, -1)) { lua_newtable(L); lua_setglobal(L, "yfm"); }
    lua_pop(L, 1);
    EditorData_Install(L);
    if (luaL_dostring(L, script) != LUA_OK) fail("the editor's Save of a deck", lua_tostring(L, -1));
    lua_close(L);

    if (failures) {
        printf("%d failure(s)\n", failures);
        return 1;
    }
    printf("editor save: ok\n");
    return 0;
}
