/* yfm.ui (editor_ui.h). Every argument is checked: a script's mistake is a
 * Lua error, shown on the panel. */
#include "editor_ui.h"
#include "pc/mods/lua_runtime.h"
#include "pc/third_party/lua/lauxlib.h"
#include <stdlib.h>
#include <string.h>

static EditorUi *ui_of(lua_State *L) { return lua_touserdata(L, lua_upvalueindex(1)); }

/* A coordinate, held to what no sum of two can overflow. */
static int coordinate(lua_State *L, int index)
{
    lua_Number value = luaL_checknumber(L, index);
    return value < -0x1000000 ? -0x1000000 : value > 0x1000000 ? 0x1000000 : (int)value;
}

static uint32_t color_of(lua_State *L, int index)
{
    return 0xFF000000u | ((uint32_t)luaL_checkinteger(L, index) & 0xFFFFFFu);
}

/* The part of the canvas the clip leaves, as a canvas of its own: 0 when nothing is left. */
static int clipped(const EditorUi *ui, MenuCanvas *part, int *left, int *top)
{
    int x0 = 0, y0 = 0, x1, y1;
    if (!ui->canvas) return 0;
    x1 = ui->canvas->width;
    y1 = ui->canvas->height;
    if (ui->clipped) {
        if (ui->clip_x > x0) x0 = ui->clip_x;
        if (ui->clip_y > y0) y0 = ui->clip_y;
        if (ui->clip_x + ui->clip_w < x1) x1 = ui->clip_x + ui->clip_w;
        if (ui->clip_y + ui->clip_h < y1) y1 = ui->clip_y + ui->clip_h;
    }
    if (x1 <= x0 || y1 <= y0) return 0;
    *part = *ui->canvas;
    part->pixels += (size_t)y0 * (size_t)part->stride + (size_t)x0;
    part->width = x1 - x0;
    part->height = y1 - y0;
    *left = x0;
    *top = y0;
    return 1;
}

static int ui_fill(lua_State *L)
{
    int x0 = coordinate(L, 1), y0 = coordinate(L, 2), x1 = x0 + coordinate(L, 3), y1 = y0 + coordinate(L, 4);
    uint32_t color = color_of(L, 5);
    MenuCanvas part;
    int left, top;
    if (!clipped(ui_of(L), &part, &left, &top)) return 0;
    x0 = x0 - left > 0 ? x0 - left : 0;
    y0 = y0 - top > 0 ? y0 - top : 0;
    x1 = x1 - left < part.width ? x1 - left : part.width;
    y1 = y1 - top < part.height ? y1 - top : part.height;
    for (int y = y0; y < y1; y++)
        for (int x = x0; x < x1; x++) part.pixels[(size_t)y * (size_t)part.stride + (size_t)x] = color;
    return 0;
}

static int ui_text(lua_State *L)
{
    int x = coordinate(L, 1), middle = coordinate(L, 2);
    const char *text = luaL_checkstring(L, 3);
    uint32_t color = color_of(L, 4);
    MenuCanvas part;
    int left, top;
    if (clipped(ui_of(L), &part, &left, &top))
        Menu_DrawTextScaled(&part, x - left, middle - top, text, color, Menu_Scale());
    return 0;
}

static int ui_text_width(lua_State *L)
{
    lua_pushinteger(L, Menu_TextWidthScaled(luaL_checkstring(L, 1), Menu_Scale()));
    return 1;
}

static int ui_clip(lua_State *L)
{
    EditorUi *ui = ui_of(L);
    ui->clipped = 0;
    if (lua_isnoneornil(L, 1)) return 0;
    ui->clip_x = coordinate(L, 1);
    ui->clip_y = coordinate(L, 2);
    ui->clip_w = coordinate(L, 3);
    ui->clip_h = coordinate(L, 4);
    ui->clipped = 1;
    return 0;
}

static int ui_close(lua_State *L)
{
    ui_of(L)->closing = 1;
    return 0;
}

/* The text is copied into Lua before it runs, so an error leaves nothing of C's behind. */
static int ui_include(lua_State *L)
{
    const char *name = luaL_checkstring(L, 1);
    char why[256];
    size_t size = 0;
    char *text = MemoriesLua_ReadScript(ui_of(L)->directory, name, &size, why, sizeof(why));
    int status;
    if (!text) return luaL_error(L, "%s", why);
    status = luaL_loadbufferx(L, text, size, name, "t");
    free(text);
    if (status != LUA_OK) return lua_error(L);
    lua_call(L, 0, 1);
    return 1;
}

int EditorUi_Measure(lua_State *L)
{
    lua_getglobal(L, "yfm");
    lua_getfield(L, -1, "ui");
    lua_pushinteger(L, Menu_Scale());
    lua_setfield(L, -2, "unit");
    lua_pushinteger(L, Menu_TouchTarget());
    lua_setfield(L, -2, "touch");
    return 0;
}

int EditorUi_Install(lua_State *L)
{
    static const luaL_Reg functions[] = {
        {"clip", ui_clip}, {"close", ui_close}, {"fill", ui_fill},
        {"include", ui_include}, {"text", ui_text}, {"text_width", ui_text_width},
        {NULL, NULL}
    };
    void *ui = lua_touserdata(L, 1);
    lua_getglobal(L, "yfm");
    lua_newtable(L);
    lua_pushlightuserdata(L, ui);
    luaL_setfuncs(L, functions, 1);
    lua_setfield(L, -2, "ui");
    return EditorUi_Measure(L);
}
