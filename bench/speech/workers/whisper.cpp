// whisper.cpp with the defaults of whisper-cli 1.9.4, but the model stays loaded between clips.
// usage: whisper <model.bin> [language=en] [beam=5]. One WAV path per line in, "ms <tab> peak MB <tab> text" out.
#include <ggml-backend.h>
#include <whisper.h>

#include <mach/mach.h>

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <iterator>
#include <string>
#include <thread>
#include <vector>

static std::vector<float> samples(const std::string &path) {
  std::ifstream file(path, std::ios::binary);
  std::vector<char> data((std::istreambuf_iterator<char>(file)), {});
  if (data.size() <= 44 || memcmp(&data[36], "data", 4)) {
    fprintf(stderr, "not a plain 16-bit WAV: %s\n", path.c_str());
    exit(1);
  }
  std::vector<float> pcm((data.size() - 44) / 2);
  for (size_t i = 0; i < pcm.size(); i++) {
    int16_t value;
    memcpy(&value, &data[44 + 2 * i], 2);
    pcm[i] = value / 32768.0f;
  }
  return pcm;
}

static double peak_mb() {
  task_vm_info_data_t info{};
  mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
  task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count);
  return info.ledger_phys_footprint_peak / 1e6;
}

int main(int argc, char **argv) {
  if (argc < 2) return 1;
  const std::string language = argc > 2 ? argv[2] : "en";
  const int beam = argc > 3 ? atoi(argv[3]) : 5;
  if (!getenv("WHISPER_LOG"))
    whisper_log_set([](ggml_log_level, const char *, void *) {}, nullptr);
  ggml_backend_load_all();
  auto context_params = whisper_context_default_params(); // GPU on
  context_params.flash_attn = true;
  whisper_context *context = whisper_init_from_file_with_params(argv[1], context_params);
  if (!context) return fputs("could not load the model\n", stderr), 1;

  for (std::string path; std::getline(std::cin, path);) {
    const auto pcm = samples(path);
    auto params = whisper_full_default_params(beam > 1 ? WHISPER_SAMPLING_BEAM_SEARCH : WHISPER_SAMPLING_GREEDY);
    params.print_progress = params.print_timestamps = params.print_realtime = false;
    params.language = language.c_str();
    params.n_threads = std::min(4, (int)std::thread::hardware_concurrency());
    params.beam_search.beam_size = beam;
    params.greedy.best_of = beam > 1 ? 5 : 1;
    params.no_context = true; // clips are unrelated
    const auto start = std::chrono::steady_clock::now();
    if (whisper_full(context, params, pcm.data(), (int)pcm.size())) return fputs("decode failed\n", stderr), 1;
    std::string text;
    for (int i = 0; i < whisper_full_n_segments(context); i++) text += whisper_full_get_segment_text(context, i);
    const double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
    for (char &c : text)
      if (c == '\n' || c == '\t' || c == '\r') c = ' ';
    printf("%.3f\t%.1f\t%s\n", ms, peak_mb(), text.c_str());
    fflush(stdout);
  }
  whisper_free(context);
}
