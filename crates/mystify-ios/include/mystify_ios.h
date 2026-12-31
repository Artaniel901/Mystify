#ifndef MYSTIFY_IOS_H
#define MYSTIFY_IOS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*MystifyWakerCallback)(void);

void mystify_ios_free_string(char *ptr);
char *mystify_ios_version(void);
void mystify_ios_register_waker(MystifyWakerCallback cb);

char *mystify_ios_init(
    const char *data_dir,
    const char *cache_dir,
    const char *timezone_iana,
    const char *accept_language
);

/* Authentication */
char *mystify_ios_auth_status(void);
char *mystify_ios_start_device_login(void);
char *mystify_ios_poll_device_login(const char *device_code);
char *mystify_ios_logout(void);

/* Catalog & Library */
char *mystify_ios_load_home(const char *facet);
char *mystify_ios_load_search(const char *query);
char *mystify_ios_load_library(void);
char *mystify_ios_load_liked_songs(void);
char *mystify_ios_load_playlist(const char *uri);
char *mystify_ios_load_album(const char *uri);
char *mystify_ios_load_artist(const char *uri);
char *mystify_ios_load_lyrics(const char *track_uri);
char *mystify_ios_set_track_liked(const char *track_uri, bool liked);
char *mystify_ios_are_tracks_liked(const char *track_uris_json);

/* Player & Audio Engine */
char *mystify_ios_player_snapshot(void);
char *mystify_ios_play_context(
    const char *label,
    const char *uri,
    const char *tracks_json,
    size_t start_index
);
char *mystify_ios_play_track(const char *track_json);
char *mystify_ios_toggle_pause(void);
char *mystify_ios_set_paused(bool paused);
char *mystify_ios_next(void);
char *mystify_ios_previous(void);
char *mystify_ios_seek_ms(uint64_t position_ms);
char *mystify_ios_set_shuffle(bool enabled);
char *mystify_ios_cycle_repeat(void);
char *mystify_ios_set_volume(float volume);
char *mystify_ios_add_to_queue(const char *track_json);
char *mystify_ios_play_next(const char *track_json);
char *mystify_ios_play_upcoming(size_t index);
char *mystify_ios_clear_queue(void);
char *mystify_ios_set_audio_quality(const char *quality);
char *mystify_ios_get_audio_quality(void);
char *mystify_ios_set_equalizer(bool enabled, const char *gains_json);
char *mystify_ios_set_crossfade(bool gapless, uint64_t crossfade_ms);
char *mystify_ios_stop(void);

#ifdef __cplusplus
}
#endif

#endif /* MYSTIFY_IOS_H */
