#include "paneo_scene.h"

#include <charconv>
#include <iostream>
#include <memory>
#include <string>

// Developer utility for the author's own code, invoked by check.py. App
// imports must use the sandbox service instead of launching this executable.
int main(int argc, char **argv) {
    if (argc != 8) {
        std::cerr << "Use Scenes/check.py --runner to supply validated options\n";
        return 2;
    }
    int args[7]{};
    for (int i = 0; i < 7; ++i) {
        const std::string text(argv[i + 1]);
        auto result = std::from_chars(text.data(), text.data() + text.size(), args[i]);
        if (result.ec != std::errc() || result.ptr != text.data() + text.size()) return 2;
    }
    const auto [width, height, fps, frames, px, py, active] = args;
    if (width <= 0 || height <= 0 || fps < 1 || fps > 240 || frames < 1 || frames > 3600) return 2;
    std::string params, source;
    if (!std::getline(std::cin, params)) return 2;
    source.assign(std::istreambuf_iterator<char>(std::cin), {});
    if (params.find('\0') != std::string::npos || source.find('\0') != std::string::npos) return 2;
    std::unique_ptr<PaneoScene, decltype(&paneo_scene_destroy)> scene(
        paneo_scene_create(source.c_str(), params.c_str(), 42), paneo_scene_destroy);
    for (int i = 0; i < frames; ++i) {
        auto frame = paneo_scene_frame(scene.get(), double(i) / fps, width, height, px, py, active);
        if (!frame) {
            std::cerr << "Frame " << i << ": " << paneo_scene_error(scene.get()) << '\n';
            return 1;
        }
        if (i == frames - 1) std::cout << frame << '\n';
    }
}
