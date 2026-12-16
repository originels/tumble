// FBX to flat triangle lists with ufbx. See tumble_fbx.h.
#include "tumble_fbx.h"
#include "../ufbx/ufbx.h"

#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <math.h>

static ufbx_texture *file_texture(ufbx_texture *texture) {
    if (!texture) return NULL;
    if (texture->type == UFBX_TEXTURE_FILE) return texture;
    // Layered or procedural: take the first picture underneath.
    for (size_t i = 0; i < texture->file_textures.count; i++) {
        ufbx_texture *t = texture->file_textures.data[i];
        if (t && (t->content.size > 0 || t->has_file)) return t;
    }
    return NULL;
}

static void describe_material(const ufbx_material *m, tumble_fbx_part *part) {
    part->base_color[0] = part->base_color[1] = part->base_color[2] = 0.8f;
    part->base_color[3] = 1.0f;
    part->metalness = 0.0f;
    part->roughness = 0.6f;
    if (!m) return;

    ufbx_texture *texture = NULL;
    if (m->pbr.base_color.has_value) {
        float factor = m->pbr.base_factor.has_value ? (float)m->pbr.base_factor.value_real : 1.0f;
        for (int k = 0; k < 3; k++) part->base_color[k] = (float)m->pbr.base_color.value_vec4.v[k] * factor;
        texture = m->pbr.base_color.texture;
    } else if (m->fbx.diffuse_color.has_value) {
        float factor = m->fbx.diffuse_factor.has_value ? (float)m->fbx.diffuse_factor.value_real : 1.0f;
        for (int k = 0; k < 3; k++) part->base_color[k] = (float)m->fbx.diffuse_color.value_vec4.v[k] * factor;
    }
    if (!texture) texture = m->fbx.diffuse_color.texture;
    if (m->pbr.opacity.has_value) part->base_color[3] = (float)m->pbr.opacity.value_real;
    if (part->base_color[3] <= 0.01f) part->base_color[3] = 1.0f;   // many exporters write 0 for "unset"
    if (m->pbr.metalness.has_value) part->metalness = (float)m->pbr.metalness.value_real;
    if (m->pbr.roughness.has_value) part->roughness = (float)m->pbr.roughness.value_real;

    texture = file_texture(texture);
    if (texture) {
        if (texture->content.size > 0) {
            part->texture = (const uint8_t *)texture->content.data;
            part->texture_size = texture->content.size;
        }
        if (texture->absolute_filename.length > 0) part->texture_path = texture->absolute_filename.data;
        else if (texture->filename.length > 0) part->texture_path = texture->filename.data;
    }
}

static int convert(ufbx_scene *scene, uint64_t max_triangles, tumble_fbx_model *out);

static ufbx_load_opts load_options(void) {
    ufbx_load_opts opts = { 0 };
    opts.target_axes = ufbx_axes_right_handed_y_up;
    opts.target_unit_meters = 1.0f;
    opts.space_conversion = UFBX_SPACE_CONVERSION_MODIFY_GEOMETRY;
    opts.generate_missing_normals = true;
    opts.ignore_animation = true;
    opts.load_external_files = false;
    return opts;
}

int tumble_fbx_load(const char *path, uint64_t max_triangles, tumble_fbx_model *out, char *error, size_t error_size) {
    memset(out, 0, sizeof(*out));
    ufbx_load_opts opts = load_options();
    ufbx_error err;
    ufbx_scene *scene = ufbx_load_file(path, &opts, &err);
    if (!scene) {
        if (error && error_size) snprintf(error, error_size, "%s", err.description.data);
        return 1;
    }
    return convert(scene, max_triangles, out);
}

int tumble_fbx_load_memory(const void *data, size_t size, uint64_t max_triangles, tumble_fbx_model *out,
                           char *error, size_t error_size) {
    memset(out, 0, sizeof(*out));
    ufbx_load_opts opts = load_options();
    ufbx_error err;
    ufbx_scene *scene = ufbx_load_memory(data, size, &opts, &err);
    if (!scene) {
        if (error && error_size) snprintf(error, error_size, "%s", err.description.data);
        return 1;
    }
    return convert(scene, max_triangles, out);
}

static int convert(ufbx_scene *scene, uint64_t max_triangles, tumble_fbx_model *out) {

    // One part per (mesh instance, material): count them first.
    size_t part_count = 0;
    for (size_t i = 0; i < scene->nodes.count; i++) {
        ufbx_node *node = scene->nodes.data[i];
        if (!node->mesh || !node->visible) continue;
        part_count += node->mesh->material_parts.count > 0 ? node->mesh->material_parts.count : 1;
    }
    out->parts = calloc(part_count ? part_count : 1, sizeof(tumble_fbx_part));
    out->scene = scene;
    if (!out->parts) { ufbx_free_scene(scene); out->scene = NULL; return 1; }

    uint32_t *tri = NULL;
    size_t tri_capacity = 0;
    for (size_t i = 0; i < scene->nodes.count; i++) {
        ufbx_node *node = scene->nodes.data[i];
        ufbx_mesh *mesh = node->mesh;
        if (!mesh || !node->visible) continue;
        if (out->triangle_count + mesh->num_triangles > max_triangles) continue;

        size_t needed = mesh->max_face_triangles * 3;
        if (needed > tri_capacity) {
            uint32_t *grown = realloc(tri, needed * sizeof(uint32_t));
            if (!grown) break;
            tri = grown;
            tri_capacity = needed;
        }
        ufbx_matrix normal_matrix = ufbx_matrix_for_normals(&node->geometry_to_world);
        size_t parts_here = mesh->material_parts.count > 0 ? mesh->material_parts.count : 1;

        for (size_t p = 0; p < parts_here; p++) {
            const ufbx_mesh_part *mp = mesh->material_parts.count > 0 ? &mesh->material_parts.data[p] : NULL;
            size_t face_count = mp ? mp->face_indices.count : mesh->faces.count;
            size_t triangles = mp ? mp->num_triangles : mesh->num_triangles;
            if (triangles == 0) continue;

            tumble_fbx_part *part = &out->parts[out->part_count];
            const ufbx_material *material = NULL;
            if (mp && mp->index < node->materials.count) material = node->materials.data[mp->index];
            else if (mp && mp->index < mesh->materials.count) material = mesh->materials.data[mp->index];
            describe_material(material, part);

            size_t vertices = triangles * 3;
            part->positions = malloc(vertices * 3 * sizeof(float));
            part->normals = malloc(vertices * 3 * sizeof(float));
            if (mesh->vertex_uv.exists) part->uvs = malloc(vertices * 2 * sizeof(float));
            if (mesh->vertex_color.exists) part->colors = malloc(vertices * 4 * sizeof(float));
            if (!part->positions || !part->normals) continue;

            uint32_t v = 0;
            for (size_t f = 0; f < face_count; f++) {
                ufbx_face face = mesh->faces.data[mp ? mp->face_indices.data[f] : f];
                uint32_t n = ufbx_triangulate_face(tri, tri_capacity, mesh, face);
                for (uint32_t k = 0; k < n * 3 && v < vertices; k++, v++) {
                    uint32_t index = tri[k];
                    ufbx_vec3 pos = ufbx_transform_position(&node->geometry_to_world,
                                                            ufbx_get_vertex_vec3(&mesh->vertex_position, index));
                    ufbx_vec3 nor = mesh->vertex_normal.exists
                        ? ufbx_transform_direction(&normal_matrix, ufbx_get_vertex_vec3(&mesh->vertex_normal, index))
                        : (ufbx_vec3){ 0, 1, 0 };
                    double len = nor.x * nor.x + nor.y * nor.y + nor.z * nor.z;
                    if (len > 0) { len = 1.0 / sqrt(len); nor.x *= len; nor.y *= len; nor.z *= len; }
                    part->positions[v * 3 + 0] = (float)pos.x;
                    part->positions[v * 3 + 1] = (float)pos.y;
                    part->positions[v * 3 + 2] = (float)pos.z;
                    part->normals[v * 3 + 0] = (float)nor.x;
                    part->normals[v * 3 + 1] = (float)nor.y;
                    part->normals[v * 3 + 2] = (float)nor.z;
                    if (part->uvs) {
                        ufbx_vec2 uv = ufbx_get_vertex_vec2(&mesh->vertex_uv, index);
                        part->uvs[v * 2 + 0] = (float)uv.x;
                        part->uvs[v * 2 + 1] = 1.0f - (float)uv.y;   // FBX UVs start at the bottom
                    }
                    if (part->colors) {
                        ufbx_vec4 c = ufbx_get_vertex_vec4(&mesh->vertex_color, index);
                        part->colors[v * 4 + 0] = (float)c.x;
                        part->colors[v * 4 + 1] = (float)c.y;
                        part->colors[v * 4 + 2] = (float)c.z;
                        part->colors[v * 4 + 3] = (float)c.w;
                    }
                }
            }
            part->vertex_count = v;
            out->triangle_count += v / 3;
            out->part_count++;
        }
    }
    free(tri);
    return 0;
}

void tumble_fbx_free(tumble_fbx_model *model) {
    if (!model) return;
    for (uint32_t i = 0; i < model->part_count; i++) {
        free(model->parts[i].positions);
        free(model->parts[i].normals);
        free(model->parts[i].uvs);
        free(model->parts[i].colors);
    }
    free(model->parts);
    if (model->scene) ufbx_free_scene((ufbx_scene *)model->scene);
    memset(model, 0, sizeof(*model));
}
