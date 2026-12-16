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

int main(int argc, char **argv)
{
    char path[4096], mods[4096], folder[4096], script[8192];
    char *before, *after;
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
    remove(path); /* each run starts from the mod.json written below */
    mkdir(getenv("MEMORIES_USER_DIR") ? getenv("MEMORIES_USER_DIR") : "", 0777);
    mkdir(mods, 0777);
    mkdir(folder, 0777);

    /* A mod whose S/A-POW pool has a card the disc lacks, by name, and a disc card. */
    write_file(path,
               "{\n"
               "    \"id\": \"test-mod\",\n"
               "    \"name\": \"Test\",\n"
               "    \"drops\": {\n"
               "        \"Simon Muran\": {\"pow\": {\"New Card\": 100, \"3\": 512}}\n"
               "    }\n"
               "}\n");
    before = whole(path);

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
    free(before);
    free(after);
    if (failures) {
        printf("%d failure(s)\n", failures);
        return 1;
    }
    printf("editor save: ok\n");
    return 0;
}
