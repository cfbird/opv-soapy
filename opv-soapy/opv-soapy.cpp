// opv-soapy: connects ORI's opv-modem (run as child processes) to any SoapySDR radio.
//
//   Interlocutor --UDP 57372--> opv-modem -t --> [this] --> transmitter
//   Interlocutor <--UDP 57373-- opv-modem -R <-- [this] <-- receiver
//
// Nothing is transmitted without --allow-tx.  Between transmissions the transmit stream is ended and closed.
// Device "sim" is a software channel (noise, frequency error) that needs no radio.
#include <SoapySDR/Device.hpp>
#include <SoapySDR/Errors.hpp>
#include <SoapySDR/Formats.hpp>
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <complex>
#include <condition_variable>
#include <csignal>
#include <cstring>
#include <deque>
#include <iostream>
#include <memory>
#include <mutex>
#include <random>
#include <string>
#include <sys/prctl.h>
#include <sys/wait.h>
#include <thread>
#include <unistd.h>
#include <vector>

using cf = std::complex<float>;
using Clock = std::chrono::steady_clock;
static constexpr double RATE = 2168000.0;          // 54200 baud x 40, what opv-modem uses
static constexpr size_t CHUNK = 4096;
static std::atomic<bool> stopping{false};

static void sleep_ms(int ms) { std::this_thread::sleep_for(std::chrono::milliseconds(ms)); }

// ------------------------------------------------------------------------------------------------------- queue
struct Queue {
    std::deque<cf> q; std::mutex m; std::condition_variable cv; size_t limit; uint64_t dropped = 0;
    explicit Queue(size_t l) : limit(l) {}
    void push(const cf *p, size_t n, bool wait) {
        std::unique_lock<std::mutex> l(m);
        if (wait) { while (q.size() + n > limit && !stopping) cv.wait_for(l, std::chrono::milliseconds(50)); }
        else if (q.size() + n > limit) { dropped += n; return; }
        q.insert(q.end(), p, p + n); cv.notify_all();
    }
    size_t pop(cf *p, size_t n, int ms) {
        std::unique_lock<std::mutex> l(m);
        cv.wait_for(l, std::chrono::milliseconds(ms), [&] { return !q.empty() || stopping; });
        n = std::min(n, q.size());
        std::copy(q.begin(), q.begin() + n, p); q.erase(q.begin(), q.begin() + n); cv.notify_all();
        return n;
    }
    size_t size() { std::lock_guard<std::mutex> l(m); return q.size(); }
};

// ------------------------------------------------------------------------------------------------------ radios
struct Radio {
    std::atomic<uint64_t> overruns{0}, underruns{0};
    virtual ~Radio() {}
    virtual int read(cf *p, size_t n) = 0;                          // samples, 0 = nothing yet, < 0 = error
    virtual void tx_begin() = 0;
    virtual void write(const cf *p, size_t n, bool last) = 0;
    virtual void tx_end() = 0;
};

struct SoapyRadio : Radio {
    std::shared_ptr<SoapySDR::Device> rx, tx; SoapySDR::Stream *rs = nullptr, *ts = nullptr;

    static void setup(SoapySDR::Device &d, int dir, double freq, double gain, const std::string &ant, const char *name) {
        auto g = d.getGainRange(dir, 0);
        if (gain > g.maximum()) throw std::runtime_error(std::string(name) + " gain is above this radio's maximum of " + std::to_string(g.maximum()));
        gain = std::max(gain, g.minimum());
        d.setGain(dir, 0, gain);                                    // first, so it never starts louder than asked
        d.setSampleRate(dir, 0, RATE);
        try { d.setBandwidth(dir, 0, RATE); } catch (...) {}
        d.setFrequency(dir, 0, freq);
        if (!ant.empty()) d.setAntenna(dir, 0, ant);
        d.setGain(dir, 0, gain);
        double r = d.getSampleRate(dir, 0), f = d.getFrequency(dir, 0);
        fprintf(stderr, "%s: %s, %.6f MHz, gain %.1f dB (range %.1f to %.1f), rate error %.2f ppm, antenna %s\n", name,
                d.getHardwareKey().c_str(), f / 1e6, d.getGain(dir, 0), g.minimum(), g.maximum(), (r / RATE - 1) * 1e6,
                d.getAntenna(dir, 0).c_str());
        if (std::fabs(r / RATE - 1) > 50e-6) throw std::runtime_error(std::string(name) + ": radio cannot run at 2.168 MS/s");
        if (std::fabs(f - freq) > 1000) throw std::runtime_error(std::string(name) + ": radio did not tune where asked");
    }
    SoapyRadio(const std::string &ra, const std::string &ta, double rf, double tf, double rg, double tg,
               const std::string &rant, const std::string &tant) {
        auto open = [](const std::string &a) { return std::shared_ptr<SoapySDR::Device>(SoapySDR::Device::make(a), [](SoapySDR::Device *d) { SoapySDR::Device::unmake(d); }); };
        if (!ra.empty()) rx = open(ra);
        if (!ta.empty()) tx = ta == ra ? rx : open(ta);
        if (rx) { setup(*rx, SOAPY_SDR_RX, rf, rg, rant, "receive"); rs = rx->setupStream(SOAPY_SDR_RX, SOAPY_SDR_CF32, {0}); }
        if (tx) { setup(*tx, SOAPY_SDR_TX, tf, tg, tant, "transmit"); ts = tx->setupStream(SOAPY_SDR_TX, SOAPY_SDR_CF32, {0}); }
        if (rx) rx->activateStream(rs);
    }
    ~SoapyRadio() override {
        if (rs) { rx->deactivateStream(rs); rx->closeStream(rs); }
        if (ts) { tx->deactivateStream(ts); tx->closeStream(ts); }
    }
    int read(cf *p, size_t n) override {
        void *b[] = {p}; int flags = 0; long long t = 0;
        int r = rx->readStream(rs, b, n, flags, t, 200000);
        if (r == SOAPY_SDR_OVERFLOW) { overruns++; return 0; }
        return r == SOAPY_SDR_TIMEOUT ? 0 : r;
    }
    void tx_begin() override { tx->activateStream(ts); }
    void write(const cf *p, size_t n, bool last) override {
        int stuck = 0;
        while (n && stuck < 10) {
            const void *b[] = {p}; int flags = last ? SOAPY_SDR_END_BURST : 0;
            int r = tx->writeStream(ts, b, n, flags, 0, 200000);
            if (r > 0) { p += r; n -= r; stuck = 0; }
            else if (r == SOAPY_SDR_UNDERFLOW) underruns++;
            else if (++stuck == 10) { std::cerr << "transmit: " << SoapySDR::errToStr(r) << ", samples lost\n"; underruns++; }
        }
    }
    void tx_end() override { tx->deactivateStream(ts); }
};

struct SimRadio : Radio {                                           // the air is in software; runs in real time
    Queue air{size_t(RATE / 20)}; std::mt19937 rng{1}; std::normal_distribution<float> gauss{0, 1};
    float noise; double step, phase = 0; Clock::time_point start = Clock::now(); uint64_t done = 0;
    std::atomic<bool> on{false}; uint64_t bursts = 0;
    SimRadio(double snr_db, double offset_hz) {                     // Es/N0 per channel symbol, signal amplitude 0.5
        noise = snr_db > 90 ? 1e-4f : float(0.5 * std::sqrt(40 / (2 * std::pow(10, snr_db / 10))));
        step = 2 * M_PI * offset_hz / RATE;
    }
    int read(cf *p, size_t n) override {
        std::this_thread::sleep_until(start + std::chrono::duration<double>(double(done + n) / RATE));
        std::vector<cf> s(n); size_t got = air.pop(s.data(), n, 0);
        if (on && got < n) underruns++;
        for (size_t i = 0; i < n; i++) {
            p[i] = 0.1f * (s[i] * cf(std::cos(phase), std::sin(phase)) + noise * cf(gauss(rng), gauss(rng)));   // 0.1: no clipping
            phase = std::remainder(phase + step, 2 * M_PI);
        }
        done += n; return int(n);
    }
    void tx_begin() override { bursts++; }
    void write(const cf *p, size_t n, bool last) override {
        air.push(p, n, true);
        on = !last && (on || air.size() > size_t(RATE / 50));
    }
    void tx_end() override { on = false; }
};

// ------------------------------------------------------------------------------------------------------ helper
static pid_t spawn(const std::vector<std::string> &args, int fd, bool child_reads) {
    pid_t p = fork();
    if (p == 0) {
        prctl(PR_SET_PDEATHSIG, SIGTERM);
        signal(SIGPIPE, SIG_DFL);
        setpgid(0, 0);
        dup2(fd, child_reads ? 0 : 1);
        if (child_reads) dup2(2, 1);
        for (int i = 3; i < 256; i++) close(i);
        std::vector<char *> a; for (auto &s : args) a.push_back(const_cast<char *>(s.c_str())); a.push_back(nullptr);
        execv(a[0], a.data()); perror(a[0]); _exit(127);
    }
    close(fd); return p;
}

static const char *HELP = R"(opv-soapy - run ORI's Opulent Voice modem on any SoapySDR radio
  --rx ARGS         receive radio, e.g. driver=bladerf or driver=uhd ("sim" = software channel, both directions)
  --tx ARGS         transmit radio (needs --allow-tx)
  --allow-tx        permit transmitting; you are responsible for licence, band, power and attenuation
  -f HZ | --rx-freq HZ, --tx-freq HZ       default 915e6
  --rx-gain DB (30), --tx-gain DB (0; below the radio's range means its minimum)
  --rx-ant NAME, --tx-ant NAME
  --rx-offset HZ    tune this far off and shift back in software, away from the centre spike (default 300e3)
  --rx-trim HZ      add to the receive frequency to cancel crystal error (the patched receiver finds +-5 kHz by itself)
  --tx-port N (57372), --rx-port N (57373) UDP ports towards Interlocutor
  --modem DIR       directory with opv-modem and opv-demod
  --sim-esn0 DB (20), --sim-offset HZ (0)  for "sim"
  --seconds N       stop by itself     -v  show the modem's messages
)";

int main(int argc, char **argv) try {
    std::string rx, tx, rant, tant, modem = "../build/opv-cxx-demod/bin"; bool allow = false, verbose = false;
    double rf = 915e6, tf = 915e6, rg = 30, tg = 0, off = 300e3, trim = 0, esn0 = 20, soff = 0, secs = 0; int tp = 57372, rp = 57373;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        auto val = [&]() -> std::string { if (++i >= argc) throw std::runtime_error(a + " needs a value"); return argv[i]; };
        auto num = [&] { std::string v = val(); size_t e; double d = std::stod(v, &e); if (e != v.size()) throw std::runtime_error(a + ": bad number " + v); return d; };
        if (a == "--rx") rx = val(); else if (a == "--tx") tx = val(); else if (a == "--allow-tx") allow = true;
        else if (a == "-f") rf = tf = num(); else if (a == "--rx-freq") rf = num(); else if (a == "--tx-freq") tf = num();
        else if (a == "--rx-gain") rg = num(); else if (a == "--tx-gain") tg = num();
        else if (a == "--rx-ant") rant = val(); else if (a == "--tx-ant") tant = val();
        else if (a == "--rx-offset") off = num(); else if (a == "--rx-trim") trim = num();
        else if (a == "--tx-port") tp = int(num()); else if (a == "--rx-port") rp = int(num());
        else if (a == "--modem") modem = val(); else if (a == "--sim-esn0") esn0 = num(); else if (a == "--sim-offset") soff = num();
        else if (a == "--seconds") secs = num(); else if (a == "-v") verbose = true;
        else { std::cerr << HELP; return a == "-h" || a == "--help" ? 0 : 2; }
    }
    bool sim = rx == "sim" || tx == "sim";
    if (sim) { rx = tx = "sim"; off = 0; }
    if (rx.empty() && tx.empty()) { std::cerr << HELP; return 2; }
    if (!tx.empty() && !sim && !allow) throw std::runtime_error("--tx transmits; add --allow-tx if that is really wanted");
    if (std::fabs(off) > 700e3) throw std::runtime_error("--rx-offset must be within +-700 kHz");
    for (const char *b : {"/opv-modem", "/opv-demod"}) if (access((modem + b).c_str(), X_OK)) throw std::runtime_error("missing " + modem + b);

    signal(SIGPIPE, SIG_IGN);
    for (int s : {SIGINT, SIGTERM}) signal(s, [](int) { stopping = true; });

    std::unique_ptr<Radio> radio;
    SimRadio *sr = nullptr;
    if (sim) radio.reset(sr = new SimRadio(esn0, soff));
    else radio.reset(new SoapyRadio(rx, tx, rf + trim + off, tf, rg, tg, rant, tant));

    std::vector<std::thread> threads; std::vector<pid_t> kids;
    Queue rxq{size_t(RATE / 2)}, txq{size_t(RATE / 2)};
    std::atomic<float> level{0}, peak{0}; std::atomic<uint64_t> bursts{0}, starved{0}; std::atomic<bool> keyed{false}, failed{false};

    if (!rx.empty()) {
        int p[2]; if (pipe(p)) throw std::runtime_error("pipe");
        std::vector<std::string> a = {modem + "/opv-modem", "-R", "-r", std::to_string(rp), "-d", modem + "/opv-demod"};
        a.push_back(verbose ? "-v" : "-q");
        kids.push_back(spawn(a, p[0], true));
        int fd = p[1];
        threads.emplace_back([&, fd] {                              // samples to the demodulator
            std::vector<cf> b(CHUNK); std::vector<int16_t> o(2 * CHUNK);
            while (!stopping) {
                size_t n = rxq.pop(b.data(), CHUNK, 100);
                for (size_t i = 0; i < n; i++) {
                    o[2 * i] = int16_t(std::lrint(std::clamp(b[i].real(), -1.f, 1.f) * 32767));
                    o[2 * i + 1] = int16_t(std::lrint(std::clamp(b[i].imag(), -1.f, 1.f) * 32767));
                }
                for (size_t w = 0; w < 4 * n;) {
                    ssize_t r = ::write(fd, reinterpret_cast<char *>(o.data()) + w, 4 * n - w);
                    if (r <= 0) { if (!stopping) { std::cerr << "receive modem stopped\n"; failed = stopping = true; } break; }
                    w += size_t(r);
                }
            }
            close(fd);
        });
        threads.emplace_back([&] {                                  // radio to queue: remove DC, shift back, meter
            std::vector<cf> b(CHUNK); cf dc = 0; const float k = 1e-4f;
            std::complex<double> nco = 1, step = std::polar(1.0, 2 * M_PI * off / RATE);
            while (!stopping) {
                int n = radio->read(b.data(), CHUNK);
                if (n < 0) { std::cerr << "receive: " << SoapySDR::errToStr(n) << "\n"; failed = stopping = true; break; }
                float e = 0, pk = 0;
                for (int i = 0; i < n; i++) {
                    pk = std::max(pk, std::max(std::fabs(b[i].real()), std::fabs(b[i].imag())));
                    if (off != 0) { dc += k * (b[i] - dc); b[i] = (b[i] - dc) * cf(nco); nco *= step; }
                    e += std::norm(b[i]);
                }
                nco /= std::abs(nco);
                if (n) { level = level * 0.95f + 0.05f * e / n; peak = std::max(peak.load(), pk); rxq.push(b.data(), size_t(n), false); }
            }
        });
    }
    if (!tx.empty()) {
        int p[2]; if (pipe(p)) throw std::runtime_error("pipe");
        std::vector<std::string> a = {modem + "/opv-modem", "-t", "-p", std::to_string(tp), "-L", "150"};
        a.push_back(verbose ? "-v" : "-q");
        kids.push_back(spawn(a, p[1], false));
        int fd = p[0];
        threads.emplace_back([&, fd] {                              // modulator to queue
            std::vector<char> raw(4 * CHUNK); std::vector<cf> b(CHUNK); size_t have = 0;
            while (!stopping) {
                ssize_t r = ::read(fd, raw.data() + have, raw.size() - have);
                if (r <= 0) { if (!stopping) { std::cerr << "transmit modem stopped\n"; failed = stopping = true; } break; }
                have += size_t(r); size_t n = have / 4; auto *s = reinterpret_cast<int16_t *>(raw.data());
                for (size_t i = 0; i < n; i++) b[i] = cf(s[2 * i], s[2 * i + 1]) / 32768.f;
                txq.push(b.data(), n, true);
                std::memmove(raw.data(), raw.data() + 4 * n, have - 4 * n); have -= 4 * n;
            }
        });
        threads.emplace_back([&] {                                  // queue to radio, one burst per transmission
            std::vector<cf> b(CHUNK), next(CHUNK);
            while (!stopping) {
                size_t n = txq.pop(b.data(), CHUNK, 100);
                if (!n) continue;
                // the modem starts each transmission with silence; a loud first sample means we ran dry in the middle
                if (std::abs(b[0]) > 0.1f) starved++;
                for (int i = 0; i < 50 && txq.size() < size_t(RATE * 0.12) && !stopping; i++) sleep_ms(2);
                radio->tx_begin(); keyed = true; bursts++;
                while (n) {                                         // one chunk is held back so the last can be marked
                    size_t m = stopping ? 0 : txq.pop(next.data(), CHUNK, 1);
                    radio->write(b.data(), n, m == 0);
                    std::swap(b, next); n = m;
                }
                sleep_ms(100);                                      // let the radio play out what it holds
                radio->tx_end(); keyed = false;
            }
        });
    }
    fprintf(stderr, "running: %s%s\n", rx.empty() ? "" : "receive ", tx.empty() ? "(cannot transmit)" : sim ? "simulated transmit" : "TRANSMIT ENABLED");
    auto t0 = Clock::now(), last = t0;
    while (!stopping) {
        sleep_ms(100);
        for (pid_t k : kids) { int st; if (!stopping && waitpid(k, &st, WNOHANG) == k) { std::cerr << "a modem process exited\n"; failed = stopping = true; } }
        auto now = Clock::now();
        if (secs > 0 && now - t0 > std::chrono::duration<double>(secs)) stopping = true;
        if (now - last > std::chrono::seconds(5) || stopping) {
            last = now;
            fprintf(stderr, "level %.1f dBFS peak %.2f | overruns %llu dropped %llu | bursts %llu starved %llu underruns %llu%s\n",
                    10 * std::log10(level + 1e-12f), peak.exchange(0), (unsigned long long)radio->overruns, (unsigned long long)rxq.dropped,
                    (unsigned long long)bursts, (unsigned long long)starved, (unsigned long long)radio->underruns, keyed ? " | ON AIR" : "");
        }
    }
    for (pid_t k : kids) kill(-k, SIGTERM);
    rxq.cv.notify_all(); txq.cv.notify_all();
    for (auto &t : threads) t.join();
    radio.reset();                                                  // ends the transmit stream and closes the radio
    for (pid_t k : kids) { for (int i = 0; i < 20 && waitpid(k, nullptr, WNOHANG) == 0; i++) sleep_ms(50); kill(-k, SIGKILL); }
    return failed ? 1 : 0;
} catch (const std::exception &e) { std::cerr << "error: " << e.what() << "\n"; return 1; }
