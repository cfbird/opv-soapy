// Whole-number model of the compact FPGA receiver.  This is the reference for the VHDL: every value here has a register or RAM there.
// stdin: complex float IQ, 8 samples/symbol (scaled by amp= to 16 bits), or 16-bit IQ with raw=1.   stdout: frames (hex).
// dump=N writes debug lines to stderr: 1 estimates, 2 frames, 8 everything in the testbench's format.   Shares no code with ORI's modem.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <vector>
typedef int64_t I; typedef uint32_t U;
static std::map<std::string, double> P = {{"amp",2000},{"raw",0},{"dump",0},{"dec",4},{"lat",128},{"agr",223},{"late",0}};
static int DEC, NF, LG;                                 // points summed after squaring, FFT size
static I S[1024];                                       // sine table, 12 bits
static I sn(U k) { return S[k & 1023]; }
static I cs(U k) { return S[(k + 256) & 1023]; }
static I sat(I x, I m) { return x > m ? m : x < -m ? -m : x; }
static I rs(I x, int n) { return (x + (I(1) << (n - 1))) >> n; }     // rounding shift
static I iabs(I x) { return x < 0 ? -x : x; }
static int lg2(I x) { int n = -1; while (x > 0) { x >>= 1; ++n; } return n; }
struct CI { I r, i; };
static CI operator+(CI a, CI b) { return {a.r + b.r, a.i + b.i}; }
static I nrm(CI a) { return a.r * a.r + a.i * a.i; }
static CI rotm(CI a, U k, int sh) { I c = cs(k), s = sn(k); return { rs(a.r * c + a.i * s, sh), rs(a.i * c - a.r * s, sh) }; }   // a * exp(-j 2 pi k/1024)
static I maxabs = 0;

// angle of (x,y) as a 16-bit fraction of a turn, CORDIC with 14 steps
static I cordic(I x, I y) {
    static I at[14]; if (!at[0]) for (int i = 0; i < 14; ++i) at[i] = llround(atan(ldexp(1, -i)) / (2 * M_PI) * 65536);
    auto fits = [&](I m) { return x < m && x >= -m && y < m && y >= -m; };          // one bit at a time, as the hardware does it
    while (!fits(131072)) { x >>= 1; y >>= 1; } for (int n = 0; n < 40 && fits(65536); ++n) { x <<= 1; y <<= 1; }
    I a = 0; if (x < 0) { x = -x; y = -y; a = 32768; }
    for (int i = 0; i < 14; ++i) { I dx = y >> i, dy = x >> i; if (y >= 0) { x += dx; y -= dy; a += at[i]; } else { x -= dx; y += dy; a -= at[i]; } }
    return a & 65535;
}

struct Fix {
    U H1 = 0, H2 = 0;                                   // checksums as in b210/opv_rx_b210.vhd
    static void mix(U& h, U x) { h = (h << 1 | h >> 31) ^ x; }
    // ---- input gain: y = 12 bits, shift changes only between acquisition blocks ----
    int sh = 6; I mag = 0;
    // ---- acquisition ----   (dec=4, FFT 2048.  dec=8 with FFT 1024 aliases the preamble's other lines onto the wrong offset: first frames get lost)
    static const int BLK = 1084 * 8;
    int an = 0, wait = 0; CI v{0,0}, au{0,0}, ad{0,0}; I e = 0; std::vector<CI> up, dn; bool found = false; I ebin = 0, eang = 0, strength = 0;
    void fft(std::vector<CI>& a) {                      // radix 2, halves at every stage, 18-bit data
        for (int i = 0; i < NF; ++i) { int j = 0; for (int b = 0; b < LG; ++b) j |= ((i >> b) & 1) << (LG - 1 - b); if (i < j) std::swap(a[i], a[j]); }
        for (int st = 0; st < LG; ++st) { int h = 1 << st; for (int k = 0; k < NF / 2; ++k) { int lo = k & (h - 1), i = ((k >> st) << (st + 1)) | lo, j = i + h;
            CI b = rotm(a[j], (U(lo) << (10 - st)) >> 1, 11), c = a[i]; a[i] = { rs(c.r + b.r, 1), rs(c.i + b.i, 1) }; a[j] = { rs(c.r - b.r, 1), rs(c.i - b.i, 1) };
            maxabs = std::max({maxabs, iabs(a[i].r), iabs(a[i].i), iabs(a[j].r), iabs(a[j].i)}); } }
    }
    bool acq(CI y, CI x) {                              // true when a block has been evaluated
        mag += iabs(x.r) + iabs(x.i); v = v + y;
        if (an & 1) { CI q = { rs(v.r * v.r - v.i * v.i, 8), rs(2 * v.r * v.i, 8) }; v = {0,0}; const int i = an >> 1; e += nrm(q);
            CI a = rotm(q, U(i & 7) << 7, 11), b = rotm(q, U(-i & 7) << 7, 11); au = au + a; ad = ad + b;
            if (i % DEC == DEC - 1) { const int g = DEC == 8 ? 4 : 3; up.push_back({ sat(rs(au.r, g), 131071), sat(rs(au.i, g), 131071) }); dn.push_back({ sat(rs(ad.r, g), 131071), sat(rs(ad.i, g), 131071) }); au = ad = {0,0}; } }
        if (++an < BLK) return false;
        an = 0; up.resize(NF, {0,0}); dn.resize(NF, {0,0}); fft(up); fft(dn);
        const int R = 378; I best = -1; for (int k = -R; k <= R; ++k) { I p = nrm(up[k & (NF-1)]) + nrm(dn[k & (NF-1)]); if (p > best) { best = p; ebin = k; } }
        CI A = up[ebin & (NF-1)], B = dn[ebin & (NF-1)];
        // sum = FFT value * 2^(g+LG); compare |sum|^2 with 22 e, both divided by 2^24
        const int g = 2 * ((DEC == 8 ? 4 : 3) + LG) - 24; const I et = e >> 24;
        strength = et ? (best << g) / et : 0; found = (best << g) >= 22 * et && (std::min(nrm(A), nrm(B)) << g) >= 5 * et && et >= 64;       // et >= 64: below that only rounding is left of the signal
        eang = cordic(rs(B.r * A.r + B.i * A.i, 8), rs(B.i * A.r - B.r * A.i, 8));      // B * conj(A): timing, in turns of 8 samples
        up.clear(); dn.clear(); e = 0; return true;
    }
    // ---- carrier removal, interpolation to 8 points/symbol, half-symbol sums ----
    static const I ONE = I(1) << 28;                    // one sample; the 'time to next point' has 28 fraction bits
    U phi = 0; I inc = 0; CI zp{0,0}; I tn = ONE; int pt = 0; U lo = 0; CI a1{0,0}, a2{0,0}, h1[3] = {}, h2[3] = {}, e1{0,0}, e2{0,0};
    I tf = 0, adj = 0, f1 = 0, f2 = 0; U th1 = 0, th2 = 0; I Xp = 0, Yp = 0, n0p = 0, n1p = 0; bool odd = false; int skip = 0; bool tracking = false;
    void half() {
        if (pt == 4) {
            if (skip) --skip; else {
                CI Y1 = h1[0] + h1[1], Y2 = h2[0] + h2[1]; const bool one = nrm(Y1) > nrm(Y2);
                const I pe = nrm(one ? e1 + h1[0] : e2 + h2[0]) >> 10, pl = nrm(one ? h1[1] + h1[2] : h2[1] + h2[2]) >> 10, den = pe + pl;
                const I tq = den ? (iabs(pl - pe) << 12) / den : 0, terr = pl < pe ? -tq : tq;           // 12 fraction bits
                tf = sat(tf + 3 * terr, 214748); adj = terr * 2176 + tf;                                  // 17/512 and 3/65536
                CI r1 = rotm(Y1, th1 >> 22, 11), r2 = rotm(Y2, th2 >> 22, 11); const CI y = one ? r1 : r2;
                const I mx = std::max(iabs(y.r), iabs(y.i)), mn = std::min(iabs(y.r), iabs(y.i)), m = mx + (mn >> 2) + (mn >> 3);
                const I cq = m ? (iabs(y.r) << 10) / m : 0, ce = ((y.r < 0) != (y.i < 0)) ? cq : -cq;     // -re * sign(im) / |y|, 10 fraction bits
                if (one) { f1 = sat(f1 + ce * 128, I(1) << 27); th1 += U(ce * 6144); } else { f2 = sat(f2 + ce * 128, I(1) << 27); th2 += U(ce * 6144); }
                th1 += U(f1); th2 += U(f2);
                const I A = Xp + r1.i, B = Yp + r2.i; Xp = r1.i; Yp = r2.i; const I n0 = odd ? A + B : A - B, n1 = odd ? A - B : A + B; odd = !odd;
                auto bp = [](I a, I b) { I m = std::min(iabs(a), iabs(b)); return sat(rs((a < 0) != (b < 0) ? -m : m, 6), 127); };
                const I s0 = bp(n0, n0p), s1 = bp(n1, n1p); n0p = n0; n1p = n1; symbol(s0, s1);
            }
            e1 = h1[1]; e2 = h2[1];
        }
        h1[0] = h1[1]; h1[1] = h1[2]; h2[0] = h2[1]; h2[1] = h2[2];
    }
    int gap = 0;
    // The chip needs time to decode, so a new lock reaches decide() a little later there.  late=N imitates that: N samples.
    I now = 0, lockt = 0; bool lk() { return locked && now - lockt >= I(P["late"]); }
    void sample(I xr, I xi) {
        ++now;
        auto gain = [&](I x) { return sat((x << 7) >> sh, 2047); };
        const CI y = { gain(xr), gain(xi) };
        const CI z = rotm(y, phi >> 22, 11);
        while (tn <= ONE) {                             // points between the previous sample (0) and this one (ONE)
            const I f = tn >> 20; const CI q = { zp.r + ((f * (z.r - zp.r)) >> 8), zp.i + ((f * (z.i - zp.i)) >> 8) };
            const I c = cs(lo << 5), s = sn(lo << 5); lo = (lo + 1) & 31;
            const I rc = q.r * c, is = q.i * s, ic = q.i * c, rsn = q.r * s;
            a1 = a1 + CI{ rc + is, ic - rsn }; a2 = a2 + CI{ rc - is, ic + rsn }; ++pt; tn += ONE;
            if (pt == 4 || pt == 8) { h1[2] = { rs(a1.r, 11), rs(a1.i, 11) }; h2[2] = { rs(a2.r, 11), rs(a2.i, 11) }; a1 = a2 = {0,0}; half(); }
            if (pt == 8) { pt = 0; tn += adj; adj = 0; }
        }
        tn -= ONE; zp = z; phi += U(inc);
        // the acquisition pauses while it evaluates a block (lat symbols); gap also counts samples since the block began, for the timing
        if (gap) { if (--gap == 0) decide(); }
        else if (acq(y, {xr, xi})) gap = 1 + 8 * int(P["lat"]);
    }
    void decide() {
        // a boundary lies at block start + 1/2 + 8*eang (mod 8).  BLK and the pause are multiples of 8, so
        // relative to the last sample of the block the start is -7 (mod 8), and one more sample has passed.
        // The first of a symbol's 8 points belongs half a sample after the boundary, so that the points are centred in the symbol.
        const I bnd = (eang * (ONE >> 13) + ONE) & (8 * ONE - 1);                       // first point of a symbol, from the present sample, modulo 8
        const I here = (tn - pt * ONE) & (8 * ONE - 1); I dt = (bnd - here) & (8 * ONE - 1); if (dt >= 4 * ONE) dt -= 8 * ONE;
        const I dfq = ebin * 131072 - (inc + ((f1 + f2) >> 4));
        const bool diff = iabs(dfq) > (lk() ? 1981053 : 594316) || iabs(dt) > (lk() ? 2 * ONE : 4 * ONE / 3);
        mix(H1, 1u << 29 | U(found) << 28 | U(found && (!tracking || diff)) << 27 | (U(ebin) & 2047) << 16 | U(eang));
        if (int(P["dump"]) & 8) fprintf(stderr, "E %d %ld %ld %d\n", found, (long)ebin, (long)eang, found && (!tracking || diff));
        if (int(P["dump"]) & 1) fprintf(stderr, "E found %d str %ld bin %ld ang %ld sh %d dt %.3f trk %d lock %d apply %d\n", found, (long)strength, (long)ebin, (long)eang, sh, dt / double(ONE), tracking, locked, found && (!tracking || diff));
        if (found && (!tracking || diff)) {
            inc = ebin * 131072; tn = bnd; if (tn == 0) tn = 8 * ONE; pt = 0; lo = 0; a1 = a2 = {0,0}; tf = adj = f1 = f2 = 0; skip = 3; tracking = true; release();
        } else if (!found && tracking) { tracking = false; release(); }
        int s = lg2(mag) - 15; s = s < 0 ? 0 : s > 14 ? 14 : s; if (!lk() || std::abs(s - sh) > 1) sh = s; mag = 0;
    }
    // ---- framing: two soft streams in a RAM ring ----
    static const int RING = 4096; int8_t soft[2][RING] = {}; U ns = 0, since = 0; bool locked = false; int hyp = 0; U nx = 0; bool nxsync = false; int miss = 0;
    struct C { U st; int h; }; std::vector<C> cand; long dropped = 0, frames = 0, seen = 0;
    void release() { locked = false; cand.clear(); since = 0; }
    void symbol(I s0, I s1) {
        if (!tracking) return;
        mix(H1, 0x53000000u | (U(s0) & 255) << 8 | (U(s1) & 255)); soft[0][ns & (RING-1)] = s0; soft[1][ns & (RING-1)] = s1; ++ns; if (since < 24) ++since;
        if (int(P["dump"]) & 8) fprintf(stderr, "S %ld %ld\n", (long)s0, (long)s1);
        if (since == 24) {                              // both matches are measured against the stronger stream: the wrong parity is weak and gives many false ones
            I c[2] = {}, a[2] = {}; for (int p = 0; p < 2; ++p) for (int i = 0; i < 24; ++i) { I x = soft[p][(ns - 24 + i) & (RING-1)]; c[p] += ((0x02B8DB >> (23 - i)) & 1) ? -x : x; a[p] += iabs(x); }
            const I am = std::max(a[0], a[1]);
            for (int p = 0; p < 2; ++p) if (am && 4 * iabs(c[p]) >= 3 * am && (!locked || I(int32_t(ns - nx)) >= -200)) { ++seen; if (cand.size() < 16) cand.push_back({ns, 2 * p + (c[p] < 0)}); else ++dropped; }
            if (locked && ns == nx) nxsync = am && 64 * (hyp & 1 ? -c[hyp >> 1] : c[hyp >> 1]) >= 45 * am;
        }
        std::vector<uint8_t> o; I ag;
        if (locked && ns == nx + 2144) {
            ag = decode(nx, hyp, o);
            // A frame shifted by 8, 16, 24, 128, 136 or 144 symbols is nearly a codeword too and passes the decoder's test.
            // Without a sync word three times running, search again: the right position is among the candidates.
            miss = nxsync ? 0 : miss + 1;
            mix(H2, U(ag) << 31 | U(nxsync || (ag && miss < 3)) << 30 | dsum); if (nxsync || (ag && miss < 3)) { put(o); nx += 2168; cand.clear(); } else locked = false;
        }
        while (!locked && !cand.empty() && ns - cand[0].st >= 2144 && ns - cand[0].st < 0x80000000u) { C c = cand[0]; cand.erase(cand.begin());
            const bool ok = decode(c.st, c.h, o); mix(H2, U(ok) << 31 | U(ok) << 30 | dsum); if (ok) { put(o); locked = true; lockt = now; miss = 0; hyp = c.h; nx = c.st + 2168; cand.clear(); } }
    }
    void put(const std::vector<uint8_t>& o) { ++frames; for (auto b : o) printf("%02X", b); puts(""); }
    // ---- frame decoder: scale to 3 bits, tail-biting Viterbi (48 extra steps at each end), remove the randomizer ----
    std::vector<uint64_t> D = std::vector<uint64_t>(1168);
    U dsum = 0;
    bool decode(U st, int h, std::vector<uint8_t>& o) {
        auto rd = [&](int i) { return I(soft[h >> 1][(st + i) & (RING-1)]); };
        I sum = 0; for (int i = 0; i < 2144; ++i) sum += iabs(rd(i));
        const I R = (I(7504) << 14) / std::max<I>(sum, 2144);
        I m[64] = {}, w[64]; I weight = 0; int row = 64, col = 0;
        for (int t = 0; t < 1168; ++t) {
            I q[2]; for (int k = 0; k < 2; ++k) { const int pos = (67 * col + row) ^ 7; I x = rd(pos) * (h & 1 ? -1 : 1); I n = ((I(4) << 14) - x * R) >> 14; q[k] = n < 0 ? 0 : n > 7 ? 7 : n; if (t >= 48 && t < 1120) weight += iabs(2 * q[k] - 7);
                if (++col == 32) { col = 0; if (++row == 67) row = 0; } }
            for (int s = 0; s < 64; ++s) { I b[2]; for (int j = 0; j < 2; ++j) { const int pr = (s >> 1) | (j << 5), in = s & 1; auto d = [&](int k) { return (pr >> (k - 1)) & 1; };
                    const int g1 = in ^ d(1) ^ d(2) ^ d(3) ^ d(6), g2 = in ^ d(2) ^ d(3) ^ d(5) ^ d(6); b[j] = m[pr] + (g1 ? 7 - q[0] : q[0]) + (g2 ? 7 - q[1] : q[1]); }
                w[s] = std::min(b[0], b[1]); if (b[1] < b[0]) D[t] |= uint64_t(1) << s; else D[t] &= ~(uint64_t(1) << s); }
            memcpy(m, w, sizeof m);
        }
        int s = 0; for (int i = 1; i < 64; ++i) if (m[i] < m[s]) s = i;
        const I metric = m[s]; // As in the C++ receiver: the metric includes the extra steps, weight and 7*2144 do not.  That widens the gap to wrong alignments.
        const bool good = (7 * 2144 - 2 * metric) * 256 >= I(P["agr"]) * weight;
        o.clear(); unsigned l = 0xFF, b = 0; int n = 0;
        for (int t = 1167; t >= 48; --t) { const int bit = s & 1; s = (s >> 1) | (int((D[t] >> s) & 1) << 5); if (t >= 1120) continue;
            b |= bit << n; if (++n == 8) { unsigned r = 0; for (int k = 0; k < 8; ++k) { r = r << 1 | (l >> 7 & 1); l = (l << 1 | ((l >> 7 ^ l >> 6 ^ l >> 4 ^ l >> 2) & 1)) & 255; } o.push_back(b ^ r); b = n = 0; } }
        dsum = U(metric) << 16 | U(h) << 14 | U(weight);
        if (int(P["dump"]) & 8) fprintf(stderr, "F %u %d %ld %ld %d\n", st & 65535, h, (long)metric, (long)weight, good);
        if (int(P["dump"]) & 2) fprintf(stderr, "F start %u hyp %d metric %ld weight %ld agreement %.3f good %d\n", st, h, (long)metric, (long)weight, (7 * 2144 - 2 * metric) / double(weight), good);
        return good;
    }
};
int main(int c, char** v) {
    for (int i = 1; i < c; ++i) { char* e = strchr(v[i], '='); P[std::string(v[i], e - v[i])] = atof(e + 1); }
    DEC = P["dec"]; NF = DEC == 8 ? 1024 : 2048; LG = DEC == 8 ? 10 : 11; if (DEC != 8 && DEC != 4) return 1;
    for (int i = 0; i < 1024; ++i) S[i] = llround(2047 * sin(2 * M_PI * i / 1024));
    static Fix r; const double A = P["amp"];
    if (P["raw"]) { int16_t s[2]; while (fread(s, 4, 1, stdin) == 1) r.sample(s[0], s[1]); }
    else { float s[2]; auto q = [&](float x) { return I(std::clamp(std::lrint(x * A), -32767l, 32767l)); }; while (fread(s, 8, 1, stdin) == 1) r.sample(q(s[0]), q(s[1])); }
    for (int i = 0; i < 4000; ++i) r.sample(0, 0);
    if (P["sums"]) fprintf(stderr, "checksums %08X%08X\n", r.H2, r.H1);
    if (int(P["dump"]) & 7) fprintf(stderr, "candidates %ld, dropped %ld, frames %ld, largest FFT value %ld\n", r.seen, r.dropped, r.frames, (long)maxabs);
}
