/* The Reward Pool Selector mod (mod.json beside this file; notes/card-drops.md,
 * "Mods"): a won duel's cards come from the opponent's pool the player chose,
 * whatever the rank. The rank itself, and the starchips it gives, stay the
 * duel's own. */
#include "types.h"
#include "game/duel_scene.h"
#include "pc/mods/modapi.h"

/* The "pool" setting: 0 leaves the pool to the rank, as the game does; then
 * Duel_SelectCardDrop's pools in their own order, S/A-POW, B/C/D and S/A-TEC. */
#define POOL_BY_RANK 0
#define POOL_LAST 3

static const MemoriesModHost *host;
static s32 (*select_drop)(s32 pool_index);

static s32 select_from_chosen(s32 pool_index)
{
    int chosen = host->setting(host, "pool", POOL_BY_RANK);

    if (chosen > POOL_BY_RANK && chosen <= POOL_LAST) {
        pool_index = chosen - 1;
    }
    return select_drop(pool_index);
}

int MemoriesModInit(const MemoriesModHost *from, MemoriesMod *mod)
{
    if (from->api < 4) {
        return 0;
    }
    host = from;
    mod->api = 4;
    return host->hook(host, (void *)Duel_SelectCardDrop, (void *)select_from_chosen, (void **)&select_drop) != 0;
}
