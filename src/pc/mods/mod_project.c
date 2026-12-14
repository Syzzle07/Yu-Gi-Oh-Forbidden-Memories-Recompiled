/* Merges the editor's card changes into a mod.json text (mod_project.h). The
 * old file is parsed, a compact new one is written with JsonText, and that is
 * parsed and laid out again, so the result never depends on the old layout. */
#include "pc/compat/fs.h"
#include "mod_project.h"
#include "json.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

const char *const ModProject_Fields[] = {
    "name", "description", "attack", "defense", "type", "attribute", "level", "stars", NULL
};

/* One entry of "cards" as it is merged: an old one, or a new one when value is NULL. */
typedef struct Entry {
    const JsonValue *value;
    long replace; /* the card number its "replace" names, or -1 */
    int card;     /* index in project->cards, or -1 */
    int with_fields;
} Entry;

static int fail(char *why, size_t size, const char *text)
{
    if (why && size) snprintf(why, size, "%s", text);
    return 0;
}

static int is_field(const char *name)
{
    int i;
    for (i = 0; ModProject_Fields[i]; i++) {
        if (strcmp(name, ModProject_Fields[i]) == 0) return 1;
    }
    return 0;
}

/* The card number a "replace" value names: a number, a string holding one, or a name. */
static long replace_number(const JsonValue *value, const ModProject *project)
{
    long number;
    if (Json_TypeOf(value) == JSON_NUMBER) return Json_Number(value, -1);
    if (Json_TypeOf(value) != JSON_STRING) return -1;
    number = Json_Number(value, -1);
    if (number >= 0) return number;
    if (project->card_named) return project->card_named(Json_String(value, ""));
    return -1;
}

static void add_comma(JsonText *out, int *first)
{
    if (!*first) JsonText_Add(out, ", ");
    *first = 0;
}

static void add_member(JsonText *out, int *first, const char *name, const JsonValue *value)
{
    add_comma(out, first);
    JsonText_String(out, name);
    JsonText_Add(out, ": ");
    JsonText_Value(out, value, 0);
}

static void add_string_member(JsonText *out, int *first, const char *name, const char *text)
{
    add_comma(out, first);
    JsonText_String(out, name);
    JsonText_Add(out, ": ");
    JsonText_String(out, text);
}

static void add_number_member(JsonText *out, int *first, const char *name, long number)
{
    add_comma(out, first);
    JsonText_String(out, name);
    JsonText_Add(out, ": ");
    JsonText_Number(out, number);
}

/* How many of the editor's fields a fields object has. */
static int fields_count(const JsonValue *fields)
{
    int i, count = 0;
    for (i = 0; ModProject_Fields[i]; i++) {
        if (Json_Member(fields, ModProject_Fields[i])) count++;
    }
    return count;
}

static void add_fields(JsonText *out, int *first, const JsonValue *fields)
{
    int i;
    for (i = 0; ModProject_Fields[i]; i++) {
        const JsonValue *value = Json_Member(fields, ModProject_Fields[i]);
        if (value) add_member(out, first, ModProject_Fields[i], value);
    }
}

/* Members of an entry that are neither "replace" nor the editor's fields. */
static int other_count(const JsonValue *entry)
{
    const JsonValue *member;
    int count = 0;
    for (member = Json_At(entry, 0); member; member = Json_Next(member)) {
        const char *name = Json_Name(member);
        if (name && strcmp(name, "replace") != 0 && !is_field(name)) count++;
    }
    return count;
}

static void add_others(JsonText *out, int *first, const JsonValue *entry)
{
    const JsonValue *member;
    for (member = Json_At(entry, 0); member; member = Json_Next(member)) {
        const char *name = Json_Name(member);
        if (!name || strcmp(name, "replace") == 0 || is_field(name)) continue;
        add_member(out, first, name, member);
    }
}

static void add_entry(JsonText *out, const Entry *entry, JsonDocument *const *docs)
{
    const JsonValue *replace;
    int first = 1;
    if (entry->card < 0) {
        JsonText_Value(out, entry->value, 0);
        return;
    }
    JsonText_Add(out, "{");
    replace = Json_Member(entry->value, "replace");
    if (replace) add_member(out, &first, "replace", replace);
    if (entry->with_fields) add_fields(out, &first, Json_Root(docs[entry->card]));
    add_others(out, &first, entry->value);
    JsonText_Add(out, "}");
}
/* One thing written in the merged "cards": an old entry, or a changed card that had none. */
typedef struct Item { int old; int card; long replace; } Item;

static void add_new_entry(JsonText *out, int card, const ModProject *project, JsonDocument *const *docs)
{
    int first = 1;
    JsonText_Add(out, "{");
    add_number_member(out, &first, "replace", project->cards[card].id);
    add_fields(out, &first, Json_Root(docs[card]));
    JsonText_Add(out, "}");
}

static void add_cards(JsonText *out, const Item *items, int item_count, const Entry *entries,
                      const ModProject *project, JsonDocument *const *docs)
{
    int i, first = 1;
    JsonText_Add(out, "[");
    for (i = 0; i < item_count; i++) {
        if (!first) JsonText_Add(out, ", ");
        first = 0;
        if (items[i].old >= 0) add_entry(out, &entries[items[i].old], docs);
        else add_new_entry(out, items[i].card, project, docs);
    }
    JsonText_Add(out, "]");
}

static int card_index(const ModProject *project, long id)
{
    int i;
    for (i = 0; i < project->count; i++) {
        if (project->cards[i].id == id) return i;
    }
    return -1;
}

static int card_fields(JsonDocument *const *docs, int card)
{
    return fields_count(Json_Root(docs[card]));
}

/* Whether a card already has an entry in `items`, old or new. */
static int inserted(const Item *items, int item_count, const ModProject *project, int card)
{
    int i;
    for (i = 0; i < item_count; i++) {
        if (items[i].replace == project->cards[card].id) return 1;
    }
    return 0;
}

/* Adds the changed cards that had no entry, each after the last entry whose "replace" is smaller. */
static void insert_new(Item *items, int *item_count, const ModProject *project, JsonDocument *const *docs)
{
    for (;;) {
        int i, card = -1, pos = -1;
        long id;
        for (i = 0; i < project->count; i++) {
            if (card_fields(docs, i) > 0 && !inserted(items, *item_count, project, i) &&
                (card < 0 || project->cards[i].id < project->cards[card].id)) card = i;
        }
        if (card < 0) return;
        id = project->cards[card].id;
        for (i = 0; i < *item_count; i++) {
            if (items[i].replace >= 0 && items[i].replace < id) pos = i;
        }
        memmove(&items[pos + 2], &items[pos + 1], (size_t)(*item_count - pos - 1) * sizeof items[0]);
        items[pos + 1].old = -1;
        items[pos + 1].card = card;
        items[pos + 1].replace = id;
        (*item_count)++;
    }
}

int ModProject_Merge(const char *old, const ModProject *project, JsonText *out, char *why, size_t why_size)
{
    JsonDocument *old_doc = NULL, *merged_doc = NULL, **docs = NULL;
    const JsonValue *root = NULL, *cards = NULL, *member;
    Entry *entries = NULL;
    Item *items = NULL;
    JsonText compact = {0};
    char error[256], message[320];
    int count = project && project->count > 0 ? project->count : 0;
    int entry_count = 0, item_count = 0, i, j, has_cards = 0, ok = 0, first, any_fields = 0;

    if (!project || !out) return fail(why, why_size, "no project");
    docs = calloc((size_t)(count > 0 ? count : 1), sizeof *docs);
    if (!docs) return fail(why, why_size, "out of memory");
    for (i = 0; i < count; i++) {
        const char *fields = project->cards[i].fields ? project->cards[i].fields : "{}";
        const JsonValue *field_root, *key;
        if (project->cards[i].id < 1 || project->cards[i].id > 722) {
            snprintf(message, sizeof message, "card %d is not 1 to 722", project->cards[i].id);
            fail(why, why_size, message);
            goto done;
        }
        docs[i] = Json_Parse(fields, error, sizeof error);
        if (!docs[i]) {
            snprintf(message, sizeof message, "card %d fields: %s", project->cards[i].id, error);
            fail(why, why_size, message);
            goto done;
        }
        field_root = Json_Root(docs[i]);
        if (Json_TypeOf(field_root) != JSON_OBJECT) {
            snprintf(message, sizeof message, "card %d fields are not an object", project->cards[i].id);
            fail(why, why_size, message);
            goto done;
        }
        for (key = Json_At(field_root, 0); key; key = Json_Next(key)) {
            if (!is_field(Json_Name(key) ? Json_Name(key) : "")) {
                snprintf(message, sizeof message, "card %d has an unknown field \"%s\"", project->cards[i].id,
                         Json_Name(key) ? Json_Name(key) : "");
                fail(why, why_size, message);
                goto done;
            }
        }
        if (card_fields(docs, i) > 0) any_fields = 1;
    }
    if (old) {
        old_doc = Json_Parse(old, error, sizeof error);
        if (!old_doc) {
            snprintf(message, sizeof message, "mod.json: %s", error);
            fail(why, why_size, message);
            goto done;
        }
        root = Json_Root(old_doc);
        if (Json_TypeOf(root) != JSON_OBJECT) { fail(why, why_size, "mod.json: not an object"); goto done; }
        cards = Json_Member(root, "cards");
        if (cards && Json_TypeOf(cards) != JSON_ARRAY) {
            fail(why, why_size, "mod.json: \"cards\" is not a list");
            goto done;
        }
    }
    if (cards) entry_count = Json_Count(cards);
    entries = calloc((size_t)(entry_count > 0 ? entry_count : 1), sizeof *entries);
    items = calloc((size_t)(entry_count + count + 1), sizeof *items);
    if (!entries || !items) { fail(why, why_size, "out of memory"); goto done; }
    for (j = 0; j < entry_count; j++) {
        const JsonValue *value = Json_At(cards, j), *replace;
        entries[j].value = value;
        entries[j].replace = -1;
        entries[j].card = -1;
        if (Json_TypeOf(value) != JSON_OBJECT) continue;
        replace = Json_Member(value, "replace");
        if (!replace) continue;
        entries[j].replace = replace_number(replace, project);
        if (entries[j].replace >= 0) entries[j].card = card_index(project, entries[j].replace);
    }
    for (j = 0; j < entry_count; j++) {
        int k, last = 1;
        if (entries[j].card < 0) continue;
        for (k = j + 1; k < entry_count; k++) {
            if (entries[k].card == entries[j].card) last = 0;
        }
        entries[j].with_fields = last && card_fields(docs, entries[j].card) > 0;
    }
    for (j = 0; j < entry_count; j++) {
        if (entries[j].card >= 0 && !entries[j].with_fields && other_count(entries[j].value) == 0) continue;
        items[item_count].old = j;
        items[item_count].card = -1;
        items[item_count].replace = entries[j].replace;
        item_count++;
    }
    insert_new(items, &item_count, project, docs);
    JsonText_Add(&compact, "{");
    first = 1;
    if (root) {
        for (member = Json_At(root, 0); member; member = Json_Next(member)) {
            const char *name = Json_Name(member);
            if (member == cards) { /* the first of two, as the game reads it */
                has_cards = 1;
                if (item_count == 0 && Json_Count(cards) > 0) continue;
                add_comma(&compact, &first);
                JsonText_String(&compact, "cards");
                JsonText_Add(&compact, ": ");
                add_cards(&compact, items, item_count, entries, project, docs);
            } else if (name && strcmp(name, "name") == 0 && project->name) {
                add_string_member(&compact, &first, "name", project->name);
            } else {
                add_member(&compact, &first, name ? name : "", member);
            }
        }
        if (!has_cards && any_fields) {
            add_comma(&compact, &first);
            JsonText_String(&compact, "cards");
            JsonText_Add(&compact, ": ");
            add_cards(&compact, items, item_count, entries, project, docs);
        }
    } else {
        add_string_member(&compact, &first, "id", project->id ? project->id : "");
        add_string_member(&compact, &first, "name", project->name ? project->name : "");
        add_string_member(&compact, &first, "version", "1.0");
        add_comma(&compact, &first);
        JsonText_String(&compact, "cards");
        JsonText_Add(&compact, ": ");
        add_cards(&compact, items, item_count, entries, project, docs);
    }
    JsonText_Add(&compact, "}");
    if (compact.failed) { fail(why, why_size, "out of memory"); goto done; }
    merged_doc = Json_Parse(compact.text, error, sizeof error);
    if (!merged_doc) { fail(why, why_size, "the merged text is not valid JSON"); goto done; }
    JsonText_Value(out, Json_Root(merged_doc), 0);
    JsonText_Add(out, "\n");
    if (out->failed) { fail(why, why_size, "out of memory"); goto done; }
    ok = 1;
done:
    JsonText_Free(&compact);
    if (merged_doc) Json_Free(merged_doc);
    if (old_doc) Json_Free(old_doc);
    for (i = 0; i < count; i++) {
        if (docs && docs[i]) Json_Free(docs[i]);
    }
    free(docs);
    free(entries);
    free(items);
    return ok;
}
