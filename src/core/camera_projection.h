#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <numbers>

namespace vrplayer::camera {

// Camera coordinates are right, down, forward. Output rows run north to south.
struct Ray {
    double x, y, z;
    Ray unit() const {
        const double length = std::sqrt(x*x + y*y + z*z);
        return length > 1e-6 ? Ray{x/length, y/length, z/length} : Ray{0, 1, 0};
    }
    Ray cross(Ray b) const { return {y*b.z - z*b.y, z*b.x - x*b.z, x*b.y - y*b.x}; }
};

struct Horizon {
    Ray down, right, forward;
    explicit Horizon(Ray gravity) : down(gravity.unit()), right(std::abs(down.z) > 0.999999 ?
        Ray{1, 0, 0} : down.cross({0, 0, 1}).unit()),
                                    forward(right.cross(down)) {}
    Ray rotate(Ray d) const {
        return {right.x*d.x + down.x*d.y + forward.x*d.z,
                right.y*d.x + down.y*d.y + forward.y*d.z,
                right.z*d.x + down.z*d.y + forward.z*d.z};
    }
};

struct Pixel {
    double x, y;
    int track;
};

struct Footprint {
    Pixel first, second;
    double blend;
    double luma = 0;
};

// Per-row half-disparity in lens direction cosines or MAX tile pixels.
// Linear interpolation closes the lens ring, but never crosses MAX tiles.
struct Seam {
    static constexpr int rows = 384;
    static constexpr int tile_rows = rows / 4;
    static constexpr double pitch = 0.0025;
    static constexpr double feather = 0.0025;
    static constexpr double tile_feather = 2.5;
    static constexpr double arc = std::numbers::pi/rows;
    std::array<float, rows> offset{}, tangent{}, bias{}, cut{};
    static double at(const std::array<float,rows>& values, double row, int base, int count, bool wrap) {
        const int i = int(row);
        const int j = i+1 < count ? i+1 : wrap ? 0 : i;
        return std::lerp(values[base+i], values[base+j], row-i);
    }
    static double ring(Ray ray) {
        double turn = std::atan2(ray.y,ray.x)/(2*std::numbers::pi);
        if (turn < 0) turn += 1;
        return std::fmod(turn*rows,double(rows));
    }
    Ray aligned(Ray ray, int track, double row) const {
        const int i = int(row);
        const double weight = (track ? -1 : 1)*(1-smooth(std::abs(ray.z)/0.16));
        const double angle = weight*std::lerp(tangent[i],tangent[(i+1)%rows],row-i);
        const auto r = shift(ray,weight*at(offset,row,0,rows,true));
        const double c = std::cos(angle), s = std::sin(angle);
        return {c*r.x-s*r.y,s*r.x+c*r.y,r.z};
    }
    static double smooth(double t) {
        t = std::clamp(t,0.0,1.0);
        return t*t*(3-2*t);
    }
    static Ray shift(Ray ray, double delta) {
        const double z = ray.z + delta;
        const double scale = std::sqrt((1-z*z)/(1-ray.z*ray.z));
        return {ray.x*scale,ray.y*scale,z};
    }
};
// Match opposite radial profiles. The lens baseline is parallel to the
// optical axis, so parallax near the equator is primarily along z.
class SeamMatcher {
public:
    static constexpr int patch_rows = 3*Seam::rows;
private:
    static constexpr int radius = 12, states = 2*radius+1, window = 4;
    static constexpr int extent = radius+window;
    using Costs = std::array<float,states>;
    std::array<Costs,Seam::rows> costs{};
    std::array<std::array<unsigned char,states>,Seam::rows> previous{};
    using Profile = std::array<float,2*extent+1>;
    std::array<Profile,patch_rows> front, rear;
    Seam history;
    bool valid = false;

    // Penalize changes along the join. Restrict adjacent rows to two
    // disparity steps to keep an isolated occlusion from tearing the image.
    int solve(int base, int count, int anchor = -1, int penalty = 3) {
        Costs last = costs[base];
        if (anchor >= 0)
            for (int k=0; k<states; ++k) if (k != anchor) last[k] = 1e8f;
        for (int row=base+1; row<base+count; ++row) {
            Costs next;
            for (int k=0; k<states; ++k) {
                int best = k;
                float cost = last[k];
                for (int j=std::max(0,k-2); j<=std::min(states-1,k+2); ++j) {
                    const float candidate = last[j]+float(penalty*(k-j)*(k-j));
                    if (candidate < cost) { cost = candidate; best = j; }
                }
                previous[row][k] = static_cast<unsigned char>(best);
                next[k] = cost + costs[row][k];
            }
            last = next;
        }
        if (anchor >= 0)
            for (int k=0; k<states; ++k)
                last[k] += std::abs(k-anchor)>2 ? 1e8f : float(penalty*(k-anchor)*(k-anchor));
        return int(std::min_element(last.begin(),last.end())-last.begin());
    }
    int solve_strip(int base, int count) {
        int k = solve(base,count);
        if (count != Seam::rows) return k;
        for (int i=count-1; i>0; --i) k = previous[i][k];
        return solve(base,count,k);
    }
    static int neighbour(int row, int delta, int count) {
        if (count==Seam::rows) return (row+delta+count)%count;
        return row/count*count+std::clamp(row%count+delta,0,count-1);
    }
    static float read(const Profile& profile, float x) {
        const int n = int(x);
        return std::lerp(profile[n],profile[n+1],x-float(n));
    }

    // Solve a small robust optical flow update about the radial match.
    // The derivatives add because the two views move in opposite directions.
    // Accumulate along the join for stability, never across a tile boundary.
    struct Flow {
        float rr = 0, rt = 0, tt = 0, re = 0, te = 0;
        void add(float r, float t, float error) {
            const float w = 12 / std::max(12.0f,std::abs(error));
            rr += w*r*r;
            rt += w*r*t;
            tt += w*t*t;
            re += w*r*error;
            te += w*t*error;
        }
    };
    void refine_flow(int count, float unit, Seam& field) {
        std::array<Flow,Seam::rows> flow{};
        for (int row=0; row<Seam::rows; ++row) {
            const float shift = field.offset[row]/unit;
            for (int n=extent-window+2; n<=extent+window-2; ++n) {
                const float x = n+shift, y = n-shift;
                const float r = (read(front[row],x+1)-read(front[row],x-1)
                                +read(rear[row],y+1)-read(rear[row],y-1))*0.5f;
                const float t = (read(front[row+2*Seam::rows],x)-read(front[row+Seam::rows],x)
                                +read(rear[row+2*Seam::rows],y)-read(rear[row+Seam::rows],y))*0.5f;
                const float error = read(rear[row],y)-read(front[row],x);
                flow[row].add(r,t,error);
            }
        }
        for (int row=0; row<Seam::rows; ++row) {
            // Regularize weak texture and the unconstrained direction of
            // a straight edge. A bad match must not drag the entire strip.
            Flow f{400,0,400,0,0};
            for (int i=-3; i<=3; ++i) {
                const int index = neighbour(row,i,count);
                const float w = float(4-std::abs(i))/4;
                const auto& g = flow[index];
                f.rr += w*g.rr;
                f.rt += w*g.rt;
                f.tt += w*g.tt;
                f.re += w*g.re;
                f.te += w*g.te;
            }
            const float det = f.rr*f.tt-f.rt*f.rt;
            const float radial = (f.re*f.tt-f.te*f.rt)/det;
            const float tangent = (f.te*f.rr-f.re*f.rt)/det;
            field.offset[row] = std::clamp(field.offset[row]+unit*std::clamp(radial,-0.5f,0.5f),
                                           -radius*unit,radius*unit);
            field.tangent[row] = unit*std::clamp(tangent,-0.75f,0.75f);
        }
    }
public:
    static constexpr int profile_size = 2*extent+1;
    // Three parallel profiles per control point, one pitch apart.
    static constexpr int lane(int index) {
        return index < Seam::rows ? 0 : index < 2*Seam::rows ? -1 : 1;
    }
    static constexpr double tile_y(int index) {
        return std::clamp((index%Seam::tile_rows)*1343.0/(Seam::tile_rows-1)+2*lane(index),0.,1343.);
    }
    static constexpr double patch_angle(int index) {
        return (index%Seam::rows)*2*Seam::arc+lane(index)*Seam::pitch;
    }
    void reset() { valid = false; }
    template<class Profiles>
    const Seam& match(bool max_layout, bool coarse_arc, Profiles profiles) {
        const float unit = max_layout ? 2.0f : float(Seam::pitch);
        // Osmo needs a wider, discrete angular search. X4 and MAX use local flow.
        const int samples = coarse_arc ? Seam::rows*2 : patch_rows;
        for (int i=0; i<samples; ++i) profiles(i,front[i],rear[i]);
        // Estimate small tangential errors separately. Search half-row
        // increments around the closed ring, with the radial offset free.
        std::array<int,Seam::rows> arc_steps{};
        if (coarse_arc) {
            for (int row=0; row<Seam::rows; ++row) {
                costs[row].fill(1e6f);
                for (int t=-2; t<=2; ++t) {
                    const auto& left = front[(2*row+t+samples)%samples];
                    const auto& right = rear[(2*row-t+samples)%samples];
                    float best = 1e6f;
                    for (int k=0; k<states; k+=2) {
                        float cost = 0;
                        for (int n=0; n<=2*window; ++n)
                            cost += std::min(48.0f,std::abs(left[n+k]-right[n+2*radius-k]));
                        best = std::min(best,cost/(2*window+1)+0.18f*std::abs(float(k-radius)));
                    }
                    costs[row][radius+t] = best+0.75f*std::abs(float(t));
                    if (valid) costs[row][radius+t] +=
                        std::abs(float(t)-history.tangent[row]/float(Seam::arc));
                }
            }
            int k = solve(0,Seam::rows,-1,24);
            for (int i=Seam::rows-1; i>0; --i) k = previous[i][k];
            k = solve(0,Seam::rows,k,24);
            for (int i=Seam::rows-1; i>=0; --i) {
                arc_steps[i] = k-radius;
                const float angle = float(arc_steps[i]*Seam::arc);
                history.tangent[i] = valid ? std::lerp(history.tangent[i],angle,0.45f) : angle;
                k = previous[i][k];
            }
        }
        const auto prior = [&](int row, float shift) {
            const float drift = std::abs(history.offset[row]/unit-shift);
            return 0.18f*std::abs(shift) + (valid ? std::min(4.0f,drift) : 0.0f);
        };
        for (int row=0; row<Seam::rows; ++row) {
            const auto& left = front[!coarse_arc ? row : (2*row+arc_steps[row]+samples)%samples];
            const auto& right = rear[!coarse_arc ? row : (2*row-arc_steps[row]+samples)%samples];
            Profile a, b;
            if (!coarse_arc) {
                for (int n=0; n<profile_size; ++n) {
                    a[n] = (front[row+Seam::rows][n]+front[row+2*Seam::rows][n]+left[n])/3;
                    b[n] = (rear[row+Seam::rows][n]+rear[row+2*Seam::rows][n]+right[n])/3;
                }
            }
            const auto& first = coarse_arc ? left : a;
            const auto& second = coarse_arc ? right : b;
            for (int k=0; k<states; ++k) {
                float cost = 0;
                for (int n=0; n<=2*window; ++n)
                    cost += std::min(48.0f,std::abs(first[n+k]-second[n+2*radius-k]));
                const float shift = float(k-radius);
                costs[row][k] = cost/(2*window+1) + prior(row,shift);
            }
        }
        const int count = max_layout ? Seam::tile_rows : Seam::rows;
        Seam estimate;
        for (int base=0; base<Seam::rows; base+=count) {
            int k = solve_strip(base,count);
            for (int i=base+count-1; i>=base; --i) {
                // Interpolate a local minimum. Snapping to whole steps moves
                // opposing X4 edges by over six output pixels at a time.
                float step = float(k-radius);
                if (k>0 && k<states-1) {
                    const float center = costs[i][k]-prior(i,step);
                    const float a = costs[i][k-1]-prior(i,step-1)-center;
                    const float b = costs[i][k+1]-prior(i,step+1)-center;
                    if (a>0 && b>0 && a+b>2) step += 0.5f*(a-b)/(a+b);
                }
                estimate.offset[i] = unit*step;
                k = previous[i][k];
            }
        }
        if (!coarse_arc) refine_flow(count,unit,estimate);
        for (int i=0; i<Seam::rows; ++i) {
            history.offset[i] = valid ? std::lerp(history.offset[i],estimate.offset[i],0.35f) : estimate.offset[i];
            if (!coarse_arc) {
                const float arc = estimate.tangent[i];
                history.tangent[i] = valid ? std::lerp(history.tangent[i],arc,0.25f) : arc;
                // Score the cut and exposure on the corrected profiles.
                const float t = history.tangent[i]/unit;
                const auto filter = [i](auto& lines, float shift) {
                    // A triangular window centred on the fractional lane.
                    const float low = std::max(0.0f,0.25f-shift/2);
                    const float high = std::max(0.0f,0.25f+shift/2);
                    for (int n=0; n<profile_size; ++n)
                        lines[i][n] = (1-low-high)*lines[i][n]+low*lines[i+Seam::rows][n]
                                        +high*lines[i+2*Seam::rows][n];
                };
                filter(front,t);
                filter(rear,-t);
            }
        }
        // Smooth the field before warping. Row-to-row jitter bends straight
        // lines and a noisy estimate of exposure would cause flicker.
        const Seam raw = history;
        std::array<float,Seam::rows> differences{};
        for (int row=0; row<Seam::rows; ++row) {
            const float shift = raw.offset[row]/unit;
            const auto& left = front[!coarse_arc ? row : (2*row+arc_steps[row]+samples)%samples];
            const auto& right = rear[!coarse_arc ? row : (2*row-arc_steps[row]+samples)%samples];
            const float limit = max_layout ? 32.0f : 12.0f;
            for (int n=extent-window+1; n<=extent+window-1; ++n) {
                const float delta = read(right,n-shift)-read(left,n+shift);
                differences[row] += std::clamp(delta,-limit,limit)/(2*window-1);
            }
        }
        for (int row=0; row<Seam::rows; ++row) {
            float bias = 0, radial = 0, arc = 0;
            for (int i=-5; i<=5; ++i) {
                const int index = neighbour(row,i,count);
                const float weight = float(6-std::abs(i))/36;
                // Keep foreground disparity local. A wide kernel across a
                // depth edge superimposes both outlines at the join.
                if (std::abs(i) <= 2) radial += float(3-std::abs(i))/9*raw.offset[index];
                arc += weight*raw.tangent[index];
                bias += weight*differences[index];
            }
            history.offset[row] = std::clamp(radial,-radius*unit,radius*unit);
            history.tangent[row] = arc;
            history.bias[row] = valid ? std::lerp(history.bias[row],bias,0.25f) : bias;
        }
        // Move the transition through low-disagreement pixels of the
        // aligned overlap. Both samples must stay inside their own profile,
        // including the feather, even for the largest allowed disparity.
        for (int row=0; row<Seam::rows; ++row) {
            const auto& a = front[!coarse_arc ? row : (2*row+arc_steps[row]+samples)%samples];
            const auto& b = rear[!coarse_arc ? row : (2*row-arc_steps[row]+samples)%samples];
            const float shift = history.offset[row]/unit;
            for (int k=0; k<states; ++k) {
                const int d = k-radius;
                if (float(std::abs(d))+std::abs(shift)>extent-2) {
                    costs[row][k] = 1e6f;
                    continue;
                }
                // Avoid slicing through texture with a poor match. A
                // strong edge in only one view is usually an occlusion.
                const auto error = [&](float x) {
                    return read(a,x+shift)-read(b,x-shift)+history.bias[row];
                };
                const float x = float(extent+d);
                const float lo = error(x-1), hi = error(x+1);
                const float cost = 0.5f*std::abs(error(x))+0.25f*(std::abs(lo)+std::abs(hi))
                                 + 0.35f*std::abs(hi-lo);
                // Favour a stationary join. A low-error but wandering cut
                // makes occluded objects pop from one lens to the other.
                costs[row][k] = cost + 0.8f*std::abs(float(d)) + 0.10f*d*d;
                if (valid) costs[row][k] += 4.0f*std::abs(float(d)-history.cut[row]/unit);
            }
        }
        for (int base=0; base<Seam::rows; base+=count) {
            int k = solve_strip(base,count);
            for (int i=base+count-1; i>=base; --i) {
                const float cut = unit*(k-radius);
                const float limit = unit*(extent-2)-std::abs(history.offset[i]);
                const float motion = std::clamp((cut-history.cut[i])*0.12f,-unit/8,unit/8);
                history.cut[i] = std::clamp(valid ? history.cut[i]+motion : cut,-limit,limit);
                k = previous[i][k];
            }
        }
        valid = true;
        return history;
    }
};
struct Quaternion {
    double x, y, z, w;

    Ray rotate(Ray r) const {
        const Ray axis{x,y,z};
        const Ray a = axis.cross(r);
        const Ray b = axis.cross(a);
        return {r.x+2*(w*a.x+b.x), r.y+2*(w*a.y+b.y), r.z+2*(w*a.z+b.z)};
    }
};

// Original Osmo 360. The body axes are down, left, front. The recorded
// 1920 px lens image is half the resolution of the calibration plane.
struct OsmoLens {
    double fx, fy, cx, cy;
    std::array<double,4> k;
    Quaternion body_to_lens;

    Pixel project(Ray ray, int track) const {
        const Ray d = body_to_lens.rotate({ray.y, -ray.x, ray.z});
        const double r = std::sqrt(d.x*d.x + d.y*d.y);
        const double theta = std::atan2(r, d.z);
        const double t = theta*theta;
        double radius = theta*(1+t*(k[0]+t*(k[1]+t*(k[2]+t*k[3]))));
        // The factory polynomial folds near the seam. Blend into a quintic
        // fit to osv2pano's measured 50–95 degree rim data (MIT).
        const double degrees = theta*180/std::numbers::pi;
        if (degrees > 55) {
            const double a = (degrees-75)/25;
            const double rim = 1.41936423+a*(0.50767219-a*(0.03204470+a*(0.05193196+
                               a*(0.02653228+a*0.00621566))));
            radius += std::min(1.0, (degrees-55)/10)*(rim-radius);
        }
        const double scale = r > 1e-10 ? radius/r : 1;
        return {(cx+fx*d.x*scale)*0.5-0.5, (cy+fy*d.y*scale)*0.5-0.5, track};
    }
};

// MAX H19 5.6K. Each side tile repeats its central 64 columns at the
// lens join. Sample both copies within the overlap, never the next face.
inline Footprint max_eac(Ray ray, const Seam& seam = {}) {
    const double ax = std::abs(ray.x), ay = std::abs(ray.y), az = std::abs(ray.z);
    int track = 0;
    int face = 1;
    double u, v;
    if (az >= ax && az >= ay) {
        track = ray.z < 0;
        u = (track ? -ray.y : ray.x) / az;
        v = (track ? -ray.x : ray.y) / az;
    } else if (ax >= ay) {
        face = ray.x > 0 ? 2 : 0;
        u = (face == 2 ? -ray.z : ray.z) / ax;
        v = ray.y / ax;
    } else {
        track = 1;
        face = ray.y > 0 ? 0 : 2;
        u = (face == 2 ? ray.z : -ray.z) / ay;
        v = -ray.x / ay;
    }
    const auto eac = [](double q) { return 0.5 + 2 * std::atan(q) / std::numbers::pi; };
    const double y = std::clamp(1344 * eac(v) - 0.5, 0.0, 1343.0);
    if (face == 1) return {{1376 + std::clamp(1344 * eac(u) - 0.5, 0.0, 1343.0), y, track}, {}, 0};
    const double x = std::clamp(1312 * eac(u) - 0.5, 0.0, 1311.0);
    const double start = face == 2 ? 2720 : 0;
    const double d = x-655.5;
    const int tile = 2*track + (face == 2);
    const double row = y*(Seam::tile_rows-1)/1343;
    const double weight = 1-Seam::smooth(std::abs(d)/128);
    const double shift = Seam::at(seam.offset,row,tile*Seam::tile_rows,Seam::tile_rows,false)*weight;
    const double bias = Seam::at(seam.bias,row,tile*Seam::tile_rows,Seam::tile_rows,false)*weight/2;
    const double arc = Seam::at(seam.tangent,row,tile*Seam::tile_rows,Seam::tile_rows,false)*weight;
    const Pixel left{start+x+shift,std::clamp(y+arc,0.0,1343.0),track};
    const Pixel right{start+x+64-shift,std::clamp(y-arc,0.0,1343.0),track};
    const double distance = d-Seam::at(seam.cut,row,tile*Seam::tile_rows,Seam::tile_rows,false);
    if (distance <= -Seam::tile_feather) return {left,{},0,bias};
    if (distance >= Seam::tile_feather) return {right,{},0,-bias};
    const double blend = Seam::smooth(0.5+distance/(2*Seam::tile_feather));
    return {left,right,blend,bias*(1-2*blend)};
}

// X4 v3 unified camera model. Calibration pixels refer to a 16000x6000
// canvas containing two sensor windows. The recorded squares are centered.
struct Lens {
    std::array<double, 19> p{};
    double sy, cy, sp, cp, sr, cr;
    void orient() {
        constexpr double degree = std::numbers::pi / 180;
        sy = std::sin(p[5]*degree); cy = std::cos(p[5]*degree);
        sp = std::sin(p[6]*degree); cp = std::cos(p[6]*degree);
        sr = std::sin((180-p[7])*degree); cr = std::cos((180-p[7])*degree);
    }

    Ray rotate(Ray ray, int track) const {
        const double a = cy*ray.y + sy*ray.z;
        const double b = -sy*ray.y + cy*ray.z;
        const double c = (-cp*ray.x - sp*b) * (track ? -1 : 1);
        const double z = (-sp*ray.x + cp*b) * (track ? -1 : 1);
        return {cr*a-sr*c, sr*a+cr*c, z};
    }

    Pixel project(Ray ray, int track) const {
        const auto d = rotate(ray,track);
        const double x = d.x / (d.z + p[0]);
        const double y = d.y / (d.z + p[0]);
        const double r2 = x*x + y*y;
        const double k = 1 + r2*(p[11] + r2*(p[12] + r2*p[13]));
        const double u = x*k + 2*p[14]*x*y + p[15]*(r2 + 2*x*x);
        const double v = y*k + 2*p[15]*x*y + p[14]*(r2 + 2*y*y);
        constexpr double scale = 3840.0 / 5632;
        return {1919.5 + scale*(p[1]*u + p[3] - 4000 - track*8000),
                1919.5 + scale*(p[2]*v + p[4] - 3000), track};
    }
};

// Fine-tune only small deviations around the X4 factory pose. A clipped
// luma error limits the influence of nearby objects and differing exposure.
template<class Sample>
inline void refine_x4(std::array<Lens,2>& lenses, Sample sample) {
    const auto factory = lenses;
    const auto cost = [&]() {
        double sum = 0;
        for (int i = 0; i < 2048; ++i) {
            const double a = i*std::numbers::pi/1024;
            for (double z : {-0.025, 0.0, 0.025}) {
                const Ray ray = Ray{std::cos(a), std::sin(a), z}.unit();
                const auto a0 = lenses[0].project(ray, 0);
                const auto a1 = lenses[1].project(ray, 1);
                const double d = sample(a0) - sample(a1);
                sum += std::min(32.0, std::abs(d));
            }
        }
        return sum;
    };
    const double initial = cost();
    double best = initial;
    for (const double step : {1.0, 0.4, 0.15}) {
        for (const int key : {1, 3, 4, 7}) {
            const auto start = lenses;
            auto chosen = start;
            for (int j = -10; j <= 10; ++j) {
                lenses = start;
                for (int i = 0; i < 2; ++i) {
                    auto& l = lenses[i];
                    if (key == 1) {
                        l.p[1] += 6*j*step;
                        l.p[2] += 6*j*step;
                    } else {
                        l.p[key] += (key == 7 ? 0.06 : 3)*j*step*(i == 0 ? 1 : -1);
                        l.orient();
                    }
                }
                const double error = cost();
                if (error < best) {
                    best = error;
                    chosen = lenses;
                }
            }
            lenses = chosen;
        }
    }
    if (best > initial*0.95) lenses = factory;
}

template<class Model>
inline Footprint dual_lens(Ray ray, const std::array<Model, 2>& lenses, const Seam& seam) {
    const int track = ray.z < 0;
    if (std::abs(ray.z) >= 0.16) return {lenses[track].project(ray, track), {}, 0};
    const double row = Seam::ring(ray);
    const double distance = ray.z-Seam::at(seam.cut,row,0,Seam::rows,true);
    const double blend = Seam::smooth(0.5-distance/(2*Seam::feather));
    const double bias = Seam::at(seam.bias,row,0,Seam::rows,true)*
        (1-Seam::smooth(std::abs(ray.z)/0.16))*(0.5-blend);
    if (std::abs(distance) >= Seam::feather) {
        const int side = distance < 0;
        return {lenses[side].project(seam.aligned(ray,side,row),side),{},0,bias};
    }
    return {lenses[0].project(seam.aligned(ray,0,row),0), lenses[1].project(seam.aligned(ray,1,row),1),
            blend,bias};
}

}  // namespace vrplayer::camera
