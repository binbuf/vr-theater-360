#pragma once
#include "camera_io.h"
#include "camera_timing.h"
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/packed_vector4_array.hpp>
#include <atomic>
#include <condition_variable>
#include <cstring>
#include <mutex>
#include <thread>
extern "C" {
#include <libavutil/hwcontext.h>
}

// Shared hardware selection in the pinned FFmpeg binding.
AVCodecContext* open_video(const AVStream*, const AVCodec*, bool);

namespace vrplayer::camera {

struct FramePair {
    std::array<godot::PackedByteArray, 4> planes;
    godot::PackedVector4Array seam;
    bool left_chroma = false;
    Ray down{};
    double pts = 0;
    unsigned epoch = 0;
    bool leveled = false;
    bool full = false;
    bool hardware = false;
};

struct Calibration {
    int width = 0, height = 0, rate = 0;
    bool max = false, osmo = false, high = false;
    double fps = 0, duration = 0;
    std::array<Lens, 2> x4{};
    std::array<OsmoLens, 2> dji{};
};

// One worker publishes whole pairs. The render consumer releases a slot
// only after both lenses and all four planes have been uploaded.
struct Playback {
    static constexpr unsigned capacity = 4;
    Calibration config;
    std::array<FramePair,capacity> slots;
    std::atomic_uint head{0}, tail{0}, requested{1}, finished{0};
    std::atomic_bool stop{false}, failed{false};
    std::string error;
    std::mutex lock;
    std::condition_variable wake;
    double target = 0;
    std::array<godot::Vector2,65536> pcm{};
    unsigned read = 0, written = 0;
    std::thread worker;

    void cancel() {
        { std::lock_guard guard(lock); stop = true; }
        wake.notify_all();
        if (worker.joinable()) worker.join();
    }
    ~Playback() { cancel(); }
    void release(unsigned index) {
        { std::lock_guard guard(lock); head = index; }
        wake.notify_one();
    }
    void seek(double time) {
        std::lock_guard guard(lock);
        target = time;
        read = written = 0;
        ++requested;
        wake.notify_all();
    }
    static int interrupt(void* opaque) {
        return static_cast<Playback*>(opaque)->stop.load() ? 1 : 0;
    }
};

// Decode only as far as the bounded presentation queue permits. A small
// compressed packet reserve lets us supply audio ahead of the video clock.
class CameraDecoder {
    Playback& out;
    const fs::path path;
    const bool rd;
    Recording rec;
    Input input, metadata;
    MotionWindow motion;
    Codec audio;
    Frame samples{av_frame_alloc()};
    Packet packet{av_packet_alloc()}, motion_packet{av_packet_alloc()};
    struct LensQueue {
        Codec codec;
        std::array<Frame,8> frames;
        Frame transfer{av_frame_alloc()};
        unsigned read = 0, written = 0;
        LensQueue() { for (auto& f : frames) f.reset(av_frame_alloc()); }
        AVFrame* front() const { return frames[read % frames.size()].get(); }
        void pop() { av_frame_unref(front()); ++read; }
        void reset() {
            while (read < written) pop();
            avcodec_flush_buffers(codec.get());
        }
    };
    std::array<LensQueue,2> lenses;
    std::array<Packet,96> pending;
    unsigned begin = 0, end = 0, epoch = 0;
    std::size_t compressed = 0;
    double target = 0, last = -1;
    std::int64_t next_audio = 0;
    bool eof = false, validated = false;
    SeamMatcher matcher;

    AVStream* stream(int id) const { return input->streams[id]; }
    bool cancelled() const { return out.stop || epoch != out.requested; }
    AVIOInterruptCB interrupt() { return {Playback::interrupt, &out}; }
    void open_codecs(bool hardware) {
        for (int i = 0; i < 2; ++i) {
            auto* s = stream(rec.video[i]);
            const auto* decoder = avcodec_find_decoder(s->codecpar->codec_id);
            auto& q = lenses[i];
            q.codec.reset(hardware ? open_video(s,decoder,true) : nullptr);
            if (!q.codec) {
                q.codec.reset(avcodec_alloc_context3(decoder));
                require(decoder && q.codec, "HEVC decoder unavailable");
                checked(avcodec_parameters_to_context(q.codec.get(),s->codecpar),"Read HEVC parameters");
                q.codec->pkt_timebase = s->time_base;
                q.codec->thread_count = std::clamp(int(std::thread::hardware_concurrency()/2),2,6);
                checked(avcodec_open2(q.codec.get(),decoder,nullptr),"Open software HEVC decoder");
            }
            require(bool(q.codec), "Cannot open HEVC decoder");
        }
    }

    void read_motion(const AVPacket& pkt) {
        if (pkt.pts == AV_NOPTS_VALUE || pkt.size <= 0) return;
        const double pts = pkt.pts * av_q2d(stream(rec.motion)->time_base);
        if (pts < 0 || pts > rec.duration + 1) return;
        const int first = int(std::round(pts * rec.fps));
        const Bytes data(pkt.data, std::size_t(pkt.size));
        if (rec.max) rec.gravity.clear();
        // The first DJI packet contains the schema and both lens models.
        // Retain one sample as the parser's initialized marker.
        if (rec.osmo && rec.gravity.size() > 1) rec.gravity.resize(1);
        const auto start = rec.gravity.size();
        if (rec.osmo) rec.read_osmo(data);
        else rec.read_gravity(data);
        for (auto i = start; i < rec.gravity.size(); ++i)
            motion.put(first + int(i-start), rec.gravity[i]);
    }

    std::optional<Ray> gravity(int frame) {
        if (!rec.osmo && !rec.max) {
            if (frame >= 0 && std::size_t(frame) < rec.gravity.size()) return rec.gravity[frame];
            if (frame == int(rec.gravity.size())) return rec.gravity.back();
            return {};
        }
        const bool tail = frame >= int(std::round(rec.duration * rec.fps)) - 2;
        if (auto g = motion.get(frame, tail)) return g;
        if (!metadata) {
            Recording other;
            metadata = probe(path,other,false,interrupt());
            require(other.motion == rec.motion, "Camera motion stream changed");
            for (unsigned i = 0; i < metadata->nb_streams; ++i)
                if (int(i) != rec.motion) metadata->streams[i]->discard = AVDISCARD_ALL;
        }
        const auto ts = av_rescale_q(frame,av_inv_q(stream(rec.video[0])->r_frame_rate),
                                    stream(rec.motion)->time_base);
        if (av_seek_frame(metadata.get(),rec.motion,ts,AVSEEK_FLAG_BACKWARD) < 0) return {};
        for (int n = 0; n < 3 && !cancelled(); ++n) {
            av_packet_unref(motion_packet.get());
            if (av_read_frame(metadata.get(),motion_packet.get()) < 0) break;
            if (motion_packet->stream_index == rec.motion) read_motion(*motion_packet);
            if (auto g = motion.get(frame,tail)) return g;
        }
        return {};
    }

    void sound(AVPacket* pkt) {
        checked(avcodec_send_packet(audio.get(),pkt),"Read camera AAC");
        while (true) {
            const int result = avcodec_receive_frame(audio.get(),samples.get());
            if (result == AVERROR(EAGAIN) || result == AVERROR_EOF) return;
            checked(result,"Decode camera AAC");
            const auto& f = *samples;
            require(f.format == AV_SAMPLE_FMT_FLTP && f.ch_layout.nb_channels == 2 &&
                    f.sample_rate == out.config.rate && f.pts != AV_NOPTS_VALUE,
                    "Expected timestamped stereo AAC");
            const auto stamp = av_rescale_q(f.pts,stream(rec.audio)->time_base,{1,f.sample_rate});
            const float* a = reinterpret_cast<float*>(f.data[0]);
            const float* b = reinterpret_cast<float*>(f.data[1]);
            std::lock_guard guard(out.lock);
            if (cancelled()) return;
            if (stamp + f.nb_samples <= next_audio) continue;
            require(stamp - next_audio < f.sample_rate/4, "Missing camera audio");
            const auto count = stamp + f.nb_samples - next_audio;
            require(out.written - out.read + count <= std::int64_t(out.pcm.size()), "Camera audio interleave exceeds buffer");
            for (; next_audio < stamp + f.nb_samples; ++next_audio) {
                const auto i = next_audio - stamp;
                out.pcm[out.written++ % out.pcm.size()] = i < 0 ? godot::Vector2{} : godot::Vector2{a[i],b[i]};
            }
        }
    }

    void demux() {
        av_packet_unref(packet.get());
        const int result = av_read_frame(input.get(),packet.get());
        if (result == AVERROR_EOF) {
            eof = true;
            sound(nullptr);
            return;
        }
        checked(result,"Read recording");
        const int id = packet->stream_index;
        if (id == rec.audio) sound(packet.get());
        else if (id == rec.motion) read_motion(*packet);
        else if (id == rec.video[0] || id == rec.video[1]) {
            compressed += packet->size;
            require(end - begin < pending.size() && compressed <= 64*1024*1024,
                    "Camera tracks exceed packet buffer");
            av_packet_move_ref(pending[end++ % pending.size()].get(),packet.get());
        }
    }

    static void pack(const AVFrame& f, FramePair& pair, int lens, bool high) {
        const bool ten = f.format == AV_PIX_FMT_P010LE || f.format == AV_PIX_FMT_YUV420P10LE;
        const bool planar = f.format != AV_PIX_FMT_NV12 && f.format != AV_PIX_FMT_P010LE;
        require(ten || !planar || f.format == AV_PIX_FMT_YUV420P || f.format == AV_PIX_FMT_YUVJ420P,
                "Unsupported HEVC surface format");
        require(!high || ten, "Expected a Main10 decoder surface");
        for (int uv = 0; uv < 2; ++uv) {
            auto& buffer = pair.planes[lens*2 + uv];
            const int row = f.width * (high ? 2 : 1);
            const int height = f.height >> uv;
            if (buffer.size() != row*height) buffer.resize(row*height);
            auto* dst = buffer.ptrw();
            if (can_copy_plane(planar,ten,uv != 0,high) && f.linesize[uv] == row) {
                std::memcpy(dst,f.data[uv],row*height);
                continue;
            }
            for (int y = 0; y < height; ++y, dst += row) {
                const auto* src = f.data[uv] + y*f.linesize[uv];
                if (ten && planar) {
                    const auto* a = reinterpret_cast<const std::uint16_t*>(src);
                    const auto* b = uv ? reinterpret_cast<const std::uint16_t*>(f.data[2]+y*f.linesize[2]) : a;
                    for (int x = 0; x < f.width; ++x) {
                        const auto code = (uv && (x&1) ? b : a)[x >> uv];
                        if (high) reinterpret_cast<std::uint16_t*>(dst)[x] = p010_code(code);
                        else dst[x] = std::uint8_t(code >> 2);
                    }
                } else if (ten && !high) {
                    for (int x = 0; x < f.width; ++x) dst[x] = src[2*x+1];
                } else if (uv && planar) {
                    const auto* v = f.data[2]+y*f.linesize[2];
                    for (int x = 0; x < f.width/2; ++x) {
                        dst[2*x] = src[x];
                        dst[2*x+1] = v[x];
                    }
                } else std::memcpy(dst,src,row);
            }
        }
    }

    void publish(double time) {
        auto& cfg = out.config;
        const auto down = gravity(int(std::round(time*rec.fps)));
        if (!validated) {
            require(down.has_value(), "No initial camera motion data");
            cfg.dji = rec.osmo_lenses;
            validated = true;
        }
        const auto index = out.tail.load();
        {
            std::unique_lock guard(out.lock);
            out.wake.wait(guard,[&] { return cancelled() || index - out.head < Playback::capacity; });
        }
        if (cancelled()) return;
        auto& pair = out.slots[index % Playback::capacity];
        pair.pts = time;
        pair.epoch = epoch;
        pair.leveled = down.has_value();
        pair.down = down.value_or(Ray{0,1,0});
        pair.hardware = true;
        std::array<AVFrame*,2> planes{};
        for (int i = 0; i < 2; ++i) {
            auto& q = lenses[i];
            auto* f = q.front();
            require(f->width == cfg.width && f->height == cfg.height && !f->decode_error_flags,
                    "Invalid camera frame or resolution change");
            require(f->colorspace == AVCOL_SPC_BT709 || f->colorspace == AVCOL_SPC_UNSPECIFIED,
                    "Expected BT.709 camera color");
            const bool full = f->color_range == AVCOL_RANGE_JPEG || f->format == AV_PIX_FMT_YUVJ420P;
            if (i) require(pair.full == full,"Inconsistent camera color range");
            pair.full = full;
            const bool left = f->chroma_location == AVCHROMA_LOC_LEFT;
            if (i) require(pair.left_chroma == left,"Inconsistent camera chroma siting");
            pair.left_chroma = left;
            if (f->hw_frames_ctx) {
                checked(av_hwframe_transfer_data(q.transfer.get(),f,0),"Read hardware camera frame");
                q.transfer->chroma_location = f->chroma_location;
                f = q.transfer.get();
            } else pair.hardware = false;
            planes[i] = f;
            pack(*f,pair,i,cfg.high);
        }
        if (!cfg.osmo && !cfg.max && index == 0) {
            refine_lenses(rec,*planes[0],*planes[1]);
            cfg.x4 = rec.lenses;
        }
        const auto& seam = align_seam(matcher,rec,*planes[0],*planes[1]);
        if (pair.seam.size() != 2*Seam::rows) pair.seam.resize(2*Seam::rows);
        auto* values = pair.seam.ptrw();
        for (int i=0; i<Seam::rows; ++i) {
            values[i] = godot::Vector4(seam.offset[i],seam.tangent[i],seam.bias[i],seam.cut[i]);
            values[i+Seam::rows] = godot::Vector4(seam.u[i],seam.v[i],seam.extra_feather[i],0);
        }
        last = time;
        ++out.tail;
    }

    void video(int lens, AVPacket* pkt) {
        auto& q = lenses[lens];
        checked(avcodec_send_packet(q.codec.get(),pkt),"Send lens packet");
        while (!cancelled()) {
            require(q.written - q.read < q.frames.size(), "Unpaired camera frames");
            auto* f = q.frames[q.written % q.frames.size()].get();
            const int r = avcodec_receive_frame(q.codec.get(),f);
            if (r == AVERROR(EAGAIN) || r == AVERROR_EOF) return;
            checked(r,"Decode lens");
            require(f->best_effort_timestamp != AV_NOPTS_VALUE,"Missing lens timestamp");
            ++q.written;
            const auto pts = [&](int i) {
                return lenses[i].front()->best_effort_timestamp * av_q2d(stream(rec.video[i])->time_base);
            };
            if (pts(lens) < target - 0.5/rec.fps) { q.pop(); continue; }
            if (lenses[1-lens].read == lenses[1-lens].written) continue;
            require(paired(pts(0),pts(1),rec.fps),"Lens timestamps do not match");
            require(last < 0 || (pts(0) > last && pts(0)-last < 1.51/rec.fps),"Gap in camera timeline");
            publish(pts(0));
            for (auto& source : lenses) source.pop();
        }
    }

    void decode() {
        while (!cancelled()) {
            // Pre-read audio so the output delay cannot stall the video queue
            // even for 100 fps sources with a 40 ms decoded-frame budget.
            const double horizon = std::max(last,target) + 0.16;
            while (!eof && !cancelled() && (begin == end || (next_audio < horizon*out.config.rate &&
                   end-begin < pending.size()-1 && compressed < 48*1024*1024))) demux();
            if (cancelled()) return;
            if (begin == end) break;
            auto* pkt = pending[begin++ % pending.size()].get();
            compressed -= pkt->size;
            video(pkt->stream_index == rec.video[0] ? 0 : 1,pkt);
            av_packet_unref(pkt);
        }
        if (cancelled()) return;
        video(0,nullptr);
        video(1,nullptr);
        if (cancelled()) return;
        for (auto& q : lenses) require(q.written-q.read <= 2,"Incomplete camera track");
        require(last >= 0 && rec.duration-last < 3.1/rec.fps &&
                std::abs(double(next_audio)/out.config.rate-rec.duration) < 0.15,"Incomplete camera recording");
        out.finished = epoch;
    }

    void rewind() {
        matcher.reset();
        for (auto& q : lenses) q.reset();
        avcodec_flush_buffers(audio.get());
        while (begin != end) av_packet_unref(pending[begin++ % pending.size()].get());
        compressed = 0;
        last = -1;
        eof = false;
        next_audio = std::llround(target*out.config.rate);
        const int id = rec.video[0];
        const auto time = std::int64_t(target / av_q2d(stream(id)->time_base));
        checked(av_seek_frame(input.get(),id,time,AVSEEK_FLAG_BACKWARD),"Seek camera tracks");
    }

public:
    CameraDecoder(Playback& state, fs::path file, bool use_rd) : out(state), path(std::move(file)), rd(use_rd) {}
    void run() {
        input = probe(path,rec,false,interrupt());
        if (!rec.max && !rec.osmo) rec.read_x4(path);
        auto& cfg = out.config;
        cfg.width = stream(rec.video[0])->codecpar->width;
        cfg.height = stream(rec.video[0])->codecpar->height;
        cfg.max = rec.max;
        cfg.osmo = rec.osmo;
        cfg.high = rd && rec.osmo;
        cfg.x4 = rec.lenses;
        cfg.duration = std::min(rec.duration,stream(rec.video[0])->duration * av_q2d(stream(rec.video[0])->time_base));
        cfg.fps = rec.fps;
        require(cfg.duration >= 1/cfg.fps,"Empty camera tracks");
        cfg.rate = stream(rec.audio)->codecpar->sample_rate;
        require(cfg.rate == 48000 || cfg.rate == 44100,"Unsupported camera audio rate");
        audio.reset(open_video(stream(rec.audio),avcodec_find_decoder(AV_CODEC_ID_AAC),false));
        require(bool(audio),"Cannot open stereo AAC decoder");
        for (auto& p : pending) p.reset(av_packet_alloc());
        for (unsigned i = 0; i < input->nb_streams; ++i)
            if (int(i) != rec.video[0] && int(i) != rec.video[1] && int(i) != rec.audio && int(i) != rec.motion)
                input->streams[i]->discard = AVDISCARD_ALL;
        open_codecs(true);
        while (!out.stop) {
            {
                std::unique_lock guard(out.lock);
                out.wake.wait(guard,[&] { return out.stop || epoch != out.requested; });
                if (out.stop) return;
                epoch = out.requested;
                target = std::clamp(out.target,0.0,cfg.duration-1/cfg.fps);
            }
            if (epoch > 1) rewind();
            try { decode(); }
            catch (const std::runtime_error&) {
                if (cancelled()) continue;
                if (out.tail || (!lenses[0].codec->hw_device_ctx && !lenses[1].codec->hw_device_ctx)) throw;
                open_codecs(false);
                { std::lock_guard guard(out.lock); out.written = out.read = 0; }
                rewind();
                decode();
            }
        }
    }
};
}  // namespace vrplayer::camera
