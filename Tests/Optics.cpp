#include "codec.cpp"
#include <cassert>
#include <iostream>
static const optics::Transfer transfer{};
static double modulation(const Pixels& p,int period,bool vertical){
    double ac=0,dc=0;
    for(int y=32;y<p.h-32;y++)for(int x=32;x<p.w-32;x++){
        double v=transfer.linear[p.rgb[3*(size_t(y)*p.w+x)]];
        ac+=v*std::cos(2*M_PI*(vertical?y:x)/period);
        dc+=v;
    }
    return 2*ac/dc;
}
static double test(int period,int amount,bool vertical){
    constexpr int w=448,h=448;
    Pixels image{w,h,std::vector<uint8_t>(3*w*h)},gain{w/2,h/2,std::vector<uint8_t>(w*h/4,128)};
    for(int y=0;y<h;y++)for(int x=0;x<w;x++){
        double v=.3+.15*std::cos(2*M_PI*(vertical?y:x)/period);
        std::fill_n(&image.rgb[3*(y*w+x)],3,transfer.code(float(v)));
    }
    double in=modulation(image,period,vertical);
    Gain map{gain,0,2,2,false};
    optics::render(image,map,amount,0,nullptr);
    gain=map.pixels;
    assert(std::all_of(gain.rgb.begin(),gain.rgb.end(),[](int x){return x==128;}));
    auto roundTrip=decode(encode(image),1);
    return modulation(roundTrip,period,vertical)/in;
}
int main(){
    for(int amount:{0,25,50,75,100}){
        std::cout<<"strength "<<amount;
        double previous=1.03;
        for(int p:{64,32,16,8,4,3}){
            double h=test(p,amount,false),v=test(p,amount,true);
            std::cout<<"  T("<<p<<"px)="<<h;
            assert(std::abs(v-h)<.018);
            assert(h<=previous+.014 && h>=-.01);
            if(p==64)assert(h>.97);
            if(p==4 && amount==100)assert(h<.17);
            previous=h;
        }
        std::cout<<std::endl;
    }
    // Constant field, gain-only detail and an odd image at a clipped border.
    int w=113,h=91,mw=(w+1)/2,mh=(h+1)/2;
    Pixels original{w,h,std::vector<uint8_t>(3*w*h,105)};
    Pixels gain{mw,mh,std::vector<uint8_t>(mw*mh,100)},overlay{};
    Gain map{gain,0,2,2,false};
    auto copy=original;
    assert(!optics::render(copy,map,100,0,&overlay) && copy.rgb==original.rgb && overlay.rgb.empty());
    for(size_t i=0;i<map.pixels.rgb.size();i++)map.pixels.rgb[i]=(i&1)?120:80;
    assert(optics::render(copy,map,100,0,nullptr));
    assert(copy.rgb==original.rgb && map.pixels.rgb[mw*20+20]>80 && map.pixels.rgb[mw*20+21]<120);
    std::fill(map.pixels.rgb.begin(),map.pixels.rgb.end(),100);
    original.rgb[3*(w*h-1)]=250;
    original.rgb[3*(w*49+58)]=255;
    assert(optics::render(original,map,100,0,&overlay));
    assert(original.rgb.back()==105 && original.rgb[3*(w*h-1)]<250);
    assert(!overlay.rgb.empty() && overlay.rgb.back()>0);
    for(int ev=-20;ev<=20;ev++){
        optics::Exposure e(ev);
        float last=-1;
        for(int i=0;i<=4096;i++){
            float in=i/4096.f,v=in*e.scale(in);
            assert(v>=last && v<=1.000001f);
            if(in<.15f)assert(std::abs(v-in*std::exp2(ev/10.f))<1e-6);
            last=v;
        }
    }
    // Independent color gains, ISO offsets and exposure on a flat field.
    Gain rgb{{mw,mh,std::vector<uint8_t>(3*mw*mh)},-1.,2.,2.,true};
    for(size_t i=0;i<rgb.pixels.rgb.size();i++)rgb.pixels.rgb[i]=70+40*(i%3);
    for(int ev:{-10,0,10}){
        auto out=rgb;
        Pixels flat{w,h,std::vector<uint8_t>(3*w*h,100)};
        bool changed=optics::render(flat,out,48,ev,&overlay);
        assert(changed==(ev!=0));
        assert(!changed || overlay.rgb.size()==size_t(mw*mh));
        double factor=std::exp2(ev/10.),s=transfer.linear[100];
        for(int c=0;c<3;c++){
            auto hdr=[](double v,int g){return (v+1./64)*std::exp2(-1.+3.*g/255.)-1./64;};
            double before=hdr(s,rgb.pixels.rgb[c]);
            double after=hdr(transfer.linear[flat.rgb[c]],out.pixels.rgb[c]);
            assert(std::abs(after/before-factor)<.03);
        }
    }
    // Verify even stripe alignment and halos, including odd-sized borders.
    for(int channels:{1,3}){
        SigmaLive live;
        int w=177,h=703,mw=(w+1)/2,mh=(h+1)/2;
        live.base={w,h,std::vector<uint8_t>(w*h*3)};
        auto& p=live.base.rgb;
        for(size_t j=0;j<p.size();j++)p[j]=uint8_t(j*53+j/37);
        Gain initial{{mw,mh,std::vector<uint8_t>(mw*mh*channels)},0,2,2,channels==3};
        for(size_t j=0;j<initial.pixels.rgb.size();j++)initial.pixels.rgb[j]=uint8_t(j*43);
        for(int strength:{0,1,12,50,99,100}){
            Gain a=initial,b=initial;
            Pixels ref=live.base,parallel{},overlay{},parts{};
            bool first=optics::render(ref,a,strength,-3,&overlay);
            bool second=live.adjust(parallel,b,strength,-3,&parts);
            assert(first==second && ref.rgb==parallel.rgb && overlay.rgb==parts.rgb);
            assert(a.pixels.rgb==b.pixels.rgb);
            auto inPlace=live.base;
            Pixels result{},mask{};
            bool single=optics::renderInto(inPlace,initial,inPlace,result,strength,-3,&mask,true);
            assert(first==single && inPlace.rgb==ref.rgb && mask.rgb==overlay.rgb);
            assert(result.rgb==a.pixels.rgb);
        }
    }
    puts("Optical transfer, EV, color and mono gain coupling verified");
}
