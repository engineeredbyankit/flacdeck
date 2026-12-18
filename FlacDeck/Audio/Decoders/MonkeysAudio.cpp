#include "MonkeysAudio.h"

#include <cstdlib>
#include <cwchar>
#include <memory>
#include <string>
#include <vector>

// The library's headers ask for this; its own build sets it too.
#define PLATFORM_APPLE
#include <MAC/All.h>
#include <MAC/MACLib.h>
#include <opus_defines.h>
#include <opus_multistream.h>

struct FLDApe {
    std::unique_ptr<APE::IAPEDecompress> decoder;
};

// wchar_t holds one Unicode character here, and the library turns it back into UTF-8.
static std::wstring wide(const char *text) {
    std::wstring result;
    const auto *byte = reinterpret_cast<const unsigned char *>(text);
    while (*byte) {
        uint32_t value = *byte;
        int more = value >= 0xF0 ? 3 : value >= 0xE0 ? 2 : value >= 0xC0 ? 1 : 0;
        value &= more == 3 ? 0x07 : more == 2 ? 0x0F : more == 1 ? 0x1F : 0x7F;
        ++byte;
        while (more-- > 0 && (*byte & 0xC0) == 0x80) {
            value = value << 6 | (*byte++ & 0x3F);
        }
        result.push_back(static_cast<wchar_t>(value));
    }
    return result;
}

FLDApe *FLDApeOpen(const char *path, FLDApeInfo *info) {
    try {
        int error = 0;
        std::unique_ptr<APE::IAPEDecompress> decoder(CreateIAPEDecompress(wide(path).c_str(), &error, true, false, false));
        if (!decoder || error != 0) return nullptr;
        using D = APE::IAPEDecompress;
        // Every block of sound has 4 bytes in a table, so a file can't have more than fit in it. A
        // damaged header can say billions, and the library would play silence for all of them.
        if (decoder->GetInfo(D::APE_INFO_TOTAL_FRAMES) > decoder->GetInfo(D::APE_INFO_APE_TOTAL_BYTES) / 4) return nullptr;
        info->sampleRate = static_cast<int32_t>(decoder->GetInfo(D::APE_INFO_SAMPLE_RATE));
        info->channels = static_cast<int32_t>(decoder->GetInfo(D::APE_INFO_CHANNELS));
        info->bitsPerSample = static_cast<int32_t>(decoder->GetInfo(D::APE_INFO_BITS_PER_SAMPLE));
        info->bytesPerSample = static_cast<int32_t>(decoder->GetInfo(D::APE_INFO_BYTES_PER_SAMPLE));
        info->frames = decoder->GetInfo(D::APE_DECOMPRESS_TOTAL_BLOCKS);
        info->isFloat = (decoder->GetInfo(D::APE_INFO_FORMAT_FLAGS) & APE_FORMAT_FLAG_FLOATING_POINT) != 0;
        return new FLDApe{std::move(decoder)};
    } catch (...) {
        return nullptr;
    }
}

int64_t FLDApeRead(FLDApe *ape, void *buffer, int64_t frames) {
    try {
        APE::int64 got = 0;
        int result = ape->decoder->GetData(static_cast<unsigned char *>(buffer), frames, &got);
        return result == 0 || got > 0 ? got : -1;
    } catch (...) {
        return -1;
    }
}

bool FLDApeSeek(FLDApe *ape, int64_t frame) {
    try {
        return ape->decoder->Seek(frame) == 0;
    } catch (...) {
        return false;
    }
}

void FLDApeClose(FLDApe *ape) {
    delete ape;
}

int32_t FLDOpusReset(void *decoder) {
    return opus_multistream_decoder_ctl(static_cast<OpusMSDecoder *>(decoder), OPUS_RESET_STATE);
}
