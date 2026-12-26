// The compact Opulent Voice receiver in the B210's FPGA.  This program never transmits.
//   opv_b210_rx IMAGE test < samples.i16        16-bit IQ, 8 samples/symbol, through the user registers: no radio involved.  Prints frames, then status and checksums (compare with rx_fix raw=1 sums=1)
//   opv_b210_rx IMAGE live FREQ GAIN SECONDS [ANT [FILE.i16]]     receive; FILE also saves the samples the FPGA saw
#include <uhd/types/wb_iface.hpp>
#include <uhd/usrp/multi_usrp.hpp>
#include <algorithm>
#include <chrono>
#include <complex>
#include <cstdio>
#include <string>
#include <vector>
typedef uint64_t u64;
int main(int c, char** v)
{
    if (c < 3) { fprintf(stderr, "usage: see the source\n"); return 2; }
    const std::string mode = v[2]; const double RATE = 433.6e3, MCR = 128 * RATE;
    auto u = uhd::usrp::multi_usrp::make(std::string("type=b200,enable_user_regs,fpga=") + v[1] + ",master_clock_rate=" + std::to_string(MCR));
    auto r = u->get_user_settings_iface(0);
    auto rd = [&](int a) { return r->peek64(8 * a); }; auto status = [&] { return rd(1); };
    u64 s = status(); if (s >> 56 != 0xC5) { fprintf(stderr, "this image has no receiver (status %016llx)\n", (unsigned long long)s); return 1; }
    uint32_t seen = 0; const auto t0 = std::chrono::steady_clock::now(); auto secs = [&] { return std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count(); };
    auto frames = [&] { s = status(); const uint32_t n = (uint32_t)s; if (n - seen > 3) { fprintf(stderr, "%u frames missed by the host\n", n - seen - 3); seen = n - 3; }
        while (seen != n) { ++seen; for (int w = 0; w < 17; ++w) { const u64 x = rd(128 + 32 * (seen & 3) + w); for (int k = 0; k < 8 && 8 * w + k < 134; ++k) printf("%02X", unsigned(x >> (8 * k)) & 255); } puts(""); fflush(stdout); } };
    auto report = [&] { s = status(); const double f = (int32_t)(uint32_t)rd(3) * RATE / 4294967296.0; fprintf(stderr, "%.1f s: frames %u, tracking %d, locked %d, samples lost %d, gain shift %d, carrier %+.0f Hz\n", secs(), (uint32_t)s, int(s >> 48) & 1, int(s >> 49) & 1, int(s >> 50) & 1, int(s >> 32) & 15, f); };
    if (mode == "test") {
        r->poke32(12, 3); int16_t q[2]; long n = 0; int idle = 0;
        while (idle < 4000) { if (fread(q, 4, 1, stdin) != 1) { q[0] = q[1] = 0; ++idle; } r->poke32(8, (uint32_t)(uint16_t)q[0] << 16 | (uint16_t)q[1]); if (++n % 4000 == 0) frames(); }
        for (int i = 0; i < 200; ++i) status();
        frames(); report(); fprintf(stderr, "checksums %016llX\n%ld samples in %.1f s\n", (unsigned long long)rd(2), n, secs()); r->poke32(12, 1); return 0;
    }
    if (c < 6) return 2;
    const double freq = atof(v[3]), gain = atof(v[4]), T = atof(v[5]);
    u->set_rx_antenna(c > 6 ? v[6] : "RX2"); u->set_rx_rate(RATE); u->set_rx_freq(uhd::tune_request_t(freq, 150e3)); u->set_rx_gain(gain); u->set_rx_bandwidth(400e3);
    fprintf(stderr, "clock %.4f MHz, rate %.1f, tuned %.0f, gain %.0f\n", u->get_master_clock_rate() / 1e6, u->get_rx_rate(), u->get_rx_freq(), u->get_rx_gain());
    FILE* fo = c > 7 ? fopen(v[7], "wb") : nullptr; auto st = u->get_rx_stream(uhd::stream_args_t("sc16", "sc16")); std::vector<std::complex<int16_t>> b(st->get_max_num_samps()); uhd::rx_metadata_t md; long over = 0;
    r->poke32(12, 1); uhd::stream_cmd_t cmd(uhd::stream_cmd_t::STREAM_MODE_START_CONTINUOUS); cmd.stream_now = true; st->issue_stream_cmd(cmd);
    double nextf = 0, nextr = 1; const double begin = secs();
    while (secs() - begin < T) { const size_t k = st->recv(b.data(), b.size(), md, 0.5); if (md.error_code == uhd::rx_metadata_t::ERROR_CODE_OVERFLOW) ++over; if (fo) fwrite(b.data(), 4, k, fo);
        const double t = secs() - begin; if (t > nextf) { frames(); nextf = t + 0.03; } if (t > nextr) { report(); nextr = t + 5; } }
    st->issue_stream_cmd(uhd::stream_cmd_t::STREAM_MODE_STOP_CONTINUOUS); frames(); report(); fprintf(stderr, "USB overflows %ld\n", over); if (fo) fclose(fo);
}
