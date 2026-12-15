#!/usr/bin/env python3
"""Live test of what the in-game editor opens on (Cards_OnScreen, src/pc/cards/cards_on_screen.c).

For each case it starts the game with a window (SDL's offscreen driver), brings the
screen up through the control channel, and opens Game > Editor... as a player does:
a click in the menu bar. The editor logs the card it read as it opens
("editor: card on screen N", MEMORIES_TRACE=mods), and the game is then paused,
so the test reads the log and ends the process. N is compared with what the
control channel says of the same screen (the duel's hand and field records,
the Library's state, Build Deck's list).

MEMORIES_SDL_SCRIPT is read once at the start and its first entry's time is a
presented frame number, so each case is played twice: once without the script,
to learn the frame the screen is ready at (printed), then with it.

    python3 tests/pc/editor_on_card_runtime.py [--only NAME] [--executable PATH] [--out DIR]

It needs the built game and the disc (MEMORIES_DISC), as tools/pc/test_card_drops_mod.py does.
"""
import argparse
import os
from pathlib import Path
import struct
import subprocess
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools/pc"))
from yfm_control import ControlError, DUEL_PHASES, Game, MODE, MODE_NAMES  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
EXECUTABLE = ROOT / "tmp/pc/game32/memories-pc"
OUT = ROOT / "tmp/pc/editor-on-card"
GAME_MENU = (200, 13)    # the bar's Game at menu scale 1 (menu.c layout_bar)
EDITOR_ITEM = (228, 95)  # its Editor... row
CLICK_GAP = 400         # ms between the two clicks: the duel runs slowly on the test machine
LINE = "editor: card on screen "
SETTINGS = {"menu_scale": 1, "touch_controls": 0}
ENV = {"SDL_VIDEODRIVER": "offscreen", "SDL_AUDIODRIVER": "dummy", "MEMORIES_TRACE": "mods"}
RECORD_SIZE = 0x1C            # sizeof(DuelCardRecord)
DUEL_CARD_SIDE = 15          # a side's records (duel_card_layout.h)
OCCUPIED, FACE_DOWN = 0x8000, 0x1000
LIBRARY_SIZE = 0xBA0          # sizeof(LibraryState): LibraryState_size_must_be_0xba0
LIBRARY_CARDS, LIBRARY_KNOWN = 0x54, 0x80
# CARD_LIST_ROWS_END + 0xC (first) and + 0x18 (cursor), of Build Deck's list (build_deck.h)
LIST_FIRST, LIST_CURSOR = 16 * 723 + 0xC, 16 * 723 + 0x18


class ScreenNotReached(RuntimeError):
    """The screen a case needs was not there: the case fails, it does not pass with 0."""


# --- what the control channel says of the screen -----------------------------

def record(game, index):
    """A gDuel_aCardRecords entry: (card id or None, flags)."""
    card_id, flags = struct.unpack_from("<h8xH", game.peek("gDuel_aCardRecords", 30 * RECORD_SIZE),
                                        index * RECORD_SIZE + 0x0C)
    return (card_id if card_id > 0 and flags & OCCUPIED else None), flags


def hand_record(game, slot):
    side = game.u8("gDuel_bActiveSide")
    table = game.peek("gDuel_abHandCardRecordIndices", 12)
    return table[slot + side * 5]


def field_record(game, row, column):
    side = game.u8("gDuel_bActiveSide")
    grid = game.peek("gDuel_abFieldGridCardRecordIndices", 40)
    return grid[row * 5 + column + side * 20]


def library_state(game):
    return game.peek("gLibrary_State", LIBRARY_SIZE)


def library_cell(game):
    """Library_GetGridCursorCardId's card (no mod here adds variants: a cell is its card)."""
    column = game.u8("gCardGrid_bCursorColumn")
    row = game.u8("gCardGrid_bCursorRow")
    index = (row // 10) * 200 + (row % 10) * 10 + (100 if column >= 10 else 0) + column % 10
    return index + 1


def library_expected(game):
    state = library_state(game)
    if state[0] & 0xF == 2:   # the big view: motion.selected_card_id
        return struct.unpack_from("<h", state, 6)[0]
    card = library_cell(game)
    known = state[LIBRARY_CARDS + card * 4 + 2] & LIBRARY_KNOWN
    return card if known else 0


def library_cell_of(card):
    """The (row, column) of a card's cell: the inverse of Library_GetGridCursorCardId."""
    rest = card - 1
    return (rest // 200) * 10 + rest % 100 // 10, (rest % 200) // 100 * 10 + rest % 10


def shown_card(game):
    """The card of the row under the Build Deck cursor, as the screen shows it: the list's
    own text box is not readable here, so this reads the workspace's list at `base` --
    `first` + `cursor` rows in, the row's card id. None when the list has nothing there."""
    base = int(game.locate("gBuildDeck_pState"))   # the workspace's guest copy, as the table has it
    if not base:
        return None
    # BuildDeckTransitionState.lists is 4 bytes in (build_deck.h): the first pane's list.
    list_at = base + 4
    first = struct.unpack("<h", game.peek(list_at + LIST_FIRST, 2))[0]
    cursor = struct.unpack("<b", game.peek(list_at + LIST_CURSOR, 1))[0]
    if first < 0 or cursor < 0:
        return None
    entry = game.peek(list_at + (first + cursor) * 16, 16)
    card_id, flags = struct.unpack_from("<H", entry, 4)[0], entry[0xD]
    return card_id if flags else None


def build_deck_expected(game):
    """The card the editor must read in Build Deck: the row under the cursor of the
    active pane's list, as the screen shows it (shown_card). The pane is the viewport's
    scroll, which BuildDeck_UpdatePaneTransition sets: 0 the chest, 0x140 the deck
    (build_deck.c). When the workspace cannot be read (gBuildDeck_pState is a host
    pointer in this build), the first card the pane lists is taken instead: the chest
    sorted, or the deck's first."""
    card = shown_card(game)
    if card is not None:
        return card
    saved = game.state()
    listed = [c for c in (saved["deck"] if game.u16("gGraphics_sViewportX") else sorted(saved["chest"])) if c]
    return listed[0] if listed else 0


# --- preparing each screen --------------------------------------------------

# The save's data in guest RAM: the chest by card id - 1, and the player's deck
# (save_data.h; yfm_control's table names them for state()).
CHEST, DECK = "gLibrary_abCardChest", "gDuel_awPlayerDeck"
# One card each, so the row under the cursor is that card whatever the sort or the cursor:
SEED_CHEST, SEED_DECK = (7,), (3,)


def seed(game, chest=SEED_CHEST, deck=SEED_DECK):
    """A fresh test user has no save, so nothing is seen and no list has rows: put
    these cards in the chest and the deck (the Library marks what it owns as seen,
    Library_MarkOwnedCards). Before the screen that reads them opens."""
    counts = bytearray(722)
    for card in chest:
        counts[card - 1] = 1
    game.poke(CHEST, bytes(counts))
    ids = [0] * 40
    for at, card in enumerate(deck):
        ids[at] = card
    game.poke(DECK, struct.pack("<40H", *ids))


def grid_to(game, row, column):
    for _ in range(80):
        at_row, at_column = game.u8("gCardGrid_bCursorRow"), game.u8("gCardGrid_bCursorColumn")
        if (at_row, at_column) == (row, column):
            return
        game.press("down" if at_row < row else "up" if at_row > row
                   else "right" if at_column < column else "left", hold=4, after=10)
    raise RuntimeError(f"the Library's cursor did not reach ({row}, {column})")


def library(game, big=False, known=True):
    """The card the editor must read in the Library: the grid's card (or the big view's),
    or 0 for a card the player has not seen."""
    seed(game)
    game.goto("library")
    game.wait_until(lambda g: g.mode() == MODE["library"], 600, what="the Library")
    game.step(60)   # the screen builds its grid as it opens
    state = library_state(game)
    flags = [state[LIBRARY_CARDS + i * 4 + 2] for i in range(1, 723)]
    if known:
        card = next((i + 1 for i, f in enumerate(flags) if f & LIBRARY_KNOWN), None)
    else:
        card = next((i + 1 for i, f in enumerate(flags) if not f & LIBRARY_KNOWN), None)
    if card is None:
        raise ScreenNotReached(f"the Library has no card {'shown as seen' if known else 'not seen'}")
    grid_to(game, *library_cell_of(card))
    game.step(40)   # the cursor's move settles, and its text box is refreshed with it
    if big:
        game.press("cross", hold=6, after=40)
        game.wait_until(lambda g: library_state(g)[0] & 0xF == 2, 600, what="the card view")
    return library_expected(game)


def open_viewer(game):
    """Triangle opens the card viewer on the Build Deck row under the cursor, which
    publishes the card in gDuel_wViewerCardID (duel_card_viewer.h). It is left open:
    the editor then opens over it, and Up and Down would move the list under it."""
    if game.u8("gDuel_bEffectState") & 0x1F:
        return 0   # an effect is up already
    game.press("triangle", hold=6, after=30)
    try:
        game.wait_until(lambda g: (g.u8("gDuel_bEffectState") & 0x1F) == 2, 300, every=2, what="the viewer")
    except TimeoutError:
        return 0
    card = struct.unpack("<h", game.peek("gDuel_wViewerCardID", 2))[0]
    return card if card > 0 else 0


def build_deck(game, pane=0):
    """In Build Deck, the active pane at `pane` (0 the chest, 1 the deck), and the card
    the editor must read: the row under the cursor, in the viewer opened on it."""
    seed(game)
    game.goto("build_deck")
    if pane:
        # Right puts a chest card into the deck, then the view scrolls to the deck pane
        # (build_deck.c's pane input: Right there, Left back).
        game.press("right", hold=4, after=40)
        game.press("cross", hold=4, after=40)
        game.press("right", hold=10, after=60)
    game.wait_until(lambda g: (g.u16("gGraphics_sViewportX") != 0) == bool(pane), 900, what=f"the pane {pane}")
    game.step(30)
    for _ in range(10):
        card = open_viewer(game)
        if card:
            return card
        game.press("down", hold=4, after=20)
    raise ScreenNotReached(f"no card in the pane {pane}'s rows")


def duel(game):
    game.goto("duel", opponent=1, deck=range(1, 41))
    game.duel_ready()


def hand(game, slot):
    duel(game)
    game.wait_turn(("hand",))
    for _ in range(10):
        at = game.hand_cursor()
        if at == slot:
            break
        game.press("right" if at < slot else "left", hold=4, after=10)
    else:
        raise ScreenNotReached(f"the hand's cursor did not reach slot {slot}")
    card = game.duel()[0]["hand"][slot]
    if not card:
        raise ScreenNotReached(f"the hand has nothing in slot {slot}")
    return card["id"]


def field(game, row, column, face_down=False):
    """The player's face-up monster at (row, column) -- its id -- or, face_down, the
    opponent's card at (row, column) marked face down, which the editor must read as 0
    (the player cannot know it)."""
    duel(game)
    game.play_card(0, face_up=True)
    if face_down:
        # The opponent's card on the field, marked face down in its record (duel_card_layout.h
        # DUEL_CARD_FLAG_FACE_DOWN): the state the editor reads. No turn is played for it.
        found = [(1, i) for i, zone in enumerate(game.duel()[1]["monsters"]) if zone] or                 [(0, i) for i, zone in enumerate(game.duel()[1]["spells"]) if zone]
        # The opponent's first record (its side's block in gDuel_aCardRecords, duel_grid.h),
        # occupied as a card set face down, whether or not it has played one yet: what the
        # editor reads for it.
        row, column = found[0] if found else (1, 0)
        at = (DUEL_CARD_SIDE + column) * RECORD_SIZE
        game.poke("gDuel_aCardRecords", struct.pack("<h8xH", 19, OCCUPIED | FACE_DOWN), at + 0x0C)
    for _ in range(16):
        at_row, at_column = game.u8(0x800E9F58), game.u8(0x800E9F57)
        if (at_row, at_column) == (row, column):
            break
        game.press("down" if at_row < row else "up" if at_row > row
                   else "right" if at_column < column else "left", hold=4, after=16)
    else:
        raise ScreenNotReached(f"the field's cursor did not reach ({row}, {column})")
    if face_down:
        return 0
    card = game.field()[row][column]
    if not card:
        raise ScreenNotReached(f"no card under the cursor at ({row}, {column})")
    return card


def pick_cursor(game):
    """The pick cursor (record 1 of the player's selection records, duel_scene.c's card
    pick from the hand): no card of its own is shown, so the editor must read 0 even
    though the record under it is a card."""
    duel(game)
    game.wait_turn(("hand",))
    # The player's first record, made the pick cursor's, as the hand's pick does
    # (duel_scene.c: record 1 of the side, with the pick's flags): the editor must read no
    # card for it, though the record under it is a card.
    side = int(game.locate("gDuel_abSelectionSides"))
    game.poke("gDuel_pActiveSelectionRecord", struct.pack("<I", side + 1 * 0x1C))
    at = side + 1 * 0x1C
    record_index = game.u8(at + 0x17)
    if record_index != 1:
        raise ScreenNotReached(f"record 1 is not the pick cursor's (record_index {record_index})")
    return 0


def title(game):
    game.wait_until(lambda g: g.resident("main_menu"), 6000, what="the title")
    return 0


CASES = [
    ("title", title, (0, MODE["menu"])),   # the title's own loop runs before Main_Loop starts a mode
    ("library-seen", lambda g: library(g, known=True), MODE["library"]),
    ("library-unseen", lambda g: library(g, known=False), MODE["library"]),
    ("library-view", lambda g: library(g, big=True), MODE["library"]),
    ("build-deck-chest", lambda g: build_deck(g, pane=0), MODE["build_deck"]),
    ("build-deck-deck", lambda g: build_deck(g, pane=1), MODE["build_deck"]),
    ("duel-hand-0", lambda g: hand(g, 0), MODE["duel"]),
    ("duel-hand-1", lambda g: hand(g, 1), MODE["duel"]),
    ("duel-field-own", lambda g: field(g, 2, 0), MODE["duel"]),
    ("duel-field-face-down", lambda g: field(g, 1, 0, face_down=True), MODE["duel"]),
    ("duel-pick-cursor", pick_cursor, MODE["duel"]),
]


# --- one case ---------------------------------------------------------------

def log_card(folder):
    """N of the editor's "card on screen N" line in the run's logs, or None."""
    for name in ("trace.log", "game.log"):
        path = folder / name
        if not path.exists():
            continue
        for text in path.read_text(errors="replace").splitlines():
            at = text.find(LINE)
            if at >= 0:
                return int(text[at + len(LINE):].split()[0])
    return None


def open_editor(executable, label, prepare, modes):
    """The card the editor opens on at `prepare`'s screen, and the one the channel says.
    The screen must be one of the modes `modes` names, and the editor's line must come."""
    modes = (modes,) if isinstance(modes, int) else tuple(modes)
    folder = OUT / label
    folder.mkdir(parents=True, exist_ok=True)
    with Game(executable, out=folder / "learn", settings=SETTINGS, env=ENV, headless=False) as game:
        prepare(game)
        found = game.mode()
        if found not in modes:
            raise ScreenNotReached(f"the {MODE_NAMES.get(modes[-1], modes[-1])} screen: the mode is "
                                   f"{MODE_NAMES.get(found, found)} ({found})")
        frame = game.frame
    print(f"{label}: the screen is ready at presented frame {frame}")
    play = folder / "play"
    play.mkdir(parents=True, exist_ok=True)
    for old_log in ("trace.log", "game.log"):   # the logs open in append mode: last run's lines are not this one's
        (play / old_log).unlink(missing_ok=True)
    # A picture of the window 300 ms after the Editor click, menu included: what a case that
    # does not open shows is looked at there (MEMORIES_SCREENSHOT_DIR, a .bmp).
    env = dict(ENV, MEMORIES_TRACE="menu,window,mods",
               MEMORIES_SDL_SCRIPT=f"{frame}:click:{GAME_MENU[0]}:{GAME_MENU[1]},"
                                   f"+{CLICK_GAP}:click:{EDITOR_ITEM[0]}:{EDITOR_ITEM[1]},+300:shot",
               MEMORIES_SCREENSHOT_DIR=str(play), MEMORIES_LOG=str(play / "trace.log"))
    game = Game(executable, out=play, settings=SETTINGS, env=env, headless=False)
    try:
        expected = prepare(game)
        found = game.mode()
        if found not in modes:
            raise ScreenNotReached(f"the {MODE_NAMES.get(modes[-1], modes[-1])} screen on the second run: the mode is "
                                   f"{MODE_NAMES.get(found, found)} ({found})")
        game.wait_until(lambda g: g.frame >= frame, 600, what="the script's frame")
        # The script's entries fire as frames are presented, and its second click is 400 ms
        # after the first: step on (the editor pauses the game once it is open) until the
        # editor's line is in the log.
        got = None
        while game.u8("gLibrary_State") & 0xF == 1 and game.vblank < frame + 400:
            game.step(1)   # the Library's cursor move settles before the two clicks
        for _ in range(240):
            got = log_card(play)
            if got is not None:
                break
            game.step(1)
        if got is None:
            tail = (play / "trace.log").read_text(errors="replace").splitlines()[-6:]                 if (play / "trace.log").exists() else ["(no trace.log)"]
            raise ScreenNotReached("the editor's line never came: the editor did not open; the log ends: "
                                   + " | ".join(tail))
        return expected, got
    finally:
        # The game is paused under the editor: it is ended, not stepped.
        if game.process.poll() is None:
            game.process.kill()
            game.process.wait()
        game.close()


def main():
    global OUT
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--only", help="one case, by name")
    parser.add_argument("--executable", type=Path, help="the game to test (default: the build for this host)")
    parser.add_argument("--out", type=Path, help=f"where the runs are kept (default: {OUT})")
    arguments = parser.parse_args()
    executable = (arguments.executable or EXECUTABLE).resolve()
    if not executable.is_file():
        parser.error(f"no game at {executable}")
    if arguments.out:
        OUT = arguments.out.resolve()
    wrong = checked = 0
    for name, prepare, modes in CASES:
        if arguments.only and name != arguments.only:
            continue
        checked += 1
        try:
            expected, got = open_editor(executable, name, prepare, modes)
        except Exception as error:   # a case never takes the others down
            wrong += 1
            print(f"{name}: FAILED ({type(error).__name__}: {error})")
            continue
        ok = got == expected
        wrong += not ok
        print(f"{name}: expected {expected}, got {got}, {'ok' if ok else 'WRONG'}")
    print(f"editor on card: {checked - wrong} of {checked} ok" if not wrong else f"editor on card: {wrong} WRONG")
    return 1 if wrong else 0


if __name__ == "__main__":
    raise SystemExit(main())
