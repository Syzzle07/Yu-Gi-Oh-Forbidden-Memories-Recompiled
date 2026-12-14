#ifndef MEMORIES_PC_MODS_MOD_PROJECT_H
#define MEMORIES_PC_MODS_MOD_PROJECT_H
/* Merges what the in-game editor changed about a mod's cards into the mod's
 * mod.json text, keeping every other member of the file as it was. */
#include <stddef.h>
#include "json_write.h"

/* One card the editor changed: `id` the disc card's number (1 to 722), `fields` a JSON object's text with ALL the
 * fields the mod is to have for it among ModProject_Fields, "{}" for none. */
typedef struct ModProjectCard { int id; const char *fields; } ModProjectCard;

/* The card keys the editor owns, in the order they are written; NULL ends it. */
extern const char *const ModProject_Fields[];   /* "name", "description", "attack", "defense", "type",
                                                   "attribute", "level", "stars" */

typedef struct ModProject {
    const char *id, *name;            /* written first when `old` is NULL; `name` also replaces the old one when
                                        not NULL */
    const ModProjectCard *cards;      /* no card twice */
    int count;
    int (*card_named)(const char *name);   /* a card's number by its disc name, 0 for none ("replace" may be a
                                             name); may be NULL */
} ModProject;

/* The new mod.json in `out`, laid out by JsonText_Value (indent 0) and ended with a newline: 1, or 0 with why in
 * `why`. `old` is the file's text, or NULL for a new mod. */
int ModProject_Merge(const char *old, const ModProject *project, JsonText *out, char *why, size_t why_size);

#endif
