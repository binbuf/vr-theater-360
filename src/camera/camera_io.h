#pragma once
#include "recording.h"
extern "C" {
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
}
#include <memory>
#include <string>

namespace vrplayer::camera {
namespace fs = std::filesystem;
inline void checked(int status, const char* operation) {
    if (status >= 0) return;
    char message[AV_ERROR_MAX_STRING_SIZE]{};
    av_strerror(status, message, sizeof(message));
    throw std::runtime_error(std::string(operation) + " - " + message);
}

template<class T, void (*Free)(T**)>
struct Release { void operator()(T* ptr) const { Free(&ptr); } };
using Codec = std::unique_ptr<AVCodecContext, Release<AVCodecContext, avcodec_free_context>>;
using Frame = std::unique_ptr<AVFrame, Release<AVFrame, av_frame_free>>;
using Packet = std::unique_ptr<AVPacket, Release<AVPacket, av_packet_free>>;
using Input = std::unique_ptr<AVFormatContext, Release<AVFormatContext, avformat_close_input>>;

inline std::string utf8(const fs::path& path) {
    const auto u = path.u8string();
    return {reinterpret_cast<const char*>(u.data()), u.size()};
}

inline Input probe(const fs::path& file, Recording& rec, bool offline = true, AVIOInterruptCB cancel = {}) {
    require(fs::is_regular_file(file), "Select a local camera recording");
    auto ext = file.extension().string();
    for (char& c : ext) if (c >= 'A' && c <= 'Z') c = char(c + ('a'-'A'));
    rec.max = ext == ".360";
    rec.osmo = ext == ".osv";
    require(rec.max || rec.osmo || ext == ".insv", "Select a MAX, X4 or Osmo 360 recording");
    std::ifstream raw(file, std::ios::binary);
    char header[12]{};
    raw.read(header, sizeof(header));
    require(std::string_view(header+4, 8) == (rec.max ? "ftypmp41" : rec.osmo ? "ftypisom" : "ftypavc1"), "Unknown camera file signature");
    auto* ctx = avformat_alloc_context();
    require(ctx, "Cannot allocate input");
    ctx->interrupt_callback = cancel;
    ctx->io_open = [](AVFormatContext*, AVIOContext**, const char*, int, AVDictionary**) { return AVERROR(EACCES); };
    const int opened = avio_open2(&ctx->pb, utf8(file).c_str(), AVIO_FLAG_READ, &cancel, nullptr);
    if (opened < 0) avformat_free_context(ctx);
    checked(opened, "Open recording");
    ctx->flags |= AVFMT_FLAG_CUSTOM_IO;
    auto* io = ctx->pb;
    const int status = avformat_open_input(&ctx, nullptr, av_find_input_format("mov"), nullptr);
    if (status < 0) avio_closep(&io);
    checked(status, "Read camera container");
    ctx->flags &= ~AVFMT_FLAG_CUSTOM_IO;
    Input input(ctx);
    checked(avformat_find_stream_info(ctx, nullptr), "Read streams");
    int lenses = 0;
    for (unsigned i = 0; i < ctx->nb_streams; ++i) {
        const auto* s = ctx->streams[i];
        const auto* p = s->codecpar;
        if (p->codec_id == AV_CODEC_ID_AAC && p->ch_layout.nb_channels == 2) rec.audio = int(i);
        if (p->codec_tag == MKTAG('g','p','m','d')) rec.motion = int(i);
        if (rec.osmo && rec.motion < 0 && p->codec_tag == MKTAG('d','j','m','d')) rec.motion = int(i);
        if (p->codec_type != AVMEDIA_TYPE_VIDEO || (s->disposition & AV_DISPOSITION_ATTACHED_PIC)) continue;
        require(lenses < 2 && p->codec_id == AV_CODEC_ID_HEVC &&
                p->width == (rec.max ? 4096 : rec.osmo ? 1920 : 3840) && p->height == (rec.max ? 1344 : rec.osmo ? 1920 : 3840),
                "Unsupported camera or resolution. Use MAX 5.6K30, X4 8K30 or Osmo 360 4K100");
        const double length = s->duration * av_q2d(s->time_base);
        const double rate = av_q2d(s->r_frame_rate);
        require(std::abs(rate - (rec.osmo ? 100 : 30000.0/1001)) < 0.001 && length > 0 && length < 43200 && s->start_time == 0,
                "Unsupported camera frame timing");
        if (lenses) require(std::abs(length-rec.duration) < 0.05, "Camera tracks have different durations");
        rec.fps = rate;
        rec.duration = length;
        rec.video[lenses++] = int(i);
    }
    require(lenses == 2, "Both lenses must be in one recording. Split companion files require a vendor export");
    require(rec.audio >= 0, "No stereo AAC track found");
    if (rec.osmo) {
        const auto* model = av_dict_get(ctx->metadata, "encoder", nullptr, 0);
        require(model && std::string_view(model->value) == "Osmo 360" && rec.motion >= 0,
                "Requires original Osmo 360 with embedded djmd");
    }
    if (rec.max) {
        const auto* fw = av_dict_get(ctx->metadata, "firmware", nullptr, 0);
        require(fw && std::string_view(fw->value).starts_with("H19.") && rec.motion >= 0, "Requires GoPro MAX H19 with GPMF");
    }
    if (!offline) return input;
    if (rec.max || rec.osmo) {
        for (unsigned i = 0; i < ctx->nb_streams; ++i)
            if (int(i) != rec.motion) ctx->streams[i]->discard = AVDISCARD_ALL;
        Packet pkt(av_packet_alloc());
        while (av_read_frame(ctx, pkt.get()) >= 0) {
            if (pkt->stream_index == rec.motion) {
                const Bytes data{pkt->data, std::size_t(pkt->size)};
                if (rec.osmo) {
                    const double time = pkt->pts * av_q2d(ctx->streams[rec.motion]->time_base);
                    require(std::abs(time * rec.fps - rec.gravity.size()) < 0.5, "OSV attitude timing mismatch");
                    rec.read_osmo(data);
                } else rec.read_gravity(data);
            }
            av_packet_unref(pkt.get());

        }
        require(!rec.gravity.empty() && std::abs(double(rec.gravity.size()) - rec.duration*rec.fps)
                <= (rec.osmo ? 0.5 : 32), "Incomplete camera horizon data");
        for (unsigned i = 0; i < ctx->nb_streams; ++i) ctx->streams[i]->discard = AVDISCARD_DEFAULT;
        checked(av_seek_frame(ctx, rec.video[0], 0, AVSEEK_FLAG_BACKWARD), "Rewind recording");
    } else {
        rec.read_x4(file);
    }
    return input;
}

inline double sample(const AVFrame& f, int plane, Pixel p) {
    const int shift = plane ? 1 : 0;
    const double siting = plane && f.chroma_location == AVCHROMA_LOC_LEFT ? 0.5 : 0.0;
    const double x = std::clamp((p.x+siting+0.5)/(1<<shift)-0.5, 0.0, (f.width>>shift)-1.001);
    const double y = std::clamp((p.y+0.5)/(1<<shift)-0.5, 0.0, (f.height>>shift)-1.001);
    const bool p010 = f.format == AV_PIX_FMT_P010LE;
    const bool packed = plane && (p010 || f.format == AV_PIX_FMT_NV12);
    const int channel = packed ? 1 : plane;
    const int step = packed ? 2 : 1;
    const int i = int(x), j = int(y), stride = f.linesize[channel];
    const double a = x-i, b = y-j;
    const auto* line = f.data[channel]+j*stride;
    const auto interpolate = [&](const auto* src) {
        src += step*i + (packed && plane == 2);
        const auto* next = src + stride / int(sizeof(*src));
        return (1-b)*((1-a)*src[0]+a*src[step]) + b*((1-a)*next[0]+a*next[step]);
    };
    if (p010 || f.format == AV_PIX_FMT_YUV420P10LE) {
        const double code = interpolate(reinterpret_cast<const std::uint16_t*>(line));
        return std::min(255.0, code/(p010 ? 256.0 : 4.0));
    }
    return interpolate(line);
}

inline const Seam& align_seam(SeamMatcher& matcher, const Recording& rec,
                              const AVFrame& a, const AVFrame& b) {
    const auto luma = [&](Pixel p) {
        const AVFrame& f = p.track ? b : a;
        const int x = std::clamp(int(p.x+0.5),0,f.width-1);
        const int y = std::clamp(int(p.y+0.5),0,f.height-1);
        const auto* line = f.data[0]+y*f.linesize[0];
        if (f.format == AV_PIX_FMT_P010LE || f.format == AV_PIX_FMT_YUV420P10LE) {
            const auto code = reinterpret_cast<const std::uint16_t*>(line)[x];
            return float(code)/(f.format == AV_PIX_FMT_P010LE ? 256.f : 4.f);
        }
        return float(line[x]);
    };
    matcher.observe([&](int track, int index) {
        const auto [x,y] = SeamMatcher::scene_uv(index);
        const AVFrame& f = track ? b : a;
        return luma({x*f.width-0.5,y*f.height-0.5,track});
    });
    return matcher.match(rec.max,rec.osmo,[&](int row, auto& left, auto& right) {
        const int half = int(left.size()/2);
        if (rec.max) {
            const int tile = (row%Seam::rows)/Seam::tile_rows;
            const double y = SeamMatcher::tile_y(row);
            for (int i=-half; i<=half; ++i) {
                const double x = (tile%2 ? 2720 : 0)+655.5+std::clamp(i*2.0,-31.5,31.5);
                left[i+half] = luma({x,y,tile/2});
                right[i+half] = luma({x+64,y,tile/2});
            }
            return;
        }
        const double angle = rec.osmo ? row*Seam::arc : SeamMatcher::patch_angle(row);
        const Ray center{std::cos(angle),std::sin(angle),0};
        for (int track=0; track<2; ++track) {
            // Quadratic approximation only for the short matching profile.
            // Displayed pixels always use the full analytical projection.
            auto project = [&](double z) {
                const Ray ray = Seam::shift(center,z);
                return rec.osmo ? rec.osmo_lenses[track].project(ray,track)
                                : rec.lenses[track].project(ray,track);
            };
            const auto mid = project(0), lo = project(-half*Seam::pitch), hi = project(half*Seam::pitch);
            auto& values = track ? right : left;
            for (int i=-half; i<=half; ++i) {
                const double t = double(i)/half;
                const double u = t*(t-1)*0.5, v = t*(t+1)*0.5;
                const double x = mid.x+u*(lo.x-mid.x)+v*(hi.x-mid.x);
                const double y = mid.y+u*(lo.y-mid.y)+v*(hi.y-mid.y);
                values[i+half] = luma({x,y,track});
            }
        }
    }, [&](const Seam& field, int row, double d) {
        Pixel left{}, right{};
        if (rec.max) {
            const int tile = row / Seam::tile_rows;
            const double x = (tile % 2 ? 2720 : 0) + 655.5 + d;
            const double y = SeamMatcher::tile_y(row);
            const double weight = 1-Seam::smooth(std::abs(d)/128);
            const double shift = field.offset[row]*weight;
            const double arc = field.tangent[row]*weight;
            left = {x+shift,y+arc,tile/2};
            right = {x+64-shift,y-arc,tile/2};
        } else {
            const double angle = SeamMatcher::patch_angle(row);
            const Ray ray = Seam::shift({std::cos(angle),std::sin(angle),0},d);
            const auto project = [&](int track) {
                const Ray aligned = field.aligned(ray,track,row);
                return rec.osmo ? rec.osmo_lenses[track].project(aligned,track)
                                : rec.lenses[track].project(aligned,track);
            };
            left = project(0);
            right = project(1);
        }
        const auto delta = [&](int plane) {
            return float(sample(right.track ? b : a,plane,right)-sample(left.track ? b : a,plane,left));
        };
        return std::array{delta(1),delta(2)};
    });
}

inline void refine_lenses(Recording& rec, const AVFrame& front, const AVFrame& rear) {
    refine_x4(rec.lenses,[&](Pixel p) { return sample(p.track ? rear : front,0,p); });
}

}  // namespace vrplayer::camera
