#include "whisper.h"
#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif

// Only raw little-endian PCM16 goes through the pipe. The renderer cannot
// choose a model, a file to open, or any decoder options beyond language.
int main(int argc, char **argv) {
    if (argc != 3 || (std::strcmp(argv[1], "ru") && std::strcmp(argv[1], "en") &&
                      std::strcmp(argv[1], "auto"))) return 1;
    const int count = std::atoi(argv[2]);
    if (count < 1 || count > 1800 * WHISPER_SAMPLE_RATE) return 1;
#ifdef _WIN32
    _setmode(_fileno(stdin), _O_BINARY);
    _setmode(_fileno(stdout), _O_BINARY);
#endif
    std::vector<float> samples(count);
    int16_t block[4096];
    for (int offset = 0; offset < count;) {
        const int n = std::min(count - offset, 4096);
        if (std::fread(block, sizeof(int16_t), n, stdin) != size_t(n)) return 2;
        for (int i = 0; i < n; ++i) samples[offset+i] = block[i] / 32768.0f;
        offset += n;
    }

    whisper_context_params config = whisper_context_default_params();
    config.use_gpu = false;
    auto *ctx = whisper_init_from_file_with_params("ggml-base-q5_1.bin", config);
    if (!ctx) return 3;
    auto params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.language = argv[1];
    params.vad = true;
    params.vad_model_path = "ggml-silero-v6.2.0.bin";
    params.vad_params = whisper_vad_default_params();
    params.vad_params.min_speech_duration_ms = 150;
    params.vad_params.speech_pad_ms = 100;
    params.n_threads = 4;
    params.print_progress = params.print_realtime = params.print_timestamps = false;
    params.suppress_nst = true;
    params.greedy.best_of = 1;
    params.temperature_inc = 0;
    const int status = whisper_full(ctx, params, samples.data(), count);
    if (!status) {
        for (int i = 0; i < whisper_full_n_segments(ctx); ++i) {
            std::puts(whisper_full_get_segment_text(ctx, i));
        }
    }
    whisper_free(ctx);
    return status ? 4 : 0;
}
