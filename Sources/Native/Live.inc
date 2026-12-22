// One in-memory cache for the current input, released on change or export.
struct LiveCancelled{};
static void pulse(const SigmaRequest *request,V data={}){
    if(request && request->pulse && !request->pulse(request->owner,data.data(),data.size()))
        throw LiveCancelled{};
}
struct SigmaLive {
    Pixels base{};
    Gain gains[3]{};
    std::unique_ptr<MapInputs> warm; // Only while preparing the three unedited modes.

    // Read the halo from the source, without allocating, copying or
    // reprocessing overlapping full-size RGB and gain-map stripes.
    bool adjust(Pixels& full,Gain& gain,int strength,int ev,Pixels* mask)const{
        Pixels result{};
        bool changed=optics::renderInto(base,gain,full,result,strength,ev,mask,true);
        gain.pixels=std::move(result);
        return changed;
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
