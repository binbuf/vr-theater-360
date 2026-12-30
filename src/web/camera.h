#pragma once
#include "../camera/recording.h"
#include <emscripten/val.h>

// Read only the unfragmented, one-sample-per-chunk camera layouts we
// qualify. Offsets into the browser File must survive wasm32 unchanged.
namespace vrplayer::camera {
using emscripten::val;

inline unsigned be(Bytes bytes, size_t offset, unsigned width = 4) {
    require(offset <= bytes.size() && width <= bytes.size()-offset, "Truncated camera box");
    unsigned value = 0;
    for (auto b : bytes.subspan(offset,width)) value = value*256+b;
    return value;
}

inline Bytes box(Bytes& rest, std::string_view type) {
    while (!rest.empty()) {
        const unsigned size = be(rest,0);
        require(size >= 8 && size <= rest.size(), "Invalid camera box size");
        const auto item = rest.first(size);
        rest = rest.subspan(size);
        if (std::string_view(reinterpret_cast<const char*>(item.data()+4),4) == type)
            return item.subspan(8);
    }
    return {};
}

inline Bytes child(Bytes parent, std::string_view type) {
    return box(parent,type);
}

template<typename T>
inline val copy_array(const T* data, size_t size) {
    // The caller retains the index after the temporary WASM storage is freed.
    return val(emscripten::typed_memory_view(size,data)).call<val>("slice");
}

inline val camera_index(val input, bool max, double length) {
    val result = val::object();
    try {
        const auto bytes = emscripten::convertJSArrayToNumberVector<uint8_t>(input);
        Bytes movie(bytes);
        if (max) {
            auto firmware = child(child(movie,"udta"),"FIRM");
            require(firmware.size() >= 4 && be(firmware,0) == 0x4831392e, "Requires GoPro MAX H19 with GPMF");
        }
        unsigned lenses = 0, frames = 0;
        bool sound = false, motion = false;
        while (!movie.empty()) {
            auto track = box(movie,"trak");
            if (track.empty()) break;
            auto media = child(track,"mdia");
            auto table = child(child(media,"minf"),"stbl");
            auto desc = child(table,"stsd");
            const unsigned kind = be(desc,12);
            const bool video = kind == 0x68766331; // hvc1
            const bool audio = kind == 0x6d703461; // mp4a
            if (!video && !audio && (!max || kind != 0x67706d64)) continue; // gpmd
            auto sizes = child(table,"stsz");
            const unsigned count = be(sizes,8);
            require(count && count <= 2100000 && !be(sizes,4) && sizes.size() == 12+4*count,
                    "Unsupported sample count or size table");
            auto chunks = child(table,"stsc");
            require(be(chunks,4)==1 && be(chunks,8)==1 && be(chunks,12)==1 && be(chunks,16)==1,
                    "Unsupported camera interleave");
            auto offsets = child(table,"co64");
            const unsigned stride = offsets.empty() ? 4 : 8;
            if (stride == 4) offsets = child(table,"stco");
            require(be(offsets,4)==count && offsets.size()==8+stride*count, "Incomplete sample offsets");
            auto times = child(table,"stts");
            auto mdhd = child(media,"mdhd");
            const unsigned scale = be(mdhd,12);
            require(!be(mdhd,0,1) && scale && be(desc,4)==1, "Unsupported camera timing");
            val item = val::object();
            const char* name;
            if (video) {
                const unsigned width = max ? 4096 : 3840, height = max ? 1344 : 3840;
                require(lenses < 2 && be(desc,40,2)==width && be(desc,42,2)==height,
                        "Requires MAX 5.6K30 or X4 8K30 with both tracks in one file");
                auto composition = child(table,"ctts");
                auto edits = child(child(track,"edts"),"elst");
                require(be(times,4)==1 && be(times,8)==count && be(times,12)*30000ULL==scale*1001ULL &&
                        (composition.empty() || (be(composition,4)==1 && be(composition,12)==0)) &&
                        (edits.empty() || (be(edits,4)==1 && be(edits,12)==0)) &&
                        (!lenses || std::abs(int(count)-int(frames))<=1), "Unmatched camera timestamps");
                frames = lenses ? std::min(frames,count) : count;
                name = lenses++ ? "rear" : "front";
                require(desc.size()>=94, "Missing HEVC configuration");
                auto config = child(desc.subspan(94),"hvcC");
                require(config.size()>=23 && config.size()<=65536 && config[0]==1 &&
                        (config[1]&31)==1 && (config[21]&3)==3, "Requires 8-bit HEVC Main");
                item.set("description",copy_array(config.data(),config.size()));
                item.set("width",width);
                item.set("height",height);
                auto sync = child(table,"stss");
                const unsigned keys = be(sync,4);
                require(keys && keys<=count && be(sync,8)==1, "Missing camera keyframes");
                std::vector<uint8_t> key(count);
                unsigned last = 0;
                for (unsigned i=0; i<keys; ++i) {
                    const unsigned n = be(sync,8+i*4);
                    require(n>last && n<=count && n-last<=120, "Invalid camera keyframes");
                    key[n-1] = 1;
                    last = n;
                }
                require(count-last<120,"Missing camera keyframes");
                item.set("key",copy_array(key.data(),key.size()));
            } else if (audio) {
                require(!sound && scale==48000 && be(desc,32,2)==2 && be(times,4)==1 &&
                        be(times,8)==count && be(times,12)==1024 && desc.size()>=44,
                        "Requires 48 kHz stereo AAC");
                auto esds = child(desc.subspan(44),"esds");
                // Original cameras use a padded MPEG-4 DecoderSpecificInfo descriptor.
                constexpr std::array<uint8_t,7> asc{5,128,128,5,0x11,0x90,0};
                require(std::search(esds.begin(),esds.end(),asc.begin(),asc.end())!=esds.end(),
                        "Unsupported camera audio configuration");
                name = "audio";
                sound = true;
            } else {
                require(!motion && count<=43200 && scale==1000 && be(times,12)==1001,
                        "Invalid GPMF timing");
                name = "motion";
                motion = true;
            }
            std::vector<double> spans(2*count);
            for (unsigned i=0; i<count; ++i) {
                const size_t pos = 8+i*stride;
                const double offset = (stride==8 ? be(offsets,pos)*4294967296.0 : 0)+be(offsets,pos+stride-4);
                const unsigned size = be(sizes,12+4*i);
                require(size && size <= (video ? 16777216u : 1048576u) && offset+size<=length,
                        "Invalid camera sample boundaries");
                spans[2*i] = offset;
                spans[2*i+1] = offset+size;
            }
            item.set("spans",copy_array(spans.data(),spans.size()));
            result.set(name,item);
        }
        require(lenses==2 && sound && (!max || motion), "Both HEVC tracks and camera metadata are required");
        result.set("frames",frames);
    } catch (const std::exception& e) { result.set("error",std::string(e.what())); }
    return result;
}

inline val lens_uniforms(const std::array<Lens,2>& lenses) {
    val result = val::object();
    for (int i=0; i<2; ++i) {
        const auto& l = lenses[i];
        const auto& p = l.p;
        const auto x=l.rotate({1,0,0},i), y=l.rotate({0,1,0},i), z=l.rotate({0,0,1},i);
        const double data[]{x.x,x.y,x.z,y.x,y.y,y.z,z.x,z.y,z.z,
            (2816+p[3]-4000-8000*i)/5632,(2816+p[4]-3000)/5632,p[1]/5632,p[2]/5632,
            p[11],p[12],p[13],p[0],p[14],p[15]};
        result.set(i ? "lens1" : "lens0",copy_array(data,std::size(data)));
    }
    return result;
}

// A static map of paired sample positions and a small per-frame YUV strip.
// The full-resolution decoder surfaces stay on the GPU.
class WebSeam {
    static constexpr int width = SeamMatcher::profile_size;
    static constexpr int profiles = width*SeamMatcher::patch_rows;
    static constexpr int scene_size = SeamMatcher::scene_size;
    static constexpr int rows = SeamMatcher::patch_rows + (scene_size+width-1)/width;
    // Two adjacent RGBA8 pixels per pair. The final rows hold the interior grids.
    static constexpr int size = 2*width*rows;
    SeamMatcher matcher;
    bool max_layout = false;
    std::array<uint8_t,4*size> pixels{};
    std::array<float,8*Seam::rows> field{};

    // Interpolate the two aligned locations independently within the three
    // sampled lanes. A second readback after solving would stall WebGL again.
    float chroma(int row, int side, int channel, float x, float lane) const {
        x = std::clamp(x,0.f,float(width-1));
        const int i = std::min(int(x),width-2);
        const auto line = [&](int index) {
            const auto* p = pixels.data()+8*(width*index+i)+4*side+channel;
            return std::lerp(float(p[0]),float(p[8]),x-i);
        };
        return std::lerp(line(row),line(row+(lane<0 ? 1 : 2)*Seam::rows),std::abs(lane));
    }

    static void refine(std::array<Lens,2>& lenses, val cal, val preview) {
        constexpr int side = 960;
        for (int i=0; i<2; ++i) {
            auto& l = lenses[i];
            val(emscripten::typed_memory_view(l.p.size(),l.p.data())).call<void>("set",cal[i ? "rear" : "front"]);
            l.orient();
        }
        auto rgb = emscripten::convertJSArrayToNumberVector<uint8_t>(preview);
        require(rgb.size()==8*side*side,"Invalid calibration preview");
        std::vector<float> gray(2*side*side);
        for (size_t i=0; i<gray.size(); ++i)
            gray[i] = 0.2126f*rgb[4*i]+0.7152f*rgb[4*i+1]+0.0722f*rgb[4*i+2];
        refine_x4(lenses,[&](Pixel p) {
            const double x = std::clamp((p.x+0.5)/4-0.5,0.0,side-1.001);
            const double y = std::clamp((p.y+0.5)/4-0.5,0.0,side-1.001);
            const auto* row = gray.data()+(p.track*side+int(y))*side+int(x);
            return std::lerp(std::lerp(row[0],row[1],x-int(x)),
                             std::lerp(row[side],row[side+1],x-int(x)),y-int(y));
        });
    }
public:
    val configure(val cal, val preview) {
        max_layout = cal.isNull();
        std::array<Lens,2> lenses{};
        if (!max_layout) refine(lenses,cal,preview);
        val result = max_layout ? val::object() : lens_uniforms(lenses);
        std::vector<float> uv(3*size);
        const auto point = [&](int index, int side, double u, double v, int track) {
            auto* out = uv.data()+3*(index*2+side);
            out[0] = float(u);
            out[1] = float(v);
            out[2] = float(track);
        };
        for (int row=0; row<SeamMatcher::patch_rows; ++row) {
            const double angle = SeamMatcher::patch_angle(row);
            const Ray center{std::cos(angle),std::sin(angle),0};
            for (int i=0; i<width; ++i) {
                const int d = i-width/2;
                const int index = row*width+i;
                if (max_layout) {
                    const double x = (row/Seam::tile_rows%2 ? 2720 : 0)+656+std::clamp(d*2.,-31.5,31.5);
                    const double y = SeamMatcher::tile_y(row)+0.5;
                    const int track = (row%Seam::rows)/(2*Seam::tile_rows);
                    point(index,0,x/4096,y/1344,track);
                    point(index,1,(x+64)/4096,y/1344,track);
                } else {
                    const Ray ray = Seam::shift(center,d*Seam::pitch);
                    for (int t=0; t<2; ++t) {
                        const Pixel p = lenses[t].project(ray,t);
                        point(index,t,(p.x+0.5)/3840,(p.y+0.5)/3840,t);
                    }
                }
            }
        }
        for (int i=0; i<scene_size; ++i) {
            const auto [x,y] = SeamMatcher::scene_uv(i);
            for (int t=0; t<2; ++t) point(profiles+i,t,x,y,t);
        }
        result.set("uv",copy_array(uv.data(),uv.size()));
        result.set("width",2*width);
        result.set("rows",rows);
        return result;
    }
    val match(val samples, bool reset) {
        if (reset) matcher.reset();
        require(samples["length"].as<unsigned>() == pixels.size(),"Invalid camera sample strip");
        val(emscripten::typed_memory_view(pixels.size(),pixels.data())).call<void>("set",samples);
        matcher.observe([&](int track, int index) {
            return float(pixels[8*(profiles+index)+4*track]);
        });
        const Seam& seam = matcher.match(max_layout,false,[&](int row,auto& a,auto& b) {
            const auto* p = pixels.data()+8*width*row;
            for (int i=0; i<width; ++i) {
                a[i]=p[8*i];
                b[i]=p[8*i+4];
            }
        }, [&](const Seam& aligned, int row, double d) {
            const float unit = max_layout ? 2.f : float(Seam::pitch);
            const float weight = float(1-Seam::smooth(std::abs(d)/(max_layout ? 128.0 : 0.16)));
            const float x = float(width/2+d/unit);
            const float shift = aligned.offset[row]*weight/unit;
            const float lane = aligned.tangent[row]*weight/unit;
            const auto delta = [&](int channel) {
                return chroma(row,1,channel,x-shift,-lane)-chroma(row,0,channel,x+shift,lane);
            };
            return std::array{delta(1),delta(2)};
        });
        for (int i=0; i<Seam::rows; ++i) {
            field[4*i]=seam.offset[i];
            field[4*i+1]=seam.tangent[i];
            field[4*i+2]=seam.bias[i];
            field[4*i+3]=seam.cut[i];
            const int j = 4*(i+Seam::rows);
            field[j]=seam.u[i];
            field[j+1]=seam.v[i];
            field[j+2]=seam.extra_feather[i];
        }
        return val(emscripten::typed_memory_view(sizeof(field),reinterpret_cast<uint8_t*>(field.data())));
    }
};

inline val camera_calibration(val metadata, val samples, unsigned frames) {
    val result = val::object();
    try {
        Recording rec;
        rec.fps = 30000.0/1001;
        rec.duration = frames/rec.fps;
        if (!metadata.isNull()) {
            auto info = emscripten::convertJSArrayToNumberVector<uint8_t>(metadata);
            auto gyro = emscripten::convertJSArrayToNumberVector<uint8_t>(samples);
            rec.parse_x4(info,gyro);
            result.set("front",copy_array(rec.lenses[0].p.data(),rec.lenses[0].p.size()));
            result.set("rear",copy_array(rec.lenses[1].p.data(),rec.lenses[1].p.size()));
        } else {
            auto packet = emscripten::convertJSArrayToNumberVector<uint8_t>(samples);
            rec.read_gravity(packet);
        }
        require(!rec.gravity.empty(),"Missing gravity samples");
        std::vector<float> axes;
        axes.reserve(9*rec.gravity.size());
        for (auto down : rec.gravity) {
            Horizon h(down);
            for (Ray r : {h.right,h.down,h.forward}) {
                axes.push_back(float(r.x));
                axes.push_back(float(r.y));
                axes.push_back(float(r.z));
            }
        }
        result.set("horizon",copy_array(axes.data(),axes.size()));
    } catch (const std::exception& e) { result.set("error",std::string(e.what())); }
    return result;
}
} // namespace vrplayer::camera
