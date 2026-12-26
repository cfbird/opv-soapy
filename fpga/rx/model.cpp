// Floating-point model of the compact FPGA receiver: complex float IQ at 8 samples/symbol on stdin -> frames (hex) on stdout.
// Structure as planned for the hardware; only the frame decoder is ORI's.   options: key=value (see P)
#include "opv_demod.hpp"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <map>
#include <string>
#include <vector>
typedef std::complex<double> cd;
static std::map<std::string,double> P = {{"cubic",0},{"phase",1},{"refine",1},{"lat",120},{"cand",16},{"qbits",0},{"dbg",0}};
static const double SPS = 8, FS = SPS * SYMBOL_RATE;
struct Rx {
    // ---- acquisition: square, shift each tone's line to 0, sum by 4, FFT 2048 ----
    static const int BLK = 1084 * 8, NF = 2048;
    std::vector<cd> up, dn; cd v = 0, au = 0, ad = 0; double e = 0; long n = 0; int bn = 0;
    struct Est { bool found = false; double df = 0, t0 = 0, ph1 = 0, ph2 = 0, bnd = 0, str = 0; } est; long est_at = -1;
    void acq(cd s) {                                    // raw input sample number n
        v += s;
        if (bn & 1) { cd q = v * v; v = 0; int i = bn >> 1; e += std::norm(q);
            cd w = std::polar(1.0, -PI / 4 * (i & 7)); au += q * w; ad += q * std::conj(w);
            if ((i & 3) == 3) { up.push_back(au); dn.push_back(ad); au = ad = 0; } }
        if (++bn < BLK) return;
        const long start = n - BLK + 1; bn = 0; const int m = up.size();
        std::vector<cd> U(up), D(dn); U.resize(NF); D.resize(NF);
        CoherentMSKDemodulator::fft_inplace(U); CoherentMSKDemodulator::fft_inplace(D);
        auto pw = [&](int k) { k &= NF - 1; return std::norm(U[k]) + std::norm(D[k]); };
        const double fd = SYMBOL_RATE; int bk = 0; double b = -1; const int R = 10000 / (fd / NF);
        for (int k = -R; k <= R; ++k) if (pw(k) > b) { b = pw(k); bk = k; }
        double d = 0; if (P["refine"]) { double l = std::sqrt(pw(bk-1)), r = std::sqrt(pw(bk+1)), c = std::sqrt(b); double q = l - 2*c + r; d = q < 0 ? 0.5 * (l - r) / q : 0; }
        const double f2 = (bk + d) * fd / NF;
        // phases of both lines at the middle of the block: the FFT bin's phase refers to point 0
        cd A = U[bk & (NF-1)], B = D[bk & (NF-1)]; const double mid = (m - 1) / 2.0;
        const double rot = TWO_PI * bk / NF * mid;      // to the middle; there the phase does not depend on the bin offset
        const double pa = std::arg(A) + rot, pb = std::arg(B) + rot;
        Est x; x.str = b / e; x.found = x.str >= 22 && std::min(std::norm(A), std::norm(B)) / e >= 5; x.df = f2 / 2;
        // middle of the block in input samples; the 1/8-cycle shift counts i from the block start (i = 0 is centred on sample 0.5)
        const double tc = 4 * m - 0.5, ic = 2 * m - 0.5;        // same instant, in samples and in q-points
        const double ph_hi = pa + PI / 4 * ic, ph_lo = pb - PI / 4 * ic;
        x.t0 = start + tc; x.ph1 = 0.5 * ph_hi; x.ph2 = 0.5 * ph_lo; x.bnd = x.t0 + SPS * (ph_lo - ph_hi) / TWO_PI;
        est = x; est_at = n + (long)(P["lat"] * SPS); up.clear(); dn.clear(); e = 0;
    }
    // ---- demodulator ----
    double df = 0, phi = 0;                             // carrier removal: phase at sample n
    cd z[4]; double next = 0; int pt = 0, lo = 0; cd h1[3], h2[3], a1 = 0, a2 = 0; double adj = 0, tf = 0;
    double th1 = 0, th2 = 0, f1 = 0, f2 = 0, Xp = 0, Yp = 0, e0 = 0, e1 = 0; long idx = 0; bool tracking = false;
    void apply(const Est& x) {
        phi += 0; df = x.df; tf = 0; f1 = f2 = 0;       // phi stays continuous; account for it below
        next += std::remainder(x.bnd - next, SPS); while (next < n) next += SPS;
        pt = 0; lo = 0; a1 = a2 = 0; adj = 0;
        if (P["phase"]) {                               // tone phases at sample time `next` after removing df and phi
            const double t = next - x.t0, c = phi + TWO_PI * df / FS * (next - n);
            th1 = x.ph1 + TWO_PI * (x.df + FREQ_DEV) / FS * t - c - PI / 2; th2 = x.ph2 + TWO_PI * (x.df - FREQ_DEV) / FS * t - c - PI / 2; }
        else th1 = th2 = 0;
        th1 = std::remainder(th1, TWO_PI); th2 = std::remainder(th2, TWO_PI);
        skip = 3; release();
    }
    int skip = 0;
    bool differs(const Est& x) { const double d = df + 0.5 * (f1 + f2) * SYMBOL_RATE / TWO_PI; const double here = next - pt;
        return std::fabs(x.df - d) > (locked ? 200 : 60) || std::fabs(std::remainder(x.bnd - here, SPS)) > SPS / (locked ? 4 : 6); }
    void half() {                                       // a half-symbol sum is complete in h1[2], h2[2]
        if (pt == 4 && skip == 0) {                     // first half of k+1: symbol k and both its neighbours are known
            cd Y1 = h1[0] + h1[1], Y2 = h2[0] + h2[1]; const bool one = std::norm(Y1) > std::norm(Y2);
            const double pe = std::norm(one ? he1 + h1[0] : he2 + h2[0]), pl = std::norm(one ? h1[1] + h1[2] : h2[1] + h2[2]);
            const double terr = (pl - pe) / (pl + pe + 1e-12);
            tf = std::clamp(tf + 4.442e-5 * terr, -8e-4, 8e-4); adj = std::clamp(0.03332 * terr + tf, -.4, .4);
            Y1 *= std::polar(1.0, -th1); Y2 *= std::polar(1.0, -th2);
            cd& y = one ? Y1 : Y2; const double er = -y.real() * (y.imag() < 0 ? -1 : 1) / (std::abs(y) + 1e-12);
            (one ? f1 : f2) += 2e-4 * er; (one ? th1 : th2) += 0.01 * er; th1 += f1; th2 += f2;
            const double A = Xp + Y1.imag(), B = Yp + Y2.imag(); Xp = Y1.imag(); Yp = Y2.imag();
            const double g = (idx & 1) ? -1 : 1, n0 = A - g * B, n1 = A + g * B; idx++;
            auto bp = [](double a, double b) { return ((a < 0) != (b < 0) ? -1 : 1) * std::min(std::fabs(a), std::fabs(b)); };
            symbol(bp(n0, e0), bp(n1, e1)); e0 = n0; e1 = n1;
        }
        if (pt == 4 && skip) --skip;
        if (pt == 4) { he1 = h1[1]; he2 = h2[1]; }      // second half of k is the early half of k+1
        h1[0] = h1[1]; h1[1] = h1[2]; h2[0] = h2[1]; h2[1] = h2[2];
    }
    cd he1 = 0, he2 = 0;
    void sample(cd s) {
        acq(s);
        z[0] = z[1]; z[1] = z[2]; z[2] = z[3]; z[3] = s * std::polar(1.0, -phi);
        // z[2] is sample n-1; with cubic interpolation points lie between z[1] and z[2], one sample later
        const bool cu = P["cubic"];
        while (next + (cu ? 1 : 0) <= n) {
            const double f = next + (cu ? 1 : 0) - (n - 1); cd q;
            if (cu) { cd a = z[0], b = z[1], c = z[2], d = z[3]; q = b + 0.5*f*(c - a + f*(2.0*a - 5.0*b + 4.0*c - d + f*(3.0*(b - c) + d - a))); }
            else q = z[2] + f * (z[3] - z[2]);
            cd w = std::polar(1.0, -TWO_PI * lo / 32); lo = (lo + 1) & 31; a1 += q * w; a2 += q * std::conj(w); next += 1; ++pt;
            if (pt == 4 || pt == 8) { h1[2] = a1; h2[2] = a2; a1 = a2 = 0; half(); }
            if (pt == 8) { pt = 0; next += adj; adj = 0; }
        }
        ++n; phi = std::remainder(phi + TWO_PI * df / FS, TWO_PI);
        if (est_at >= 0 && n > est_at) { est_at = -1;
            if (P["dbg"]) fprintf(stderr, "t=%.4f found=%d str=%.1f df=%.1f tracking=%d locked=%d differs=%d\n", n / FS, est.found, est.str, est.df, tracking, locked, differs(est));
            if (est.found && (!tracking || differs(est))) { apply(est); tracking = true; }
            else if (!est.found && tracking) { tracking = false; release(); } }
    }
    // ---- framing ----
    static const int RING = 8192; double soft[2][RING]; long ns = 0; bool locked = false; int hyp = 0; long nx = 0; int misses = 0;
    struct C { long start; int h; }; std::deque<C> cand; FrameDecoder dec;
    void release() { locked = false; cand.clear(); ns0 = ns; }
    long ns0 = 0;
    double sync(int p, long st) { if (st - 24 < ns0) return 0; double c = 0, a = 0; for (int i = 0; i < 24; ++i) { double x = soft[p][(st - 24 + i) & (RING-1)]; c += ((SYNC_WORD >> (23 - i)) & 1) ? -x : x; a += std::fabs(x); } return a > 0 ? c / a : 0; }
    double go(long st, int h, std::array<uint8_t, FRAME_BYTES>& o) { static double x[ENCODED_BITS]; for (size_t i = 0; i < ENCODED_BITS; ++i) x[i] = (h & 1 ? -1 : 1) * soft[h >> 1][(st + i) & (RING-1)]; if (dec.decode(x, o) < 0) return 0; ++decodes; return dec.agreement(); }
    long decodes = 0, dropped = 0;
    void put(const std::array<uint8_t, FRAME_BYTES>& o) { for (auto b : o) printf("%02X", b); puts(""); }
    void look(long st) { for (int p = 0; p < 2; ++p) { double c = sync(p, st); if (std::fabs(c) >= 0.75) { if (cand.size() < P["cand"]) cand.push_back({st, 2 * p + (c < 0)}); else ++dropped; } } }
    void symbol(double d0, double d1) {
        if (!tracking) return;
        soft[0][ns & (RING-1)] = d0; soft[1][ns & (RING-1)] = d1; ++ns; std::array<uint8_t, FRAME_BYTES> o;
        if (locked) { if (ns < nx + (long)ENCODED_BITS) return;
            const double q = sync(hyp >> 1, nx) * (hyp & 1 ? -1 : 1), a = go(nx, hyp, o);
            if (q >= 0.70 || a >= 0.87) { put(o); nx += FRAME_SYMBOLS; return; }
            locked = false; for (long k = nx - 200; k < ns; ++k) look(k); }
        look(ns);
        while (!cand.empty() && ns >= cand.front().start + (long)ENCODED_BITS) { C c = cand.front(); cand.pop_front();
            if (go(c.start, c.h, o) >= 0.87) { put(o); locked = true; hyp = c.h; nx = c.start + FRAME_SYMBOLS; cand.clear(); return; } }
    }
};
int main(int c, char** v) {
    for (int i = 1; i < c; ++i) { char* e = strchr(v[i], '='); P[std::string(v[i], e - v[i])] = atof(e + 1); }
    static Rx r; std::vector<float> b(16384); size_t k;
    while ((k = fread(b.data(), 8, b.size() / 2, stdin)) > 0) for (size_t i = 0; i < k; ++i) r.sample(cd(b[2*i], b[2*i+1]));
    for (int i = 0; i < 4000; ++i) r.sample(0);
    fprintf(stderr, "decodes %ld, candidates dropped %ld\n", r.decodes, r.dropped);
}
