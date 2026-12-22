// Deterministic synthetic frame. No camera photographs or real EXIF are required.
#include "codec.cpp"
#include <cassert>
#include <fstream>
#include <iostream>

static std::string le(unsigned n,int bytes=4){
    auto result=be(n,bytes);
    std::reverse(result.begin(),result.end());
    return result;
}

static std::string fixture(){
    // Minimal little-endian TIFF, model at offset 38, Exif IFD at 47.
    auto tiff="II*\0"s+le(8);
    auto exif=tiff+le(2,2)+le(0x110,2)+le(2,2)+le(9)+le(38)
             +le(0x8769,2)+le(4,2)+le(1)+le(47)+le(0)+"Sigma BF\0"s
             +le(1,2)+le(0xa001,2)+le(3,2)+le(1)+le(1)+le(0);
    auto start=soi+seg(0xe1,"Exif\0\0"s+exif);
    auto pixels=[](int w,int h){
        Pixels p{w,h,std::vector<uint8_t>(size_t(w)*h*3)};
        for(size_t i=0;i<p.rgb.size();i++)p.rgb[i]=uint8_t((i/7+i/89)%256);
        return encode(p);
    };
    auto primary=pixels(800,536).substr(2);
    auto small=pixels(32,24);
    auto gain=soi+gainHeader(0,2,2)+pixels(400,268).substr(2);
    auto mp=tiff+le(1,2)+le(0xb002,2)+le(7,2)+le(48)+le(26)+le(0);
    const unsigned offset=start.size()+8;
    const unsigned size=offset+mp.size()+48+primary.size();
    auto item=[](unsigned type,unsigned length,unsigned rel){
        return le(type)+le(length)+le(rel)+le(0);
    };
    mp+=item(0x30000,size,0);
    mp+=item(0x10002,small.size(),size-offset);
    mp+=item(0x50000,gain.size(),size-offset+small.size());
    return start+seg(0xe2,"MPF\0"s+mp)+primary+small+gain;
}

template<class F> static void mustReject(F action){
    try { action(); }
    catch(const Unsupported&) { return; }
    assert(false && "Invalid camera input was accepted");
}

int main(int argc,char** argv){
    const auto input=fixture();
    if(argc==2){
        std::ofstream f(argv[1],std::ios::binary);
        f.write(input.data(),input.size());
        assert(f.good());
    }
    auto src=parse(input);
    const auto primary=headers(src.base);
    const auto aux=headers(src.map);
    assert(dimensions(primary).w==800 && dimensions(aux).w==400);
    for(auto n:{size_t(0),size_t(1),size_t(4),src.base.size(),input.size()-1})
        mustReject([&]{parse(V(input).substr(0,n));});
    auto invalid=input;
    auto frame=std::find_if(aux.begin(),aux.end(),[](auto s){return s.marker==0xc0;});
    assert(frame!=aux.end());
    invalid[frame->payload.data()-input.data()+4]^=1;
    mustReject([&]{parse(invalid);});
    auto many=soi;
    for(int i=0;i<2049;i++)many+=seg(0xfe,"");
    mustReject([&]{headers(many+seg(0xda,""));});
    std::string oversize="\x08\xff\xff\xff\xff"s;
    mustReject([&]{dimensions({Segment{0xc0,0,oversize}});});

    SigmaLive cache;
    SigmaRequest live{};
    live.cache=&cache;
    SigmaRequest single{};
    single.parallel=1;
    for(auto mode:{GainMode::Highlight,GainMode::Mono,GainMode::Color}){
        auto run=[&](SigmaRequest* request,int blur=0,int ev=0){
            return exportPhoto(input,"test profile",mode,blur,ev,nullptr,nullptr,request);
        };
        const auto ref=run(nullptr);
        assert(run(&single)==ref);
        assert(run(&live)==ref);
        assert(bool(cache.warm)==(mode!=GainMode::Color));
        for(int strength:{0,1,40,100})assert(run(nullptr,strength,3)==run(&single,strength,3));
    }
    single.pulse=[](void*,const void*,size_t){return 0;};
    bool stopped=false;
    try {exportPhoto(input,"test profile",GainMode::Mono,0,0,nullptr,nullptr,&single);}
    catch(const LiveCancelled&){stopped=true;}
    assert(stopped);
    std::cout<<"Verified header limits, gain dimensions, cancellation and byte-identical rendering.\n";
}
