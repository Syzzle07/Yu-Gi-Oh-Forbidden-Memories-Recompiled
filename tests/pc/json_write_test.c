/* The manifest writer (json_write.h): each text below is parsed, written
 * again and compared with what Python's _format makes of it, and the
 * output is parsed and written once more to see it does not change. */
#include "pc/mods/json.h"
#include "pc/mods/json_write.h"
#include <stdio.h>
#include <string.h>

typedef struct Case { const char *json; const char *expected; } Case;

static const Case CASES[] = {
      { "{}",
        "{}" },
      { "[]",
        "[]" },
      { "{\"name\": \"Test Mod\", \"version\": 1}",
        "{\n    \"name\": \"Test Mod\",\n    \"version\": 1\n}" },
      { "{\"cards\": [{\"code\": 89631139, \"atk\": 1200, \"name\": \"Blue-Eyes White Dragon\"}, {\"code\": 380"
      "33121, \"atk\": 900, \"name\": \"Dark Magician Girl\", \"description\": \"A card entry too long to sit"
      " on one line at this indent\"}]}",
        "{\n    \"cards\": [\n        {\"code\": 89631139, \"atk\": 1200, \"name\": \"Blue-Eyes White Dragon"
        "\"},\n        {\n            \"code\": 38033121,\n            \"atk\": 900,\n            \"name\": "
        "\"Dark Magician Girl\",\n            \"description\": \"A card entry too long to sit on one line at "
        "this indent\"\n        }\n    ]\n}" },
      { "[1, 2, 3]",
        "[1, 2, 3]" },
      { "{\"a\": {\"b\": {\"c\": [1, 2, [3, 4]]}}}",
        "{\n    \"a\": {\n        \"b\": {\"c\": [1, 2, [3, 4]]}\n    }\n}" },
      { "{\"mod\": {\"rule\": {\"name\": \"x\", \"value\": 1}}}",
        "{\n    \"mod\": {\n        \"rule\": {\"name\": \"x\", \"value\": 1}\n    }\n}" },
      { "[\"Alpha\", \"Beta\", \"Gamma\", \"Delta\", \"Epsilon\", \"Zeta\", \"Eta\", \"Theta\", \"Iota\", \"Kap"
      "pa\", \"Lambda\", \"Mu\"]",
        "[\"Alpha\", \"Beta\", \"Gamma\", \"Delta\", \"Epsilon\", \"Zeta\", \"Eta\", \"Theta\", \"Iota\", \"K"
        "appa\", \"Lambda\", \"Mu\"]" },
      { "[\"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é"
      "\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\"]",
        "[\"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\", "
        "\"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\", \"é\"]" },
      { "[\"日本語\", \"日本語\", \"日本語\", \"日本語\", \"日本語\", \"日本語\", \"日本語\", \"日本語\", \"日本語\", \"日本語\", \"日本語\", \""
      "日本語\", \"日本語\", \"日本語\", \"日本語\"]",
        "[\"日本語\", \"日本語\", \"日本語\", \"日本語\", \"日本語\", \"日本語\", \"日本語\", \"日本語\", \"日本語\", \"日本語\", \"日本語\", "
        "\"日本語\", \"日本語\", \"日本語\", \"日本語\"]" },
      { "{\"say\": \"line\\nbreak\", \"quote\": \"a \\\"b\\\"\", \"back\": \"c:\\\\dir\"}",
        "{\n    \"say\": \"line\\nbreak\",\n    \"quote\": \"a \\\"b\\\"\",\n    \"back\": \"c:\\\\dir\"\n}" },
      { "[-1, -250, 0, 2147483647]",
        "[-1, -250, 0, 2147483647]" },
      { "{\"a\\\"b\\\\c\\n\": 1}",
        "{\n    \"a\\\"b\\\\c\\n\": 1\n}" },
      { "{\"c\": \"\\u0001\\u001f\"}",
        "{\n    \"c\": \"\\u0001\\u001f\"\n}" },
};

static int count = (int)(sizeof(CASES) / sizeof(CASES[0]));

/* The text written again from what was written: NULL when it is not the same. */
static const char *again(const char *text)
{
    static JsonText second;
    char error[64];
    JsonDocument *document = Json_Parse(text, error, sizeof(error));
    if (!document) { printf("written text does not parse: %s\n", error); return NULL; }
    JsonText_Free(&second);
    JsonText_Value(&second, Json_Root(document), 0);
    Json_Free(document);
    if (second.failed) { printf("out of memory\n"); return NULL; }
    return second.text;
}

int main(void)
{
    int mistakes = 0, i;
    for (i = 0; i < count; i++) {
        char error[64];
        JsonText text = {0};
        const char *written;
        JsonDocument *document = Json_Parse(CASES[i].json, error, sizeof(error));
        if (!document) {
            printf("case %d does not parse: %s\n", i, error);
            mistakes++;
            continue;
        }
        JsonText_Value(&text, Json_Root(document), 0);
        Json_Free(document);
        if (text.failed) { printf("case %d: out of memory\n", i); mistakes++; continue; }
        if (strcmp(text.text, CASES[i].expected)) {
            printf("case %d differs\n  expected: %s\n  written:  %s\n", i, CASES[i].expected, text.text);
            mistakes++;
        }
        written = again(text.text);
        if (!written || strcmp(written, text.text)) {
            printf("case %d is not stable\n", i);
            mistakes++;
        }
        JsonText_Free(&text);
    }
    if (mistakes) { printf("%d of %d cases failed\n", mistakes, count); return 1; }
    printf("all %d cases pass\n", count);
    return 0;
}
