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

/* One opponent's pool the editor changed: the edit's whole text, "{}" to take it away. `key` is "drops" or "decks",
 * `duelist` the opponent's name on the disc, `pool` "pow", "bcd" or "tec", and NULL in "decks", whose body is the
 * duelist's value itself. */
typedef struct ModProjectPool { const char *key, *duelist, *pool, *body; } ModProjectPool;

/* One fusion rule the editor set: the two cards of the pair (either order) and what they make, 0 to forbid it. */
typedef struct ModProjectFusion { int a, b, result; } ModProjectFusion;

/* One equip entry the editor set: `card` the disc equip card's number (1 to 722), `present` whether mod.json is to
 * have the entry at all (0: the card's own entry is taken away), `body` a JSON object's text with the entry's
 * members but "card" (it is written first), as the game reads them ("{}" for an entry of nothing but its card), and
 * `own_at` the place (1-based) in the old file's "equips" list of the entry the editor's own: that entry is left
 * out, and this one written after every other (0: none, as when the editor has no own entry of the card). The
 * script decides it: the entry at that place is the one it reads as its own. */
typedef struct ModProjectEquip { int card; int present; const char *body; int own_at; } ModProjectEquip;

typedef struct ModProject {
    const char *id, *name;            /* written first when `old` is NULL; `name` also replaces the old one when
                                        not NULL */
    const ModProjectCard *cards;      /* no card twice; may be NULL when count is 0 */
    int count;
    int (*card_named)(const char *name);   /* a card's number by its disc name, 0 for none ("replace" may be a
                                             name); may be NULL */
    const ModProjectPool *pools;
    int pool_count;
    int (*same_duelist)(const char *written, const char *duelist);   /* whether a name in the file is that
                                                                       opponent; NULL: the same text */
    const ModProjectFusion *fusions;  /* no pair twice; may be NULL when fusion_count is 0 */
    int fusion_count;
    const int *fusion_removed;       /* results the editor took away (-1: every rule); may be NULL */
    int fusion_removed_count;        /* how many there are */
    const ModProjectEquip *equips;    /* no card twice; may be NULL when equip_count is 0 */
    int equip_count;
} ModProject;

/* The new mod.json in `out`, laid out by JsonText_Value (indent 0) and ended with a newline: 1, or 0 with why in
 * `why`. `old` is the file's text, or NULL for a new mod. */
int ModProject_Merge(const char *old, const ModProject *project, JsonText *out, char *why, size_t why_size);

#endif
