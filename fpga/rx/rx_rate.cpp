// complex float IQ on stdin at SPS samples per symbol -> decoded frames (hex) from the patched C++ receiver
#include "opv_demod.hpp"
#include <cstdio>
#include <cstdlib>
#include <vector>
int main(int c,char**v){ static CoherentChannelReceiver r; r.set_nominal_sps(atof(v[1])); std::vector<float> b(65536); size_t n;
  auto f=[&](const CoherentChannelReceiver::Frame& x){ for(auto q:x.bytes) printf("%02X",q); puts(""); };
  while((n=fread(b.data(),8,b.size()/2,stdin))>0){ std::vector<sample_t> s(n); for(size_t i=0;i<n;i++) s[i]=sample_t(b[2*i],b[2*i+1]); r.process(s.data(),n,f); } r.flush(f); }
