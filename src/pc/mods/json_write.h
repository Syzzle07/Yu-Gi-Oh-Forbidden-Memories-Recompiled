#ifndef MEMORIES_PC_MODS_JSON_WRITE_H
#define MEMORIES_PC_MODS_JSON_WRITE_H
/* Writes a manifest back as JSON, laid out as the desktop editor
 * (tools/pc/fm_editor/manifest.py) lays it out: four spaces, and a rule or a
 * card entry on one line when it fits. */
#include <stddef.h>
#include "json.h"

/* A text that grows. After an allocation fails `failed` is set and nothing more is added. */
typedef struct JsonText { char *text; size_t length, capacity; int failed; } JsonText;
void JsonText_Add(JsonText *out, const char *text);                 /* as it is */
/* Quoted, escaped as Python's json.dumps(ensure_ascii=False) escapes it. */
void JsonText_String(JsonText *out, const char *utf8);
void JsonText_Number(JsonText *out, long value);
/* `value` as manifest.py's _format(value, indent) lays it out, `indent` the spaces
 * the line it starts on is indented by. */
void JsonText_Value(JsonText *out, const JsonValue *value, int indent);
void JsonText_Free(JsonText *out);
/* Whether an array or object whose one-line form is `length` characters (code points, not bytes) goes on one line at
 * this indent (_format's rule). */
int JsonText_OneLine(int is_array, int indent, size_t length);

#endif
