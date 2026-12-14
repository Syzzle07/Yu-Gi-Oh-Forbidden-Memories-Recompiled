#ifndef MEMORIES_PC_EDITOR_UI_H
#define MEMORIES_PC_EDITOR_UI_H
/* `yfm.ui`: the canvas of the in-game editor, for its Lua scripts
 * (editor_window.h).
 *
 *   yfm.ui.fill(x, y, w, h, color)          a rectangle, 0xRRGGBB
 *   yfm.ui.text(x, middle, text, color)     a line; `middle` its vertical middle
 *   yfm.ui.text_width(text)                 its width in pixels
 *   yfm.ui.clip(x, y, w, h), yfm.ui.clip()  drawing kept inside, and no more
 *   yfm.ui.unit                             the menu's scale (1 at 480 lines)
 *   yfm.ui.touch                            a finger's smallest target in pixels, 0 with a mouse
 *   yfm.ui.close()                          closes the editor after this call
 *   yfm.ui.include(name)                    runs editor/<name> and gives what it returns
 *
 * fill, text and clip do nothing outside the draw callback. */
#include "menu.h"
#include "pc/third_party/lua/lua.h"

typedef struct EditorUi {
    MenuCanvas *canvas;       /* the panel while draw() runs, NULL outside it */
    int clip_x, clip_y, clip_w, clip_h, clipped;
    int closing;              /* yfm.ui.close() was called */
    const char *directory;    /* the editor's scripts */
} EditorUi;

/* A lua_CFunction (MemoriesLua_Extend) with the EditorUi as a light userdata. */
int EditorUi_Install(lua_State *L);
/* The same: yfm.ui.unit and .touch as the menu has them now (the window was resized). */
int EditorUi_Measure(lua_State *L);
#endif
