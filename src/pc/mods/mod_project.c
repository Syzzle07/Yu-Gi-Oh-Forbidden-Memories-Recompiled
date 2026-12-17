/* Merges the editor's card changes into a mod.json text (mod_project.h). The
 * old file is parsed, a compact new one is written with JsonText, and that is
 * parsed and laid out again, so the result never depends on the old layout. */
#include "pc/compat/fs.h"
#include "mod_project.h"
#include "json.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>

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

/* A card a fusion rule names, as replace_number reads one, when it is a card: 1. */
static int card_number(const JsonValue *value, const ModProject *project, int *card)
{
    long number = replace_number(value, project);
    if (number < 1 || number > 722) return 0;
    *card = (int)number;
    return 1;
}

static void add_comma(JsonText *out, int *first)
{
    if (!*first) JsonText_Add(out, ", ");
    *first = 0;
}

/* A value written as it is, with no name before it. */
static void add_element(JsonText *out, int *first, const JsonValue *value)
{
    add_comma(out, first);
    JsonText_Value(out, value, 0);
}

/* An empty object member. */
static void add_empty(JsonText *out, int *first, const char *name)
{
    add_comma(out, first);
    JsonText_String(out, name);
    JsonText_Add(out, ": {}");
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

/* --- the opponents' pools ("drops", "decks") ------------------------------- */

enum { TABLE_DROPS, TABLE_DECKS, TABLE_COUNT };
static const char *const table_names[TABLE_COUNT] = { "drops", "decks" };static const char *const pool_names[] = { "pow", "bcd", "tec", NULL };

static int table_of(const char *key)
{
    int t;
    for (t = 0; t < TABLE_COUNT; t++) {
        if (strcmp(key, table_names[t]) == 0) return t;
    }
    return -1;
}

/* Whether a name written in the file is that opponent. */
static int same_name(const ModProject *project, const char *written, const char *duelist)
{
    if (project->same_duelist) return project->same_duelist(written, duelist);
    return strcmp(written, duelist) == 0;
}

/* The last edit for this duelist's pool, or -1. */
static int edit_index(const ModProject *project, int table, const char *written, const char *pool)
{
    int i, found = -1;
    for (i = 0; i < project->pool_count; i++) {
        const ModProjectPool *edit = &project->pools[i];
        if (!edit->key || table_of(edit->key) != table || !edit->duelist) continue;
        if (!same_name(project, written, edit->duelist)) continue;
        if ((edit->pool == NULL) != (pool == NULL)) continue;
        if (edit->pool && strcmp(edit->pool, pool) != 0) continue;
        found = i;
    }
    return found;
}

static int table_edited(const ModProject *project, int table)
{
    int i;
    for (i = 0; i < project->pool_count; i++) {
        if (project->pools[i].key && table_of(project->pools[i].key) == table) return 1;
    }
    return 0;
}

/* Whether `member` is the first of its name in `object`: the game reads that one. */
static int first_named(const JsonValue *object, const JsonValue *member)
{
    const JsonValue *each;
    const char *name = Json_Name(member);
    for (each = Json_At(object, 0); each; each = Json_Next(each)) {
        if (each == member) return 1;
        if (name && Json_Name(each) && strcmp(Json_Name(each), name) == 0) return 0;
    }
    return 0;
}

static void pool_prefix(char *buffer, size_t size, const ModProjectPool *edit)
{
    const char *key = edit->key ? edit->key : "";
    const char *duelist = edit->duelist ? edit->duelist : "";
    if (edit->pool) snprintf(buffer, size, "\"%s\" \"%s\" \"%s\": ", key, duelist, edit->pool);
    else snprintf(buffer, size, "\"%s\" \"%s\": ", key, duelist);
}

/* Checks one edit's key, pool and body: an object of counts of 0 or more, or "replace": true|false. */
static int check_pool(const ModProjectPool *edit, JsonDocument *doc, char *why, size_t why_size)
{
    const JsonValue *root = Json_Root(doc), *member;
    char prefix[256], message[512];
    if (!edit->key || table_of(edit->key) < 0) return fail(why, why_size, "a pool edit has no table");
    if (!edit->duelist) return fail(why, why_size, "a pool edit has no duelist");
    if (table_of(edit->key) == TABLE_DROPS) {
        int i, known = 0;
        for (i = 0; pool_names[i]; i++) {
            if (edit->pool && strcmp(edit->pool, pool_names[i]) == 0) known = 1;
        }
        if (!known) return fail(why, why_size, "a \"drops\" edit has no pool (pow, bcd or tec)");
    } else if (edit->pool) {
        return fail(why, why_size, "a \"decks\" edit has a pool");
    }
    pool_prefix(prefix, sizeof prefix, edit);
    if (Json_TypeOf(root) != JSON_OBJECT) {
        snprintf(message, sizeof message, "%sthe body is not an object", prefix);
        return fail(why, why_size, message);
    }
    for (member = Json_At(root, 0); member; member = Json_Next(member)) {
        const char *name = Json_Name(member) ? Json_Name(member) : "";
        if (strcmp(name, "replace") == 0) {
            if (Json_TypeOf(member) != JSON_BOOL) {
                snprintf(message, sizeof message, "%s\"replace\" is not true or false", prefix);
                return fail(why, why_size, message);
            }
        } else if (Json_TypeOf(member) != JSON_NUMBER || Json_Number(member, -1) < 0) {
            snprintf(message, sizeof message, "%s\"%s\" is not a count of 0 or more", prefix, name);
            return fail(why, why_size, message);
        }
    }
    return 1;
}

/* A pool's body, after a check, as it is written. */
static void add_body(JsonText *out, const JsonValue *body)
{
    const JsonValue *member;
    int first = 1;
    JsonText_Add(out, "{");
    for (member = Json_At(body, 0); member; member = Json_Next(member)) {
        add_member(out, &first, Json_Name(member) ? Json_Name(member) : "", member);
    }
    JsonText_Add(out, "}");
}

/* A pool the editor set, or the old one when it was not changed; 0 when it is gone. */
static int add_pool(JsonText *out, int *first, const char *name, const JsonValue *value,
                    const ModProjectPool *edit, JsonDocument *body)
{
    const JsonValue *old = Json_TypeOf(value) == JSON_OBJECT ? Json_Member(value, name) : NULL;
    if (edit) {
        const JsonValue *root = Json_Root(body);
        if (Json_Count(root) == 0) return 0;
        add_comma(out, first);
        if (*name) {
            JsonText_String(out, name);
            JsonText_Add(out, ": ");
        }
        add_body(out, root);
        return 1;
    }
    if (!old) return 0;
    if (*name) add_member(out, first, name, old);
    else { add_comma(out, first); JsonText_Add(out, "{}"); }
    return 1;
}

/* The pool a written name is ("S/A-POW" is "pow"), or -1: the same spellings as editor/project.lua's. */
static int pool_index(const char *name)
{
    static const char *const spellings[][3] = {
        {"pow", "S/A-POW", "SA-POW"}, {"bcd", "B/C/D", "BCD"}, {"tec", "S/A-TEC", "SA-TEC"}};
    int i, j;
    for (i = 0; i < 3; i++) {
        for (j = 0; j < 3; j++) {
            const char *a = name, *b = spellings[i][j];
            /* Letters only, as the game compares them (tables.c same_letters). */
            for (;;) {
                while (*a && !isalnum((unsigned char)*a)) a++;
                while (*b && !isalnum((unsigned char)*b)) b++;
                if (tolower((unsigned char)*a) != tolower((unsigned char)*b)) break;
                if (!*a) return i;
                a++, b++;
            }
        }
    }
    return -1;
}

/* One opponent: its old pools in place, new ones at the end in the order pow, bcd, tec, and 0 when it has none
 * left. In "decks" a duelist's value is its pool itself. The editor's pools of a duelist come by (opponent, pool):
 * "pow" and "S/A-POW" are one pool to the game, applied one after the other, so the precomputed edit of that pool
 * (what the screen showed after both) is written once, where its first spelling is, and the others are left out. */
static int add_duelist(JsonText *out, int *first, const char *written, const JsonValue *value, int table,
                       const ModProject *project, JsonDocument *const *bodies)
{
    JsonText text = {0};
    const JsonValue *member;
    int i, inner = 1, any = 0, done[4] = {0, 0, 0, 0};
    JsonText_Add(&text, table == TABLE_DECKS ? "" : "{");
    if (table == TABLE_DECKS) {
        int edit = edit_index(project, table, written, NULL);
        if (edit >= 0 && bodies[edit] && add_pool(&text, &inner, "", value, &project->pools[edit], bodies[edit]))
            any = 1;
        else if (edit < 0 && value) { JsonText_Value(&text, value, 0); any = 1; }
    } else if (Json_TypeOf(value) == JSON_OBJECT) {
        for (member = Json_At(value, 0); member; member = Json_Next(member)) {
            const char *name = Json_Name(member) ? Json_Name(member) : "";
            int which = pool_index(name);
            int edit = -1, skip = 0;
            if (first_named(value, member)) {
                edit = edit_index(project, table, written, which >= 0 ? pool_names[which] : name);
                if (which >= 0 && edit >= 0) {
                    /* A second spelling of a pool already written is applied over it by the game: left out. */
                    skip = done[which];
                    done[which] = 1;
                }
            } else if (which >= 0 && done[which]) {
                skip = 1;   /* another spelling of a pool just written: applied over it, so left out */
            }
            if (skip) continue;
            if (edit >= 0 && bodies[edit] && add_pool(&text, &inner, name, value, &project->pools[edit],
                                                     bodies[edit])) any = 1;
            else if (edit < 0) { add_member(&text, &inner, name, member); any = 1; }
        }
    }
    for (i = 0; table == TABLE_DROPS && pool_names[i]; i++) {
        int edit = edit_index(project, table, written, pool_names[i]);
        if (edit < 0 || !bodies[edit] || done[i]) continue;
        if (Json_TypeOf(value) == JSON_OBJECT && Json_Member(value, pool_names[i])) continue;
        if (add_pool(&text, &inner, pool_names[i], NULL, &project->pools[edit], bodies[edit])) any = 1;
    }
    JsonText_Add(&text, table == TABLE_DECKS ? "" : "}");
    if (text.failed) out->failed = 1;
    if (!any) { JsonText_Free(&text); return 0; }
    add_comma(out, first);
    JsonText_String(out, written);
    JsonText_Add(out, ": ");
    JsonText_Add(out, text.text ? text.text : "{}");
    JsonText_Free(&text);
    return 1;
}

/* The duelist a written name is an edit of, as it is on the disc, or NULL. */
static const char *edited_duelist(const ModProject *project, int table, const char *written)
{
    int i;
    for (i = 0; i < project->pool_count; i++) {
        const ModProjectPool *edit = &project->pools[i];
        if (edit->key && table_of(edit->key) == table && edit->duelist && same_name(project, written, edit->duelist))
            return edit->duelist;
    }
    return NULL;
}

/* Whether an entry after `member` applies to `duelist`: "all" reaches every one, and another entry
 * of its name applies over it (the game applies them in the file's order). */
static int later_applies(const ModProject *project, const JsonValue *object, const JsonValue *member,
                         const char *duelist)
{
    const JsonValue *each;
    int after = 0;
    for (each = Json_At(object, 0); each; each = Json_Next(each)) {
        const char *name = Json_Name(each) ? Json_Name(each) : "";
        if (each == member) { after = 1; continue; }
        if (!after || !first_named(object, each)) continue;
        if (strcmp(name, "all") == 0 || same_name(project, name, duelist)) return 1;
    }
    return 0;
}

/* A whole table: its old opponents in place, new ones at the end; 0 when nothing is left of it.
 * When a duelist the editor wrote has an entry after its own that applies to it too ("all", or the
 * same duelist again), the game would apply that one over what the editor wrote: so the edited entry
 * is removed and appended at the end of the object, the others keeping their order and bytes. */
static int add_table(JsonText *out, int *first, const char *key, const JsonValue *value, int table,
                     const ModProject *project, JsonDocument *const *bodies)
{
    JsonText text = {0}, held = {0};
    const JsonValue *member;
    int i, inner = 1, any = 0, held_first = 1, held_any = 0;
    JsonText_Add(&text, "{");
    if (Json_TypeOf(value) == JSON_OBJECT) {
        for (member = Json_At(value, 0); member; member = Json_Next(member)) {
            const char *name = Json_Name(member) ? Json_Name(member) : "";
            const char *duelist = first_named(value, member) ? edited_duelist(project, table, name) : NULL;
            if (!first_named(value, member)) { /* a second spelling: the first is the one read */
                add_member(&text, &inner, name, member);
                any = 1;
            } else if (duelist && later_applies(project, value, member, duelist)) {
                /* Kept for the end, after the entry that would apply over it. */
                held_any |= add_duelist(&held, &held_first, name, member, table, project, bodies);
            } else if (duelist) {
                if (add_duelist(&text, &inner, name, member, table, project, bodies)) any = 1;
            } else {
                add_member(&text, &inner, name, member);
                any = 1;
            }
        }
    }
    for (i = 0; i < project->pool_count; i++) {
        const ModProjectPool *edit = &project->pools[i];
        if (!edit->key || table_of(edit->key) != table || !edit->duelist || !bodies[i]) continue;
        if (edit_index(project, table, edit->duelist, edit->pool) != i) continue; /* a later edit wins */
        if (Json_TypeOf(value) == JSON_OBJECT) {
            const JsonValue *each;
            int known = 0;
            for (each = Json_At(value, 0); each; each = Json_Next(each)) {
                if (Json_Name(each) && same_name(project, Json_Name(each), edit->duelist)) known = 1;
            }
            if (known) continue; /* written in place above */
        }
        if (add_duelist(&text, &inner, edit->duelist, NULL, table, project, bodies)) any = 1;
    }
    if (held_any) {
        if (any) JsonText_Add(&text, ",");
        JsonText_Add(&text, held.text);
        any = 1;
    }
    JsonText_Add(&text, "}");
    if (text.failed) out->failed = 1;
    JsonText_Free(&held);
    if (!any) { JsonText_Free(&text); return 0; }
    add_comma(out, first);
    JsonText_String(out, key);
    JsonText_Add(out, ": ");
    JsonText_Add(out, text.text ? text.text : "{}");
    JsonText_Free(&text);
    return 1;
}

/* --- fusions --------------------------------------------------------------- */

/* Whether a card written in a fusion rule is `card`: its number, the same in a
 * string, or -- when the project names cards -- its name. */
static int card_is(const JsonValue *value, int card, const ModProject *project)
{
    long number;
    if (Json_TypeOf(value) == JSON_NUMBER) return Json_Number(value, -1) == card;
    if (Json_TypeOf(value) != JSON_STRING) return 0;
    number = Json_Number(value, -1);
    if (number >= 0) return number == card;
    return project->card_named && card > 0 && project->card_named(Json_String(value, "")) == card;
}

/* The two cards of a rule's "with", in ascending order: 0 when it names no pair
 * the editor knows. */
static int rule_pair(const JsonValue *rule, const ModProject *project, int *a, int *b)
{
    const JsonValue *with = Json_Member(rule, "with");
    int first, second;
    if (Json_Count(with) != 2) return 0;
    if (!card_number(Json_At(with, 0), project, &first) || !card_number(Json_At(with, 1), project, &second))
        return 0;
    *a = first < second ? first : second;
    *b = first < second ? second : first;
    return 1;
}

/* The rule that makes a pair, if the editor set one. */
static const ModProjectFusion *fusion_edit(const ModProject *project, int a, int b)
{
    int i;
    for (i = 0; i < project->fusion_count; i++) {
        const ModProjectFusion *edit = &project->fusions[i];
        int low = edit->a < edit->b ? edit->a : edit->b, high = edit->a < edit->b ? edit->b : edit->a;
        if (low == a && high == b) return edit;
    }
    return NULL;
}

static int fusion_edited(const ModProject *project)
{
    return project->fusion_count > 0 || project->fusion_removed_count > 0;
}

/* Whether a card a fusion rule names is one the editor removed, as tables.c
 * reads a remove: `card`, or every rule (-1) for "remove": "all". */
static int remove_is(const JsonValue *removed, int card, const ModProject *project)
{
    if (card < 0) {
        /* "remove": "all", unless a card is named all (tables.c removes_all). */
        return Json_TypeOf(removed) == JSON_STRING && strcmp(Json_String(removed, ""), "all") == 0 &&
               !(project->card_named && project->card_named("all"));
    }
    return card_is(removed, card, project);
}

/* Whether an old rule stays: not one the editor changed. A remove takes the
 * disc's answer away only -- the game asks the mods' table first and filters
 * the disc's when no row matched (Tables_Fusion, Tables_FilterFusion) -- so a
 * rule of the file's keeps fusing under a remove of its result, and stays. A
 * rule it cannot read stays as it was, and a remove stays as written
 * (add_fusions writes one only when the file has none). */
static int rule_stays(const JsonValue *rule, const ModProject *project)
{
    int a, b;
    if (Json_Member(rule, "remove")) return 1;
    if (!rule_pair(rule, project, &a, &b)) return 1;
    return !fusion_edit(project, a, b);
}

/* One rule the editor set, as the game reads it. */
static void add_fusion_rule(JsonText *out, int *first, const ModProjectFusion *edit)
{
    int low = edit->a < edit->b ? edit->a : edit->b, high = edit->a < edit->b ? edit->b : edit->a;
    add_comma(out, first);
    JsonText_Add(out, "{\"with\": [");
    JsonText_Number(out, low);
    JsonText_Add(out, ", ");
    JsonText_Number(out, high);
    JsonText_Add(out, "], \"result\": ");
    if (edit->result) JsonText_Number(out, edit->result);
    else JsonText_Add(out, "null");
    JsonText_Add(out, "}");
}

/* The "fusions" list: the old rules that stay, in place, then the editor's. 0 when
 * there is nothing to write (no old list and no edit). */
static int add_fusions(JsonText *out, int *first, const JsonValue *value, const ModProject *project)
{
    JsonText text = {0};
    const JsonValue *rule;
    int inner = 1, i;
    /* A list the file has, or the editor's own when it has none. */
    const JsonValue *rules = Json_TypeOf(value) == JSON_ARRAY ? value : NULL;
    JsonText_Add(&text, "[");
    for (rule = Json_At(rules, 0); rule; rule = Json_Next(rule)) {
        if (rule_stays(rule, project) || !fusion_edited(project)) add_element(&text, &inner, rule);
    }
    for (i = 0; i < project->fusion_count; i++) add_fusion_rule(&text, &inner, &project->fusions[i]);
    /* The results taken away, each as a remove the game reads (tables.c read_fusion).
     * A result the file already has a remove for is not written twice. */
    for (i = 0; i < project->fusion_removed_count; i++) {
        int card = project->fusion_removed[i], had = 0;
        for (rule = Json_At(rules, 0); rule && !had; rule = Json_Next(rule)) {
            had = Json_Member(rule, "remove") && remove_is(Json_Member(rule, "remove"), card, project);
        }
        if (had) continue;
        add_comma(&text, &inner);
        if (card < 0) JsonText_Add(&text, "{\"remove\": \"all\"}");
        else {
            JsonText_Add(&text, "{\"remove\": ");
            JsonText_Number(&text, card);
            JsonText_Add(&text, "}");
        }
    }
    JsonText_Add(&text, "]");
    if (text.failed) out->failed = 1;
    if (!value && inner) { /* nothing was there and nothing was edited */
        JsonText_Free(&text);
        return 0;
    }
    add_comma(out, first);
    JsonText_String(out, "fusions");
    JsonText_Add(out, ": ");
    JsonText_Add(out, text.text ? text.text : "[]");
    JsonText_Free(&text);
    return 1;
}

/* --- equips --------------------------------------------------------------- */

static int equips_edited(const ModProject *project)
{
    return project->equip_count > 0;
}

/* One entry the editor set, as the game reads it: its card first, then its members. */
static void add_equip_entry(JsonText *out, int *first, const ModProjectEquip *edit, const JsonValue *body)
{
    const JsonValue *member;
    int inner = 1;
    add_comma(out, first);
    JsonText_Add(out, "{\"card\": ");
    JsonText_Number(out, edit->card);
    if (body && Json_Count(body) > 0) {
        JsonText_Add(out, ", ");
        /* The members of the parsed body, not its text: what it is, not how the script wrote it. */
        for (member = Json_At(body, 0); member; member = Json_Next(member))
            add_member(out, &inner, Json_Name(member) ? Json_Name(member) : "", member);
        JsonText_Add(out, "}");
    } else {
        /* No members: an entry with "add" and "remove" empty still is the editor's own, so
         * that the next Save knows to replace it. */
        JsonText_Add(out, ", \"add\": [], \"remove\": []}");
    }
}

/* The "equips" list: every old entry as it was, less the own entries the editor's rules name
 * (own_at, the script's: the place in this list of the entry the editor wrote), then one entry
 * per rule the script gives, at the end (the game takes the last entry that says anything,
 * tables.c equip_rule). A rule with an empty body is a removal: nothing is written in its place.
 * 0 when there is nothing to write (no old list and no edit). */
static int add_equips(JsonText *out, int *first, const JsonValue *value, const ModProject *project,
                      JsonDocument *const *equip_docs)
{
    JsonText text = {0};
    const JsonValue *entry;
    int inner = 1, i, any = 0, at = 0;
    const JsonValue *entries = Json_TypeOf(value) == JSON_ARRAY ? value : NULL;
    JsonText_Add(&text, "[");
    for (entry = Json_At(entries, 0); entry; entry = Json_Next(entry)) {
        int own = 0;
        at++;
        for (i = 0; i < project->equip_count; i++) own = own || project->equips[i].own_at == at;
        if (own) {
            /* The editor's own entry: written at the end instead (or not at all, when
             * nothing is left of it). */
            any = 1; /* its list stays, even when nothing is written in it */
            continue;
        }
        /* Not the editor's own entry: as it was, byte for byte. */
        add_element(&text, &inner, entry);
        any = 1;
    }
    for (i = 0; i < project->equip_count; i++) {
        const ModProjectEquip *edit = &project->equips[i];
        /* Nothing left of the rule: its own entry is gone, and no entry takes its place. */
        if (!edit->present) continue;
        add_equip_entry(&text, &inner, edit, equip_docs[i] ? Json_Root(equip_docs[i]) : NULL);
        any = 1;
    }
    JsonText_Add(&text, "]");
    if (text.failed) out->failed = 1;
    if (!value && !any) {
        JsonText_Free(&text);
        return 0;
    }
    add_comma(out, first);
    JsonText_String(out, "equips");
    JsonText_Add(out, ": ");
    JsonText_Add(out, text.text ? text.text : "[]");
    JsonText_Free(&text);
    return 1;
}

/* The tables the editor changed that the file does not have. */
static void add_missing_tables(JsonText *out, int *first, const ModProject *project, int *present,
                               JsonDocument *const *bodies)
{
    int table;
    for (table = 0; table < TABLE_COUNT; table++) {
        if (present[table] || !table_edited(project, table)) continue;
        add_table(out, first, table_names[table], NULL, table, project, bodies);
        present[table] = 1;
    }
}

int ModProject_Merge(const char *old, const ModProject *project, JsonText *out, char *why, size_t why_size)
{
    JsonDocument *old_doc = NULL, *merged_doc = NULL, **docs = NULL, **bodies = NULL, **equip_docs = NULL;
    const JsonValue *root = NULL, *cards = NULL, *member;
    Entry *entries = NULL;
    Item *items = NULL;
    JsonText compact = {0};
    char error[256], message[320];
    int count = project && project->count > 0 ? project->count : 0;
    int pool_count = project && project->pool_count > 0 ? project->pool_count : 0;
    int equip_count = project && project->equip_count > 0 ? project->equip_count : 0;
    int entry_count = 0, item_count = 0, i, j, has_cards = 0, ok = 0, first, any_fields = 0;
    int fusions_present = 0, equips_present = 0;
    int tables_present[TABLE_COUNT] = { 0, 0 }, tables_exist[TABLE_COUNT] = { 0, 0 };

    if (!project || !out) return fail(why, why_size, "no project");
    docs = calloc((size_t)(count > 0 ? count : 1), sizeof *docs);
    bodies = calloc((size_t)(pool_count > 0 ? pool_count : 1), sizeof *bodies);
    equip_docs = calloc((size_t)(equip_count > 0 ? equip_count : 1), sizeof *equip_docs);
    if (!docs || !bodies || !equip_docs) { fail(why, why_size, "out of memory"); goto done; }
    for (i = 0; i < pool_count; i++) {
        const char *body = project->pools[i].body ? project->pools[i].body : "{}";
        bodies[i] = Json_Parse(body, error, sizeof error);
        if (!bodies[i]) {
            pool_prefix(message, sizeof message, &project->pools[i]);
            snprintf(message + strlen(message), sizeof message - strlen(message), "the body: %s", error);
            fail(why, why_size, message);
            goto done;
        }
        if (!check_pool(&project->pools[i], bodies[i], why, why_size)) goto done;
    }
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
    /* The equip entries the editor set: each a card of the disc's, its body an object. */
    for (i = 0; i < equip_count; i++) {
        const ModProjectEquip *edit = &project->equips[i];
        if (edit->card < 1 || edit->card > 722) {
            snprintf(message, sizeof message, "equip card %d is not 1 to 722", edit->card);
            fail(why, why_size, message);
            goto done;
        }
        if (!edit->present) continue;
        equip_docs[i] = Json_Parse(edit->body ? edit->body : "{}", error, sizeof error);
        if (!equip_docs[i]) {
            snprintf(message, sizeof message, "equip card %d body: %s", edit->card, error);
            fail(why, why_size, message);
            goto done;
        }
        if (Json_TypeOf(Json_Root(equip_docs[i])) != JSON_OBJECT) {
            snprintf(message, sizeof message, "equip card %d body is not an object", edit->card);
            fail(why, why_size, message);
            goto done;
        }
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
            if (name && table_of(name) >= 0 && !tables_exist[table_of(name)] && first_named(root, member))
                tables_exist[table_of(name)] = 1;
        }
        for (member = Json_At(root, 0); member; member = Json_Next(member)) {
            const char *name = Json_Name(member);
            if (member == cards) { /* the first of two, as the game reads it */
                has_cards = 1;
                if (item_count == 0 && Json_Count(cards) > 0) continue;
                add_comma(&compact, &first);
                JsonText_String(&compact, "cards");
                JsonText_Add(&compact, ": ");
                add_cards(&compact, items, item_count, entries, project, docs);
                add_missing_tables(&compact, &first, project, tables_exist, bodies);
            } else if (name && strcmp(name, "fusions") == 0 && !fusions_present && first_named(root, member)) {
                /* The editor's fusion edits go here; a second "fusions" is kept as it is. */
                fusions_present = 1;
                if (Json_TypeOf(member) == JSON_STRING) {
                    if (fusion_edited(project)) {
                        snprintf(message, sizeof message, "mod.json: \"fusions\" names a file (%s)",
                                 Json_String(member, ""));
                        fail(why, why_size, message);
                        goto done;
                    }
                    add_member(&compact, &first, name, member);
                } else if (Json_TypeOf(member) != JSON_ARRAY) {
                    fail(why, why_size, "mod.json: \"fusions\" is not a list");
                    goto done;
                } else {
                    add_fusions(&compact, &first, member, project);
                }
            } else if (name && strcmp(name, "equips") == 0 && !equips_present && first_named(root, member)) {
                /* The editor's equip edits go here; a second "equips" is kept as it is. */
                equips_present = 1;
                if (Json_TypeOf(member) == JSON_STRING) {
                    if (equips_edited(project)) {
                        snprintf(message, sizeof message, "mod.json: \"equips\" names a file (%s)",
                                 Json_String(member, ""));
                        fail(why, why_size, message);
                        goto done;
                    }
                    add_member(&compact, &first, name, member);
                } else if (Json_TypeOf(member) != JSON_ARRAY) {
                    fail(why, why_size, "mod.json: \"equips\" is not a list");
                    goto done;
                } else {
                    add_equips(&compact, &first, member, project, equip_docs);
                }
            } else if (name && strcmp(name, "name") == 0 && project->name) {
                add_string_member(&compact, &first, "name", project->name);
            } else if (name && table_of(name) >= 0 && !tables_present[table_of(name)] &&
                       first_named(root, member)) {
                int table = table_of(name);
                tables_present[table] = 1;
                if (Json_TypeOf(member) == JSON_STRING) {
                    if (table_edited(project, table)) {
                        snprintf(message, sizeof message, "mod.json: \"%s\" names a file (%s)", name,
                                 Json_String(member, ""));
                        fail(why, why_size, message);
                        goto done;
                    }
                    add_member(&compact, &first, name, member);
                } else if (Json_TypeOf(member) != JSON_OBJECT) {
                    snprintf(message, sizeof message, "mod.json: \"%s\" is not an object", name);
                    fail(why, why_size, message);
                    goto done;
                } else if (!add_table(&compact, &first, name, member, table, project, bodies)) {
                    /* nothing left of it: an empty one that was there stays */
                    if (Json_Count(member) == 0) add_empty(&compact, &first, name);
                }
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
        /* A table that was not there goes after "cards" when there is one, else at the end. */
        if (!has_cards) add_missing_tables(&compact, &first, project, tables_exist, bodies);
        /* And the fusions after them, whether or not the file has "cards": an editor-made mod's is [] and
         * still leaves no place for them. */
        if (fusion_edited(project) && !fusions_present) add_fusions(&compact, &first, NULL, project);
        if (equips_edited(project) && !equips_present) add_equips(&compact, &first, NULL, project, equip_docs);
    } else {
        add_string_member(&compact, &first, "id", project->id ? project->id : "");
        add_string_member(&compact, &first, "name", project->name ? project->name : "");
        add_string_member(&compact, &first, "version", "1.0");
        add_comma(&compact, &first);
        JsonText_String(&compact, "cards");
        JsonText_Add(&compact, ": ");
        add_cards(&compact, items, item_count, entries, project, docs);
        for (i = 0; i < TABLE_COUNT; i++) {
            if (table_edited(project, i)) add_table(&compact, &first, table_names[i], NULL, i, project, bodies);
        }
        if (fusion_edited(project)) add_fusions(&compact, &first, NULL, project);
        if (equips_edited(project)) add_equips(&compact, &first, NULL, project, equip_docs);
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
    for (i = 0; i < pool_count; i++) {
        if (bodies && bodies[i]) Json_Free(bodies[i]);
    }
    for (i = 0; i < equip_count; i++) {
        if (equip_docs && equip_docs[i]) Json_Free(equip_docs[i]);
    }
    free(docs);
    free(bodies);
    free(equip_docs);
    free(entries);
    free(items);
    return ok;
}
