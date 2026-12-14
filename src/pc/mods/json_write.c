/* The manifest writer (json_write.h). The layout copies _format in
 * tools/pc/fm_editor/manifest.py: a value's one-line form is Python's
 * json.dumps default (", " and ": " separators), and a list, or an object
 * indented 8 or more, stays on one line when that form plus its indent is at
 * most 110 characters, counted in code points as Python counts them. */
#include "pc/compat/fs.h"
#include "json_write.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define ONE_LINE_MAX 110

/* Room for `count` more bytes and the terminating zero. */
static int grow(JsonText *out, size_t count)
{
    size_t needed, capacity;
    char *bigger;
    if (out->failed) return 0;
    if (count > (size_t)-1 - out->length - 1) { out->failed = 1; return 0; }
    needed = out->length + count + 1;
    if (needed <= out->capacity) return 1;
    capacity = out->capacity ? out->capacity : 64;
    while (capacity < needed) capacity *= 2;
    bigger = realloc(out->text, capacity);
    if (!bigger) { out->failed = 1; return 0; }
    out->text = bigger;
    out->capacity = capacity;
    return 1;
}

static void add_bytes(JsonText *out, const char *bytes, size_t count)
{
    if (!out || !count || !grow(out, count)) return;
    memcpy(out->text + out->length, bytes, count);
    out->length += count;
    out->text[out->length] = '\0';
}

static void add_char(JsonText *out, char c) { add_bytes(out, &c, 1); }

void JsonText_Add(JsonText *out, const char *text)
{
    if (!out || !text) return;
    add_bytes(out, text, strlen(text));
}

/* A UTF-8 text's characters: a byte that is not a continuation one starts each. */
static size_t code_points(const char *utf8)
{
    size_t count = 0;
    for (; *utf8; utf8++) {
        if (((unsigned char)*utf8 & 0xC0) != 0x80) count++;
    }
    return count;
}

static void add_string(JsonText *out, const char *utf8)
{
    const char *run = utf8;
    add_char(out, '"');
    for (; *utf8; utf8++) {
        unsigned char c = (unsigned char)*utf8;
        const char *escape = NULL;
        char code[8];
        switch (c) {
        case '"': escape = "\\\""; break;
        case '\\': escape = "\\\\"; break;
        case '\n': escape = "\\n"; break;
        case '\r': escape = "\\r"; break;
        case '\t': escape = "\\t"; break;
        case '\b': escape = "\\b"; break;
        case '\f': escape = "\\f"; break;
        default:
            if (c < 0x20) {
                snprintf(code, sizeof(code), "\\u%04x", (unsigned)c);
                escape = code;
            }
            break;
        }
        if (!escape) continue;
        add_bytes(out, run, (size_t)(utf8 - run));
        JsonText_Add(out, escape);
        run = utf8 + 1;
    }
    add_bytes(out, run, (size_t)(utf8 - run));
    add_char(out, '"');
}

void JsonText_String(JsonText *out, const char *utf8) { add_string(out, utf8); }

void JsonText_Number(JsonText *out, long value)
{
    char digits[32];
    snprintf(digits, sizeof(digits), "%ld", value);
    JsonText_Add(out, digits);
}

/* json.dumps(value, ensure_ascii=False): the form a value takes on one line. */
static void one_line(JsonText *out, const JsonValue *value)
{
    const JsonValue *child;
    int first = 1;
    switch (Json_TypeOf(value)) {
    case JSON_NULL: JsonText_Add(out, "null"); break;
    case JSON_BOOL: JsonText_Add(out, Json_Bool(value, 0) ? "true" : "false"); break;
    case JSON_NUMBER: JsonText_Number(out, Json_Number(value, 0)); break;
    case JSON_STRING: add_string(out, Json_String(value, "")); break;
    case JSON_ARRAY:
        add_char(out, '[');
        for (child = Json_At(value, 0); child; child = Json_Next(child)) {
            if (!first) JsonText_Add(out, ", ");
            first = 0;
            one_line(out, child);
        }
        add_char(out, ']');
        break;
    case JSON_OBJECT:
        add_char(out, '{');
        for (child = Json_At(value, 0); child; child = Json_Next(child)) {
            if (!first) JsonText_Add(out, ", ");
            first = 0;
            add_string(out, Json_Name(child) ? Json_Name(child) : "");
            JsonText_Add(out, ": ");
            one_line(out, child);
        }
        add_char(out, '}');
        break;
    }
}

int JsonText_OneLine(int is_array, int indent, size_t length)
{
    if (indent < 0 || indent > ONE_LINE_MAX) return 0;
    return length <= (size_t)(ONE_LINE_MAX - indent) && (is_array || indent >= 8);
}

static void add_spaces(JsonText *out, int count)
{
    static const char spaces[] = "                ";
    while (count > 0) {
        int take = count < (int)sizeof(spaces) - 1 ? count : (int)sizeof(spaces) - 1;
        add_bytes(out, spaces, (size_t)take);
        count -= take;
    }
}

void JsonText_Value(JsonText *out, const JsonValue *value, int indent)
{
    JsonText line = {0};
    JsonType type = Json_TypeOf(value);
    int is_array = type == JSON_ARRAY, is_object = type == JSON_OBJECT, first = 1;
    const JsonValue *child;
    if (!out || out->failed) return;
    one_line(&line, value);
    if (line.failed) { JsonText_Free(&line); out->failed = 1; return; }
    /* An empty container is always one line, as _format returns it before its rule. */
    if ((!is_array && !is_object) || Json_Count(value) == 0 ||
        JsonText_OneLine(is_array, indent, code_points(line.text))) {
        JsonText_Add(out, line.text);
        JsonText_Free(&line);
        return;
    }
    JsonText_Free(&line);
    add_char(out, is_array ? '[' : '{');
    for (child = Json_At(value, 0); child; child = Json_Next(child)) {
        JsonText_Add(out, first ? "\n" : ",\n");
        first = 0;
        add_spaces(out, indent + 4);
        if (is_object) {
            add_string(out, Json_Name(child) ? Json_Name(child) : "");
            JsonText_Add(out, ": ");
        }
        JsonText_Value(out, child, indent + 4);
    }
    add_char(out, '\n');
    add_spaces(out, indent);
    add_char(out, is_array ? ']' : '}');
}

void JsonText_Free(JsonText *out)
{
    if (!out) return;
    free(out->text);
    memset(out, 0, sizeof(*out));
}
