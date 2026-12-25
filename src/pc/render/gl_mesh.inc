/* The OpenGL side of meshes in the ordering table (gl_mesh.h), included by
 * gl_picture.c, whose state it draws under: the picture's or a widescreen
 * target's framebuffer, the drawing area's clip and offset as the replay
 * has them where the marker word is found. The program, the images' textures
 * and the draw are here. Meshes one after another in the record are gathered
 * (mesh_draw) and drawn together (mesh_flush): a packet holds 13 triangles at
 * most, so a model is hundreds of them. What comes before the first in the
 * record is flushed then (flush_runs), and the next primitive, transfer or new
 * target draws what is gathered before itself, so all lands in the table's
 * order. */
#include "gl_mesh.h"

#ifndef GL_TEXTURE_MAX_ANISOTROPY_EXT
#define GL_TEXTURE_MAX_ANISOTROPY_EXT 0x84FE
#define GL_MAX_TEXTURE_MAX_ANISOTROPY_EXT 0x84FF
#endif
#define MESH_IMAGES 1024

static void scissor_words(int x1, int y1, int x2, int y2, int origin_x, int origin_y); /* below, with the replay */

static const char *mesh_vertex_source =
#ifdef __APPLE__
    "#version 150\n"
#else
    "#version 130\n"
#endif
    "in vec4 position;\n"
    "in vec2 texcoord;\n"
    "in vec4 color;\n"
    "out vec2 uv;\n"
    "out vec4 tint;\n"
    "void main() {\n"
    "    gl_Position = position;\n"
    "    uv = texcoord;\n"
    "    tint = color;\n"
    "}\n";

/* The texture is premultiplied, the tint is not: the colour comes out
 * premultiplied and its alpha is the factor the picture under it keeps
 * (blend ONE, SRC_ALPHA), as the game's own primitives' do; added, nothing of
 * the picture is taken away. */
/* Pixel art magnified (mode 2): each texel a block, blended only in the pixel across its edge, where the
 * derivative of the texel position says how many texels a pixel covers; minified, plain filtering. */
static const char *mesh_fragment_source =
#ifdef __APPLE__
    "#version 150\n"
#else
    "#version 130\n"
#endif
    "uniform sampler2D image;\n"
    "uniform int mode;\n"
    "uniform vec2 swirl;\n"
    "in vec2 uv;\n"
    "in vec4 tint;\n"
    "out vec4 result;\n"
    "vec4 pixel_art(vec2 uv) {\n"
    "    vec2 size = vec2(textureSize(image, 0));\n"
    "    vec2 p = uv * size;\n"
    "    vec2 w = max(fwidth(p), vec2(1e-4));\n"
    "    vec2 f = fract(p);\n"
    "    vec2 s = floor(p) + 0.5 + clamp((f - 1.0) / w + 0.5, 0.0, 0.5) - clamp(0.5 - f / w, 0.0, 0.5);\n"
    "    s = mix(s, p, step(vec2(1.0), w));\n"
    "    return textureGrad(image, s / size, dFdx(uv), dFdy(uv));\n"
    "}\n"
    "void main() {\n"
    "    vec2 st = uv;\n"
    "    if ((mode & 8) != 0) {\n"
    "        vec2 d = uv - 0.5;\n"
    "        float t = clamp(1.0 - length(d) / max(swirl.y, 1e-4), 0.0, 1.0);\n"
    "        float k = swirl.x * t * t * (3.0 - 2.0 * t);\n"
    "        float c = cos(k), s = sin(k);\n"
    "        st = 0.5 + vec2(c * d.x + s * d.y, -s * d.x + c * d.y);\n"
    "    }\n"
    "    vec4 texel = (mode & 2) != 0 ? pixel_art(st) : texture(image, st);\n"
    "    if ((mode & 16) != 0) {\n"
    "        /* burning away to sand: grains of the picture (a fine grid, each with a number of its own) catch fire from the bottom up, glow, and are gone;\n"
    "         * swirl.x is how far it has burnt (0 to 1), swirl.y a number for this card */\n"
    "        vec2 g = floor(uv * vec2(72.0, 84.0));\n"
    "        float n = fract(sin(dot(g + swirl.y * 31.0, vec2(12.9898, 78.233))) * 43758.5453);\n"
    "        float th = 0.5 * (1.0 - uv.y) + 0.42 * n;\n"
    "        float d = swirl.x * 1.12 - 0.04 - th;\n"
    "        float hot = smoothstep(-0.16, 0.0, d) * (1.0 - smoothstep(0.0, 0.07, d));\n"
    "        float keep = d < 0.0 ? 1.0 : 1.0 - smoothstep(0.0, 0.07, d);\n"
    "        texel.rgb = mix(texel.rgb, vec3(1.0, 0.5, 0.1) * texel.a, clamp(hot * 0.85, 0.0, 1.0)) + vec3(1.0, 0.65, 0.2) * texel.a * hot * 0.5;\n"
    "        texel *= keep;\n"
    "    }\n"
    "    vec3 k = (mode & 4) != 0 ? tint.rgb * (255.0 / 128.0) : tint.rgb;\n"
    "    vec4 c = texel * vec4(k * tint.a, tint.a);\n"
    "    if ((mode & 1) != 0) result = vec4(c.rgb, 1.0);\n"
    "    else result = vec4(c.rgb, 1.0 - c.a);\n"
    "}\n";

typedef struct {
    float position[4];
    float texcoord[2];
    float color[4];
} MeshGlVertex;

static GLuint mesh_program, mesh_buffer;
static GLint mesh_u_image, mesh_u_added, mesh_u_swirl;
static GLuint mesh_names[MESH_IMAGES];
static unsigned mesh_generations[MESH_IMAGES];
static int mesh_failed;

/* The meshes gathered: a run is drawn in one go, under one clip, image and flags, into the picture (wide -1) or a
 * widescreen target. */
typedef struct {
    size_t first, count;
    int clip[4], wide;
    unsigned image, flags;
} MeshRun;
static MeshGlVertex *mesh_vertices;
static size_t mesh_vertex_count, mesh_vertex_room;
static MeshRun *mesh_runs;
static size_t mesh_run_count, mesh_run_room;

static int mesh_make_program(void)
{
    GLuint vs, fs, made;
    GLint ok = 0;
    if (mesh_program) return 1;
    if (mesh_failed) return 0;
    mesh_failed = 1; /* until it links */
    vs = compile(GL_VERTEX_SHADER, mesh_vertex_source, NULL, NULL);
    if (!vs) return 0;
    fs = compile(GL_FRAGMENT_SHADER, mesh_fragment_source, NULL, NULL);
    if (!fs) {
        gl_DeleteShader(vs);
        return 0;
    }
    made = gl_CreateProgram();
    gl_AttachShader(made, vs);
    gl_AttachShader(made, fs);
    gl_BindAttribLocation(made, 0, "position");
    gl_BindAttribLocation(made, 1, "texcoord");
    gl_BindAttribLocation(made, 2, "color");
    gl_LinkProgram(made);
    gl_DeleteShader(vs);
    gl_DeleteShader(fs);
    gl_GetProgramiv(made, GL_LINK_STATUS, &ok);
    if (!ok) {
        char log[2048];
        gl_GetProgramInfoLog(made, sizeof(log), NULL, log);
        fprintf(stderr, "memories-pc: OpenGL picture: mesh program: %s\n", log);
        gl_DeleteProgram(made);
        return 0;
    }
    mesh_program = made;
    mesh_u_image = gl_GetUniformLocation(made, "image");
    mesh_u_added = gl_GetUniformLocation(made, "mode");
    mesh_u_swirl = gl_GetUniformLocation(made, "swirl");
    gl_GenBuffers(1, &mesh_buffer);
    mesh_failed = 0;
    return 1;
}

/* The texture of an image, made or made again when its pixels changed. */
static GLuint mesh_texture(unsigned image)
{
    int w = 0, h = 0;
    unsigned generation = 0;
    const uint8_t *pixels;
    if (image == 0 || image >= MESH_IMAGES) return 0;
    pixels = GlMesh_ImagePixels(image, &w, &h, &generation);
    if (!pixels) {
        if (mesh_names[image]) {
            glDeleteTextures(1, &mesh_names[image]);
            mesh_names[image] = 0;
        }
        return 0;
    }
    if (mesh_names[image] && mesh_generations[image] == generation) return mesh_names[image];
    if (!mesh_names[image]) glGenTextures(1, &mesh_names[image]);
    glBindTexture(GL_TEXTURE_2D, mesh_names[image]);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR_MIPMAP_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    {
        GLfloat most = 0;
        while (glGetError() != GL_NO_ERROR) {
        }
        glGetFloatv(GL_MAX_TEXTURE_MAX_ANISOTROPY_EXT, &most);
        if (glGetError() == GL_NO_ERROR && most > 1.0f) {
            glTexParameterf(GL_TEXTURE_2D, GL_TEXTURE_MAX_ANISOTROPY_EXT, most < 8.0f ? most : 8.0f);
        }
        while (glGetError() != GL_NO_ERROR) {
        }
    }
    glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, w, h, 0, GL_RGBA, GL_UNSIGNED_BYTE, pixels);
    gl_GenerateMipmap(GL_TEXTURE_2D);
    mesh_generations[image] = generation;
    return mesh_names[image];
}

/* The textures of images freed since (GlMesh_ImageFree) go: no draw of theirs would come to do it. */
static void mesh_sweep(void)
{
    unsigned i;
    for (i = 1; i < GlMesh_ImageCount() && i < MESH_IMAGES; i++) {
        int w, h;
        unsigned generation;
        if (mesh_names[i] && !GlMesh_ImagePixels(i, &w, &h, &generation)) {
            glDeleteTextures(1, &mesh_names[i]);
            mesh_names[i] = 0;
        }
    }
}

/* Room for `more` further items of `size` bytes in a list that grows. 0: out of memory, the list as it was. */
static int mesh_room(void **list, size_t *room, size_t used, size_t more, size_t size)
{
    size_t wanted = *room ? *room : 1024;
    void *grown;
    if (used + more <= *room) return 1;
    while (wanted < used + more) wanted *= 2;
    grown = realloc(*list, wanted * size);
    if (!grown) return 0;
    *list = grown;
    *room = wanted;
    return 1;
}

static int mesh_joins(const MeshRun *run, int target, unsigned image, unsigned flags)
{
    return run->wide == target && run->image == image && run->flags == flags && run->clip[0] == state.clip_x1 &&
           run->clip[1] == state.clip_y1 && run->clip[2] == state.clip_x2 && run->clip[3] == state.clip_y2;
}

/* The meshes gathered so far, in order: the picture's, then each target's, as group_runs does for the game's primitives.
 * No mesh reads what another drew, so the two do not depend on each other. */
static void mesh_flush(void)
{
    static MeshGlVertex *grouped;
    static size_t grouped_room;
    size_t i, used = 0, at = 0;
    int target;
    const size_t vertex_total = mesh_vertex_count, run_total = mesh_run_count;
    mesh_vertex_count = mesh_run_count = 0; /* first: what is called below may flush */
    if (!vertex_total || !mesh_room((void **)&grouped, &grouped_room, 0, vertex_total, sizeof(*grouped))) return;
    for (target = -1; target < WIDE_TARGETS; target++) {
        for (i = 0; i < run_total; i++) {
            if (mesh_runs[i].wide != target) continue;
            memcpy(grouped + used, mesh_vertices + mesh_runs[i].first, mesh_runs[i].count * sizeof(*grouped));
            used += mesh_runs[i].count;
        }
    }
    glEnable(GL_SCISSOR_TEST);
    glEnable(GL_BLEND);
    glBlendFunc(GL_ONE, GL_SRC_ALPHA);
    gl_UseProgram(mesh_program);
    gl_ActiveTexture(GL_TEXTURE0);
    gl_Uniform1i(mesh_u_image, 0);
    gl_BindBuffer(GL_ARRAY_BUFFER, mesh_buffer);
    gl_BufferData(GL_ARRAY_BUFFER, (GLsizeiptr)(used * sizeof(*grouped)), grouped, GL_STREAM_DRAW);
    gl_EnableVertexAttribArray(0);
    gl_EnableVertexAttribArray(1);
    gl_EnableVertexAttribArray(2);
    gl_VertexAttribPointer(0, 4, GL_FLOAT, GL_FALSE, sizeof(MeshGlVertex), (const void *)offsetof(MeshGlVertex, position));
    gl_VertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, sizeof(MeshGlVertex), (const void *)offsetof(MeshGlVertex, texcoord));
    gl_VertexAttribPointer(2, 4, GL_FLOAT, GL_FALSE, sizeof(MeshGlVertex), (const void *)offsetof(MeshGlVertex, color));
    for (target = -1; target < WIDE_TARGETS; target++) {
        int origin_x = 0, origin_y = 0, bound = 0;
        for (i = 0; i < run_total;) {
            const MeshRun *const run = &mesh_runs[i];
            size_t count = 0;
            GLuint texture;
            if (run->wide != target) {
                i++;
                continue;
            }
            /* Its neighbours in the target too: only the other target's runs lie between them. */
            for (; i < run_total; i++) {
                const MeshRun *const next = &mesh_runs[i];
                if (next->wide != target) continue;
                if (next->image != run->image || next->flags != run->flags ||
                    memcmp(next->clip, run->clip, sizeof(run->clip))) {
                    break;
                }
                count += next->count;
            }
            at += count;
            texture = mesh_texture(run->image);
            if (!texture) continue;
            if (!bound) {
                bound = 1;
                if (target < 0) {
                    gl_BindFramebuffer(GL_FRAMEBUFFER, picture_draw());
                } else {
                    gl_BindFramebuffer(GL_FRAMEBUFFER, wide[target].ms_fbo ? wide[target].ms_fbo : wide[target].fbo);
                    origin_x = wide[target].x1;
                    origin_y = wide[target].y1;
                }
                glViewport(-origin_x * scale, -origin_y * scale, SOFT_GPU_WIDTH * scale, SOFT_GPU_HEIGHT * scale);
            }
            scissor_words(run->clip[0], run->clip[1], run->clip[2], run->clip[3], origin_x, origin_y);
            glBindTexture(GL_TEXTURE_2D, texture);
            gl_Uniform1i(mesh_u_added, (int)(run->flags & 31u));
            gl_Uniform2f(mesh_u_swirl, (float)(short)((run->flags >> 8) & 0xFFFFu) / 2048.0f,
                         (float)(run->flags >> 24) / 255.0f);
            glDrawArrays(GL_TRIANGLES, (GLint)(at - count), (GLsizei)count);
            stats.draws++;
        }
    }
    gl_DisableVertexAttribArray(0);
    gl_DisableVertexAttribArray(1);
    gl_DisableVertexAttribArray(2);
    gl_BindBuffer(GL_ARRAY_BUFFER, 0);
    glBindTexture(GL_TEXTURE_2D, vram_texture);
    gl_UseProgram(program);
    glDisable(GL_BLEND);
    glDisable(GL_SCISSOR_TEST);
}

/* One packet's triangles for the picture (target < 0) or a widescreen target,
 * under the state as the replay has it, gathered for mesh_flush. `words` are
 * the marker's data. */
static void mesh_draw(const uint32_t *words, size_t count, int target)
{
    MeshGlVertex *out;
    unsigned vertex_total, flags, i, kept = 0;
    MeshRun *run;
    if (scale < 2 || count < GL_MESH_HEADER_WORDS) return;
    vertex_total = words[1];
    flags = words[2];
    if (vertex_total > GL_MESH_MAX_VERTICES || count < GL_MESH_HEADER_WORDS + (size_t)vertex_total * GL_MESH_VERTEX_WORDS) {
        return;
    }
    if (!mesh_make_program()) return;
    if (vertex_count) flush_runs(); /* what came before it in the table is drawn first */
    if (!mesh_room((void **)&mesh_vertices, &mesh_vertex_room, mesh_vertex_count, vertex_total, sizeof(*mesh_vertices)) ||
        !mesh_room((void **)&mesh_runs, &mesh_run_room, mesh_run_count, 1, sizeof(*mesh_runs))) {
        return;
    }
    out = mesh_vertices + mesh_vertex_count;
    for (i = 0; i + 2 < vertex_total; i += 3) {
        unsigned k;
        int ok = 1;
        MeshGlVertex *dst = &out[kept];
        for (k = 0; k < 3 && ok; k++) {
            const uint32_t *v = words + GL_MESH_HEADER_WORDS + (size_t)(i + k) * GL_MESH_VERTEX_WORDS;
            float x, y, depth, u, tv;
            uint32_t color = v[5];
            memcpy(&x, &v[0], 4);
            memcpy(&y, &v[1], 4);
            memcpy(&depth, &v[2], 4);
            memcpy(&u, &v[3], 4);
            memcpy(&tv, &v[4], 4);
            if (!(depth > 0.0f)) {
                ok = 0;
                break;
            }
            {
                /* The picture's coordinates are VRAM's words, 0..1024 and 0..512, to -1..1; the
                 * homogeneous w carries the depth so the texture is perspective-correct. */
                float nx = (x + (float)state.offset_x) / (float)SOFT_GPU_WIDTH * 2.0f - 1.0f;
                float ny = (y + (float)state.offset_y) / (float)SOFT_GPU_HEIGHT * 2.0f - 1.0f;
                dst[k].position[0] = nx * depth;
                dst[k].position[1] = ny * depth;
                dst[k].position[2] = 0.0f;
                dst[k].position[3] = depth;
                dst[k].texcoord[0] = u;
                dst[k].texcoord[1] = tv;
                dst[k].color[0] = (float)(color & 255) / 255.0f;
                dst[k].color[1] = (float)(color >> 8 & 255) / 255.0f;
                dst[k].color[2] = (float)(color >> 16 & 255) / 255.0f;
                dst[k].color[3] = (float)(color >> 24 & 255) / 255.0f;
            }
        }
        if (ok) kept += 3;
    }
    if (!kept) return;
    run = mesh_run_count ? &mesh_runs[mesh_run_count - 1] : NULL;
    if (!run || !mesh_joins(run, target, words[0], flags)) {
        run = &mesh_runs[mesh_run_count++];
        run->first = mesh_vertex_count;
        run->count = 0;
        run->clip[0] = state.clip_x1;
        run->clip[1] = state.clip_y1;
        run->clip[2] = state.clip_x2;
        run->clip[3] = state.clip_y2;
        run->wide = target;
        run->image = words[0];
        run->flags = flags;
    }
    run->count += kept;
    mesh_vertex_count += kept;
}

static void mesh_delete(void)
{
    unsigned i;
    for (i = 0; i < MESH_IMAGES; i++) {
        if (mesh_names[i]) glDeleteTextures(1, &mesh_names[i]);
        mesh_names[i] = 0;
    }
    if (mesh_program) gl_DeleteProgram(mesh_program);
    if (mesh_buffer) gl_DeleteBuffers(1, &mesh_buffer);
    mesh_program = mesh_buffer = 0;
    mesh_vertex_count = mesh_run_count = 0;
    mesh_failed = 0;
}

static void mesh_forget(void)
{
    memset(mesh_names, 0, sizeof(mesh_names));
    mesh_program = mesh_buffer = 0;
    mesh_vertex_count = mesh_run_count = 0;
    mesh_failed = 0;
}
