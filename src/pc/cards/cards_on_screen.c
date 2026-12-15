/* The card the player is looking at now (cards_on_screen.h): where the in-game editor opens.
 *
 * Each screen is read where it keeps the card it shows, not from a copy that may be stale:
 *  - the card viewer, whichever screen opened it, publishes its card in gDuel_wViewerCardID
 *    (duel_card_viewer.h);
 *  - the Library's card view has it in its motion state's selected_card_id, its grid under
 *    the cursor (Library_GetGridCursorCardId), and only for a card the player has seen;
 *  - Build Deck, and the pre-duel chest that reuses it (gMain_bModeRunnerStep == 0x80), keep
 *    the row under the cursor in the active pane's list;
 *  - the duel's own cursors: the hand's slot or the field cell, through the same tables
 *    DuelScene_UpdateHandActions and DuelField_RefreshCursorCardInfo read.
 * A card a mod added is given by the disc card it is a copy of, Cards_BaseId. */
#include "cards_on_screen.h"
#include "cards.h"
#include "types.h"
#include "game/ai_script.h"
#include "game/build_deck.h"
#include "game/card_constants.h"
#include "game/duel_card.h"
#include "game/duel_card_viewer.h"
#include "game/duel_effect_states.h"
#include "game/duel_grid.h"
#include "game/duel_scene.h"
#include "game/library.h"
#include "game/library_graphics.h"
#include "game/main_mode_state.h"
#include "game/main_modes.h"

/* A card id as the disc knows it (1 to CARD_COUNT), or 0. */
static int disc_card(int id)
{
    if (id < CARD_ID_FIRST) return 0;   /* no card: Cards_BaseId is asked only of one */
    if (id > CARD_COUNT) id = Cards_BaseId(id);
    return id >= CARD_ID_FIRST && id <= CARD_COUNT ? id : 0;
}

/* Whether a card record of `side` is the local player's: against the CPU the human is side
 * 0 (gDuel_bOpponentID is then not negative, as Duel_MarkCreatedCardKnown takes it); with
 * two players both sides are someone's, and this screen's is the side whose turn it is. */
static int players_side(int side)
{
    return gDuel_bOpponentID >= 0 ? side == 0 : side == gDuel_bActiveSide;
}

/* A gDuel_aCardRecords entry as the player sees it: its id, or 0 for an index no record
 * has (an empty hand slot's table entry may be anything), an empty slot, or a face-down
 * card of the other side, which the player cannot know. */
static int record_card(int index)
{
    DuelCardRecord *record;
    u16 flags;
    if (index < 0 || index >= DUEL_CARD_RECORD_COUNT) return 0;
    record = &gDuel_aCardRecords[index];
    flags = record->status.f.flags;
    if (!(flags & DUEL_CARD_FLAG_OCCUPIED)) return 0;
    if ((flags & DUEL_CARD_FLAG_FACE_DOWN) && !players_side(index / DUEL_CARD_SIDE_RECORD_COUNT))
        return 0;
    return disc_card(record->card_id);
}

static int library_card(void)
{
    LibraryState *state = &gLibrary_State;
    int id;
    if ((state->motion.state & 0xF) == 2) return disc_card((u16)state->motion.selected_card_id);
    id = Library_GetGridCursorCardId(state);
    if (!(Library_GetCardFlags(state, id) & LIBRARY_CARD_FLAG_KNOWN)) return 0;
    return disc_card(id);
}

static int build_deck_card(void)
{
    if (!gBuildDeck_pState) return 0;
    return disc_card(BuildDeck_GetActiveCardID(&gBuildDeck_pState->lists[gBuildDeck_pState->pane_index]));
}

/* The side of the duel a selection record is in, from the record itself: the cursor may
 * outlive the turn it was made on, so gDuel_bActiveSide is not asked. */
static int cursor_side(const DuelSelectionRecord *cursor)
{
    const DuelSelectionRecord *first = &gDuel_abSelectionSides[0].records[0];
    const DuelSelectionRecord *last = first + DUEL_SIDE_COUNT * DUEL_SELECTION_RECORDS_PER_SIDE;
    if (cursor < first || cursor >= last) return gDuel_bActiveSide;
    return (int)(cursor - first) / DUEL_SELECTION_RECORDS_PER_SIDE;
}

/* The duel's cursor: record 0 is the hand's, records 2 and 3 the field's, 1 the pick
 * cursor's (duel_scene.h, duel_scene.c), which shows no card of its own. */
static int duel_card(void)
{
    DuelSelectionRecord *cursor = gDuel_pActiveSelectionRecord;
    int side, index;
    if (!cursor) return 0;
    side = cursor_side(cursor);
    if (cursor->record_index == 0) {
        if ((s8)cursor->hand_cursor_slot < 0 || (s8)cursor->hand_cursor_slot >= HAND_SIZE) return 0;
        return record_card(gDuel_abHandCardRecordIndices[(s8)cursor->hand_cursor_slot + side * HAND_SIZE]);
    }
    if (cursor->record_index != 2 && cursor->record_index != 3) return 0;
    if (cursor->row < 0 || cursor->col < 0 ||
        cursor->row * DUEL_FIELD_ROW_SIZE + cursor->col >= DUEL_FIELD_SIDE_GRID_SLOT_COUNT) return 0;
    index = cursor->row * DUEL_FIELD_ROW_SIZE + cursor->col + side * DUEL_FIELD_SIDE_GRID_SLOT_COUNT;
    return record_card(gDuel_abFieldGridCardRecordIndices.flat[index]);
}

int Cards_OnScreen(void)
{
    int mode, effect = gDuel_bEffectState & DUEL_EFFECT_STATE_INDEX_MASK;
    /* The byte holds the effect's id in its low bits and flags above them (0x80 while
     * it is up), so the id is what is compared. */
    if (effect == DUEL_EFFECT_STATE_CARD_VIEWER) return disc_card((u16)gDuel_wViewerCardID);
    mode = gMain_bActiveModeState & MAIN_MODE_STATE_MODE_MASK;
    if (mode == MAIN_MODE_LIBRARY) return library_card();
    if (mode == MAIN_MODE_BUILD_DECK) return build_deck_card();
    if (mode == MAIN_MODE_DUEL) {
        if (gMain_bModeRunnerStep == 0x80) return build_deck_card();
        if (effect == 0) return duel_card();
    }
    return 0;
}
