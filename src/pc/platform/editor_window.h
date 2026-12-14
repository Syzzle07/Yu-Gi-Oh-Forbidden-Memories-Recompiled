#ifndef MEMORIES_PC_EDITOR_WINDOW_H
#define MEMORIES_PC_EDITOR_WINDOW_H
/* The in-game editor (Game > Editor...; notes/in-game-editor.md): a panel
 * (panel.h) whose screens are the program's own Lua scripts, editor/main.lua
 * and the files it includes. Opening it starts them afresh in a state of
 * their own and closing it ends that state, so a script changed on the disk
 * is the one the next opening runs.
 *
 * The scripts get what a script mod gets (`yfm`, lua_yfm.h) and `yfm.ui`
 * (editor_ui.c), which a mod never does. A script's error shows on the panel
 * in place of its screen, with a way out: it never takes the game down.
 * Main thread only; the interface is the Mods window's (mods_window.h). */
#include "menu.h"

void EditorWindow_Init(void);
/* Ends the scripts' state (the panel closed). */
void EditorWindow_Close(void);
void EditorWindow_Resize(int width, int height);
void EditorWindow_Draw(MenuCanvas *canvas);
/* Returns 1 to close the panel. */
int EditorWindow_Event(const MenuEvent *event);
/* Whether the last event or drag changed what is shown. */
int EditorWindow_Redraws(void);
/* A press at x, y follows the finger (a scrollbar); a finger that went down
 * at x, y moved dy pixels; a field takes typing. */
int EditorWindow_Grabs(int x, int y);
void EditorWindow_Drag(int x, int y, int dy);
int EditorWindow_TextFocus(void);
/* 1 to close now, 0 when the scripts ask about unsaved changes first. */
int EditorWindow_RequestClose(void);
#endif
