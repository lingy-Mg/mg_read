// A loopback-only peer for the BT playback integration test. Run in a fresh
// directory: mg_torrent_seed v1|v2|hybrid [real-video.mp4|--large]. Without a video,
// the fixture has deterministic bytes for exact random-read assertions.
#include <libtorrent/create_torrent.hpp>
#include <libtorrent/load_torrent.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/session.hpp>
#include <libtorrent/session_params.hpp>
#include <libtorrent/torrent_status.hpp>

#include <array>
#include <chrono>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

#ifdef _WIN32
#include <conio.h>
#include <windows.h>
#else
#include <poll.h>
#include <unistd.h>
#endif

namespace fs = std::filesystem;
using namespace std::chrono_literals;

namespace {
std::ofstream output(const fs::path& path) {
    if (fs::exists(path)) throw std::runtime_error("use a fresh test directory");
    std::ofstream stream;
    stream.exceptions(std::ios::badbit | std::ios::failbit);
    stream.open(path, std::ios::binary);
    return stream;
}

void generate_video(const fs::path& path, std::size_t size) {
    auto stream = output(path);
    std::array<char, 65536> data{};
    for (std::size_t offset = 0; offset < size; offset += data.size()) {
        for (std::size_t i = 0; i < data.size(); ++i) {
            const auto pos = offset + i;
            data[i] = static_cast<char>((pos * 31 + pos / 65536) % 251);
        }
        stream.write(data.data(), data.size());
    }
    stream.close();
}

bool requested_stop() {
#ifdef _WIN32
    const auto input = GetStdHandle(STD_INPUT_HANDLE);
    if (GetFileType(input) == FILE_TYPE_CHAR) return _kbhit() != 0;
    DWORD bytes = 0;
    return GetFileType(input) == FILE_TYPE_PIPE &&
           PeekNamedPipe(input, nullptr, 0, nullptr, &bytes, nullptr) && bytes > 0;
#else
    pollfd input{STDIN_FILENO, POLLIN, 0};
    char byte;
    return poll(&input, 1, 0) > 0 && (input.revents & POLLIN) && read(STDIN_FILENO, &byte, 1) > 0;
#endif
}
}  // namespace

int main(int argc, char** argv) try {
    if (argc != 2 && argc != 3) throw std::invalid_argument("usage: mg_torrent_seed v1|v2|hybrid [real-video.mp4|--large]");
    const std::string mode = argv[1];
    const bool large = argc == 3 && std::string(argv[2]) == "--large";
    lt::create_flags_t flags{};
    if (mode == "v1") flags = lt::create_torrent::v1_only;
    else if (mode == "v2") flags = lt::create_torrent::v2_only;
    else if (mode != "hybrid") throw std::invalid_argument("unknown torrent version");

    if (!fs::create_directory("fixture")) throw std::runtime_error("use a fresh test directory");
    const std::string small = "fixture/a.txt";
    const std::string video = "fixture/video.mp4";
    output(small) << "An unaligned first file for v1 byte range tests.\n";
    // Keep a substantial last piece even when a short text file precedes the video.
    if (argc == 3 && !large) fs::copy_file(argv[2], video);
    else generate_video(video, (large ? 127 : 48) * 1024 * 1024);

    // v1 starts the video inside a piece shared with a non-video file.
    // The v2 and hybrid builders add their own alignment padding.
    std::vector<lt::create_file_entry> files;
    for (const auto& path : {small, video}) {
        files.emplace_back(path, static_cast<std::int64_t>(fs::file_size(path)));
    }
    lt::create_torrent torrent(std::move(files), large ? 16 * 1024 * 1024 : 256 * 1024, flags);
    torrent.add_tracker("http://127.0.0.1:38789/announce");
    lt::set_piece_hashes(torrent, ".");
    const auto metadata = torrent.generate_buf();
    auto seed = lt::load_torrent_buffer(metadata);
    // Only the .torrent client contacts the fixture's tracker. The magnet
    // client gets the loopback peer directly and must fetch its metadata.
    seed.trackers.clear();
    seed.tracker_tiers.clear();
    seed.save_path = ".";
    seed.flags &= ~(lt::torrent_flags::paused | lt::torrent_flags::auto_managed);
    seed.flags |= lt::torrent_flags::disable_pex;
    // set_piece_hashes just read the generated file. Avoid a second full
    // startup scan per seed; the receiver still verifies every downloaded piece.
    if (large) seed.flags |= lt::torrent_flags::seed_mode;
    seed.upload_limit = 4 * 1024 * 1024;

    using settings = lt::settings_pack;
    settings pack;
    pack.set_str(settings::listen_interfaces, "127.0.0.1:0");
    pack.set_str(settings::outgoing_interfaces, "127.0.0.1");
    pack.set_str(settings::dht_bootstrap_nodes, "");
    for (const auto key : {settings::enable_dht, settings::enable_lsd, settings::enable_natpmp,
                           settings::enable_upnp, settings::enable_outgoing_tcp, settings::enable_outgoing_utp}) {
        pack.set_bool(key, false);
    }
    lt::session session(lt::session_params{std::move(pack)});
    const auto handle = session.add_torrent(seed);
    const auto deadline = std::chrono::steady_clock::now() + 60s;
    auto retry_listen = std::chrono::steady_clock::now() + 1s;
    for (;;) {
        const auto status = handle.status();
        if (status.errc) throw std::runtime_error(status.errc.message());
        const auto port = session.listen_port();
        if (status.is_seeding && port != 0) break;
        if (requested_stop()) return 0;
        const auto now = std::chrono::steady_clock::now();
        // A busy test host can lose the initial ephemeral loopback port.
        // Retry only the listener, before any benchmark clock starts.
        if (!port && now >= retry_listen) {
            std::cerr << "seed: retrying loopback listener" << std::endl;
            session.reopen_network_sockets({});
            retry_listen = now + 3s;
        }
        if (now >= deadline) throw std::runtime_error(port ? "seeder verification timed out" : "loopback listener unavailable");
        std::this_thread::sleep_for(50ms);
    }
    const auto port = session.listen_port();
    output("test.torrent").write(metadata.data(), metadata.size());
    output("magnet.txt") << lt::make_magnet_uri(seed) << "&x.pe=127.0.0.1:" << port;
    output("port.tmp") << port;
    fs::rename("port.tmp", "port.txt");
    std::cout << "READY " << port << std::endl;

    const auto end = std::chrono::steady_clock::now() + 10min;
    while (std::chrono::steady_clock::now() < end && !requested_stop()) std::this_thread::sleep_for(100ms);
    return 0;
} catch (const std::exception& error) {
    std::cerr << "seed: " << error.what() << std::endl;
    return 1;
}
