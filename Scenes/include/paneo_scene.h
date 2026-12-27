#ifndef PANEO_SCENE_H
#define PANEO_SCENE_H

#ifdef __cplusplus
extern "C" {
#endif

/* One serially accessed instance per playback group. Never share between
   untrusted authors or concurrently call these functions on the same handle.
   Both inputs must be NUL-terminated UTF-8. NULL parameters means {}.
   Check paneo_scene_error even when creation returns a non-NULL handle. */
typedef struct PaneoScene PaneoScene;
PaneoScene *paneo_scene_create(const char *source, const char *parameters_json,
                               unsigned int seed);

/* Monotonic seconds since start (excluding pauses); logical world coordinates,
   top-left origin, y down. Strings belong to the handle until the next frame
   or destruction. NULL frame means a terminal error: discard this instance. */
const char *paneo_scene_frame(PaneoScene *scene, double time_seconds,
                               double width, double height, double cursor_x,
                               double cursor_y, int cursor_active);
/* Queue a complete, host-validated parameter object for the next frame.
   Returns 1 on success. A zero result is terminal, like a failed frame. */
int paneo_scene_set_parameters(PaneoScene *scene, const char *parameters_json);
const char *paneo_scene_error(const PaneoScene *scene);
void paneo_scene_destroy(PaneoScene *scene);

#ifdef __cplusplus
}
#endif
#endif
