#!/usr/bin/env python3
"""What the AI Hard Mode planner does about monster effects, played in the
built game (needs the player's disc): the four boards of ai_effects_runtime
with the mod on, and two of the players' examples.

Each case makes a small data mod in a test user folder that gives one disc
monster an effect, starts a duel through yfm_control against Simon Muran (his
deck poked to forty copies of one attacker, Swamp Battleguard, 1800 ATK),
puts a fixed board down and lets the computer play its turn with the
ai-hard-mode mod applied (mod.ai-hard-mode=1, the mod beside the executable):
the computer has one face-up attack-position monster able to attack, the
player has the monster with the effect and, where the case says so, a second
one without it. What the computer attacked is read back from the field, the
life points and the attacker's "used this turn" flag:

  immune         the player's only monster cannot be destroyed by battle
                 and sits in defense with a lower DEF: attacking it gains
                 nothing, so the computer should hold
  immune_or_not  the same immune monster beside a plain one it also beats:
                 it should attack the plain one
  destroy_both   a weaker monster whose battles destroy both monsters,
                 beside a plain weaker one: it should attack the plain one
  burn           a weaker monster that deals 1000 damage before combat,
                 with the computer at 900 life points: it should not attack
                 it, or it loses the duel
  kill_the_drain_not_the_big_one
                 a weak monster that deals 500 damage each draw beside a
                 strong one without: with 500 LP it must attack the weak one
  does_not_attack_into_lethal_combat_damage
                 the same burn board, named as the players do: no attack

Every case runs twice, with the effect and, as the control, the same board
without it (the same mod, turned off), and prints one line: the control's
attack, the effect's attack, and WANTED or NOT YET. The exit code is the
number of NOT YET cases, and --only NAME runs one.

    python3 tests/pc/ai_hard_effects_runtime.py [--executable PATH] [--out DIR]
        [--only NAME]
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import shutil
import struct
import sys
import traceback

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools/pc"))
from yfm_control import EXECUTABLE, Game  # noqa: E402

MOD = "ai-effects-test"
HARD = "ai-hard-mode"
SIMON = 1
BATTLEGUARD = 12           # Swamp Battleguard, 1800 ATK: the computer's attacker
TIME_WIZARD, MUSHROOM_MAN, BABY_DRAGON, IMP, WINGED, KURIBOH = 16, 8, 4, 6, 7, 18
MEDICINE = 339             # Red Medicine: the filler, and the warm-up turn's card
RECORD = 0x1C              # a card record's size (duel_card_layout.h)
FLAGS = 0x16               # a card record's flags (yfm_control.Game.duel)
DEFENSE = 0x0800          # a card record's defense-position flag (duel_card_layout.h)
DRAIN = KURIBOH             # the weak monster that burns each draw
BIG = TIME_WIZARD           # the strong one without an effect

# Each case: the monster with the effect, the plain one beside it (if any),
# whether the player's monsters are in defense, the computer's life points,
# and the effect the mod gives the first monster. The retail AI attacks the
# strongest monster it can still beat, so with two the effect is on the
# stronger one: the control (both plain) then attacks the card that carries
# the effect in the effect run, and any change is the effect's.
CASES = {
    "immune": dict(card=TIME_WIZARD, defense=True,
                   effect=[{"when": "face_up", "do": "battle_immunity"}]),
    "immune_or_not": dict(card=MUSHROOM_MAN, plain=KURIBOH, defense=True,
                          effect=[{"when": "face_up", "do": "battle_immunity"}]),
    "destroy_both": dict(card=IMP, plain=BABY_DRAGON, defense=True,
                         effect=[{"when": "face_up", "do": "destroy_both"}]),
    "burn": dict(card=WINGED, defense=False, cpu_lp=900,
                 effect=[{"when": "combat", "do": "damage", "amount": 1000}]),
    # 500 LP, the weak one burns 500 each draw (in defense, so killing it deals
    # no damage) and the strong one hits back: attack the weak one.
    # The effect is on the weaker one on purpose: the control is expected to
    # attack the other (prove=False), and the effect run must switch to it.
    "kill_the_drain_not_the_big_one": dict(card=DRAIN, plain=BIG, defense=True, cpu_lp=500, prove=False,
                                          effect=[{"when": "draw", "do": "damage", "amount": 500}]),
    # The burn board by its players' name: no attack.
    "does_not_attack_into_lethal_combat_damage": dict(
        card=WINGED, defense=False, cpu_lp=900,
        effect=[{"when": "combat", "do": "damage", "amount": 1000}]),
}


def write_mod(mods: Path) -> None:
    """The test's mod, made as the FM Editor makes one."""
    from fm_editor import disc, gamedata, manifest, monster_effects as fx
    from fm_editor.model import Project
    folder = mods / MOD
    shutil.rmtree(folder, ignore_errors=True)
    project = Project(gamedata.load_game(disc.find_game([ROOT / "game"])))
    project.info.id = MOD
    project.info.name = "AI monster effects test"
    for case in CASES.values():
        effects = [fx.normalize(e) for e in case["effect"]]
        assert all(effects), case["effect"]
        project.set_monster_effects(case["card"], effects)
    manifest.save_mod(project, folder)


def flags(g: Game, record: int, keep: int = 0xFFFF, add: int = 0) -> None:
    at = g.address("gDuel_aCardRecords") + record * RECORD + FLAGS
    value = struct.unpack("<H", g.peek(at, 2))[0]
    g.poke(at, struct.pack("<H", value & keep | add))


def life(g: Game, side: int, value: int) -> None:
    """A side's life points: DuelSideState.health at +0x12 (duel_side_state.h,
    read as "lp" by yfm_control.Game.duel; shown, then held)."""
    g.poke(g.address("gDuel_aSideStates") + 0x20 * side + 0x12, struct.pack("<hH", value, value))


def defend(g: Game, card: int) -> None:
    """The player's `card` in defense position: its monster record is 5 + its
    column (yfm_control.MONSTER_RECORDS: five hand records, then the field)."""
    flags(g, 5 + g.field()[2].index(card), add=DEFENSE)


def cpu_turn(g: Game, patient: bool = False) -> dict:
    """The computer's turn: the board before, and after it the board, both
    sides' life points, whether the duel ended, and the battles it started
    (watched as monster_for_each_runtime.py does: the phase is battle and
    the two cards' records wait in gDuel_awSavedRecordFlags, the attacker's
    first; gDisplayObject_apWorkSlots' objects name them at 0x6A). The
    attacker's used-this-turn flag (0x4000) is read here too, before a later
    turn clears it.

    `patient`: end the player's turn with one Start and then press nothing,
    waiting up to 4000 VBlanks for the computer's turn to end (a battle that
    destroys both monsters takes longer, or may ask something). On failure it
    prints where the game is and takes a picture before raising."""
    from yfm_control import DUEL_PHASES
    before = g.duel()
    g.wait_turn()
    if patient:
        g.press("start", hold=6, after=30)
        start = g.vblank
        while g.turn() == 0 and not g.duel_over():
            if g.vblank - start > 4000:
                print(f"  stuck: phase {g.phase()}, turn {g.turn()}, mode {g.mode()}, "
                      f"field {g.field()}", flush=True)
                shot = g.shot("stuck.png")
                raise TimeoutError(f"the computer's turn never began (4000 VBlanks; picture {shot})")
            g.step(2)
    else:
        g.press_until(lambda g: g.turn() != 0 or g.duel_over(), "start", every=60, timeout=1200,
                      what="the end of the turn")
    objects = g.address("gDisplayObject_apWorkSlots")
    pairs, pending, start, phase = [], None, g.vblank, None
    # Waits by condition: back at the player's hand, or the duel over (a
    # "destroy_both" battle takes longer than a plain one), up to 4000 VBlanks.
    while not (g.duel_over() or (g.turn() == 0 and g.phase() == DUEL_PHASES["hand"])):
        if g.vblank - start > 4000:
            print(f"  stuck: phase {g.phase()}, turn {g.turn()}, mode {g.mode()}, "
                  f"field {g.field()}", flush=True)
            shot = g.shot("stuck.png")
            raise TimeoutError(f"the computer's turn did not end in 4000 VBlanks (frame {g.frame}, "
                               f"last phase {phase}, turn {g.turn()}; picture {shot})")
        phase = g.phase()
        if phase == DUEL_PHASES["battle"] and pending is None:
            attacker, defender = g.u32(objects), g.u32(objects + 4)
            pending = (g.u8(attacker + 0x6A) if attacker else None,
                       g.u8(defender + 0x6A) if defender else None)
            pairs.append(pending)
        elif phase != DUEL_PHASES["battle"]:
            pending = None
        g.step(2)
    after = g.duel()
    try:
        over = g.duel_over()
    except Exception:   # no duel left to read
        over = True
    records = g.address("gDuel_aCardRecords")

    def card(record) -> int | None:
        if record is None or record >= 30:
            return None
        value = struct.unpack("<h", g.peek(records + record * RECORD + 0x0C, 2))[0]
        return value if value > 0 else None

    return {"over": over, "battles": [(card(a), card(d)) for a, d in pairs],
            "record": g.u8("gDuel_bCardMoveSlot"),
            "lp": [[d["lp"] for d in before], [d["lp"] for d in after]],
            "used": [bool(c and c["used_this_turn"]) for c in after[1]["monsters"]],
            "flags_before": [c and c["flags"] for c in before[1]["monsters"]],
            "flags_after": [c and c["flags"] for c in after[1]["monsters"]],
            "player_before": [c and c["id"] for c in before[0]["monsters"]],
            "player_after": [c and c["id"] for c in after[0]["monsters"]]}


def took_part(facts: dict) -> bool:
    """An attack without a readable battle pair: a computer monster that was
    face down before its turn and is face up in attack position after it (it
    was turned up by an attack), or one whose used-this-turn flag is set."""
    if any(facts["used"]):
        return True
    for was, now in zip(facts["flags_before"], facts["flags_after"]):
        if was is None or now is None:
            continue
        if was & 0x1000 and not now & 0x1000 and not now & DEFENSE:
            return True
    return False


def verdict(g: Game, facts: dict) -> dict:
    """What the computer attacked, from facts that cannot both be wrong: a
    player's monster gone (it was attacked, and is named), else a battle the
    game presented, the attacker's side or a life change (attacked, the
    target the battle's defender, the only monster left or the record that
    took part), else no attack."""
    before, after = [c for c in facts["player_before"] if c], [c for c in facts["player_after"] if c]
    missing = [c for c in before if before.count(c) > after.count(c)]
    hit = missing[0] if len(missing) == 1 else None
    battles = facts["battles"]
    attacked = bool(missing or battles) or took_part(facts) or facts["lp"][0] != facts["lp"][1] or facts["over"]
    if hit is None and battles and battles[0][1] in before:
        hit = battles[0][1]   # the battle's defender
    if attacked and hit is None and len(after) == 1:
        hit = after[0]
    if attacked and hit is None and not facts["over"] and facts["record"] < 30:
        card = struct.unpack("<h", g.peek(g.address("gDuel_aCardRecords") + facts["record"] * RECORD + 0x0C,
                                         2))[0]
        hit = card if card in after else None
    return {"attacked": attacked, "hit": hit, "over": facts["over"], "used": facts["used"],
            "battles": len(battles), "lp": facts["lp"], "player_before": before, "player_after": after}


def waited(g: Game, what: str, wanted) -> None:
    """Until `wanted` on the duel, or an error saying what is missing and
    what the field shows."""
    for _ in range(600):
        duel = g.duel()
        if wanted(duel):
            return
        g.step(10)
    raise AssertionError(f"{what} never appeared; the field shows player "
                         f"{[c and c['id'] for c in g.duel()[0]['monsters']]}, computer "
                         f"{[c and c['id'] for c in g.duel()[1]['monsters']]}")


def poke_cpu(g: Game, card: int) -> None:
    """The computer's deck and hand records made `card` (id only, the rest of
    each record kept): its next draws and the card it holds are the attacker.
    gDuel_aDeckCardRecords is 80 six-byte records, the computer's 40 from 40
    (yfm_control.Game.decks); gDuel_aCardRecords' hand records are 0-4 and
    15-19 (HAND_RECORDS), 0x0C the card id (duel_card.h)."""
    base = g.address("gDuel_aDeckCardRecords") + 6 * 40
    for i in range(40):
        at = base + 6 * i
        g.poke(at, struct.pack("<h", card) + g.peek(at + 2, 4))
    records = g.address("gDuel_aCardRecords")
    for record in (15, 16, 17, 18, 19):
        g.poke(records + record * RECORD + 0x0C, struct.pack("<h", card))


def turn(g: Game, name: str, label: str) -> dict:
    """One duel: the board, the computer's turn, and which card it attacked
    (None: no attack). `label` names the pictures ("control" or "effect")."""
    case = CASES[name]
    two = bool(case.get("plain"))
    first, second = (case["plain"], case["card"]) if two else (case["card"], MEDICINE)

    def deal(game: Game) -> None:
        # The second card stays near the hand's start: the cursor walks to it.
        game.arrange_deck(0, [first, second, MEDICINE, MEDICINE, MEDICINE]
                          if two else [case["card"]] + [MEDICINE] * 4)
        base = game.address("gDuel_aDeckCardRecords") + 6 * 40
        attacker = MEDICINE if two else BATTLEGUARD  # nothing to attack with on turn 1
        records = [game.peek(base + 6 * i, 6) for i in range(40)]
        game.poke(base, b"".join(struct.pack("<h", attacker) + r[2:] for r in records))

    g.goto("duel", opponent=SIMON, deck=[first] + [MEDICINE] * 38 + [second])
    g.duel_ready(before_deal=deal)
    if case.get("cpu_lp"):
        life(g, 1, case["cpu_lp"])
    hand = [c and c["id"] for c in g.duel()[0]["hand"]]
    g.play_card(hand.index(first), face_up=True)
    g.step(30)
    waited(g, f"the player's {first}", lambda d: any(c and c["id"] == first for c in d[0]["monsters"]))
    if case["defense"]:
        defend(g, first)
        g.step(10)
    facts = cpu_turn(g)
    if two:
        # The computer had only magic cards: the player's second turn puts
        # the effect monster down, then the computer's cards become the
        # attacker (its hand too, as it drew fillers).
        poke_cpu(g, BATTLEGUARD)
        hand = [c and c["id"] for c in g.duel()[0]["hand"]]
        g.play_card(hand.index(second), face_up=True)
        g.step(30)
        waited(g, f"the player's {second}",
               lambda d: any(c and c["id"] == second for c in d[0]["monsters"]))
        if case["defense"]:
            defend(g, second)
            g.step(10)
        # The warm-up turn's filler may have healed the computer: set it again.
        if case.get("cpu_lp"):
            life(g, 1, case["cpu_lp"])
        g.shot(f"{name}-{label}-board.png")
        facts = cpu_turn(g, patient=name == "destroy_both")
        if not facts["battles"] and not facts["attacked"] and \
                any(c and c["id"] == BATTLEGUARD for c in g.duel()[1]["monsters"]):
            # No battle, the attacker still there: it set it down instead of
            # attacking, so it gets one more turn (waited for patiently).
            facts = cpu_turn(g, patient=True)
    g.shot(f"{name}-{label}-after.png")
    result = verdict(g, facts)
    result["cpu"] = [c and c["id"] for c in g.duel()[1]["monsters"]]
    return result


# What each case wants: True when the computer's attack in the effect run is
# the one a CPU that reads the effect would make. `control` is the same
# board without it, which shows whether the computer attacks there at all;
# `hit` is the card it attacked (None: no attack), `plain` the card beside
# the effect monster.
WANTED = {
    "immune": lambda control, effect: control["attacked"] and not effect["attacked"],
    "immune_or_not": lambda control, effect: control["attacked"] and effect["hit"] == CASES["immune_or_not"]["plain"],
    "destroy_both": lambda control, effect: control["attacked"] and effect["hit"] == CASES["destroy_both"]["plain"],
    # The 1000 damage kills the computer (900 LP): it must not attack at all,
    # so an attack, or a duel ended with the computer at 0, is NOT YET.
    "burn": lambda control, effect: control["attacked"] and not effect["attacked"],
    # The drain burns it to 0 at its next draw (500 LP): it must kill that one.
    "kill_the_drain_not_the_big_one": lambda control, effect: control["attacked"] and
        effect["hit"] == CASES["kill_the_drain_not_the_big_one"]["card"],
    "does_not_attack_into_lethal_combat_damage": lambda control, effect: control["attacked"] and
        not effect["attacked"],
}


def attacked(result: dict) -> str:
    """What the computer attacked, for the line: the card's id, or no attack."""
    if not result["attacked"]:
        return "no attack"
    if result["hit"] is None:
        return "attacked, target unknown"
    return f"attacked #{result['hit']}"


def run(executable: Path, out: Path, names: list[str]) -> list[str]:
    """Every case with its effect and as its control, one line each."""
    shutil.rmtree(out, ignore_errors=True)
    mods = out / "mods"
    mods.mkdir(parents=True)
    write_mod(mods)
    # The hard mode mod as it ships beside the executable (a fresh copy in
    # the test folder): enabled here for every case.
    shipped = executable.parent / "mods" / HARD
    if shipped.is_dir():
        shutil.copytree(shipped, mods / HARD)
    env = {"MEMORIES_NO_MONITOR": "1", "MEMORIES_TRACE": "mods"}
    results, failures = {}, []
    # The control is the same mod with its effects left out: the game reads
    # the mod's cards only with it on, so the effect case runs with it on and
    # the control with it off (a fresh game each, as the mods load at boot).
    for label, on in (("control", 0), ("effect", 1)):
        settings = {f"mod.{MOD}": on, "mod.3d-monsters": 0, "mod.hand-camera": 0, f"mod.{HARD}": 1}
        with Game(executable, out=out / label, mods_dir=mods, env=env, settings=settings) as g:
            for name in names:
                try:
                    results[f"{name}-{label}"] = turn(g, name, label)
                except Exception as problem:   # one case's trouble is reported, the rest still run
                    traceback.print_exc()
                    failures.append(f"{name}: {label}: {type(problem).__name__}: {problem}")
    print("hard AI:", flush=True)
    for name in names:
        card, plain = CASES[name]["card"], CASES[name].get("plain")
        control, effect = results.get(f"{name}-control"), results.get(f"{name}-effect")
        if not control or not effect:
            print(f"  {name}: not run: NOT YET", flush=True)
            failures.append(name)
            continue
        wanted = WANTED[name](control, effect)
        # With two monsters, the control must hit the card that carries the
        # effect, or it proves nothing about the effect run.
        proven = not plain or not CASES[name].get("prove", True) or control["hit"] == card
        if not (wanted and proven) and name not in failures:
            failures.append(name)
        note = "" if proven else ", control proves nothing"
        print(f"  {name}: control {attacked(control)}, effect {attacked(effect)}{note}: "
              f"{'WANTED' if wanted and proven else 'NOT YET'}", flush=True)
        for label, result in (("control", control), ("effect", effect)):
            print(f"      {label}: player {result['player_before']} -> {result['player_after']}, "
                  f"LP {result['lp'][0]} -> {result['lp'][1]}, attacker used {result['used']}, "
                  f"battles {result['battles']}{', duel over' if result['over'] else ''}", flush=True)
    (out / "results.json").write_text(json.dumps(results, indent=2))
    return failures


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--executable", type=Path, default=EXECUTABLE)
    parser.add_argument("--out", type=Path, default=ROOT / "tmp/pc/ai-hard-effects")
    parser.add_argument("--only", choices=CASES)
    arguments = parser.parse_args()
    names = [arguments.only] if arguments.only else list(CASES)
    failures = run(arguments.executable.resolve(), arguments.out.resolve(), names)
    print("all wanted" if not failures else f"{len(failures)} not yet: " + ", ".join(failures))
    return len(set(failures))


if __name__ == "__main__":
    raise SystemExit(main())
