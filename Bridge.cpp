#include "Bridge.h"
#include "codec.cpp"
#include <cstdlib>

extern "C" SigmaLive *sigma_live_create(){return new(std::nothrow) SigmaLive();}
extern "C" void sigma_live_destroy(SigmaLive *cache){delete cache;}

extern "C" int sigma_transform(const void *p,size_t len,const void *icc,size_t iccLen,int mode, int strength, int evTenths, const SigmaWarp *warp,
                              const SigmaArt *art,const SigmaRequest *request,SigmaPreview *preview,void **out,size_t *outLen,char *why,size_t whyLen){
    *out=nullptr; *outLen=0;
    if(preview)*preview={};
    auto error=[&](int code,const char *text){std::snprintf(why,whyLen,"%s",text);return code;};
    try {
        if (!p || !len) return error(2,"文件为空，无法读取 JPEG");
        if(strength<0 || strength>100)return error(4,"镜头柔化强度无效");
        if(evTenths < -20 || evTenths > 20)return error(4,"曝光微调超出范围");
        V data(static_cast<const char*>(p),len);
        if(mode==-1){parse(data);return 0;}
        if(!icc||!iccLen||(mode<0 && mode!=-3 && mode!=-4)||mode>2)return error(4,"缺少色彩配置或模式无效");
        std::string result;
        Pixels mask{};
        if(mode==-4) {
            // Only used with our newly assembled, two-image MPF output.
            // Strip the auxiliary image before the SDR preview reaches CI.
            auto h=headers(data);
            V mp=find(h,"MPF\0MM\0*"s).payload.substr(4);
            require(mp.size()==82 && readInt(mp,30,4)==2,"无法读取成片主图");
            size_t bytes=readInt(mp,54,4);
            auto primary=part(data,0,bytes);
            require(bytes>2 && primary.substr(bytes-2)==eoi,"成片主图不完整");
            result=soi;
            for(auto s:h){
                if(s.marker==0xda){result.append(primary.substr(s.pos));break;}
                if(s.marker<0xe0 || s.marker>0xef || starts(s.payload,"Exif\0\0"s) ||
                   starts(s.payload,"ICC_PROFILE\0"s))result+=seg(s.marker,s.payload);
            }
        } else if(mode==-3) {
            // Expose only the camera primary JPEG. Dropping MPF and HDR indicators
            // keeps the system from tone-mapping a reconstructed HDR image to SDR.
            auto src=parse(data);
            result=soi+seg(0xe1,src.exif);
            for(const auto& s:headers(src.base)){
                if(s.marker==0xda){result.append(src.base.substr(s.pos)); break;}
                if(s.marker<0xe0 || s.marker>0xef) result+=seg(s.marker,s.payload);
            }
        } else {
            result=exportPhoto(data,V(static_cast<const char*>(icc),iccLen),static_cast<GainMode>(mode),strength,evTenths,warp,preview ? &mask : nullptr,request,art);
        }
        auto copy=[](const void *data,size_t size) {
            void *p=std::malloc(size);
            if(!p)throw std::bad_alloc();
            return std::memcpy(p,data,size);
        };
        std::unique_ptr<void,decltype(&std::free)> buf(copy(result.data(),result.size()),std::free);
        if(preview && !mask.rgb.empty()){
            preview->bytes=static_cast<uint8_t*>(copy(mask.rgb.data(),mask.rgb.size()));
            preview->width=mask.w;preview->height=mask.h;
        }
        *out=buf.release();*outLen=result.size();
        return 0;
    } catch(const LiveCancelled &){return 5;}
      catch(const OtherCamera &e){return error(1,e.what());}
      catch(const Unsupported &e){return error(2,e.what());}
      catch(const Converted &e){return error(3,e.what());}
      catch(const std::exception &e){return error(4,e.what());}
      catch(...){return error(4,"处理照片时发生未知错误");}
}
