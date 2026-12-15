#include "disc_pools.h"
#include "pc/sdk/disc.h"
#include "game/card_constants.h"
#include <stdlib.h>
#include <string.h>

static int read_state; /* 0 unread, 1 read, -1 not readable */
static unsigned short (*rows)[DISC_POOL_COUNT][CARD_COUNT];

void DiscPools_Reset(void)
{
    free(rows);
    rows = NULL;
    read_state = 0;
}

static int read_pools(void)
{
    static unsigned char block[DROPS_SECTORS * 2048];
    int lba, duelist, pool, i;
    unsigned size;
    if (read_state) return read_state > 0;
    read_state = -1;
    if (Memories_DiscFileInfo(WA_PATH, &lba, &size) != 0 || lba < 0 ||
        size < (unsigned)(DROPS_SECTOR + DUELISTS * DROPS_SECTORS) * 2048u)
        return 0;
    rows = calloc(DUELISTS, sizeof(*rows));
    if (!rows) return 0;
    for (duelist = 1; duelist <= DUELISTS; duelist++) {
        if (Memories_DiscReadSectors(lba + DROPS_SECTOR + (duelist - 1) * DROPS_SECTORS, DROPS_SECTORS, block) !=
            DROPS_SECTORS) {
            free(rows);
            rows = NULL;
            return 0;
        }
        for (pool = 0; pool < DISC_POOL_COUNT; pool++) {
            const unsigned char *row = block + pool * DROP_ROW;
            for (i = 0; i < CARD_COUNT; i++)
                rows[duelist - 1][pool][i] = (unsigned short)(row[i * 2] | (unsigned)row[i * 2 + 1] << 8);
        }
    }
    read_state = 1;
    return 1;
}

const unsigned short *DiscPools_Row(int duelist, int pool)
{
    if (duelist < 1 || duelist > DUELISTS || pool < 0 || pool >= DISC_POOL_COUNT || !read_pools()) return NULL;
    return rows[duelist - 1][pool];
}
