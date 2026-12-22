#include "Bridge.h"
#include <dispatch/dispatch.h>
#include <mutex>
#include <exception>
#include <turbojpeg.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <iomanip>
#include <limits>
#include <memory>
#include <sstream>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

using namespace std::string_literals;
using V=std::string_view;
struct Unsupported : std::runtime_error { using runtime_error::runtime_error; };
static void require(bool p, const char* why) { if (!p) throw Unsupported(why); }
static V part(V v,size_t off,size_t n) {
    require(off<=v.size() && n<=v.size()-off,"文件结构不完整");return v.substr(off,n);
}
static bool starts(V v,V p){return v.substr(0,p.size())==p;}
static unsigned readInt(V v,size_t pos,int n,bool little=false){
    auto a=part(v,pos,n);unsigned r=0;
    for(int i=0;i<n;i++) r=(r<<8)|(unsigned char)a[little?n-i-1:i];
    return r;
}
static std::string be(unsigned v,int n){std::string r(n,0);for(int i=n-1;i>=0;i--){r[i]=char(v);v>>=8;}return r;}
static std::string seg(int m,V v){require(v.size()<=65533,"JPEG 标记段过长");return be(0xff00|m,2)+be(v.size()+2,2)+std::string(v);}
const std::string iso="urn:iso:std:iso:ts:21496:-1\0"s, xns="http://ns.adobe.com/xap/1.0/\0"s;
const std::string soi="\xff\xd8"s,eoi="\xff\xd9"s;
struct Segment { unsigned marker;size_t pos;V payload; };
static std::vector<Segment> headers(V d){
    require(starts(d,soi),"不是 JPEG 原片");std::vector<Segment> out;
    for(size_t i=2;i<d.size();){
        // Original camera files use only a few dozen header segments. Bound
        // the descriptor list even if the JPEG consists of tiny empty markers.
        require(out.size()<2048,"JPEG 标记段过多");
        require(readInt(d,i,1)==255,"无效的 JPEG 段");
        auto marker=readInt(d,i+1,1),n=readInt(d,i+2,2);
        require(n>=2,"无效的 JPEG 段长");out.push_back({marker,i,part(d,i+4,n-2)});
        if(marker==0xda)return out;
        i+=2+n;
    }
    throw Unsupported("缺少图像扫描数据");
}
static Segment find(const std::vector<Segment>& h,V prefix){
    for(auto v:h)if(starts(v.payload,prefix))return v;
    throw Unsupported("缺少原厂 HDR 元数据");
}
static V entry(V t,size_t dir,int tag){
    unsigned n=readInt(t,dir,2,true);
    for(unsigned i=0;i<n;i++){
        auto e=part(t,dir+2+i*12,12);
        if(readInt(e,0,2,true)==unsigned(tag)) return e;
    }
    throw Unsupported("缺少原片标记");
}
struct Converted : std::runtime_error { using runtime_error::runtime_error; };
struct OtherCamera : std::runtime_error { using runtime_error::runtime_error; };

static std::string cameraModel(V tiff) {
    bool little = starts(tiff, "II*\0"s);
    require(little || starts(tiff, "MM\0*"s), "无法读取 EXIF 格式");
    size_t directory = readInt(tiff, 4, 4, little);
    unsigned count = readInt(tiff, directory, 2, little);
    for (unsigned i = 0; i < count; ++i) {
        V tag = part(tiff, directory + 2 + 12*i, 12);
        if (readInt(tag, 0, 2, little) != 0x0110) continue;
        require(readInt(tag, 2, 2, little) == 2, "无效的 EXIF 机型字段");
        unsigned length = readInt(tag, 4, 4, little);
        V name = length <= 4 ? part(tag, 8, length)
                             : part(tiff, readInt(tag, 8, 4, little), length);
        std::string clean(name.substr(0, name.find('\0')));
        for (char &c : clean) if (static_cast<unsigned char>(c) < 32) c = ' ';
        return clean;
    }
    return {};
}
struct Photo{V base,map,exif;double low,high,capacity,offset;};
// Validate the actual JPEG frame before we allocate a preview or an artwork
// layer. EXIF dimensions can describe a rotated image or be missing.
struct Dimensions { unsigned w,h; };
static Dimensions dimensions(const std::vector<Segment>& segments) {
    Dimensions image{};
    for(const auto& s:segments) {
        if(s.marker!=0xc0 && s.marker!=0xc1 && s.marker!=0xc2)continue;
        require(!image.w && readInt(s.payload,0,1)==8,"JPEG 帧格式不支持");
        image={readInt(s.payload,3,2),readInt(s.payload,1,2)};
        require(image.w && image.h && uint64_t(image.w)*image.h<=50000000,"图像尺寸超出支持范围");
    }
    require(image.w!=0,"缺少 JPEG 帧尺寸");
    return image;
}
static Photo parse(V d){
    auto h = headers(d);
    V ex;
    for (auto segment : h) {
        if (starts(segment.payload, "Exif\0\0"s)) { ex = segment.payload; break; }
    }
    if (ex.empty()) throw OtherCamera("缺少 EXIF 机型信息");
    V t = ex.substr(6);
    std::string model = cameraModel(t);
    if (model.empty()) throw OtherCamera("缺少 EXIF 机型信息");
    if (model != "Sigma BF" && model != "Sigma FP2") throw OtherCamera(model);
    require(starts(t, "II*\0"s), "非支持的原厂 EXIF 结构");
    size_t dir = readInt(t, 4, 4, true);
    auto ed=entry(t,dir,0x8769);auto cs=entry(t,readInt(ed,8,4,true),0xa001);
    require(readInt(cs,8,2,true)==1,"仅支持 sRGB 原片");
    // 3.4 and 4.0 write a compact, big-endian MPF pair, Google directory,
    // ISO marker and sRGB profile. Detect the structure even after renaming.
    bool pair=false,container=false,profile=false,hasISO=false;
    for(auto s:h){
        if(starts(s.payload,"MPF\0MM\0*"s) && s.payload.size()==86){
            V v=s.payload.substr(4);
            pair=readInt(v,30,4)==2 && readInt(v,50,4)==0x30000 &&
                 readInt(v,66,4)==0x50000 && readInt(v,54,4)+size_t(readInt(v,70,4))==d.size();
        }
        container |= starts(s.payload,xns) && s.payload.find("Item:Semantic=\"GainMap\"")!=V::npos;
        profile |= starts(s.payload,"ICC_PROFILE\0"s);
        hasISO |= starts(s.payload,iso);
    }
    if(pair && container && profile && hasISO)
        throw Converted("已经是转换后的 HDR 照片。如需更换模式，请选择相机原片。");
    for(auto s:h)require(!starts(s.payload,"ICC_PROFILE\0"s),"检测到独立 ICC 配置。请使用相机直出的 sRGB HDR JPEG。");
    auto mp=find(h,"MPF\0"s);V mt=mp.payload.substr(4);
    require(starts(mt,"II*\0"s),"不支持的 MPF 索引");
    auto e=entry(mt,readInt(mt,4,4,true),0xb002);
    require(readInt(e,2,2,true)==7 && readInt(e,4,4,true)==48,"不是原厂三图结构");
    std::array<V,3> images;unsigned types[]={0x30000,0x10002,0x50000};
    for(unsigned k=0;k<3;k++){
        auto v=part(mt,readInt(e,8,4,true)+16ull*k,16);
        require((readInt(v,0,4,true)&0xffffff)==types[k],"原片索引不匹配");
        unsigned rel=readInt(v,8,4,true);
        auto j=part(d,rel?mp.pos+8+rel:0,readInt(v,4,4,true));
        require(j.size()>4 && starts(j,soi) && j.substr(j.size()-2)==eoi,"嵌入图像不完整");images[k]=j;
    }
    require(images[0].data()==d.data() && images[0].data()+images[0].size()<=images[1].data() && images[1].data()+images[1].size()<=images[2].data(), "原片图像索引重叠");
    require(h.back().pos+4+h.back().payload.size()<=images[0].size()-2,"主图索引不完整");
    auto mh=headers(images[2]);
    const auto baseSize=dimensions(h),mapSize=dimensions(mh);
    require((baseSize.w+1)/2==mapSize.w && (baseSize.h+1)/2==mapSize.h,"主图与增益图尺寸不匹配");
    V p=find(mh,iso).payload.substr(iso.size());
    require(p.size()==61 && starts(p,"\0\0\0\0\x40"s),"不支持的增益参数");
    std::array<double,7> val;
    for(size_t i=0;i<val.size();i++){
        auto den=readInt(p,9+i*8,4);require(den!=0,"无效的增益分母");
        val[i]=double(int32_t(readInt(p,5+i*8,4)))/den;
    }
    bool color=false;for(auto s:mh)if(s.marker==0xc0)color=readInt(s.payload,5,1)==3;
    require(color && val[0]==0 && val[1]>0 && val[3]>0 && val[3]>val[2] && val[1]<=12 && std::abs(val[1]-val[3])<.001 && std::abs(val[2])<.001 && val[4]==1 && val[5]==1./64 && val[6]==val[5],"增益曲线与支持的原厂 RGB gain map 不匹配");
    return {images[0],images[2],ex,val[2],val[3],val[1],val[5]};
}
using Handle=std::unique_ptr<void,decltype(&tj3Destroy)>;
static void check(int status,tjhandle h){if(status<0)throw std::runtime_error(tj3GetErrorStr(h));}
struct Pixels{int w,h;std::vector<unsigned char> rgb;};
static Pixels decode(V jpg,int factor,bool gray=false){
    Handle ctx(tj3Init(TJINIT_DECOMPRESS),tj3Destroy);auto h=ctx.get();
    if(!h)throw std::runtime_error("无法建立 JPEG 解码器");
    check(tj3Set(h,TJPARAM_MAXPIXELS,50000000),h);
    check(tj3Set(h,TJPARAM_STOPONWARNING,1),h);
    auto p=reinterpret_cast<const unsigned char*>(jpg.data());
    check(tj3DecompressHeader(h,p,jpg.size()),h);
    int w=tj3Get(h,TJPARAM_JPEGWIDTH),ht=tj3Get(h,TJPARAM_JPEGHEIGHT);
    require(w>0 && ht>0 && uint64_t(w)*ht<=50000000,"图像尺寸超出支持范围");
    require(tj3Get(h,TJPARAM_PRECISION)==8,"仅支持八位 JPEG");
    check(tj3SetScalingFactor(h,{1,factor}),h);
    w=(w+factor-1)/factor;ht=(ht+factor-1)/factor;
    Pixels result{w,ht,std::vector<unsigned char>(size_t(w)*ht*(gray ? 1 : 3))};
    check(tj3Decompress8(h,p,jpg.size(),result.rgb.data(),0,gray ? TJPF_GRAY : TJPF_RGB),h);return result;
}
static std::string encode(const Pixels &in, bool monochrome = false, bool optimize = true){
    Handle ctx(tj3Init(TJINIT_COMPRESS),tj3Destroy);auto h=ctx.get();
    if(!h)throw std::runtime_error("无法建立 JPEG 编码器");
    check(tj3Set(h,TJPARAM_QUALITY,monochrome ? 96 : 98),h);check(tj3Set(h,TJPARAM_SUBSAMP,monochrome ? TJSAMP_GRAY : TJSAMP_444),h);check(tj3Set(h,TJPARAM_OPTIMIZE,optimize ? 1 : 0),h);
    unsigned char *out=nullptr;size_t n=0;
    int status=tj3Compress8(h,in.rgb.data(),in.w,0,in.h,monochrome ? TJPF_GRAY : TJPF_RGB,&out,&n);
    std::unique_ptr<void,decltype(&tj3Free)> owned(out,tj3Free);check(status,h);
    return {reinterpret_cast<char*>(out),n};
}
static std::string xmp(const std::string &desc){
    return seg(0xe1,xns+"<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"><rdf:RDF xmlns:rdf=\"http://www.w3.org/1999/02/22-rdf-syntax-ns#\"><rdf:Description rdf:about=\"\" xmlns:hdrgm=\"http://ns.adobe.com/hdr-gain-map/1.0/\" hdrgm:Version=\"1.0\" "+desc+"</rdf:RDF></x:xmpmeta>");
}
static std::string gainHeader(double lo,double hi,double capacity){
    std::string payload=iso+"\0\0\0\0\x40"s;
    auto ratio=[&](int n,unsigned d){payload+=be(n,4)+be(d,4);};
    ratio(0,1);ratio(lround(capacity*100000),100000);ratio(lround(lo*100000),100000);ratio(lround(hi*100000),100000);ratio(1,1);ratio(1,64);ratio(1,64);
    std::ostringstream desc;desc.imbue(std::locale::classic());desc<<std::fixed<<std::setprecision(5)
        <<"hdrgm:BaseRenditionIsHDR=\"False\" hdrgm:GainMapMin=\""<<lo<<"\" hdrgm:GainMapMax=\""<<hi
        <<"\" hdrgm:Gamma=\"1\" hdrgm:OffsetSDR=\"0.015625\" hdrgm:OffsetHDR=\"0.015625\" hdrgm:HDRCapacityMin=\"0\" hdrgm:HDRCapacityMax=\""<<capacity<<"\"/>";
    return xmp(desc.str())+seg(0xe2,payload);
}
struct Gain {
    Pixels pixels;
    double low,high,capacity;
    bool color;
};
// Multi-file batches already parallelize by file. Only previews and a
// single export subdivide a frame. Never unwind across the dispatch boundary.
template<class Work> static void concurrent(size_t count,const Work& work){
    struct Context{const Work& task;std::mutex lock;std::exception_ptr error;};
    Context state{work,{},{}};
    dispatch_apply_f(count,DISPATCH_APPLY_AUTO,&state,[](void *arg,size_t i){
        auto& ctx=*static_cast<Context*>(arg);
        try {ctx.task(i);}
        catch(...){std::lock_guard<std::mutex> lock(ctx.lock);ctx.error=std::current_exception();}
    });
    if(state.error)std::rethrow_exception(state.error);
}
// All modes sample the very same half-resolution primary and RGB gain JPEG.
struct MapInputs {
    Pixels base{}, map{};
    void load(const Photo& src,bool parallel) {
        auto read=[&](size_t i){
            if(i==0)base=decode(src.base,2);
            else map=decode(src.map,1);
        };
        if(parallel)concurrent(2,read);
        else {read(0);read(1);}
        require(base.w==map.w && base.h==map.h,"主图与增益图尺寸不匹配");
    }
};
static Gain adjustedMap(const Photo &src,const MapInputs& inputs,bool interactive){
    const auto& base=inputs.base;
    const auto& map=inputs.map;
    double linear[256],boost[256],basePower[256];
    std::vector<std::array<double,256>> channelPower(256);
    for(int k=0;k<256;k++){
        double v=k/255.;linear[k]=v<=.04045?v/12.92:pow((v+.055)/1.055,2.4);
        boost[k]=exp2(src.low+(src.high-src.low)*k/255.);basePower[k]=pow(linear[k],.75);
    }
    for(int k=0;k<256;k++)for(int j=0;j<256;j++)
        channelPower[k][j]=basePower[k]*pow(std::max(0.,(linear[k]+src.offset)*boost[j]-src.offset),.25);
    constexpr double weights[]={.2126,.7152,.0722};
    std::vector<float> stops(map.rgb.size());
    // Each tile must start on an RGB triplet. Reduce extrema globally
    // before quantization so every channel shares the exact export range.
    constexpr size_t tiles=24;
    const size_t count=interactive ? tiles : 1;
    std::array<float,tiles> lows{},highs{};
    auto compute=[&](size_t tile){
        size_t first=(stops.size()/3*tile/count)*3;
        size_t last=(stops.size()/3*(tile+1)/count)*3;
        float minStop=0,maxStop=0;
        for(size_t i=first;i<last;i+=3){
            double channels[3],y=0,intermediate=0;
            for(int c=0;c<3;c++){
                auto v=base.rgb[i+c],k=map.rgb[i+c];
                channels[c]=channelPower[v][k];intermediate+=weights[c]*channels[c];
                y+=weights[c]*((linear[v]+src.offset)*boost[k]-src.offset);
            }
            y=std::max(0.,y);
            for(int c=0;c<3;c++){
                double target=intermediate>0?channels[c]*(y/intermediate):y;
                float stop=log2((target+src.offset)/(linear[base.rgb[i+c]]+src.offset));
                stops[i+c]=stop;minStop=std::min(minStop,stop);maxStop=std::max(maxStop,stop);
            }
        }
        lows[tile]=minStop;highs[tile]=maxStop;
    };
    if(interactive)concurrent(count,compute);else compute(0);
    float minStop=*std::min_element(lows.begin(),lows.end());
    float maxStop=*std::max_element(highs.begin(),highs.end());
    double lo=std::floor(100.f*minStop)/100.,hi=std::max(src.high,std::ceil(100.f*maxStop)/100.);
    Pixels output{map.w,map.h,std::vector<uint8_t>(stops.size())};
    auto quantize=[&](size_t tile){
        size_t first=stops.size()*tile/count,last=stops.size()*(tile+1)/count;
        for(size_t i=first;i<last;i++){
            float scaled=255.f*(stops[i]-float(lo))/float(hi-lo);
            output.rgb[i]=static_cast<unsigned char>(std::clamp(std::nearbyint(scaled),0.f,255.f));
        }
    };
    if(interactive)concurrent(count,quantize);else quantize(0);
    return {std::move(output),lo,hi,src.capacity,true};
}
static double adaptiveHeadroom(std::vector<double> &samples, double cameraEV) {
    if (samples.empty()) samples.push_back(0);
    size_t index = static_cast<size_t>(std::ceil(.999 * samples.size())) - 1;
    std::nth_element(samples.begin(), samples.begin() + index, samples.end());
    double peakEV = std::min(cameraEV, std::log2(std::max(1., samples[index])));
    auto aboveWhite = std::count_if(samples.begin(), samples.end(), [](double y){ return y > 1; });
    double coverage = double(aboveWhite) / samples.size();
    double fractionKept = .74 - .20 * std::min(1., coverage / .5);
    return std::min({cameraEV, 2., fractionKept * (.8 * peakEV + .2 * cameraEV)});
}

static std::string monochromeHeader(double target) {
    constexpr unsigned precision = 1000000;
    unsigned numerator = std::lround(target * precision);
    std::ostringstream value;
    value.imbue(std::locale::classic());
    value << std::fixed << std::setprecision(6) << double(numerator) / precision;
    auto xml = xmp("hdrgm:BaseRenditionIsHDR=\"False\" hdrgm:GainMapMin=\"0\" hdrgm:GainMapMax=\"" + value.str()
                   + "\" hdrgm:Gamma=\"1\" hdrgm:OffsetSDR=\"0\" hdrgm:OffsetHDR=\"0\" hdrgm:HDRCapacityMin=\"0\" hdrgm:HDRCapacityMax=\"" + value.str() + "\"/>");
    const auto zero = be(0,4) + be(1,4);
    const auto maximum = be(numerator,4) + be(precision,4);
    auto metadata = iso + "\0\0\0\0\x40"s + zero + maximum + zero + maximum
                    + be(1,4) + be(1,4) + zero + zero;
    return xml + seg(0xe2, metadata);
}

static double smoothStep(double value, double low, double high) {
    double t = std::clamp((value - low) / (high - low), 0., 1.);
    return t * t * (3. - 2. * t);
}

static Gain monochromeMap(const Photo &source,const MapInputs& inputs,bool parallel) {
    const auto& base=inputs.base;
    const auto& gain=inputs.map;
    Pixels mono{base.w, base.h, std::vector<unsigned char>(size_t(base.w) * base.h)};
    constexpr double weights[] = {.2126, .7152, .0722};
    double weighted[3][256], boosts[256];
    for (int k = 0; k < 256; ++k) {
        double v = k / 255.;
        double linear = v <= .04045 ? v / 12.92 : std::pow((v + .055) / 1.055, 2.4);
        boosts[k] = std::exp2(source.low + (source.high - source.low) * k / 255.);
        for (int c = 0; c < 3; ++c) weighted[c][k] = weights[c] * linear;
    }
    const int cols=(base.w+3)/8;
    std::vector<double> samples(size_t(cols)*((base.h+3)/8));
    auto measure=[&](int row) {
        for (int col = 0; col < base.w; ++col) {
            size_t pixel = size_t(row) * base.w + col;
            double sdr = 0, hdr = 0;
            for (int c = 0; c < 3; ++c) {
                size_t i = 3 * pixel + c;
                double y = weighted[c][base.rgb[i]];
                sdr += y;
                hdr += (y + weights[c] * source.offset) * boosts[gain.rgb[i]];
            }
            hdr -= source.offset;
            if (row % 8 == 4 && col % 8 == 4) samples[size_t(row/8)*cols+col/8]=std::max(0., hdr);
            if (hdr > sdr && sdr > 0)
                mono.rgb[pixel] = std::min(255., std::nearbyint(255 * std::log2(hdr / sdr) / source.high));
        }
    };
    if(parallel) concurrent(base.h,measure); else for(int row=0;row<base.h;row++)measure(row);
    constexpr double precision = 1000000.;
    double originalTarget = std::round(adaptiveHeadroom(samples, source.high) * precision) / precision;
    double target = std::round(std::min({source.capacity, 2., originalTarget + .20}) * precision) / precision;

    // The approved reference lifts the decoded grayscale JPEG exported by the previous version.
    // The intermediate JPEG is decoded immediately. Huffman table selection
    // changes only the bitstream, never the quantized DCT coefficients.
    mono = decode(encode(mono, true, false), 1, true);
    auto lift=[&](int row){
        for (size_t pixel = size_t(row)*base.w; pixel < size_t(row+1)*base.w; ++pixel) {
            size_t i = 3 * pixel;
            double luminance = weighted[0][base.rgb[i]] + weighted[1][base.rgb[i+1]] + weighted[2][base.rgb[i+2]];
            double liftEV = .10 * smoothStep(luminance, .03, .12) * (1. - smoothStep(luminance, .40, .85));
            double level = mono.rgb[pixel] + (target > 0. ? 255. * liftEV / target : 0.);
            mono.rgb[pixel] = static_cast<unsigned char>(std::min(255., std::nearbyint(level)));
        }
    };
    if(parallel) concurrent(base.h,lift); else for(int row=0;row<base.h;row++)lift(row);
    return {std::move(mono),0,target,target,false};
}

static std::string assemble(const Photo &p,V gain,V profile){
    const auto dir="xmlns:Container=\"http://ns.google.com/photos/1.0/container/\" xmlns:Item=\"http://ns.google.com/photos/1.0/container/item/\"><Container:Directory><rdf:Seq><rdf:li rdf:parseType=\"Resource\"><Container:Item Item:Semantic=\"Primary\" Item:Mime=\"image/jpeg\"/></rdf:li><rdf:li rdf:parseType=\"Resource\"><Container:Item Item:Semantic=\"GainMap\" Item:Mime=\"image/jpeg\" Item:Length=\""+std::to_string(gain.size())+"\"/></rdf:li></rdf:Seq></Container:Directory></rdf:Description>";
    auto before=soi+seg(0xe1,p.exif)+xmp(dir)+seg(0xe2,iso+std::string(4,0));
    auto after=seg(0xe2,"ICC_PROFILE\0\1\1"s+std::string(profile));
    V scan;
    for(auto s:headers(p.base)){
        if(s.marker==0xda){scan=p.base.substr(s.pos);break;}
        if(s.marker<0xe0||s.marker>0xef)after+=seg(s.marker,s.payload);
    }
    std::string idx="MM\0*\0\0\0\x08"s+be(3,2);
    auto tag=[&](unsigned id,unsigned type,unsigned count,unsigned val){idx+=be(id,2)+be(type,2)+be(count,4)+be(val,4);};
    tag(0xb000,7,4,0x30313030);tag(0xb001,4,1,2);tag(0xb002,7,32,50);idx+=be(0,4);
    size_t size=before.size()+8+idx.size()+32+after.size()+scan.size();
    auto record=[&](unsigned type,unsigned bytes,unsigned offset){idx+=be(type,4)+be(bytes,4)+be(offset,4)+be(0,4);};
    record(0x030000,size,0);record(0x050000,gain.size(),size-before.size()-8);
    before.reserve(size+gain.size());
    before+=seg(0xe2,"MPF\0"s+idx);
    before+=after;
    before+=scan;
    before+=gain;
    return before;
}
#include "Optics.inc"
#include "Highlight.inc"
#include "Projection.inc"
enum class GainMode { Color, Mono, Highlight };
#include "Live.inc"
#include "Watermark.inc"
std::string exportPhoto(V data, V profile, GainMode mode, int strength, int evTenths, const SigmaWarp *warp, Pixels *preview, const SigmaRequest *request=nullptr,const SigmaArt *art=nullptr) {
    auto photo=parse(data);
    auto *live=request ? request->cache : nullptr;
    const bool parallel=live || (request && request->parallel);
    const bool edited=strength || evTenths || warp || art;
    const auto makeGain=[&](const MapInputs& inputs){
        return mode==GainMode::Highlight ? highlightMap(photo,inputs,parallel) :
               mode==GainMode::Mono ? monochromeMap(photo,inputs,parallel) : adjustedMap(photo,inputs,parallel);
    };
    Gain gain{};
    Pixels full{};
    pulse(request);
    if(live){
        auto& stored=live->gains[int(mode)];
        if(edited)live->warm.reset();
        bool needsBase=edited && live->base.rgb.empty();
        bool needsGain=stored.pixels.rgb.empty();
        if(needsBase || needsGain) {
            concurrent(2,[&](size_t i){
                if(i==0 && needsGain){
                    if(live->warm)stored=makeGain(*live->warm);
                    else {
                        auto pair=std::make_unique<MapInputs>();
                        pair->load(photo,true);
                        stored=makeGain(*pair);
                        if(!edited)live->warm=std::move(pair);
                    }
                }
                if(i==1 && needsBase)live->base=decode(photo.base,1);
            });
            if(live->warm && !live->gains[0].pixels.rgb.empty() &&
               !live->gains[1].pixels.rgb.empty() && !live->gains[2].pixels.rgb.empty())
                live->warm.reset();
            pulse(request);
        }
        gain=stored;
    }else {
        MapInputs inputs;
        inputs.load(photo,parallel);
        gain=makeGain(inputs);
    }
    pulse(request);
    std::string primary,exif;
    if(edited) {
        bool changed=false;
        if(live){
            if(strength || evTenths)changed=live->adjust(full,gain,strength,evTenths,preview);
            else full=live->base;
        }else if(parallel && strength){
            full=decode(photo.base,1);
            Pixels result{};
            changed=optics::renderInto(full,gain,full,result,strength,evTenths,preview,true);
            gain.pixels=std::move(result);
        }else if(parallel && evTenths){
            full=decode(photo.base,1);
            // EV alone needs no neighboring pixels and is safe in-place.
            changed=optics::renderInto(full,gain,full,gain.pixels,0,evTenths,preview,true);
        }else{
            full=decode(photo.base,1);
            changed=optics::render(full,gain,strength,evTenths,preview);
        }
        pulse(request);
        if(warp){
            projection::validate(*warp);
            const int w=warp->width,h=warp->height,mw=(w+1)/2,mh=(h+1)/2;
            full=projection::sample<3>(full,*warp,w,h,parallel);
            gain.pixels=gain.color ? projection::sample<3>(gain.pixels,*warp,mw,mh,parallel) :
                                     projection::sample<1>(gain.pixels,*warp,mw,mh,parallel);
            if(preview && !preview->rgb.empty())*preview=projection::sample<1>(*preview,*warp,mw,mh,parallel);
            changed=true;
        }
        if(art){
            pulse(request);
            framing::apply(full,gain,preview,*art,parallel);
            changed=true;
        }
        if(warp || art){
            exif=projection::metadata(photo.exif,full.w,full.h);
            photo.exif=exif;
            changed=true;
        }
        if(live && request->draft && changed){
            try{
                auto quick=live->draft(photo,full,gain,profile,warp!=nullptr);
                if(!quick.empty())pulse(request,quick);
            }catch(const LiveCancelled&){throw;}
             catch(const std::exception&){} // always allow the exact render to finish
        }
        pulse(request);
        if(changed){
            primary=encode(full);
            full={};
            photo.base=primary;
        }
    }
    pulse(request);
    auto header=gain.color ? gainHeader(gain.low,gain.high,gain.capacity) : monochromeHeader(gain.capacity);
    return assemble(photo,soi+header+encode(gain.pixels,!gain.color).substr(2),profile);
}
