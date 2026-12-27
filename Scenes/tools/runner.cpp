#include "paneo_scene.h"

#include <charconv>
#include <iostream>
#include <memory>
#include <string>
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif

// Developer utility for the author's own code, invoked by check.py. App
// imports must use the sandbox service instead of launching this executable.
int main(int argc, char **argv) {
#ifdef _WIN32
    _setmode(_fileno(stdin), _O_BINARY);
#endif
    if (argc != 8 && argc != 10) {
        std::cerr << "Use Scenes/check.py --runner to supply validated options\n";
        return 2;
    }
    int args[9]{};
    for (int i = 0; i < argc - 1; ++i) {
        const std::string text(argv[i + 1]);
        auto result = std::from_chars(text.data(), text.data() + text.size(), args[i]);
        if (result.ec != std::errc() || result.ptr != text.data() + text.size()) return 2;
    }
    auto [width, height, fps, frames, px, py, active, newWidth, newHeight] = args;
    if (width <= 0 || height <= 0 || fps < 1 || fps > 240 || frames < 1 || frames > 3600) return 2;
    std::string params, changed, source;
    if (!std::getline(std::cin, params)) return 2;
    if (argc == 10 && !std::getline(std::cin, changed)) return 2;
    if (changed.find('\0') != std::string::npos) return 2;
    source.assign(std::istreambuf_iterator<char>(std::cin), {});
    if (params.find('\0') != std::string::npos || source.find('\0') != std::string::npos) return 2;
    std::unique_ptr<PaneoScene, decltype(&paneo_scene_destroy)> scene(
        paneo_scene_create(source.c_str(), params.c_str(), 42), paneo_scene_destroy);
    for (int i = 0; i < frames; ++i) {
        if (argc == 10 && i == frames / 2) {
            width = newWidth;
            height = newHeight;
            if (!changed.empty() && !paneo_scene_set_parameters(scene.get(), changed.c_str())) {
                std::cerr << "Settings: " << paneo_scene_error(scene.get()) << '\n';
                return 1;
            }
        }
        auto frame = paneo_scene_frame(scene.get(), double(i) / fps, width, height, px, py, active);
        if (!frame) {
            std::cerr << "Frame " << i << ": " << paneo_scene_error(scene.get()) << '\n';
            return 1;
        }
        if (i == frames - 1) std::cout << frame << '\n';
    }
}
