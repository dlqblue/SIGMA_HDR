// One in-memory cache for the current input, released on change or export.
struct LiveCancelled{};
static void pulse(const SigmaRequest *request,V data={}){
    if(request && request->pulse && !request->pulse(request->owner,data.data(),data.size()))
        throw LiveCancelled{};
}
struct SigmaLive {
    Pixels base{};
    Gain gains[3]{};

    // Work on even row boundaries so each 2x2 gain footprint is owned
    // by exactly one job. Include the entire outer PSF halo on both sides.
    bool adjust(Pixels& full,Gain& gain,int strength,int ev,Pixels* mask)const{
        auto& map=gain.pixels;
        const int w=base.w,h=base.h,mw=map.w,mh=map.h,c=gain.color ? 3 : 1;
        require((w+1)/2==mw && (h+1)/2==mh,"调整图像尺寸不匹配");
        full={w,h,std::vector<uint8_t>(size_t(w)*h*3)};
        if(mask)*mask={mw,mh,std::vector<uint8_t>(size_t(mw)*mh)};
        const int halo=strength ? int(optics::PSF(strength).wing.size())/2 : 0;
        const int step=std::max(64,(mh+23)/24),count=(mh+step-1)/step;
        auto original=std::move(map.rgb);
        map.rgb.resize(original.size());
        std::vector<uint8_t> changed(count);
        concurrent(count,[&](int n){
            int a=n*step,b=std::min(mh,a+step);
            int start=std::max(0,a-halo),end=std::min(mh,b+halo);
            int y0=start*2,y1=std::min(h,end*2);
            size_t row=size_t(w)*3,grow=size_t(mw)*c;
            Pixels stripe{w,y1-y0,{base.rgb.begin()+row*y0,base.rgb.begin()+row*y1}};
            Gain band{{mw,end-start,{original.begin()+grow*start,original.begin()+grow*end}},
                      gain.low,gain.high,gain.capacity,gain.color};
            Pixels delta{};
            changed[n]=optics::render(stripe,band,strength,ev,mask ? &delta : nullptr);
            auto begin=a-start,lines=b-a;
            std::memcpy(full.rgb.data()+a*2*row,stripe.rgb.data()+begin*2*row,(std::min(h,b*2)-a*2)*row);
            std::memcpy(map.rgb.data()+a*grow,band.pixels.rgb.data()+begin*grow,lines*grow);
            if(mask && !delta.rgb.empty())
                std::memcpy(mask->rgb.data()+a*mw,delta.rgb.data()+begin*mw,lines*mw);
        });
        bool any=std::any_of(changed.begin(),changed.end(),[](uint8_t x){return x!=0;});
        if(!any && mask)*mask={};
        return any;
    }

    // Both layers have already received the full-resolution optics and
    // projection. Only shrink the temporary display JPEG. No draft is saved.
    template<int channels> static Pixels reduce(const Pixels& src,int step,bool linear){
        const int w=(src.w+step-1)/step,h=(src.h+step-1)/step;
        Pixels out{w,h,std::vector<uint8_t>(size_t(w)*h*channels)};
        static const optics::Transfer lut;
        concurrent(h,[&](int y){
            int first=y*step,last=std::min(first+step,src.h);
            uint8_t *dst=out.rgb.data()+size_t(y)*w*channels;
            for(int x=0;x<src.w;x+=step,dst+=channels){
                int right=std::min(src.w,x+step),count=(last-first)*(right-x);
                float sum[channels]={};
                for(int j=first;j<last;j++){
                    auto p=src.rgb.data()+(size_t(j)*src.w+x)*channels;
                    for(int k=x;k<right;k++,p+=channels)
                        for(int c=0;c<channels;c++)sum[c]+=linear ? lut.linear[p[c]] : float(p[c]);
                }
                for(int c=0;c<channels;c++)dst[c]=linear ? lut.code(sum[c]/count) : uint8_t(sum[c]/count+.5f);
            }
        });
        return out;
    }
    static std::string draft(Photo photo,const Pixels& full,const Gain& gain,V profile,bool upright){
        const int edge=std::max(full.w,full.h);
        if(edge<2350 || std::min(full.w,full.h)<256)return {};
        int step=std::clamp((edge+1000)/1800,2,8);
        std::string primary,aux;
        concurrent(2,[&](int i){
            if(!i)primary=encode(reduce<3>(full,step,true),false,false);
            else{
                auto reduced=gain.color ? reduce<3>(gain.pixels,step,false) : reduce<1>(gain.pixels,step,false);
                auto header=gain.color ? gainHeader(gain.low,gain.high,gain.capacity) : monochromeHeader(gain.capacity);
                aux=soi+header+encode(reduced,!gain.color,false).substr(2);
            }
        });
        auto ex=projection::metadata(photo.exif,(full.w+step-1)/step,(full.h+step-1)/step,upright);
        photo.base=primary;photo.exif=ex;
        return assemble(photo,aux,profile);
    }
};
