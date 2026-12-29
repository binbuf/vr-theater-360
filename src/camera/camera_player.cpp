#include "camera_decode.h"
#include <godot_cpp/classes/audio_server.hpp>
#include <godot_cpp/classes/audio_stream_generator.hpp>
#include <godot_cpp/classes/audio_stream_generator_playback.hpp>
#include <godot_cpp/classes/audio_stream_player.hpp>
#include <godot_cpp/classes/image_texture.hpp>
#include <godot_cpp/classes/rd_texture_format.hpp>
#include <godot_cpp/classes/rd_texture_view.hpp>
#include <godot_cpp/classes/rendering_device.hpp>
#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/classes/shader_material.hpp>
#include <godot_cpp/classes/texture2drd.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/callable_method_pointer.hpp>
#include <chrono>

using namespace godot;
using namespace vrplayer::camera;

namespace {
using RD = RenderingDevice;
using Clock = std::chrono::steady_clock;
Vector3 vec(Ray ray) { return {float(ray.x),float(ray.y),float(ray.z)}; }

class TextureTransport : public RefCounted {
    GDCLASS(TextureTransport, RefCounted)
    struct Bank {
        std::array<Ref<Texture2DRD>,4> gpu;
        std::array<Ref<ImageTexture>,4> gl;
        std::array<Ref<Image>,4> images;
    };
    Bank banks[2];
    std::array<StringName,4> names{"front_y","front_uv","rear_y","rear_uv"};

    bool update() {
        const auto& cfg = state.config;
        auto& bank = banks[back];
        auto* device = RenderingServer::get_singleton()->get_rendering_device();
        for (int i = 0; i < 4; ++i) {
            const bool uv = (i & 1) != 0;
            const int w = cfg.width >> int(uv), h = cfg.height >> int(uv);
            const auto& bytes = state.slots[index % Playback::capacity].planes[i];
            if (!device) {
                auto& img = bank.images[i];
                auto& tex = bank.gl[i];
                if (!img.is_valid()) img.instantiate();
                img->set_data(w,h,false,uv ? Image::FORMAT_RG8 : Image::FORMAT_R8,bytes);
                if (tex.is_valid()) tex->update(img);
                else tex = ImageTexture::create_from_image(img);
                if (!tex.is_valid()) return false;
                continue;
            }
            auto& tex = bank.gpu[i];
            if (!tex.is_valid()) {
                Ref<RDTextureFormat> desc;
                Ref<RDTextureView> view;
                desc.instantiate();
                view.instantiate();
                desc->set_width(w);
                desc->set_height(h);
                const auto fmt = cfg.high ? (uv ? RD::DATA_FORMAT_R16G16_UNORM : RD::DATA_FORMAT_R16_UNORM)
                                          : (uv ? RD::DATA_FORMAT_R8G8_UNORM : RD::DATA_FORMAT_R8_UNORM);
                const auto usage = RD::TEXTURE_USAGE_SAMPLING_BIT | RD::TEXTURE_USAGE_CAN_UPDATE_BIT;
                if (!device->texture_is_format_supported_for_usage(fmt,usage)) return false;
                desc->set_format(fmt);
                desc->set_usage_bits(usage);
                const RID rid = device->texture_create(desc,view);
                if (!rid.is_valid()) return false;
                tex.instantiate();
                tex->set_texture_rd_rid(rid);
            }
            if (device->texture_update(tex->get_texture_rd_rid(),0,bytes) != OK) return false;
        }
        return true;
    }

protected:
    static void _bind_methods() {}

public:
    Playback state;
    bool rd = RenderingServer::get_singleton()->get_rendering_device() != nullptr;
    int back = 0;
    unsigned index = 0;
    std::atomic_int status{0};
    static void upload(Ref<RefCounted> owner) {
        auto* self = static_cast<TextureTransport*>(owner.ptr());
        self->status = self->update() ? 2 : -1;
    }
    static void release(Ref<RefCounted> owner) {
        auto* self = static_cast<TextureTransport*>(owner.ptr());
        auto* device = RenderingServer::get_singleton()->get_rendering_device();
        for (auto& bank : self->banks) for (auto& tex : bank.gpu) {
            if (!tex.is_valid()) continue;
            const auto rid = tex->get_texture_rd_rid();
            tex->set_texture_rd_rid(RID());
            if (rid.is_valid()) device->free_rid(rid);
        }
    }
    void submit(unsigned slot) {
        index = slot;
        status = 1;
        if (rd) RenderingServer::get_singleton()->call_on_render_thread(upload_call);
        else upload(Ref<RefCounted>(this));
    }
    void present(ShaderMaterial& material) {
        auto& bank = banks[back];
        for (int i = 0; i < 4; ++i) {
            if (rd) material.set_shader_parameter(names[i],bank.gpu[i]);
            else material.set_shader_parameter(names[i],bank.gl[i]);
        }
        back ^= 1;
    }
    Callable upload_call;
    void close() {
        state.cancel();
        upload_call = Callable();
        if (rd) RenderingServer::get_singleton()->call_on_render_thread(
            callable_mp_static(&TextureTransport::release).bind(Ref<RefCounted>(this)));
    }
};

class CameraMovie : public AudioStreamPlayer {
    GDCLASS(CameraMovie, AudioStreamPlayer)
    Ref<TextureTransport> transport;
    Ref<ShaderMaterial> material;
    Ref<AudioStreamGeneratorPlayback> audio;
    PackedVector2Array block;
    int capacity = 0;
    std::int64_t submitted = 0;
    double position = 0, origin = 0, latency = 0, presented = -1;
    bool running = false, ended = false, calibrated = false, leveling = false;
    bool hardware = false;
    unsigned shown = 0, skipped = 0;
    Clock::time_point drained;
    String message;
    StringName horizon{"horizon"}, full{"full_range"}, offsets{"seam_offsets"}, left{"left_chroma"};
    const std::array<StringName,2> matrix{"orientation0","orientation1"}, center{"center0","center1"},
        distortion{"distortion0","distortion1"}, tangent{"tangent0","tangent1"};

    void calibration() {
        const auto& cfg = transport->state.config;
        for (int i = 0; i < 2; ++i) {
            if (cfg.max) break;
            if (cfg.osmo) {
                const auto& lens = cfg.dji[i];
                auto q = lens.body_to_lens;
                material->set_shader_parameter(matrix[i],Basis(vec(q.rotate({0,-1,0})),
                    vec(q.rotate({1,0,0})),vec(q.rotate({0,0,1}))));
                material->set_shader_parameter(center[i],Vector4(float(lens.cx),float(lens.cy),
                    float(lens.fx),float(lens.fy))/3840.0f);
                material->set_shader_parameter(distortion[i],Vector4(float(lens.k[0]),float(lens.k[1]),
                    float(lens.k[2]),float(lens.k[3])));
            } else {
                auto lens = cfg.x4[i];
                auto& p = lens.p;
                auto rotate = [&](Ray ray) {
                    const double a = lens.cy*ray.y + lens.sy*ray.z;
                    const double b = -lens.sy*ray.y + lens.cy*ray.z;
                    const double c = (-lens.cp*ray.x - lens.sp*b) * (i ? -1 : 1);
                    const double z = (-lens.sp*ray.x + lens.cp*b) * (i ? -1 : 1);
                    return vec({lens.cr*a-lens.sr*c,lens.sr*a+lens.cr*c,z});
                };
                material->set_shader_parameter(matrix[i],Basis(rotate({1,0,0}),rotate({0,1,0}),rotate({0,0,1})));
                material->set_shader_parameter(center[i],Vector4(float(2816+p[3]-4000-8000*i),
                    float(2816+p[4]-3000),float(p[1]),float(p[2]))/5632.0f);
                material->set_shader_parameter(distortion[i],Vector4(float(p[11]),float(p[12]),float(p[13]),float(p[0])));
                material->set_shader_parameter(tangent[i],Vector2(float(p[14]),float(p[15])));
            }
        }
    }

    void present(const FramePair& pair) {
        const auto& cfg = transport->state.config;
        if (!calibrated) {
            material->set_shader_parameter("camera_model",cfg.max ? 1 : cfg.osmo ? 2 : 0);
            material->set_shader_parameter("p010",cfg.high);
            material->set_shader_parameter("chroma_alpha",transport->rd && !cfg.high);
            calibration();
            calibrated = true;
        }
        Horizon level(pair.down);
        material->set_shader_parameter(horizon,Basis(vec(level.right),vec(level.down),vec(level.forward)));
        material->set_shader_parameter(full,pair.full);
        material->set_shader_parameter(offsets,pair.seam);
        material->set_shader_parameter(left,pair.left_chroma);
        leveling = pair.leveled;
        hardware = pair.hardware;
        transport->present(*material.ptr());
        ++shown;
        presented = pair.pts;
    }

    void pump_audio() {
        auto& state = transport->state;
        const int rate = state.config.rate;
        if (audio.is_null()) {
            Ref<AudioStreamGenerator> gen;
            gen.instantiate();
            gen->set_mix_rate_mode(AudioStreamGenerator::MIX_RATE_CUSTOM);
            gen->set_mix_rate(float(rate));
            gen->set_buffer_length(0.25f);
            set_stream(gen);
            play();
            audio = get_stream_playback();
            if (audio.is_null()) { message = "Camera audio output unavailable"; return; }
            capacity = audio->get_frames_available();
            latency = std::clamp(AudioServer::get_singleton()->get_output_latency(),0.0,0.10);
        }
        while (audio->can_push_buffer(1024)) {
            {
                std::lock_guard guard(state.lock);
                const unsigned count = std::min(1024u,state.written-state.read);
                if (count == 0 || (count < 1024 && state.finished != state.requested)) break;
                auto* dst = block.ptrw();
                for (unsigned i = 0; i < count; ++i) dst[i] = state.pcm[state.read++ % state.pcm.size()];
                std::fill(dst+count,dst+1024,Vector2{});
            }
            if (!audio->push_buffer(block)) { message = "Camera audio buffer failed"; return; }
            submitted += 1024;
        }
        const int remaining = capacity - audio->get_frames_available();
        // Generator consumption moves in mixer-sized blocks. Interpolate
        // between callbacks, bounded by the last submitted sample.
        const auto* server = AudioServer::get_singleton();
        const double elapsed = std::min(server->get_time_since_last_mix(),double(remaining)/rate);
        const double audible = double(submitted - remaining)/rate - latency + elapsed;
        position = std::max(position,std::min(state.config.duration,origin+audible));
        if (state.finished == state.requested && remaining == 0) {
            const auto now = Clock::now();
            if (drained == Clock::time_point{}) drained = now;
            const double drain_time = std::chrono::duration<double>(now-drained).count();
            position = std::min(state.config.duration,origin+std::max(0.0,audible+drain_time));
            if (drain_time >= latency + 0.02) position = state.config.duration;
        }
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("open_camera","path","material"), &CameraMovie::open_camera);
        ClassDB::bind_method(D_METHOD("advance_camera"), &CameraMovie::advance_camera);
        ClassDB::bind_method(D_METHOD("set_running","running"), &CameraMovie::set_running);
        ClassDB::bind_method(D_METHOD("reposition","time"), &CameraMovie::reposition);
        ClassDB::bind_method(D_METHOD("close_camera"), &CameraMovie::close_camera);
        ClassDB::bind_method(D_METHOD("camera_error"), &CameraMovie::camera_error);
        ClassDB::bind_method(D_METHOD("camera_length"), &CameraMovie::camera_length);
        ClassDB::bind_method(D_METHOD("camera_position"), &CameraMovie::camera_position);
        ClassDB::bind_method(D_METHOD("camera_stats"), &CameraMovie::camera_stats);
    }
public:
    void open_camera(const String& file, const Ref<ShaderMaterial>& shader) {
        if (transport.is_valid() || shader.is_null()) return;
        material = shader;
        block.resize(1024);
        transport.instantiate();
        auto* t = transport.ptr();
        t->upload_call = callable_mp_static(&TextureTransport::upload).bind(Ref<RefCounted>(t));
        const auto utf = file.utf8();
        const fs::path path(std::u8string(reinterpret_cast<const char8_t*>(utf.get_data()),utf.length()));
        t->state.worker = std::thread([t,path] {
            try { CameraDecoder(t->state,path,t->rd).run(); }
            catch (const std::exception& e) {
                t->state.error = e.what();
                t->state.failed = true;
            }
        });
    }
    void close_camera() {
        if (!transport.is_valid()) return;
        if (is_inside_tree()) stop();
        audio.unref();
        transport->close();
        transport.unref();
        material.unref();
    }
    ~CameraMovie() override { close_camera(); }

    void set_running(bool active) {
        running = active;
        if (audio.is_valid()) set_stream_paused(!active);
    }
    void reposition(double time) {
        if (!transport.is_valid() || !calibrated || !std::isfinite(time)) return;
        stop();
        audio.unref();
        origin = position = std::clamp(time,0.0,camera_length()-1/transport->state.config.fps);
        submitted = 0;
        drained = {};
        presented = -1;
        ended = false;
        transport->state.seek(origin);
    }
    double camera_position() const { return position; }
    double camera_length() const { return calibrated && transport.is_valid() ? transport->state.config.duration : 0; }
    String camera_error() const { return message; }
    Dictionary camera_stats() const {
        Dictionary stats;
        stats["shown"] = shown;
        stats["skipped"] = skipped;
        stats["presented"] = presented;
        stats["hardware"] = hardware;
        stats["leveling"] = leveling;
        stats["audio_skips"] = audio.is_valid() ? audio->get_skips() : 0;
        stats["p010"] = calibrated && transport.is_valid() && transport->state.config.high;
        return stats;
    }

    // -1 error, 0 waiting, 1 first/seek frame presented, 2 active, 3 ended.
    int advance_camera() {
        if (transport.is_null()) return -1;
        auto& t = *transport.ptr();
        auto& s = t.state;
        if (s.failed) message = String::utf8(s.error.c_str());
        if (t.status < 0) message = "Camera texture upload unsupported by this renderer";
        if (!message.is_empty()) return -1;
        if (ended) return 0;
        if (running && presented >= 0) pump_audio();
        if (!t.status && (running || presented < 0)) {
            unsigned first = s.head;
            const unsigned limit = s.tail;
            const auto epoch = s.requested.load();
            while (first != limit && s.slots[first % Playback::capacity].epoch != epoch) ++first;
            if (first != limit && presented >= 0) {
                while (first+1 != limit && s.slots[(first+1)%Playback::capacity].pts <= position) {
                    ++first;
                    ++skipped;
                }
            }
            if (first != s.head) s.release(first);
            if (first != limit && (presented < 0 || s.slots[first%Playback::capacity].pts <= position))
                t.submit(first);
        }
        if (t.status == 2) {
            const auto& pair = s.slots[t.index % Playback::capacity];
            const bool current = pair.epoch == s.requested;
            const bool initial = presented < 0;
            if (current) present(pair);
            t.status = 0;
            s.release(t.index+1);
            if (current && initial) return 1;
        }
        if (running && s.finished == s.requested && s.head == s.tail && presented >= 0 &&
                position >= s.config.duration) {
            ended = true;
            set_running(false);
            return 3;
        }
        return presented >= 0 ? 2 : 0;
    }
};
}  // namespace

void register_camera_player() {
    GDREGISTER_INTERNAL_CLASS(TextureTransport);
    GDREGISTER_CLASS(CameraMovie);
}
