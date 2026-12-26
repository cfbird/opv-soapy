// Test vectors built from ORI's own opv_codec.hpp / opv_demod.hpp.
//   gen N SEED | enc | soft ESN0_DB SEED | dec | cmp A B
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <complex>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <random>
#include <string>
#include <vector>
#include "opv_codec.hpp"
#ifdef WITH_DEC
namespace demod {          // both headers define the same constants
#include "opv_demod.hpp"
}
#endif
static int hx(char c){ return c<='9'?c-'0':(c|32)-'a'+10; }
static frame_t rd(const std::string&l){ frame_t f; for(size_t i=0;i<f.size();i++) f[i]=hx(l[2*i])<<4|hx(l[2*i+1]); return f; }
static void wr(const frame_t&f){ for(auto b:f) printf("%02X",b); puts(""); }
int main(int c,char**v){
  std::string m=v[1],l;
  if(m=="gen"){ std::mt19937 r(atoi(v[3])); for(int n=atoi(v[2]);n--;){ frame_t f; for(auto&b:f) b=r(); wr(f);} }
  else if(m=="enc") while(getline(std::cin,l)){ auto e=encode_frame(rd(l)); for(auto b:e) putchar('0'+b); puts(""); }
  else if(m=="soft"){ double es=atof(v[2]); std::mt19937 r(atoi(v[3])); std::normal_distribution<double> g(0,es>90?0:std::sqrt(.5*std::pow(10,-es/10)));
    while(getline(std::cin,l)){ for(int i=0;i<2144;i++){ double y=(l[i]=='1'?-1:1)+g(r); putchar('0'+std::clamp((int)std::floor(-y*3.5+4),0,7)); } puts(""); } }
#ifdef WITH_DEC
  else if(m=="dec"){ static demod::FrameDecoder d; while(getline(std::cin,l)){ uint8_t s[2144]; for(int i=0;i<2144;i++) s[i]=l[i]-'0'; std::array<uint8_t,134> o; d.decode_soft3(s,o); frame_t f; std::copy(o.begin(),o.end(),f.begin()); wr(f);} }
#endif
  else if(m=="cmp"){ std::ifstream A(v[2]),B(v[3]); std::string a,b; int n=0,ok=0; long e=0; while(getline(A,a)&&getline(B,b)){ n++; int d=0; auto x=rd(a),y=rd(b); for(int i=0;i<134;i++) d+=__builtin_popcount(x[i]^y[i]); ok+=!d; e+=d; }
    printf("%d of %d frames exact, bit error rate %.4f\n",ok,n,n?e/(1072.0*n):0); }
}
