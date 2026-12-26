// Send soft-value frames through the Opulent Voice decoder in the B210's FPGA.  Nothing is transmitted or received.
//   g++ -O2 -std=c++17 opv_b210_dec.cpp -o opv_b210_dec -luhd
//   ./opv_b210_dec usrp_b210_opv.bin < soft_frames > decoded      (one frame per line: 2144 digits 0..7 in, hex + path metric out)
#include <uhd/types/wb_iface.hpp>
#include <uhd/usrp/multi_usrp.hpp>
#include <chrono>
#include <cstdio>
#include <iostream>
#include <string>
#include <thread>
int main(int c, char** v)
{
    if (c < 2) { fprintf(stderr, "usage: %s image.bin [master_clock_hz]\n", v[0]); return 2; }
    auto u = uhd::usrp::multi_usrp::make(std::string("type=b200,enable_user_regs,fpga=") + v[1] + ",master_clock_rate=" + (c > 2 ? v[2] : "61.44e6"));
    auto r = u->get_user_settings_iface(0);
    auto status = [&] { return r->peek64(8); };
    r->poke32(12, 0);                                               // register 3: forget any partly written frame
    uint64_t s = status();
    if (s >> 56 != 0xA9) { fprintf(stderr, "this image has no decoder (status %016llx)\n", (unsigned long long)s); return 1; }
    fprintf(stderr, "decoder found, clock %.2f MHz\n", u->get_master_clock_rate() / 1e6);
    std::string l; long n = 0; const auto t0 = std::chrono::steady_clock::now();
    while (std::getline(std::cin, l)) {
        if (l.size() < 2144) { fprintf(stderr, "short line\n"); return 1; }
        const uint32_t before = (uint32_t)status();
        for (int w = 0; w < 268; ++w) { uint32_t x = 0; for (int k = 0; k < 8; ++k) x |= (uint32_t)(l[8 * w + k] - '0') << (4 * k); r->poke32(8, x); }
        int tries = 0;
        do { s = status(); if (++tries > 2000) { fprintf(stderr, "frame %ld: no answer (status %016llx)\n", n, (unsigned long long)s); return 1; } } while ((uint32_t)s != before + 1);
        uint8_t b[136];
        for (int w = 0; w < 17; ++w) { const uint64_t x = r->peek64(8 * (32 + w)); for (int k = 0; k < 8; ++k) b[8 * w + k] = x >> (8 * k); }
        for (int i = 0; i < 134; ++i) printf("%02X", b[i]);
        printf(" %u\n", (unsigned)(s >> 32) & 0xffff); ++n;
    }
    const double t = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
    fprintf(stderr, "%ld frames in %.1f s (%.1f per second)\n", n, t, n / t);
}
