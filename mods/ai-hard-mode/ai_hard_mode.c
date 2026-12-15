/* API 4 adapter. No opponent tables, bytecode or real field stats are patched.
 * Planning owns only the pending selection; the game executes every action. */
#include "planner.h"
#define AI_GET_HAND_SIZE_RETURNS_S32 /* Native override serves word-sized callers. */
#include "game/ai.h"
#include "game/ai_script.h"
#include "game/duel_card.h"
#include "game/duel_scene.h"
#define D_8009B360_AS_SIDE_ARRAY
#define DUEL_TERRAIN_SCALAR_IN_DATA
#include "game/duel_effect_object_pool.h"
#include "game/duel_card_stat_rules.h"
#define DUEL_PACKAGE_STAGE_RAW_ARENAS
#include "game/display_object_system.h"
#include "pc/cards/cards.h"
#include "pc/cards/monster_effects_duel.h"
#include "pc/cards/fields.h"
#include "pc/cards/tables.h"
#include "pc/mods/modapi.h"
#include <string.h>

static const MemoriesModHost *host;
static void *original_init, *original_run, *original_window, *original_swap;
static void *original_search[5];

static int setting(const char *key, int fallback, int low, int high)
{
    int n = host->setting(host, key, fallback);
    return n < low ? low : n > high ? high : n;
}
static int active(void)
{
    return gDuel_bActiveSide < 2 && gDuel_bSide0ControllerSelector[gDuel_bActiveSide] >= 0 &&
        gDuel_bOpponentID >= 1 && gDuel_bOpponentID < AI_OPPONENT_COUNT &&
        (gAiScript_State.script_base == (u8 *)&gFile_StagingBuffer || gAiScript_State.script_base == gAiScript_abFieldScript);
}
static int sees_hidden(void)
{
    int mode = setting("hidden_cards", 0, 0, 2), id = gDuel_bOpponentID;
    if (mode) return mode == 2;
    return id == 8 || id == 15 || (id >= 35 && id <= 38);
}
static HmOptions options(void)
{
    HmOptions o;
    o.hand = setting("hand_planning", 1, 0, 1);
    o.fusion = setting("fusion_search", 1, 0, 1);
    o.guardian = setting("guardian_stars", 1, 0, 1);
    o.attacks = setting("attack_planning", 1, 0, 1);
    o.defense = setting("defensive_positions", 1, 0, 1);
    o.spells = setting("spell_timing", 1, 0, 1);
    o.effective = setting("effective_stats", 1, 0, 1);
    o.materials = setting("fusion_materials", 4, 2, 5);
    o.budget = setting("search_budget", 6000, 128, 20000);
    o.blind_risk = setting("blind_risk", 50, 0, 100);
    o.material_cost = setting("material_cost", 150, 0, 1000);
    o.trades = setting("equal_trades", 1, 0, 1);
    o.persistent_shield_attacks = setting("persistent_shield_attacks", 1, 0, 1);
    o.blind_defense = setting("blind_defense", 1, 0, 1);
    o.effects = setting("effects", 1, 0, 1);
    return o;
}
static int actual_hand(int side)
{
    int i, n = 0;
    for (i = 0; i < 5; i++) n += gDuel_aSideStates[side].hand[i] >= 0;
    return n;
}
static int available(int side)
{
    int h = actual_hand(side), left = 40 - gDuel_aSideStates[side].deck_draw_cursor;
    if (left < 0) left = 0;
    if (left > 40) left = 40;
    /* The retail materializer's deck encoding starts at slot 16. */
    return h < 5 ? h : h + left;
}
static s32 window(void)
{
    int n, mode;
    if (!active()) return ((s32 (*)(void))original_window)();
    mode = setting("deck_access", 0, 0, 2);
    n = mode == 1 ? 5 : mode == 2 ? setting("deck_window", 20, 5, 20) :
        ((s32 (*)(void))original_window)();
    if (n < 0) n = 0;
    if (n > HM_HAND) n = HM_HAND;
    if (n > available(gDuel_bActiveSide)) n = available(gDuel_bActiveSide);
    return (s8)n;
}
static void clear_tails(void)
{
    int side;
    for (side = 0; side < 2; side++) {
        int i, n = actual_hand(gDuel_bActiveSide ^ side);
        int left = 40 - gDuel_aSideStates[gDuel_bActiveSide ^ side].deck_draw_cursor;
        if (left > 0 && left <= 40) n += left;
        for (i = 11 + n; i < 56; i++)
            memset(&gDuel_aActiveCards[i + side * 55], 0, sizeof(AiActiveCard));
    }
}
static void initialize(u8 *script)
{
    ((void (*)(u8 *))original_init)(script);
    if (active()) clear_tails();
}
static int doom(int action)
{
    return action == MONSTER_DO_DESTROY_BOTH ? HM_DOOM : action ? HM_DOOM_SPARE : 0;
}
static HmCard card_info(int id)
{
    HmCard c = {0};
    unsigned stats;
    if (!Cards_Valid(id)) return c;
    stats = (unsigned)gDuel_adwCardStats[id - 1];
    c.id = id; c.effect = Cards_EffectId(id);
    c.type = (stats >> CARD_STAT_TYPE_SHIFT) & CARD_STAT_TYPE_MASK;
    /* A replacement Magic/Trap has data-defined behavior.  Its retail
     * effect is only a trigger/compatibility identity; plan it as a retail
     * spell or trap only when the mod explicitly supplied that analogue. */
    if (c.type == CARD_TYPE_MAGIC || c.type == CARD_TYPE_TRAP) {
        int ai = Cards_AiId(id);
        c.effect = ai > 0 ? ai : 0;
    }
    c.attack = (stats & CARD_STAT_VALUE_MASK) * CARD_STAT_SCALE;
    c.defense = ((stats >> CARD_STAT_DEFENSE_SHIFT) & CARD_STAT_VALUE_MASK) * CARD_STAT_SCALE;
    c.star = (stats >> CARD_STAT_GUARDIAN_STAR_1_SHIFT) & 15;
    c.star2 = (stats >> CARD_STAT_GUARDIAN_STAR_2_SHIFT) & 15;
    if (c.type < CARD_TYPE_MAGIC) {
        if (MonsterEffects_BattleImmunity(-1, -id) < 0) c.flags |= HM_IMMUNE;
        if (MonsterEffects_HasPiercingDamage(-id, -1)) c.flags |= HM_PIERCE;
        c.flags |= doom(MonsterEffects_DestroysBoth(-id));
    }
    return c;
}
static int terrain(int type, int field)
{
    int bonus;
    /* A mod's "terrain_bonus" first, as Duel_GetTerrainBoost asks it. */
    if (type >= 0 && type < 20 && Tables_TerrainBonus(field, type, &bonus)) return bonus;
    return type >= 0 && type < 20 && field >= 1 && field <= 6 ?
        gDuel_aTerrainBoost[type][field - 1] * CARD_STAT_SCALE : 0;
}
static int ritual(int id) { return Duel_CheckRitual(0, id); }
/* A card's "monster_effects", as the planner weighs them: only what the plan
 * can account for, and no more entries than it has room for. */
static int effects_of(int id, HmEffect *out)
{
    const MonsterEffect *effects;
    const MonsterEffectEx *effects_ex = NULL;
    int n, e, count = 0;
    if (!id || id < 0) return 0;
    n = Cards_MonsterEffects(id, &effects);
    if (!effects) return 0;
    Cards_MonsterEffectsEx(id, &effects_ex);
    for (e = 0; e < n && count < HM_FX_MAX; e++) {
        HmEffect *h = &out[count++];
        h->when = effects[e].when; h->action = effects[e].action; h->target = effects[e].target;
        h->attack = effects[e].attack; h->defense = effects[e].defense;
        /* A "for_each" amount depends on a count the board only partly has;
           an amount past a short is kept at its ends, never wrapped. */
        h->amount = effects[e].amount > 0x7fff ? 0x7fff :
            effects[e].amount < -0x8000 ? -0x8000 : (short)effects[e].amount;
        h->each = effects[e].each;
        h->card = effects[e].card > 0x7fff ? 0x7fff : (short)effects[e].card;
        h->conds = effects_ex ? effects_ex[e].cond_count : 0;
    }
    return count;
}
static int star_matchup(int attacker, int defender) { return Duel_CalcGuardianStarMatchup(attacker, defender); }
static const HmRules rules = {card_info, Duel_CheckFusion, Duel_CheckEquip, terrain, ritual, effects_of};

static HmCard snapshot(int index, int effective, int secret)
{
    AiActiveCard a = gDuel_aActiveCards[index];
    HmCard c = {0};
    if (!a.card_id) return c;
    /* Redact before looking up metadata, including custom effect identities. */
    if (secret && !sees_hidden() && (a.flags & HM_DOWN)) {
        c.id = -1; c.flags = a.flags & (HM_USED | HM_DOWN | HM_DEFENSE);
        c.type = index >= 61 ? 21 : 0;
        return c;
    }
    c = card_info(a.card_id);
    c.flags = (c.flags & (HM_IMMUNE | HM_PIERCE | HM_DOOM | HM_DOOM_SPARE)) | (a.flags & (HM_USED | HM_DOWN | HM_DEFENSE));
    if (effective) { c.attack = a.attack; c.defense = a.defense; }
    c.star = a.guardian_star;
    return c;
}
static unsigned char card_shield_reset(int card_id)
{
    const MonsterEffect *effects;
    const MonsterEffectEx *effects_ex = NULL;
    int n, e;
    if (card_id <= 0) return HM_RESET_TURN;
    n = Cards_MonsterEffects(card_id, &effects);
    Cards_MonsterEffectsEx(card_id, &effects_ex);
    for (e = 0; e < n; e++) {
        const MonsterEffectEx *ex = effects_ex ? &effects_ex[e] : NULL;
        if (effects[e].when == MONSTER_WHEN_FACE_UP &&
            effects[e].action == MONSTER_DO_BATTLE_IMMUNITY &&
            ex && ex->battle_modifier != MONSTER_BATTLE_MOD_ALWAYS &&
            ex->battle_modifier <= MONSTER_BATTLE_MOD_AFTER_3_ATTACKS)
            return ex->battle_reset;
    }
    return HM_RESET_TURN;
}

static HmBoard board(const HmOptions *o)
{
    HmBoard b = {0};
    int i, j, side = gDuel_bActiveSide;
    b.hand_count = window();
    /* Added fields borrow a retail gDuel_bTerrain package solely for the
     * original board renderer.  Planning must score their logical field,
     * just as Duel_GetTerrainBoost does. */
    b.terrain = Fields_Active() >= 0 ? Fields_Active() : gDuel_bTerrain;
    b.spellbinding = (int)Tables_Value(TABLES_VALUE_SPELLBINDING, 500);
    b.shadow_spell = (int)Tables_Value(TABLES_VALUE_SHADOW_SPELL, 1000);
    b.lp = gDuel_aSideStates[side].life_points.unsigned_value;
    b.max_lp = gDuel_aSideStates[side].max_life_points;
    b.enemy_lp = gDuel_aSideStates[side ^ 1].life_points.unsigned_value;
    b.pinned = gDuel_aSideStates[side].swords_turns_remaining != 0;
    /* The opponent's count drops at the start of its own turn
       (DuelScene_UpdateDrawPhase), so at 1 it attacks again on its next
       turn. */
    b.enemy_pinned = gDuel_aSideStates[side ^ 1].swords_turns_remaining > 1;
    for (i = 0; i < 5; i++) {
        b.own[i] = snapshot(1 + i, o->effective, 0);
        if (b.own[i].id) b.own[i].zone = i + 1;
        b.enemy[i] = snapshot(56 + i, o->effective, 1);
        b.back[i] = snapshot(6 + i, o->effective, 0);
        b.enemy_back[i] = snapshot(61 + i, o->effective, 1);
    }
    /* A face-down monster is not summoned yet: its effects do not fire
     * until it is turned up. A hidden enemy (id -1) gets none either -- what
     * the player's face-down card would do is the player's. */
    if (o->effects && rules.effects) for (i = 0; i < 5; i++) {
        if (b.own[i].id > 0 && !(b.own[i].flags & HM_DOWN))
            b.own_fx_count[i] = (unsigned char)rules.effects(b.own[i].id, b.own_fx[i]);
        if (b.enemy[i].id > 0 && !(b.enemy[i].flags & HM_DOWN))
            b.enemy_fx_count[i] = (unsigned char)rules.effects(b.enemy[i].id, b.enemy_fx[i]);
    }
    /* Battle immunity and piercing (MonsterEffects_*), of each monster against all, and of each pair. */
    for (i = 0; i < 5; i++) {
        int j, own_rec = side * 15 + 5 + i, enemy_rec = (side ^ 1) * 15 + 5 + i;
        if (b.own[i].id > 0) {
            int imm = MonsterEffects_BattleImmunity(-1, own_rec);
            if (imm < 0) b.own[i].flags |= HM_IMMUNE;
            else if (imm > 0) {
                b.own_shields[i] = (unsigned char)imm;
                b.own_shield_reset[i] = card_shield_reset(b.own[i].id);
            }
            if (MonsterEffects_HasPiercingDamage(own_rec, -1)) b.own[i].flags |= HM_PIERCE;
            b.own[i].flags |= doom(MonsterEffects_DestroysBoth(own_rec));
        }
        if (b.enemy[i].id > 0) {
            int imm = MonsterEffects_BattleImmunity(-1, enemy_rec);
            if (imm < 0) b.enemy[i].flags |= HM_IMMUNE;
            else if (imm > 0) {
                b.enemy_shields[i] = (unsigned char)imm;
                b.enemy_shield_reset[i] = card_shield_reset(b.enemy[i].id);
            }
            if (MonsterEffects_HasPiercingDamage(enemy_rec, -1)) b.enemy[i].flags |= HM_PIERCE;
            b.enemy[i].flags |= doom(MonsterEffects_DestroysBoth(enemy_rec));
        }
        for (j = 0; j < 5; j++) {
            int e_rec = (side ^ 1) * 15 + 5 + j;
            if (b.own[i].id > 0 && b.enemy[j].id > 0) {
                if (MonsterEffects_BattleImmunity(own_rec, e_rec) < 0)
                    b.enemy_immune[j] |= (unsigned char)(1u << i);
                if (MonsterEffects_HasPiercingDamage(own_rec, e_rec))
                    b.own_pierce[i] |= (unsigned char)(1u << j);
                if (MonsterEffects_BattleImmunity(e_rec, own_rec) < 0)
                    b.own_immune[i] |= (unsigned char)(1u << j);
                if (MonsterEffects_HasPiercingDamage(e_rec, own_rec))
                    b.enemy_pierce[j] |= (unsigned char)(1u << i);
            }
        }
    }
    /* The "combat" boosts each monster puts on the one it battles, as the
       game foresees them; not for a hidden enemy, nor on printed stats. */
    if (o->effective) for (i = 0; i < 5; i++) for (j = 0; j < 5; j++) if (b.own[i].id > 0 && b.enemy[j].id > 0) {
        int d;
        for (d = 0; d < 2; d++) {
            b.edge[i][j][d] = MonsterEffects_AiBattleEdge(1 + i, 56 + j, d);
            b.hit[j][i][d] = MonsterEffects_AiBattleEdge(56 + j, 1 + i, d);
        }
    }
    for (i = 0; i < b.hand_count; i++) b.hand[i] = card_info(gDuel_aActiveCards[11+i].card_id);
    return b;
}

/* Keep aliased VM operands intact: a visibility register may also supply
 * mode/type/set arguments or be the output. Substitute a spare register in
 * a temporary operand stream, restoring both the spare and the real cursor. */
static void search(int which, int hide_operand, int dest_operand)
{
    u8 operands[5], *cursor;
    int reg, i, used, saved, count = dest_operand + 1;
    if (!active()) { ((void (*)(void))original_search[which])(); return; }
    cursor = gAiScript_State.script_cursor;
    memcpy(operands, cursor, count);
    for (reg = 0; reg < AI_SCRIPT_MEMORY_COUNT; reg++) {
        used = 0;
        for (i = 0; i < count; i++) if (operands[i] == reg) used = 1;
        if (!used) break;
    }
    if (reg == AI_SCRIPT_MEMORY_COUNT) { ((void (*)(void))original_search[which])(); return; }
    saved = gAiScript_aMemory[reg];
    operands[hide_operand] = reg;
    gAiScript_aMemory[reg] = !sees_hidden();
    gAiScript_State.script_cursor = operands;
    ((void (*)(void))original_search[which])();
    gAiScript_State.script_cursor = cursor + count;
    gAiScript_aMemory[reg] = saved;
}
static void strongest(void) { search(0, 2, 4); }
static void weakest(void) { search(1, 2, 4); }
static void find_card(void) { search(2, 2, 3); }
static void match_type(void) { search(3, 2, 4); }
static void defense_stopper(void) { search(4, 0, 1); }

static void retail_star(HmBoard *b, const HmOptions *o)
{
    int i, dest = gAi_Selection.bytes[6], id = 0;
    HmCard c;
    if (dest >= 1 && dest <= 5 && !gAi_Selection.bytes[8]) id = b->own[dest-1].id;
    for (i = 0; i < 5 && gAi_Selection.bytes[i]; i++) {
        int slot = gAi_Selection.bytes[i] - 11, next;
        if (slot < 0 || slot >= b->hand_count) return;
        if (!id) id = b->hand[slot].id;
        else {
            next = rules.fusion(id, b->hand[slot].id);
            if (next) id = next;
            else if (!rules.equip(b->hand[slot].id, id)) return;
        }
    }
    c = card_info(id);
    if (c.id && c.type < 20) gAi_Selection.bytes[7] = Hm_ChooseStar(b, o, c, b->pinned);
}

static s32 run(void)
{
    HmOptions o;
    HmBoard b;
    HmDecision d, retail = {{0}, 0, 0, 0};
    int hand, fallback = 0;
    if (!active()) return ((s32 (*)(void))original_run)();
    o = options(); hand = gAiScript_State.script_base == (u8 *)&gFile_StagingBuffer;
    if ((hand && !o.hand) || (!hand && (!o.attacks || !o.defense || !o.spells))) {
        retail.result = ((s32 (*)(void))original_run)();
        if (!retail.result) return 0;
        memcpy(retail.selection, gAi_Selection.bytes, 12);
        fallback = 1;
        /* Discard temporary target marks left by the retail interpreter. */
        Ai_RefreshBoardSnapshot(); clear_tails();
    }
    b = board(&o);
    if (hand && !o.hand) {
        if (o.guardian) retail_star(&b, &o);
        memcpy(retail.selection, gAi_Selection.bytes, 12);
        d = retail;
    } else {
        d = hand ? Hm_PlanHand(&b, &o, &rules) : Hm_PlanField(&b, &o, &rules, fallback ? &retail : 0);
    }
    if (!d.result) return ((s32 (*)(void))original_run)();
    memcpy(gAi_Selection.bytes, d.selection, 12);
    if (setting("trace", 0, 0, 1))
        host->log(host, "opponent=%d phase=%s result=%d card=%d target=%d defense=%d score=%d nodes=%d",
                  gDuel_bOpponentID, hand ? "hand" : "field", d.result,
                  hand ? d.selection[0] : d.selection[9], hand ? d.selection[6] : d.selection[10],
                  hand ? 0 : d.selection[11], d.score, d.nodes);
    return d.result;
}

/* Same materialization contract as Duel_ApplyAiHandSelection, choosing the least valuable
 * unreserved held card instead of the first. Every swap stays within this
 * side's existing combined-deck records; no card is created or discarded. */
static void swap_selection(void)
{
    int held[5], i, j, chosen, side = gDuel_bActiveSide;
    if (!active() || !setting("preserve_hand", 1, 0, 1)) {
        ((void (*)(void))original_swap)(); return;
    }
    for (i = 0; i < 5; i++) held[i] = gDuel_pActiveSideState->hand[i];
    for (i = 0; i < 5 && gAi_Selection.bytes[i]; i++)
        if (gAi_Selection.bytes[i] >= 11 && gAi_Selection.bytes[i] < 16) held[gAi_Selection.bytes[i]-11] = -1;
    for (i = 0; i < 5 && gAi_Selection.bytes[i]; i++) {
        int slot = gAi_Selection.bytes[i], index, v, record;
        DuelDeckCardRecord *a, *other, tmp;
        DisplayObject *old;
        if (slot < 16) continue;
        if (slot >= 11 + available(side)) return;
        index = gDuel_aActiveCards[slot].deck_index;
        if (index < side * 40 || index >= side * 40 + 40) return;
        chosen = -1;
        for (j = 0; j < 5; j++) if (held[j] >= side*40 && held[j] < side*40+40 &&
            (chosen < 0 || Hm_KeepValue(card_info(gDuel_aDeckCardRecords[held[j]].id)) <
                           Hm_KeepValue(card_info(gDuel_aDeckCardRecords[held[chosen]].id)))) chosen = j;
        if (chosen < 0) return;
        a = &gDuel_aDeckCardRecords[held[chosen]]; other = &gDuel_aDeckCardRecords[index];
        v = a->deck_index; a->deck_index = other->deck_index; other->deck_index = v;
        tmp = *a; *a = *other; *other = tmp;
        record = gDuel_abHandCardRecordIndices[chosen + side * 5];
        old = gDuelHand_aSlots[chosen].object;
        Duel_SetupCardRecord(record, a->deck_index);
        gDuelHand_aSlots[chosen].object = Duel_CreateHandCardDisplayObject(&gDuel_aCardRecords[record], old->xy.s.x, old->xy.s.y);
        DisplayObject_ReleaseIfPresent(old);
        gDuel_pActiveSideState->hand[chosen] = a->deck_index;
        gAi_Selection.bytes[i] = chosen + 11;
        held[chosen] = -1;
    }
}

int MemoriesModInit(const MemoriesModHost *from, MemoriesMod *mod)
{
    if (from->api < 4) return 0;
    host = from; mod->api = 4;
    Hm_StarMatchup = star_matchup;
    return host->hook(host, (void *)AiScript_Init, (void *)initialize, &original_init) &&
        host->hook(host, (void *)AiScript_Run, (void *)run, &original_run) &&
        host->hook(host, (void *)Ai_GetHandSearchCount, (void *)window, &original_window) &&
        host->hook(host, (void *)Duel_ApplyAiHandSelection, (void *)swap_selection, &original_swap) &&
        host->hook(host, (void *)AiScript_FindStrongest, (void *)strongest, &original_search[0]) &&
        host->hook(host, (void *)AiScript_FindWeakest, (void *)weakest, &original_search[1]) &&
        host->hook(host, (void *)AiScript_FindCard, (void *)find_card, &original_search[2]) &&
        host->hook(host, (void *)AiScript_MatchType, (void *)match_type, &original_search[3]) &&
        host->hook(host, (void *)AiScript_FindDefenseStopper, (void *)defense_stopper, &original_search[4]);
}
