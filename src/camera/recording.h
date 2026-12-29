#pragma once
#include "camera_projection.h"

#include <bit>
#include <charconv>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <span>
#include <stdexcept>
#include <string_view>
#include <vector>

namespace vrplayer::camera {
using Bytes = std::span<const std::uint8_t>;

inline void require(bool condition, const char* error) {
    if (!condition) throw std::runtime_error(error);
}

struct Recording {
    bool max = false;
    bool osmo = false;
    std::array<OsmoLens, 2> osmo_lenses{};
    std::array<Lens, 2> lenses{};
    std::vector<Ray> gravity;
    double fps = 0;
    double duration = 0;
    int audio = -1, motion = -1;
    std::array<int, 2> video{-1, -1};

    static unsigned little(Bytes b, unsigned offset, int count) {
        require(count <= 4 && offset + count <= b.size(), "Truncated camera metadata");
        unsigned v = 0;
        for (int i = count-1; i >= 0; --i) v = v*256 + b[offset+i];
        return v;
    }

    static std::uint64_t varint(Bytes& b) {
        std::uint64_t n = 0;
        for (int shift = 0; shift < 64 && !b.empty(); shift += 7) {
            const unsigned byte = b[0];
            b = b.subspan(1);
            n |= std::uint64_t(byte & 127) << shift;
            if (byte < 128) return n;
        }
        throw std::runtime_error("Invalid camera metadata field");
    }

    // Read one bounded protobuf field. No recursion or allocations for
    // unknown records. DJI's lens and attitude fields use fixed32 floats.
    static Bytes field(Bytes data, unsigned id, unsigned type = 2) {
        while (!data.empty()) {
            const auto tag = varint(data);
            const unsigned wire = tag & 7;
            if (!wire) { varint(data); continue; }
            require(wire == 1 || wire == 2 || wire == 5, "Unsupported OSV metadata");
            const auto n = wire == 2 ? varint(data) : wire == 1 ? 8 : 4;
            require(n <= data.size(), "Incomplete OSV metadata");
            if (tag >> 3 == id && wire == type) return data.first(n);
            data = data.subspan(n);
        }
        return {};
    }

    static double number(Bytes data, unsigned id) {
        const float v = std::bit_cast<float>(little(field(data, id, 5), 0, 4));
        require(std::isfinite(v), "Invalid OSV parameter");
        return v;
    }

    static Quaternion rotation(Bytes data) {
        const double x = number(data,1), y = number(data,2), z = number(data,3), w = number(data,4);
        require(std::abs(x*x+y*y+z*z+w*w-1) < 0.001, "Invalid OSV rotation");
        return {x,y,z,w};
    }

    void read_osmo(Bytes data) {
        if (gravity.empty()) {
            const auto schema = field(field(field(data,1),1),1);
            require(schema.size() == 16 && std::string_view(reinterpret_cast<const char*>(schema.data()),
                    schema.size()) == "dvtm_oq101.proto", "Requires original DJI Osmo 360 metadata");
            const auto config = field(data,2);
            require(field(config,4).empty(), "Requires normal color OSV");
            const auto pair = field(config,6);
            for (unsigned i = 0; i < 2; ++i) {
                auto& lens = osmo_lenses[i];
                const auto info = field(pair,i+1);
                lens.fx = number(info,1); lens.fy = number(info,2);
                lens.cx = number(info,3); lens.cy = number(info,4);
                require(number(info,10) == 3840 && number(info,11) == 3840 &&
                        std::abs(lens.fx-1050) < 50 && std::abs(lens.fy-1050) < 50 &&
                        std::abs(lens.cx-1920) < 80 && std::abs(lens.cy-1920) < 80,
                        "Unsupported OSV lens calibration");
                for (unsigned j = 0; j < 4; ++j) {
                    lens.k[j] = number(info,j+5);
                    require(std::abs(lens.k[j]) < 0.2, "Invalid OSV lens distortion");
                }
                const auto q = rotation(field(info,28));
                lens.body_to_lens = {-q.x,-q.y,-q.z,q.w};
                require(q.rotate({0,0,1}).z*(i ? -1 : 1) > 0.99, "Unexpected OSV lens order");
            }
        }
        const auto attitude = rotation(field(field(field(data,3),2),9));
        const auto down = attitude.rotate({1,0,0});
        gravity.push_back({-down.y, down.x, down.z});
    }

    void calibration(std::string_view values) {
        require(values.starts_with("2_"), "Expected two X4 lenses");
        values.remove_prefix(2);
        int index = 0;
        for (auto& lens : lenses) {
            for (double& v : lens.p) {
                const auto end = values.find('_');
                require(end != std::string_view::npos && end > 0, "Missing X4 lens parameters");
                const auto parsed = std::from_chars(values.data(), values.data()+end, v);
                require(parsed.ec == std::errc{} && parsed.ptr == values.data()+end && std::isfinite(v)
                        && std::abs(v) <= 20000, "Invalid X4 lens parameters");
                values.remove_prefix(end+1);
            }
            const auto& p = lens.p;
            require(p[16] == 16000 && p[17] == 6000 && p[18] == 71 &&
                    p[0] > 1.5 && p[0] < 2.5 && std::abs(p[1]-4620) < 300 &&
                    std::abs(p[2]-4620) < 300 && std::abs(p[3]-4000-8000*index) < 250 &&
                    std::abs(p[4]-3000) < 250 && std::abs(p[7]-90) < 5 &&
                    std::abs(p[5]) < 5 && std::abs(p[6]) < 5, "Unsupported X4 sensor calibration");
            lens.orient();
            ++index;
        }
        require(values == "197632", "Unknown X4 calibration revision");
    }

    void read_x4(const std::filesystem::path& path) {
        std::ifstream file(path, std::ios::binary | std::ios::ate);
        const std::int64_t length = file.tellg();
        const auto read = [&](std::int64_t pos, unsigned size) {
            require(pos >= 0 && length - pos >= size && size <= 128*1024*1024, "Invalid INSV boundaries");
            file.seekg(pos);
            std::vector<std::uint8_t> bytes(size);
            file.read(reinterpret_cast<char*>(bytes.data()), size);
            require(file.good(), "Cannot read INSV");
            return bytes;
        };
        const auto tail = read(length-328, 328);
        require(std::string_view(reinterpret_cast<const char*>(tail.data()+296), 32)
                 == "8db42d694ccc418790edff439fe026bf" && little(tail, 252, 4) == 250,
                 "Missing X4 recording directory");
        const unsigned total = little(tail, 288, 4);
        require(total >= tail.size() && total <= length, "Invalid X4 recording directory");
        const auto record = [&](unsigned type) {
            const unsigned offset = type*10;
            const unsigned size = little(tail, offset+2, 4);
            const unsigned start = little(tail, offset+6, 4);
            require(tail[offset] == type && start < total && size < total-start, "Missing X4 recording data");
            return read(length-total+start, size);
        };
        const auto info = record(1);
        const auto gyro = record(3);
        parse_x4(info, gyro);
    }

    void parse_x4(Bytes info, Bytes gyro) {
        Bytes fields(info);
        std::uint64_t first = 0;
        bool model = false, calibrated = false, layout = false, sensor = false, raw = false;
        while (!fields.empty()) {
            const auto tag = varint(fields);
            const auto id = tag >> 3;
            const auto wire = tag & 7;
            if (wire == 0) {
                const auto n = varint(fields);
                if (id == 24) first = n;
                if (id == 62) raw = n == 1;
                if (id == 79) layout = n == 2;
                continue;
            }
            require(wire == 1 || wire == 2 || wire == 5, "Unknown X4 metadata encoding");
            const auto n = wire == 2 ? varint(fields) : wire == 1 ? 8 : 4;
            require(n <= fields.size(), "Incomplete X4 metadata");
            const std::string_view value(reinterpret_cast<const char*>(fields.data()), n);
            if (id == 2) model = value == "Insta360 X4";
            if (id == 27) sensor = value.starts_with("\x08\xc0\x3e\x10\xf0\x2e\x18\x80\x2c\x20\x80\x2c");
            if (id == 54) { calibration(value); calibrated = true; }
            fields = fields.subspan(n);
        }
        require(model && layout && calibrated && sensor, "Requires X4 8K dual-track INSV with v3 calibration");
        require(first > 0 && raw, "Missing X4 motion timing");
        require(gyro.size() % 20 == 0 && gyro.size() >= 2000, "Invalid X4 motion samples");
        // Raw unsigned accelerometer values have a zero offset of 32768.
        // Average over each exposure interval, then smooth linear acceleration.
        Ray sum{};
        unsigned count = 0;
        for (unsigned off = 0; off < gyro.size(); off += 20) {
            const auto stamp = little(gyro, off, 4) + (std::uint64_t(little(gyro, off+4, 4)) << 32);
            if (stamp < first) continue;
            const auto value = [&](unsigned i) { return (32768.0 - little(gyro, off+8+2*i, 2))/1024; };
            sum.x += value(2);
            sum.y += value(0);
            sum.z -= value(1);
            ++count;
            if ((stamp-first)*fps >= (gravity.size()+1)*1000000.0) {
                gravity.push_back(count >= 5 ? sum.unit() : Ray{0, 1, 0});
                sum = {};
                count = 0;
            }
        }
        require(gravity.size() >= duration*fps - 5, "X4 motion ends before the footage");
        const auto samples = gravity;
        for (std::size_t i = 0; i < gravity.size(); ++i) {
            Ray mean{};
            for (std::size_t j = i > 15 ? i-15 : 0; j < std::min(samples.size(), i+16); ++j) {
                mean.x += samples[j].x;
                mean.y += samples[j].y;
                mean.z += samples[j].z;
            }
            gravity[i] = mean.unit();
        }
    }

    // MAX stores one signed big-endian gravity vector per frame in GPMF.
    void read_gravity(Bytes data) {
        for (std::size_t i = 0; i+8 <= data.size(); i += 4) {
            if (std::string_view(reinterpret_cast<const char*>(data.data()+i), 6) != "GRAVs\x06") continue;
            const unsigned count = data[i+6]*256 + data[i+7];
            require(count <= 120 && i+8+6*count <= data.size(), "Invalid MAX gravity samples");
            for (std::size_t j = i+8; j < i+8+count*6; j += 6) {
                const auto component = [&](std::size_t offset) {
                    return static_cast<std::int16_t>(data[j+offset]*256+data[j+offset+1])/32767.0;
                };
                gravity.push_back(Ray{component(0), component(2), component(4)}.unit());
            }
            return;
        }
    }
};
}  // namespace vrplayer::camera
