#ifndef CHIAKI_BRIDGE_AUDIO_SESSION_H
#define CHIAKI_BRIDGE_AUDIO_SESSION_H

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/// What uses the app's one audio session on iPhone and iPad. The stream's sound, the stream's microphone and
/// party voice all share it, so none of them sets it up: each says when it starts and stops, and the session is
/// set for whoever is left, in one place.
typedef enum nx_audio_session_use {
  /// The stream's sound: playback that mixes with and ducks other audio.
  NX_AUDIO_SESSION_STREAM_SOUND,
  /// The stream's microphone, for the console's own voice chat.
  NX_AUDIO_SESSION_STREAM_MICROPHONE,
  /// Party voice, which records and plays as a call does.
  NX_AUDIO_SESSION_PARTY_VOICE,
} nx_audio_session_use;

/// Counts one more of a use, sets the session for every use now running, and switches it on.
///
/// @param use What starts.
/// @return Whether the session is on; it is counted either way, so end it the same.
bool nx_audio_session_begin(nx_audio_session_use use);

/// Counts one less of a use, sets the session for the uses still running, and switches it off once none is
/// left. Call it only after the use's own audio has stopped.
///
/// @param use What stopped.
void nx_audio_session_end(nx_audio_session_use use);

#ifdef __cplusplus
}
#endif

#endif
