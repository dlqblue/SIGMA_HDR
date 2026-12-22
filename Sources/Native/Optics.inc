// Extra point spread applied to a developed image. This is a lens-like
// transfer, not a calibration of a particular lens. Work in linear light.
namespace optics {
using Sample = float __attribute__((ext_vector_type(4))); // R G B and HDR Y
static inline float Y(Sample v){return .2126f*v[0]+.7152f*v[1]+.0722f*v[2];}

struct PSF {
    std::vector<float> core,wing;
    float tail;
    static std::vector<float> kernel(double sigma){
        int r=int(std::ceil(4*sigma));
        std::vector<float> k(r+1);
        double total=0;
        for(int i=0;i<=r;i++){
            k[i]=float(std::exp(-.5*i*i/(sigma*sigma)));
            total+=(i?2:1)*k[i];
        }
        for(auto& x:k)x=float(x/total);
        return k;
    }
    explicit PSF(int strength){
        double t=std::clamp(strength,0,100)/100.;
        // Start at a delta. Broaden the core and give a small fraction of
        // energy to a wider skirt. No high-pass reinjection or edge veto.
        double sigma=.36+.94*t;
        core=kernel(sigma);
        if(t<.12){
            for(float& x:core)x*=float(t/.12);
            core[0]+=float(1.-t/.12);
        }
        wing=kernel(2.55*sigma);
        tail=float(.16*std::pow(t,.72));
    }
};

struct Transfer {
    float linear[256];
    uint8_t encoded[65536];
    Transfer(){
        for(int i=0;i<256;i++){
            double s=i/255.;
            linear[i]=float(s<=.04045 ? s/12.92 : std::pow((s+.055)/1.055,2.4));
        }
        for(int i=0;i<65536;i++){
            double l=i/65535.;
            encoded[i]=uint8_t(std::lround(255*(l<=.0031308 ? 12.92*l : 1.055*std::pow(l,1/2.4)-.055)));
        }
    }
    uint8_t code(float x)const{return encoded[int(std::clamp(x,0.f,1.f)*65535.f+.5f)];}
};

// Separable FIR with a small ring of horizontally filtered scanlines.
// Extend the outermost sample at boundaries. Do not wrap the opposite edge.
template<class Pixel> struct Filter {
    int width,radius,lines;
    const std::vector<float>& k;
    std::vector<Pixel> ring;
    Filter(int w,const std::vector<float>& weights,int history):width(w),radius(int(weights.size())-1),
        lines(history),k(weights),ring(size_t(lines)*w){}
    Pixel* row(int y){return ring.data()+size_t(y%lines)*width;}
    void push(int y,const Pixel* in){
        Pixel *dest=row(y);
        for(int x=0;x<width;x++)dest[x]=in[x]*k[0];
        for(int j=1;j<=radius;j++){
            const float a=k[j];
            for(int x=0;x<width;x++)dest[x]+=(in[x-j]+in[x+j])*a;
        }
    }
    void apply(int y,int height,Pixel* dest,float weight,bool add){
        auto center=row(y);
        for(int x=0;x<width;x++){
            Pixel v=center[x]*(weight*k[0]);
            dest[x]=add ? dest[x]+v : v;
        }
        for(int j=1;j<=radius;j++){
            auto a=row(std::max(0,y-j)),b=row(std::min(height-1,y+j));
            float c=weight*k[j];
            for(int x=0;x<width;x++)dest[x]+=(a[x]+b[x])*c;
        }
    }
};

// Expose both renditions in linear light. A differentiable shoulder at 65%
// maps white back to white for positive EV. Use one scale for all channels.
struct Exposure {
    static constexpr float knee=.65f;
    float gain,curve;
    explicit Exposure(int ev):gain(std::exp2(ev/10.f)),
        curve(gain>1 ? (gain-1)/((1-knee)*(gain-knee)) : 0){}
    float scale(float peak) const {
        float d=peak*gain-knee;
        if(gain<=1 || d<=0)return gain;
        return (knee+d/(1+curve*d))/peak;
    }
};

using RGBPair = float __attribute__((ext_vector_type(8)));
// Each band owns whole pairs of rows. For an in-place export, snapshot
// only the neighboring rows before any worker starts writing. A live preview
// always has an immutable source so it needs no extra copies.
struct Band {
    int first, end;
    std::vector<uint8_t> above,below;

    const uint8_t* row(const Pixels& base,int y) const {
        const size_t stride=size_t(base.w)*3;
        if(y<first && !above.empty())return above.data()+above.size()-stride*(first-y);
        if(y>=end && !below.empty())return below.data()+stride*(y-end);
        return base.rgb.data()+stride*y;
    }
};
template<bool color> static bool apply(const Pixels& base,const Gain& map,Pixels& output,Pixels& result,
                                       int strength,int ev,Pixels* preview,const Band& band) {
    using Pixel = std::conditional_t<color,RGBPair,Sample>;
    constexpr int channels=color ? 3 : 1;
    constexpr float offset=color ? 1.f/64.f : 0.f;
    auto& gain=map.pixels;
    const int w=base.w,h=base.h,mw=gain.w,mh=gain.h;
    require((w+1)/2==mw && (h+1)/2==mh && gain.rgb.size()==size_t(mw)*mh*channels,"调整图像尺寸不匹配");
    static const Transfer lut;
    const PSF psf(strength);
    const Exposure exposure(ev);
    const int r=strength ? int(psf.wing.size())-1 : 0;
    const int lines=strength ? 2*r+1 : 0;
    Filter<Pixel> core(w,psf.core,lines),wing(w,psf.wing,lines);
    float boost[256];
    for(int i=0;i<256;i++)boost[i]=float(std::exp2(map.low+i*(map.high-map.low)/255.));
    std::vector<Pixel> padded(strength ? w+2*r : 0),out(w);
    std::vector<float> sdr(mw*channels),hdr(mw*channels);

    bool changed=false;
    int loaded=std::max(0,band.first-r);
    for(int y=band.first;y<band.end;y++){
        // Each input row is consumed before either its base or gain is updated.
        while(loaded<=y+r && loaded<h){
            Pixel* line=strength ? padded.data()+r : out.data();
            const auto* input=band.row(base,loaded);
            for(int x=-r;x<w+r;x++){
                int ix=std::clamp(x,0,w-1);
                const uint8_t *p=input+3*ix;
                size_t g=size_t(loaded/2)*mw+ix/2;
                Pixel v={lut.linear[p[0]],lut.linear[p[1]],lut.linear[p[2]],0};
                if constexpr(color){
                    for(int c=0;c<3;c++)v[4+c]=(v[c]+offset)*boost[gain.rgb[3*g+c]]-offset;
                }else v[3]=Y(v)*boost[gain.rgb[g]];
                line[x]=v;
            }
            if(strength){core.push(loaded,line);wing.push(loaded,line);}
            ++loaded;
        }
        if(strength){
            core.apply(y,h,out.data(),1-psf.tail,false);
            wing.apply(y,h,out.data(),psf.tail,true);
        }
        for(int x=0;x<w;x++){
            size_t g=size_t(y/2)*mw+x/2;
            const size_t pos=3*(size_t(y)*w+x);
            Pixel v=out[x];
            if(ev)v*=exposure.scale(std::max({v[0],v[1],v[2]}));
            int diff=0;
            for(int k=0;k<3;k++){
                uint8_t code=lut.code(v[k]);
                diff=std::max(diff,std::abs(int(code)-base.rgb[pos+k]));output.rgb[pos+k]=code;
                if constexpr(color){
                    sdr[3*(x/2)+k]+=v[k]+offset;
                    hdr[3*(x/2)+k]+=std::max(0.f,v[4+k]+offset);
                }
            }
            changed|=diff!=0;
            if(preview)preview->rgb[g]=std::max(preview->rgb[g],uint8_t(std::min(255,20*diff)));
            if constexpr(!color){sdr[x/2]+=Y(v);hdr[x/2]+=v[3];}
        }
        if((y&1) || y==h-1){
            // Integrate light on the native 2x2 gain footprint. For RGB each
            // channel has an independent gain and both renditions use offsets.
            for(int u=0;u<mw*channels;u++){
                size_t g=size_t(y/2)*mw*channels+u;
                if(sdr[u]>1e-6f){
                    double stops=std::log2(std::max(color ? 1e-10 : 1.,double(hdr[u])/sdr[u]));
                    int code=std::clamp(int(std::nearbyint((stops-map.low)*255/(map.high-map.low))),0,255);
                    int diff=std::abs(code-int(gain.rgb[g]));
                    result.rgb[g]=uint8_t(code);
                    changed|=diff!=0;
                    if(preview)preview->rgb[g/channels]=std::max(preview->rgb[g/channels],uint8_t(std::min(255,24*diff)));
                }else result.rgb[g]=gain.rgb[g];
                sdr[u]=hdr[u]=0;
            }
        }
    }
    return changed;
}

static bool renderInto(const Pixels& src, const Gain& map, Pixels& dst, Pixels& gain,
                       int strength, int ev, Pixels* mask, bool parallel) {
    require(map.high>map.low,"增益范围无效");
    const int w=src.w,h=src.h,mw=map.pixels.w,mh=map.pixels.h;
    require(w>0 && h>0 && (w+1)/2==mw && (h+1)/2==mh &&
            src.rgb.size()==size_t(w)*h*3 && map.pixels.rgb.size()==size_t(mw)*mh*(map.color?3:1),
            "调整图像尺寸不匹配");
    if (&dst!=&src) dst={w,h,std::vector<uint8_t>(src.rgb.size())};
    if (&gain!=&map.pixels) gain={mw,mh,std::vector<uint8_t>(map.pixels.rgb.size())};
    if(mask)*mask={mw,mh,std::vector<uint8_t>(size_t(mw)*mh)};
    // A color ring uses 32 bytes per pixel per row. Bound scratch space
    // across workers, including very wide panoramas and maximum blur.
    const int radius=strength ? int(PSF(strength).wing.size())-1 : 0;
    const size_t lines=radius ? 2*radius+1 : 0;
    const size_t bytesPerWorker=2*lines*w*(map.color ? sizeof(RGBPair) : sizeof(Sample));
    const int workers=parallel ? std::clamp<int>((24*1024*1024)/std::max(size_t(1),bytesPerWorker),1,12) : 1;
    const int step=std::max(64,(mh+workers-1)/workers);
    const int count=(mh+step-1)/step;
    require(count==1 || !strength || &gain!=&map.pixels,"柔化增益图缓冲区必须独立");
    std::array<Band,12> bands{};
    std::array<uint8_t,12> changed{};
    for(int i=0;i<count;++i) {
        Band& b=bands[i];
        b.first=i*step*2;
        b.end=std::min(h,b.first+2*step);
        if(count>1 && radius && &src==&dst){
            auto row=[&](int y){return src.rgb.begin()+size_t(y)*w*3;};
            b.above.assign(row(std::max(0,b.first-radius)),row(b.first));
            b.below.assign(row(b.end),row(std::min(h,b.end+radius)));
        }
    }
    auto band=[&](int i) {
        auto process=map.color ? apply<true> : apply<false>;
        changed[i]=process(src,map,dst,gain,strength,ev,mask,bands[i]);
    };
    if(count>1) concurrent(count,band); else band(0);
    bool any=std::any_of(changed.begin(),changed.end(),[](uint8_t v){return v!=0;});
    if(!any && mask)*mask={};
    return any;
}

static bool render(Pixels& base,Gain& map,int strength,int ev,Pixels* mask){
    if(!strength && !ev)return false;
    return renderInto(base,map,base,map.pixels,strength,ev,mask,false);
}
}
