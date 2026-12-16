/* The in-game editor's Save, end to end: editor/project.lua reading a mod.json, changing a pool and
 * saving, through yfm.project.save (src/pc/platform/editor_data.c, the real C writer) and
 * ModProject_Merge (src/pc/mods/mod_project.c). The game's data and the player's folder are
 * stand-ins: the disc's cards are a few, and MEMORIES_USER_DIR is a folder made here.
 *
 *     memories_editor_save_test tests/pc/editor_save_test.c ... editor/   (the folder of the Lua) */
#include "pc/compat/fs.h" /* mkdir takes a mode on POSIX and not on Windows */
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

typedef struct CardDiscFacts {
    int attack, defense, level, type, attribute, star1, star2;
} CardDiscFacts;

int Cards_DiscFacts(int id, CardDiscFacts *facts)
{
    if (id < 1 || id > CARDS) return 0;
    memset(facts, 0, sizeof *facts);
    facts->attack = 1000;
    return 1;
}

int Cards_OnScreen(void) { return 0; }

/* The disc, as far as disc_fusions.c asks for it (linked in for editor_data.c's yfm.cards.fusions): this
 * test reads none of it, so no sector is ever read. */
int Memories_DiscFileInfo(const char *path, int *lba, unsigned *size)
{
    (void)path, (void)lba, (void)size;
    return -1;
}
int Memories_DiscReadSectors(int lba, int sectors, void *out) { (void)lba, (void)sectors, (void)out; return 0; }

const unsigned short *DiscPools_Row(int duelist, int pool)
{
    static unsigned short row[722]; /* the disc's CARD_COUNT weights, as the game reads it */
    (void)pool;
    if (duelist != 1) return NULL;
    memset(row, 0, sizeof row);
    for (int id = 1; id <= 4; id++) row[id - 1] = 512;
    return row;
}

int Duelists_Named(const char *name) { return strcmp(name, "Simon Muran") == 0 ? 1 : -1; }
const char *Duelists_Name(int duelist) { return duelist == 1 ? "Simon Muran" : "?"; }
/* 0 is no opponent, 1 to 39 the opponents, 40 "all" (disc_pools.h DUELISTS is 39). */
const char *const Tables_DuelistNames[41] = { [1] = "Simon Muran", [2] = "Teana", [40] = "all" };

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

/* The pool `duelist` has in `table` of the saved file, parsed (the caller frees it); NULL for none. */static const JsonValue *pool_in(const char *manifest, const char *table, const char *duelist, const char *pool,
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

int main(int argc, char **argv)
{
    char path[4096], mods[4096], folder[4096], script[8192], fusion_script[8192], nulls_script[8192];
    char fusion_folder[4096], fusion_path[4096];
    char null_folder[4096], null_path[4096];
    char deck_folder[4096], deck_path[4096], *deck_before;
    char *after;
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
    if (failures) {
        printf("%d failure(s)\n", failures);
        return 1;
    }
    printf("editor save: ok\n");
    return 0;
}
