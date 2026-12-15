/* Tests for ModProject_Merge (mod_project.h). */
#include "pc/compat/fs.h"
#include "pc/mods/mod_project.h"
#include "pc/mods/json_write.h"
#include <stdio.h>
#include <string.h>

static int named(const char *name)
{
    if (strcmp(name, "Blue-Eyes") == 0) return 3;
    if (strcmp(name, "Caf\u00e9") == 0) return 12;
    return 0;
}

static int failures;

/* A duelist name met on the disc under another spelling: the disc adds a number, the file may not have it. */
static int same_duelist(const char *written, const char *duelist)
{
    size_t n = strlen(duelist);
    if (strcmp(written, duelist) == 0) return 1;
    return strncmp(written, duelist, n) == 0 && strncmp(written + n, " 2nd", 4) == 0;
}

/* Merges `old` with `cards` (and no pool) and compares the text, written out in full, with `expected`. */
static void check(const char *what, const char *old, const ModProjectCard *cards, int count, const char *name,
                  const char *expected)
{
    ModProject project;
    JsonText out = {0};
    char why[256] = "";
    int ok;
    project.id = "mod";
    project.name = name;
    project.cards = cards;
    project.count = count;
    project.card_named = named;
    project.pools = NULL;
    project.pool_count = 0;
    project.same_duelist = same_duelist;
    ok = ModProject_Merge(old, &project, &out, why, sizeof why);
    if (!ok) {
        printf("FAIL %s: refused (%s)\n", what, why);
        failures++;
    } else if (!out.text || strcmp(out.text, expected) != 0) {
        printf("FAIL %s:\n--- got ---\n%s\n--- want ---\n%s\n", what, out.text ? out.text : "(null)", expected);
        failures++;
    } else {
        JsonText again = {0};
        if (!ModProject_Merge(out.text, &project, &again, why, sizeof why) || strcmp(again.text, out.text) != 0) {
            printf("FAIL %s: merging again changed the text\n", what);
            failures++;
        }
        JsonText_Free(&again);
    }
    JsonText_Free(&out);
}

static void refuse(const char *what, const char *old, const ModProjectCard *cards, int count)
{
    ModProject project;
    JsonText out = {0};
    char why[256] = "";
    project.id = "mod";
    project.name = NULL;
    project.cards = cards;
    project.count = count;
    project.card_named = named;
    project.pools = NULL;
    project.pool_count = 0;
    project.same_duelist = same_duelist;
    if (ModProject_Merge(old, &project, &out, why, sizeof why)) {
        printf("FAIL %s: accepted\n", what);
        failures++;
    } else if (!strstr(why, "mod.json") && !strstr(why, "card")) {
        printf("FAIL %s: unclear reason (%s)\n", what, why);
        failures++;
    }
    JsonText_Free(&out);
}

/* Merges `old` with some pool edits and compares the text with `expected`, then merges again. */
static void check_pools(const char *what, const char *old, const ModProjectPool *pools, int pool_count,
                        const char *expected)
{
    ModProject project;
    JsonText out = {0}, again = {0};
    char why[256] = "";
    project.id = "mod";
    project.name = NULL;
    project.cards = NULL;
    project.count = 0;
    project.card_named = named;
    project.pools = pools;
    project.pool_count = pool_count;
    project.same_duelist = same_duelist;
    if (!ModProject_Merge(old, &project, &out, why, sizeof why)) {
        printf("FAIL %s: refused (%s)\n", what, why);
        failures++;
    } else if (!out.text || strcmp(out.text, expected) != 0) {
        printf("FAIL %s:\n--- got ---\n%s\n--- want ---\n%s\n", what, out.text ? out.text : "(null)", expected);
        failures++;
    } else if (!ModProject_Merge(out.text, &project, &again, why, sizeof why) ||
               strcmp(again.text, out.text) != 0) {
        printf("FAIL %s: merging again changed the text\n", what);
        failures++;
    }
    JsonText_Free(&again);
    JsonText_Free(&out);
}

/* Whether a merge with these pool edits is refused, with a reason. */
static void refuse_pools(const char *what, const char *old, const ModProjectPool *pools, int pool_count)
{
    ModProject project;
    JsonText out = {0};
    char why[256] = "";
    project.id = "mod";
    project.name = NULL;
    project.cards = NULL;
    project.count = 0;
    project.card_named = named;
    project.pools = pools;
    project.pool_count = pool_count;
    project.same_duelist = same_duelist;
    if (ModProject_Merge(old, &project, &out, why, sizeof why)) {
        printf("FAIL %s: accepted\n", what);
        failures++;
    } else if (!why[0]) {
        printf("FAIL %s: no reason\n", what);
        failures++;
    }
    JsonText_Free(&out);
}

int main(void)
{
    static const ModProjectCard none[] = { { 0, NULL } };
    static const ModProjectCard two[] = { { 2, "{}" } };
    static const ModProjectCard one[] = { { 1, "{\"name\": \"new\"}" } };
    static const ModProjectCard three[] = { { 3, "{\"attack\": 3000}" } };
    static const ModProjectCard seven[] = { { 7, "{\"level\": 4}" } };
    static const ModProjectCard five[] = { { 5, "{\"name\": \"five\"}" } };
    static const ModProjectCard twelve[] = { { 12, "{\"name\": \"Caf\\u00e9 \\\"quoted\\\"\"}" } };
    static const ModProjectCard bad_field[] = { { 1, "{\"colour\": \"red\"}" } };
    static const ModProjectCard bad_json[] = { { 1, "{\"name\": " } };
    static const ModProjectCard bad_id[] = { { 723, "{}" } };

    check("untouched", "{\"id\": \"m\", \"extra\": {\"a\": 1}, \"cards\": [{\"copy\": 2, \"notes\": \"n\"}, "
          "{\"replace\": 4, \"art\": \"x\"}], \"name\": \"M\"}", none, 0, NULL,
          "{\n"
          "    \"id\": \"m\",\n"
          "    \"extra\": {\n"
          "        \"a\": 1\n"
          "    },\n"
          "    \"cards\": [{\"copy\": 2, \"notes\": \"n\"}, {\"replace\": 4, \"art\": \"x\"}],\n"
          "    \"name\": \"M\"\n"
          "}\n");
    check("new mod", NULL, none, 0, "N",
          "{\n"
          "    \"id\": \"mod\",\n"
          "    \"name\": \"N\",\n"
          "    \"version\": \"1.0\",\n"
          "    \"cards\": []\n"
          "}\n");
    check("last field gone", "{\"id\": \"m\", \"cards\": [{\"replace\": 2, \"name\": \"old\"}]}", two, 1, NULL,
          "{\n"
          "    \"id\": \"m\"\n"
          "}\n");
    check("two entries", "{\"cards\": [{\"replace\": 1, \"name\": \"a\", \"notes\": \"n1\"}, "
          "{\"replace\": 1, \"description\": \"d\", \"art\": \"z\"}]}", one, 1, NULL,
          "{\n"
          "    \"cards\": [{\"replace\": 1, \"notes\": \"n1\"}, {\"replace\": 1, \"name\": \"new\", \"art\": \"z\"}]\n"
          "}\n");
    check("replace by name", "{\"cards\": [{\"replace\": \"Blue-Eyes\", \"name\": \"x\"}]}", three, 1, NULL,
          "{\n"
          "    \"cards\": [{\"replace\": \"Blue-Eyes\", \"attack\": 3000}]\n"
          "}\n");
    check("replace by number text", "{\"cards\": [{\"replace\": \"7\", \"name\": \"x\"}]}", seven, 1, NULL,
          "{\n"
          "    \"cards\": [{\"replace\": \"7\", \"level\": 4}]\n"
          "}\n");
    check("insert card 5", "{\"cards\": [{\"replace\": 3, \"x\": 1}, {\"copy\": 4}, {\"replace\": 9, \"y\": 2}]}",
          five, 1, NULL,
          "{\n"
          "    \"cards\": [{\"replace\": 3, \"x\": 1}, {\"replace\": 5, \"name\": \"five\"}, {\"copy\": 4}, "
          "{\"replace\": 9, \"y\": 2}]\n"
          "}\n");
    check("no cards member", "{\"id\": \"m\", \"name\": \"M\"}", five, 1, "New",
          "{\n"
          "    \"id\": \"m\",\n"
          "    \"name\": \"New\",\n"
          "    \"cards\": [{\"replace\": 5, \"name\": \"five\"}]\n"
          "}\n");
    check("accents and quotes", "{\"name\": \"x\", \"cards\": [{\"replace\": 12, \"notes\": \"n\"}]}", twelve, 1,
          "Caf\u00e9",
          "{\n"
          "    \"name\": \"Caf\u00e9\",\n"
          "    \"cards\": [{\"replace\": 12, \"name\": \"Caf\u00e9 \\\"quoted\\\"\", \"notes\": \"n\"}]\n"
          "}\n");
    check("empty cards kept", "{\"cards\": []}", none, 0, NULL, "{\n    \"cards\": []\n}\n");
    refuse("not JSON", "{\"cards\": [", none, 0);
    refuse("not an object", "[1, 2]", none, 0);
    refuse("cards not a list", "{\"cards\": 3}", none, 0);
    refuse("unknown field", "{}", bad_field, 1);
    refuse("bad fields text", "{}", bad_json, 1);
    refuse("id out of range", "{}", bad_id, 1);
    {
        static const ModProjectCard one[] = {{5, "{\"level\": 4}"}};
        check("a second \"cards\" is kept, the first is the one read",
              "{\"cards\": [{\"replace\": 5, \"level\": 2}], \"cards\": [7]}", one, 1, NULL,
              "{\n    \"cards\": [{\"replace\": 5, \"level\": 4}],\n    \"cards\": [7]\n}\n");
    }
    {
        static const ModProjectPool heishin_tec[] = { { "drops", "Heishin", "tec",
                                                         "{\"Shadow Spell\": 70, \"Dark Hole\": 10}" } };
        check_pools("a pool changed in place", "{\"drops\": {\"Heishin\": {\"pow\": {\"Summoned Skull\": 20}, "
                    "\"tec\": {\"Shadow Spell\": 64}}}}", heishin_tec, 1,
                    "{\n    \"drops\": {\n        \"Heishin\": {\"pow\": {\"Summoned Skull\": 20}, "
                    "\"tec\": {\"Shadow Spell\": 70, \"Dark Hole\": 10}}\n    }\n}\n");
    }
    {
        static const ModProjectPool new_pool[] = { { "drops", "Heishin", "bcd", "{\"Summoned Skull\": 5}" } };
        check_pools("a new pool goes at the end", "{\"drops\": {\"Heishin\": {\"pow\": {\"Summoned Skull\": 20}, "
                    "\"tec\": {\"Shadow Spell\": 64}}}}", new_pool, 1,
                    "{\n    \"drops\": {\n        \"Heishin\": {\"pow\": {\"Summoned Skull\": 20}, "
                    "\"tec\": {\"Shadow Spell\": 64}, \"bcd\": {\"Summoned Skull\": 5}}\n    }\n}\n");
    }
    {
        static const ModProjectPool new_pools[] = {
            { "drops", "Heishin", "tec", "{\"Shadow Spell\": 64}" },
            { "drops", "Heishin", "pow", "{\"Summoned Skull\": 20}" },
            { "drops", "Heishin", "bcd", "{\"Summoned Skull\": 5}" }
        };
        check_pools("new pools in the order pow, bcd, tec", "{\"drops\": {\"Heishin\": {\"notes\": 1}}}", new_pools,
                    3, "{\n    \"drops\": {\n        \"Heishin\": {\"notes\": 1, \"pow\": {\"Summoned Skull\": 20}, "
                    "\"bcd\": {\"Summoned Skull\": 5}, \"tec\": {\"Shadow Spell\": 64}}\n    }\n}\n");
    }
    {
        static const ModProjectPool away[] = { { "drops", "Heishin", "tec", "{}" } };
        check_pools("a pool taken away", "{\"drops\": {\"Heishin\": {\"pow\": {\"Summoned Skull\": 20}, "
                    "\"tec\": {\"Shadow Spell\": 64}}}}", away, 1,
                    "{\n    \"drops\": {\n        \"Heishin\": {\"pow\": {\"Summoned Skull\": 20}}\n    }\n}\n");
    }
    {
        static const ModProjectPool away[] = { { "drops", "Heishin", "pow", "{}" },
                                               { "drops", "Heishin", "tec", "{}" } };
        check_pools("a duelist with no pools is removed", "{\"id\": \"m\", \"drops\": {\"Heishin\": {\"pow\": "
                    "{\"Summoned Skull\": 20}, \"tec\": {\"Shadow Spell\": 64}}, \"Kaiba\": {\"pow\": "
                    "{\"Sonic Maid\": 40}}}}", away, 2,
                    "{\n    \"id\": \"m\",\n    \"drops\": {\n        \"Kaiba\": {\"pow\": {\"Sonic Maid\": 40}}\n"
                    "    }\n}\n");
    }
    {
        static const ModProjectPool away[] = { { "drops", "Heishin", "pow", "{}" } };
        check_pools("a table with no duelists is removed", "{\"id\": \"m\", \"drops\": {\"Heishin\": {\"pow\": "
                    "{\"Summoned Skull\": 20}}}}", away, 1, "{\n    \"id\": \"m\"\n}\n");
    }
    {
        static const ModProjectPool away[] = { { "drops", "Heishin", "pow", "{}" } };
        check_pools("an empty table that was there stays", "{\"id\": \"m\", \"drops\": {}}", away, 1,
                    "{\n    \"id\": \"m\",\n    \"drops\": {}\n}\n");
    }
    {
        static const ModProjectPool add[] = { { "drops", "Heishin", "pow", "{\"Summoned Skull\": 20}" } };
        check_pools("a missing table goes after cards", "{\"id\": \"m\", \"cards\": [], \"name\": \"M\"}", add, 1,
                    "{\n    \"id\": \"m\",\n    \"cards\": [],\n    \"drops\": {\n        \"Heishin\": {\"pow\": "
                    "{\"Summoned Skull\": 20}}\n    },\n    \"name\": \"M\"\n}\n");
        check_pools("a table after cards is not added twice", "{\"cards\": [], \"id\": \"m\", \"drops\": "
                    "{\"Kaiba\": {\"pow\": {\"Sonic Maid\": 40}}}}", add, 1,
                    "{\n    \"cards\": [],\n    \"id\": \"m\",\n    \"drops\": {\n        \"Kaiba\": {\"pow\": "
                    "{\"Sonic Maid\": 40}},\n        \"Heishin\": {\"pow\": {\"Summoned Skull\": 20}}\n    }\n}\n");
        check_pools("a missing table goes at the end without cards", "{\"id\": \"m\"}", add, 1,
                    "{\n    \"id\": \"m\",\n    \"drops\": {\n        \"Heishin\": {\"pow\": {\"Summoned Skull\": "
                    "20}}\n    }\n}\n");
        check_pools("a new mod gets its table after cards", NULL, add, 1,
                    "{\n    \"id\": \"mod\",\n    \"name\": \"\",\n    \"version\": \"1.0\",\n    \"cards\": [],\n"
                    "    \"drops\": {\n        \"Heishin\": {\"pow\": {\"Summoned Skull\": 20}}\n    }\n}\n");
    }
    {
        static const ModProjectPool add[] = { { "drops", "Kaiba", "pow", "{\"Sonic Maid\": 40}" } };
        check_pools("a new duelist goes at the end", "{\"drops\": {\"Heishin\": {\"pow\": {\"Summoned Skull\": "
                    "20}}, \"Rex\": {\"pow\": {\"Armored Lizard\": 30}}}}", add, 1,
                    "{\n    \"drops\": {\n        \"Heishin\": {\"pow\": {\"Summoned Skull\": 20}},\n        \"Rex\": "
                    "{\"pow\": {\"Armored Lizard\": 30}},\n        \"Kaiba\": {\"pow\": {\"Sonic Maid\": 40}}\n    "
                    "}\n}\n");
    }
    {
        static const ModProjectPool edit[] = { { "drops", "Jono 2nd", "pow", "{\"Thousand Dragon\": 20}" } };
        check_pools("another spelling keeps its place", "{\"drops\": {\"Heishin\": {\"pow\": {\"Summoned Skull\": "
                    "20}}, \"Jono 2nd\": {\"pow\": {\"Thousand Dragon\": 10}}, \"Kaiba\": {\"pow\": {\"Sonic Maid\": "
                    "40}}}}", edit, 1,
                    "{\n    \"drops\": {\n        \"Heishin\": {\"pow\": {\"Summoned Skull\": 20}},\n        "
                    "\"Jono 2nd\": {\"pow\": {\"Thousand Dragon\": 20}},\n        \"Kaiba\": {\"pow\": "
                    "{\"Sonic Maid\": 40}}\n    }\n}\n");
    }
    {
        static const ModProjectPool edit[] = { { "drops", "Jono", "pow", "{\"Winged Dragon #1\": 50}" } };
        check_pools("the file's spelling is kept for a pool added", "{\"drops\": {\"Jono 2nd\": {\"pow\": "
                    "{\"Thousand Dragon\": 10}}}}", edit, 1,
                    "{\n    \"drops\": {\n        \"Jono 2nd\": {\"pow\": {\"Winged Dragon #1\": 50}}\n    }\n}\n");
    }
    {
        static const ModProjectPool edit[] = { { "decks", "Heishin", NULL, "{\"Summoned Skull\": 2}" } };
        check_pools("a decks body is the duelist's value", "{\"decks\": {\"Heishin\": {\"Summoned Skull\": 1, "
                    "\"Dark Hole\": 1}, \"Kaiba\": {\"Sonic Maid\": 3}}}", edit, 1,
                    "{\n    \"decks\": {\n        \"Heishin\": {\"Summoned Skull\": 2},\n        \"Kaiba\": "
                    "{\"Sonic Maid\": 3}\n    }\n}\n");
    }
    {
        static const ModProjectPool add[] = { { "decks", "Kaiba", NULL, "{\"Sonic Maid\": 3}" } };
        check_pools("a new decks duelist", "{\"decks\": {\"Heishin\": {\"Summoned Skull\": 1}}}", add, 1,
                    "{\n    \"decks\": {\n        \"Heishin\": {\"Summoned Skull\": 1},\n        \"Kaiba\": "
                    "{\"Sonic Maid\": 3}\n    }\n}\n");
    }
    {
        static const ModProjectPool away[] = { { "decks", "Heishin", NULL, "{}" } };
        check_pools("a decks duelist taken away", "{\"decks\": {\"Heishin\": {\"Summoned Skull\": 1}, \"Kaiba\": "
                    "{\"Sonic Maid\": 3}}}", away, 1,
                    "{\n    \"decks\": {\n        \"Kaiba\": {\"Sonic Maid\": 3}\n    }\n}\n");
    }
    {
        static const ModProjectPool replace[] = { { "drops", "Heishin", "pow", "{\"replace\": true}" } };
        check_pools("\"replace\" is kept", "{\"drops\": {\"Heishin\": {\"pow\": {\"Summoned Skull\": 20}}}}",
                    replace, 1,
                    "{\n    \"drops\": {\n        \"Heishin\": {\"pow\": {\"replace\": true}}\n    }\n}\n");
    }
    {
        static const ModProjectPool one[] = { { "drops", "Heishin", "pow", "{\"Summoned Skull\": 20}" } };
        check_pools("no cards with a pool edit", "{\"id\": \"m\"}", one, 1,
                    "{\n    \"id\": \"m\",\n    \"drops\": {\n        \"Heishin\": {\"pow\": {\"Summoned Skull\": "
                    "20}}\n    }\n}\n");
    }
    {
        static const ModProjectPool none[] = { { NULL, NULL, NULL, NULL } };
        check_pools("a string table kept when untouched", "{\"drops\": \"drops.json\"}", none, 0,
                    "{\n    \"drops\": \"drops.json\"\n}\n");
    }
    {
        static const ModProjectPool bad_value[] = { { "drops", "Heishin", "pow", "{\"Summoned Skull\": -1}" } };
        static const ModProjectPool bad_frac[] = { { "drops", "Heishin", "pow", "{\"Summoned Skull\": 1.5}" } };
        static const ModProjectPool bad_text[] = { { "drops", "Heishin", "pow", "{\"Summoned Skull\": \"20\"}" } };
        static const ModProjectPool bad_replace[] = { { "drops", "Heishin", "pow", "{\"replace\": 1}" } };
        static const ModProjectPool bad_list[] = { { "drops", "Heishin", "pow", "[1]" } };
        static const ModProjectPool bad_json[] = { { "drops", "Heishin", "pow", "{" } };
        static const ModProjectPool bad_pool[] = { { "drops", "Heishin", "xyz", "{}" } };
        static const ModProjectPool decks_pool[] = { { "decks", "Heishin", "pow", "{}" } };
        static const ModProjectPool string_table[] = { { "drops", "Heishin", "pow", "{}" } };
        refuse_pools("a negative count", "{}", bad_value, 1);
        refuse_pools("a fraction", "{}", bad_frac, 1);
        refuse_pools("a count as text", "{}", bad_text, 1);
        refuse_pools("\"replace\" not a bool", "{}", bad_replace, 1);
        refuse_pools("a body that is not an object", "{}", bad_list, 1);
        refuse_pools("a body that is not JSON", "{}", bad_json, 1);
        refuse_pools("an unknown pool", "{}", bad_pool, 1);
        refuse_pools("a pool in decks", "{}", decks_pool, 1);
        refuse_pools("a table that names a file", "{\"drops\": \"drops.json\"}", string_table, 1);
    }
    if (failures) {
        printf("%d failure(s)\n", failures);
        return 1;
    }
    printf("all tests pass\n");
    return 0;
}
