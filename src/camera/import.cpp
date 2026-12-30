// Offline MP4 export shares validation and calibration with direct playback.
#ifdef _WIN32
#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#else
#include <fcntl.h>
#include <unistd.h>
#include <cstdio>
#endif
#include "camera_io.h"
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/opt.h>
#include <libavutil/spherical.h>
}
#include <deque>
#include <iostream>
#include <memory>
#include <string>
#include <system_error>
#include <thread>
#include <omp.h>

using namespace vrplayer::camera;
namespace fs = std::filesystem;
namespace {
struct Source {
    Codec decoder;
    std::deque<Frame> frames;

    void open(const AVStream* track) {
        const auto* codec = avcodec_find_decoder(AV_CODEC_ID_HEVC);
        decoder.reset(avcodec_alloc_context3(codec));
        require(codec && decoder, "HEVC unavailable");
        checked(avcodec_parameters_to_context(decoder.get(), track->codecpar), "Read HEVC parameters");
        decoder->thread_count = 3;
        checked(avcodec_open2(decoder.get(), codec, nullptr), "Open HEVC decoder");
    }

    void send(const AVPacket* pkt, bool ten_bit) {
        checked(avcodec_send_packet(decoder.get(), pkt), "Decode camera packet");
        while (true) {
            Frame frame(av_frame_alloc());
            const int status = avcodec_receive_frame(decoder.get(), frame.get());
            if (status == AVERROR(EAGAIN) || status == AVERROR_EOF) return;
            checked(status, "Decode camera frame");
            require((ten_bit ? frame->format == AV_PIX_FMT_YUV420P10LE :
                     frame->format == AV_PIX_FMT_YUVJ420P || frame->format == AV_PIX_FMT_YUV420P) &&
                    !frame->decode_error_flags && frames.size() < 24, "Invalid or unsynchronized lens frames");
            frames.push_back(std::move(frame));
        }
    }
};

struct Export {
    AVFormatContext* mux = nullptr;
    Codec encoder;
    AVStream *video = nullptr, *audio = nullptr;
    Frame image{av_frame_alloc()};
    Packet packet{av_packet_alloc()};

    ~Export() {
        if (mux) {
            avio_closep(&mux->pb);
            avformat_free_context(mux);
        }
    }

    void open(const fs::path& path, int width, const AVStream* sound, bool software, bool osmo) {
        checked(avformat_alloc_output_context2(&mux, nullptr, "mp4", nullptr), "Create MP4");
        mux->strict_std_compliance = FF_COMPLIANCE_UNOFFICIAL;
        video = avformat_new_stream(mux, nullptr);
        audio = avformat_new_stream(mux, nullptr);
        require(video && audio, "Cannot create MP4 tracks");
        for (const auto* name : {"hevc_nvenc", "libsvtav1"}) {
            if (software && std::string_view(name) == "hevc_nvenc") continue;
            const auto* codec = avcodec_find_encoder_by_name(name);
            if (!codec) continue;
            encoder.reset(avcodec_alloc_context3(codec));
            auto* c = encoder.get();
            require(c, "Cannot allocate encoder");
            c->width = width;
            c->height = width / 2;
            c->time_base = osmo ? AVRational{1, 100} : AVRational{1001, 30000};
            c->framerate = av_inv_q(c->time_base);
            c->gop_size = 60;
            c->pix_fmt = AV_PIX_FMT_YUV420P;
            c->color_range = AVCOL_RANGE_MPEG;
            c->colorspace = AVCOL_SPC_BT709;
            c->color_primaries = AVCOL_PRI_BT709;
            c->color_trc = AVCOL_TRC_BT709;
            c->bit_rate = std::int64_t(width) * width * 2;
            c->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
            if (codec->id == AV_CODEC_ID_AV1) av_opt_set(c->priv_data, "preset", "10", 0);
            if (avcodec_open2(c, codec, nullptr) >= 0) break;
            encoder.reset();
        }
        require(bool(encoder), "No compatible HEVC or AV1 encoder");
        checked(avcodec_parameters_from_context(video->codecpar, encoder.get()), "Configure video");
        auto* par = video->codecpar;
        auto* side = av_packet_side_data_new(&par->coded_side_data, &par->nb_coded_side_data,
                AV_PKT_DATA_SPHERICAL, sizeof(AVSphericalMapping), 0);
        require(side, "Cannot set projection metadata");
        *reinterpret_cast<AVSphericalMapping*>(side->data) = {};
        reinterpret_cast<AVSphericalMapping*>(side->data)->projection = AV_SPHERICAL_EQUIRECTANGULAR;
        video->time_base = encoder->time_base;
        video->avg_frame_rate = encoder->framerate;
        checked(avcodec_parameters_copy(audio->codecpar, sound->codecpar), "Copy stereo track");
        audio->time_base = sound->time_base;
        image->width = width;
        image->height = width/2;
        image->format = encoder->pix_fmt;
        checked(av_frame_get_buffer(image.get(), 32), "Allocate panorama");
        checked(avio_open(&mux->pb, utf8(path).c_str(), AVIO_FLAG_WRITE), "Open output");
        checked(avformat_write_header(mux, nullptr), "Write MP4 header");
    }

    void encode(AVFrame* frame) {
        checked(avcodec_send_frame(encoder.get(), frame), "Encode panorama");
        for (;;) {
            const int result = avcodec_receive_packet(encoder.get(), packet.get());
            if (result == AVERROR(EAGAIN) || result == AVERROR_EOF) return;
            checked(result, "Receive panorama");
            av_packet_rescale_ts(packet.get(), encoder->time_base, video->time_base);
            packet->stream_index = video->index;
            checked(av_interleaved_write_frame(mux, packet.get()), "Write panorama");
        }
    }
};

void stitch(const Recording& rec, const std::array<Source, 2>& src, AVFrame& dst, Ray gravity,
            const std::vector<Ray>& longitude, SeamMatcher& matcher) {
    checked(av_frame_make_writable(&dst), "Prepare panorama");
    const Horizon level(gravity);
    const AVFrame* frames[] = {src[0].frames.front().get(), src[1].frames.front().get()};
    const Seam& seam = align_seam(matcher,rec,*frames[0],*frames[1]);
    const bool full = frames[0]->color_range == AVCOL_RANGE_JPEG || frames[0]->format == AV_PIX_FMT_YUVJ420P;
    #pragma omp parallel for schedule(static)
    for (int y = 0; y < dst.height; ++y) {
        const double lat = std::numbers::pi*((y+0.5)/dst.height-0.5);
        const double c = std::cos(lat), s = std::sin(lat);
        for (int x = 0; x < dst.width; ++x) {
            const Ray ray = level.rotate({longitude[x].x*c, s, longitude[x].z*c});
            const Footprint map = rec.max ? max_eac(ray,seam) :
                rec.osmo ? dual_lens(ray, rec.osmo_lenses,seam) : dual_lens(ray, rec.lenses,seam);
            for (int plane = 0; plane < (((x|y)&1) ? 1 : 3); ++plane) {
                double pixel = sample(*frames[map.first.track], plane, map.first);
                if (map.blend > 0)
                    pixel += map.blend*(sample(*frames[map.second.track], plane, map.second)-pixel);
                const double correction = plane == 0 ? map.luma : plane == 1 ? map.u : map.v;
                pixel = std::clamp(pixel+correction,0.0,255.0);
                if (full) pixel = plane ? 128+(pixel-128)*224/255 : 16+pixel*219/255;
                const int shift = plane ? 1 : 0;
                dst.data[plane][(y>>shift)*dst.linesize[plane]+(x>>shift)] = std::uint8_t(pixel+0.5);
            }
        }
    }
}
void convert(AVFormatContext& ctx, Recording& rec, const fs::path& dest,
             int width, bool level, bool software, double limit) {
    const double duration = limit > 0 ? std::min(limit, rec.duration) : rec.duration;
    require(width == 1024 || width == 2048 || width == 3840 || width == 5376 || width == 7680, "Invalid size");
    require(dest.extension() == ".mp4" && !fs::exists(dest), "Choose a new MP4 filename");
    const auto staging = fs::path(dest).concat(".importing");
    require(fs::create_directory(staging), "An incomplete export exists. Choose another name");
    const auto partial = staging / "video.partial";

    struct Cleanup {
        fs::path path;
        ~Cleanup() {
            std::error_code ec;
            fs::remove(path, ec);
            fs::remove(path.parent_path() / "cancel", ec);
            fs::remove(path.parent_path(), ec);
        }
    } cleanup{partial};
    require(double(fs::space(staging).available) > width*width*duration*0.32 + 100000000,
            "Insufficient space for export");
    std::array<Source, 2> sources;
    for (int i = 0; i < 2; ++i) sources[i].open(ctx.streams[rec.video[i]]);
    Export out;
    const auto* audio = ctx.streams[rec.audio];
    out.open(partial, width, audio, software, rec.osmo);
    std::vector<Ray> longitude(width);
    for (int i = 0; i < width; ++i) {
        const double angle = 2*std::numbers::pi*((i+0.5)/width-0.5);
        longitude[i] = {std::sin(angle), 0, std::cos(angle)};
    }
    Packet packet(av_packet_alloc());
    const int target = int(std::round(duration*rec.fps));
    SeamMatcher matcher;
        int count = 0;
    double sound_end = 0;
    int last = -1;
    while (count < target || sound_end < duration-0.025) {
        const int result = av_read_frame(&ctx, packet.get());
        if (result == AVERROR_EOF) {
            if (count < target) for (auto& source : sources) source.send(nullptr, rec.osmo);
        } else {
            checked(result, "Read camera recording");
            const int index = packet->stream_index;

            if (index == rec.audio && packet->pts*av_q2d(audio->time_base) < duration) {
                sound_end = (packet->pts+packet->duration)*av_q2d(audio->time_base);
                av_packet_rescale_ts(packet.get(), audio->time_base, out.audio->time_base);
                packet->stream_index = out.audio->index;
                checked(av_interleaved_write_frame(out.mux, packet.get()), "Write audio");
            }
            for (int i = 0; i < 2; ++i) {
                if (count < target && index == rec.video[i]) sources[i].send(packet.get(), rec.osmo);
            }
            av_packet_unref(packet.get());
        }
        while (!sources[0].frames.empty() && !sources[1].frames.empty() && count < target) {
            for (int i = 0; i < 2; ++i) {
                const auto& frame = *sources[i].frames.front();
                const double pts = frame.best_effort_timestamp * av_q2d(ctx.streams[rec.video[i]]->time_base);
                require(std::abs(pts - count/rec.fps) < 0.54/rec.fps, "Lens timestamp mismatch");
                require(frame.width == (rec.max ? 4096 : rec.osmo ? 1920 : 3840) && frame.height == (rec.max ? 1344 : rec.osmo ? 1920 : 3840),
                        "Unexpected frame size change");
            }
            Ray down{0, 1, 0};
            if (level) {
                require(!rec.gravity.empty() && rec.gravity.size()+32 > std::size_t(count), "Missing horizon samples");
                down = rec.gravity[std::min(std::size_t(count), rec.gravity.size()-1)];
            }
            if (!rec.max && !rec.osmo && count == 0) refine_lenses(rec, *sources[0].frames.front(), *sources[1].frames.front());
            stitch(rec, sources, *out.image, down, longitude, matcher);
            out.image->pts = count++;
            out.encode(out.image.get());
            for (auto& source : sources) source.frames.pop_front();
            const int percent = 99*count/target;
            if (percent != last) {
                std::cout << "PROGRESS " << percent << std::endl;
                last = percent;
            }
            if (fs::exists(staging / "cancel")) throw std::runtime_error("Import cancelled");
        }
        if (result == AVERROR_EOF) break;
    }
    require(count >= target-1 && count > 0 && std::abs(sound_end-count/rec.fps) < 0.1, "Audio or video is incomplete");
    out.encode(nullptr);
    checked(av_write_trailer(out.mux), "Finish MP4");
    checked(avio_closep(&out.mux->pb), "Close MP4");
    // Publish on the same volume and never replace another file.
#ifdef _WIN32
    require(MoveFileW(partial.c_str(), dest.c_str()) != 0, "Cannot publish MP4. Check name and folder permissions");
#else
    require(renameat2(AT_FDCWD, partial.c_str(), AT_FDCWD, dest.c_str(), RENAME_NOREPLACE) == 0 ||
            link(partial.c_str(), dest.c_str()) == 0,
            "Cannot publish MP4. Check name and folder permissions");
#endif
    std::cout << "DONE " << count << std::endl;
}
}  // namespace

#ifdef _WIN32
int wmain(int argc, wchar_t** argv) {
#else
int main(int argc, char** argv) {
#endif
    av_log_set_level(AV_LOG_ERROR);
    omp_set_num_threads(std::clamp(int(std::thread::hardware_concurrency()) - 4, 2, 16));
    try {
        require(argc == 2 || argc == 6 || argc == 7, "Usage: camera_import SOURCE [OUTPUT.mp4 WIDTH level|fixed auto|software [SECONDS]]");
        Recording rec;
        auto input = probe(argv[1], rec);
        std::cout << "READY " << (rec.max ? "GoPro MAX" : rec.osmo ? "DJI Osmo360" : "Insta360 X4") << " " << rec.duration << std::endl;
        if (argc > 2) {
            require((fs::path(argv[4]) == "level" || fs::path(argv[4]) == "fixed") &&
                    (fs::path(argv[5]) == "auto" || fs::path(argv[5]) == "software"), "Invalid import options");
            const int width = std::stoi(fs::path(argv[3]).string());
            const double limit = argc > 6 ? std::stod(fs::path(argv[6]).string()) : 0;
            require(std::isfinite(limit) && limit >= 0, "Invalid duration");
            convert(*input, rec, argv[2], width, fs::path(argv[4]) == "level", fs::path(argv[5]) == "software", limit);
        }
        return 0;
    } catch (const std::exception& e) {
        std::cout << "FAILED " << e.what() << std::endl;
        return 1;
    }
}
