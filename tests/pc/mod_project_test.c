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

/* Merges `old` with `cards` and compares the text, written out in full, with `expected`. */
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
    if (ModProject_Merge(old, &project, &out, why, sizeof why)) {
        printf("FAIL %s: accepted\n", what);
        failures++;
    } else if (!strstr(why, "mod.json") && !strstr(why, "card")) {
        printf("FAIL %s: unclear reason (%s)\n", what, why);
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
    if (failures) {
        printf("%d failure(s)\n", failures);
        return 1;
    }
    printf("all tests pass\n");
    return 0;
}
