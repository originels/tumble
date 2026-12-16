// A small C bridge between ufbx and Swift: an FBX file as flat triangle lists, one per material.
#ifndef PEEK3D_FBX_H
#define PEEK3D_FBX_H

#include <stddef.h>
#include <stdint.h>

typedef struct peek3d_fbx_part {
    uint32_t vertex_count;        // three per triangle, not shared
    float *positions;             // xyz, in world space, metres, Y up
    float *normals;               // xyz
    float *uvs;                   // uv, or NULL
    float *colors;                // rgba vertex colours, or NULL
    float base_color[4];          // linear RGBA
    float metalness;
    float roughness;
    const uint8_t *texture;       // embedded base colour picture (png, jpg...), or NULL
    size_t texture_size;
    const char *texture_path;     // where the base colour picture lives on disk, or NULL
} peek3d_fbx_part;

typedef struct peek3d_fbx_model {
    uint32_t part_count;
    peek3d_fbx_part *parts;
    uint64_t triangle_count;
    void *scene;                  // keeps the embedded pictures alive until peek3d_fbx_free
} peek3d_fbx_model;

// Returns 0 on success. On failure, `error` holds a short reason.
int peek3d_fbx_load(const char *path, uint64_t max_triangles, peek3d_fbx_model *out, char *error, size_t error_size);
void peek3d_fbx_free(peek3d_fbx_model *model);

#endif
