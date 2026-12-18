#pragma once
#include <stdbool.h>
#include <stdint.h>

// A C face for the Monkey's Audio library, which is C++.

#ifdef __cplusplus
extern "C" {
#endif

typedef struct FLDApe FLDApe;

typedef struct {
    int32_t sampleRate;
    int32_t channels;
    int32_t bitsPerSample;
    int32_t bytesPerSample;
    int64_t frames;
    bool isFloat;
} FLDApeInfo;

/// NULL when the file can't be read.
FLDApe *_Nullable FLDApeOpen(const char *_Nonnull path, FLDApeInfo *_Nonnull info);
/// Interleaved samples as they were in the WAV file. Returns the frames read, below 0 on an error.
int64_t FLDApeRead(FLDApe *_Nonnull ape, void *_Nonnull buffer, int64_t frames);
bool FLDApeSeek(FLDApe *_Nonnull ape, int64_t frame);
void FLDApeClose(FLDApe *_Nonnull ape);

/// opus_multistream_decoder_ctl(decoder, OPUS_RESET_STATE): Swift can't call functions with a
/// variable number of arguments.
int32_t FLDOpusReset(void *_Nonnull decoder);

#ifdef __cplusplus
}
#endif
