// Final print layout, after all image edits but before encoding the two JPEGs.
// Keep photo pixels 1:1. Margins are multiples of 16 so the gain grid and
// JPEG block boundaries stay registered at the top and left edges.
namespace framing {
using Vec=optics::Sample;
static inline uint8_t byte(float v){return uint8_t(std::clamp(v+.5f,0.f,255.f));}
static const optics::Transfer transfer{};
static inline Vec load(const uint8_t* p){return Vec{float(p[0]),float(p[1]),float(p[2]),float(p[3])};}
static inline void put(uint8_t* row,Vec v){
    row[0]=byte(v[0]);row[1]=byte(v[1]);row[2]=byte(v[2]);
}
template<class Job> static void rows(int n,bool live,const Job& job){
    if(live)concurrent(n,job);else for(int y=0;y<n;y++)job(y);
}
static float ramp(float a){a=std::clamp(a,0.f,1.f);return a*a*(3-2*a);}
static float shadow(float x,float y,float w,float h,float penumbra){
    // Soft signed distance to the silhouette. Separate wide cast shadow
    // and short contact lobe rather than a uniform halo around the body.
    float a=std::max(std::abs(x)-w+0.095f,0.f);
    float b=std::max(std::abs(y)-h+0.095f,0.f);
    return ramp(.5f+(.095f-std::sqrt(a*a+b*b))/penumbra);
}
static Vec backdrop(Vec paint,float x,float y,bool portrait,bool fp){
    float hx=fp?.438f:.496f,hy=.275f;
    if(portrait)std::swap(hx,hy);
    float cast=shadow(x+.175f,y-.080f,hx,hy,.36f);
    float bounce=shadow(x+.073f,y-.040f,hx,hy,.19f);
    float near=shadow(x+.020f,y-.011f,hx,hy,.052f);
    float key=std::clamp(.86f+.059f*x-.056f*y-.057f*(x*x+y*y),.60f,1.02f);
    float light=key*(1-.57f*cast)*(1-.44f*bounce)*(1-.45f*near);
    return (paint+Vec{1,2,4,0})*light;
}
// Integrate the exact adjusted SDR base over the miniature screen's pixel
// footprints in linear light. Preserve the crop even when the LCD is 3:2.
static Vec replay(const Pixels& src,int x,int y,int w,int h){
    int x0=int(int64_t(x)*src.w/w),y0=int(int64_t(y)*src.h/h);
    int x1=std::max(x0+1,int(int64_t(x+1)*src.w/w));
    int y1=std::max(y0+1,int(int64_t(y+1)*src.h/h));
    Vec sum{};
    for(int j=y0;j<y1;j++){
        auto p=src.rgb.data()+3*(size_t(j)*src.w+x0);
        for(int i=x0;i<x1;i++,p+=3)for(int c=0;c<3;c++)sum[c]+=transfer.linear[p[c]];
    }
    sum/=float((x1-x0)*(y1-y0));
    for(int c=0;c<3;c++)sum[c]=transfer.code(sum[c]);
    return sum;
}
static void studio(Pixels& dst,const Pixels& photo,const SigmaArt& a,Vec paint,bool live){
    const bool vertical=a.x>0,fp=a.isFP2!=0;
    const int w=vertical ? a.x : dst.w,h=vertical ? dst.h : a.y,aw=a.layerW,ah=a.layerH;
    // Swift resampled the cut-out to its final size with a Lanczos filter.
    // Rotate by integer addressing only. The LCD follows the same transform.
    const float span=float(aw);
    const int bw=vertical ? ah:aw,bh=vertical ? aw:ah;
    const int bx=int(std::round(w*.514f-bw*.5f)),by=int(std::round(h*.475f-bh*.5f));
    const float cx=bx+bw*.5f,cy=by+bh*.5f;
    const float sw=vertical?a.lcdH:a.lcdW,sh=vertical?a.lcdW:a.lcdH;
    const float dx=bx+(vertical?a.lcdY:a.lcdX)+sw*.5f;
    const float dy=by+(vertical?aw-a.lcdX-a.lcdW:a.lcdY)+sh*.5f;
    const float zoom=std::min(sw/photo.w,sh/photo.h);
    int rw=std::max(1,int(std::round(photo.w*zoom))),rh=std::max(1,int(std::round(photo.h*zoom)));
    int rx=int(std::round(dx-.5f*rw)),ry=int(std::round(dy-.5f*rh));
    require(w>0 && h>0 && aw>1 && ah>1 && a.lcdW>0 && a.lcdH>0,"相机回放尺寸无效");
    // Smooth light on the table needs far fewer samples than the LCD.
    constexpr int step=8;
    int stride=w/step+2;
    std::vector<Vec> field(size_t(stride)*(h/step+2));
    rows(h/step+2,live,[&](int j){
        for(int i=0;i<stride;i++)field[size_t(j)*stride+i]=backdrop(paint,(i*step+.5f-cx)/span,(j*step+.5f-cy)/span,vertical,fp);
    });
    Vec tint=paint/255.f;
    rows(h,live,[&](int y){
        auto dstRow=dst.rgb.data()+size_t(y)*dst.w*3;
        const float b=float(y%step)/step;
        const auto row=field.data()+size_t(y/step)*stride;
        uint32_t seed=(uint32_t(y)+1u)*0x9e3779b9u;
        for(int x=0;x<w;x++,dstRow+=3){
            const auto r=row+x/step;
            const float t=float(x%step)/step;
            Vec table=(r[0]*(1-t)+r[1]*t)*(1-b)+(r[stride]*(1-t)+r[stride+1]*t)*b;
            seed=1664525u*seed+1013904223u;
            table+=(float(seed>>24)/255.f-.5f)*1.8f;
            if(x<bx || x>=bx+bw || y<by || y>=by+bh){put(dstRow,table);continue;}
            const int i=vertical ? aw-1-(y-by) : x-bx;
            const int j=vertical ? x-bx : y-by;
            Vec body=load(a.art+4*(size_t(j)*aw+i));
            const float opacity=body[3]/255.f;
            // Keep the photographed specular highlights. Add restrained
            // reflected table light and a key from the upper right.
            float light=.952f+.062f*((x-cx)-(y-cy))/span;
            Vec shaded=body*light+(tint-.5f)*body*.060f;
            if(x>=rx && x<rx+rw && y>=ry && y<ry+rh){
                const float sx=(x+.5f-dx)/sw,sy=(y+.5f-dy)/sh;
                float glass=.028f+.08f*ramp(.47f+sx-sy);
                Vec screen=replay(photo,x-rx,y-ry,rw,rh);
                // Glass sits in front of the image, retaining the original
                // bezel's reflection but never consuming HDR headroom.
                shaded=screen*(.955f-.09f*(sx*sx+sy*sy))+body*glass+Vec{2,2,2,0};
            }
            put(dstRow,shaded+table*(1-opacity));
        }
    });
}
// Composite the caption and label in linear light. Recompute
// gain only on touched 2x2 footprints, so white lettering stays at reference
// white even if the underlying image contains a bright highlight.
static void overlay(Pixels& photo,Gain& map,const SigmaArt& a){
    int y0=photo.h-a.layerH,n=map.color?3:1;
    double stops[256];for(int i=0;i<256;i++)stops[i]=std::exp2(map.low+(map.high-map.low)*i/255.);
    for(int y=y0&~1;y<photo.h;y+=2)for(int x=0;x<photo.w;x+=2){
        auto g=map.pixels.rgb.data()+n*(size_t(y/2)*map.pixels.w+x/2);
        Vec sd{},hd{};bool touched=false;
        for(int j=y;j<std::min(y+2,photo.h);j++)for(int i=x;i<std::min(x+2,photo.w);i++){
            auto d=photo.rgb.data()+3*(size_t(j)*photo.w+i);
            auto label=j<y0 ? nullptr:a.art+4*(size_t(j-y0)*photo.w+i);
            float alpha=label ? label[3]/255.f:0.f;
            touched|=alpha>0;
            for(int c=0;c<3;c++){
                float bg=transfer.linear[d[c]],fg=alpha>0 ? transfer.linear[byte(label[c]/alpha)]*alpha:0;
                float off=map.color ? 1.f/64.f:0.f;
                float result=bg*(1-alpha)+fg;
                if(alpha>0)d[c]=transfer.code(result);
                sd[c]+=result+off;
                hd[c]+=float(((bg+off)*stops[g[map.color ? c:0]]-off)*(1-alpha)+fg+off);
            }
        }
        if(touched)for(int k=0;k<n;k++){
            float base=map.color ? sd[k]:optics::Y(sd),hdr=map.color ? hd[k]:optics::Y(hd);
            double ev=base>0 ? std::log2(std::max(1e-10f,hdr/base)):0;
            g[k]=byte(float(255.*(ev-map.low)/(map.high-map.low)));
        }
    }
}
static void pad(Pixels& pixels,int channels,const SigmaArt& a,uint8_t code){
    const int w=(a.width+1)/2,h=(a.height+1)/2;
    Pixels out{w,h,std::vector<uint8_t>(size_t(w)*h*channels,code)};
    require(a.x/2+pixels.w<=w && a.y/2+pixels.h<=h,"增益图与相框尺寸不匹配");
    for(int j=0;j<pixels.h;j++)std::memcpy(out.rgb.data()+(size_t(j+a.y/2)*w+a.x/2)*channels,
        pixels.rgb.data()+size_t(j)*pixels.w*channels,pixels.w*channels);
    pixels=std::move(out);
}
static void apply(Pixels& full,Gain& gain,Pixels* mask,const SigmaArt& a,bool live){
    require(a.style>=1 && a.style<=4 && a.art && a.x>=0 && a.y>=0 && (a.x%16)==0 && (a.y%16)==0 &&
            a.width>0 && a.height>0 && int64_t(a.width)*a.height<=110000000 &&
            a.layerW>0 && a.layerH>0 && gain.high>gain.low,"相框布局无效");
    if(a.style==4){
        const bool portrait=full.h>full.w;
        require((portrait ? (a.x>0 && a.y==0) : (a.x==0 && a.y>0)) &&
                a.width-full.w==a.x && a.height-full.h==a.y,"回放区域与照片尺寸不匹配");
    }else{
        require(a.width==full.w+2LL*a.x && a.height-full.h>=a.y &&
                a.layerW==full.w && (a.style==2 ? a.layerH<=full.h : a.layerH<=a.height-full.h-a.y),"水印尺寸无效");
    }
    if(a.style==2)overlay(full,gain,a);
    if(a.width==full.w && a.height==full.h)return;
    Vec paint{float(a.rgb>>16&255),float(a.rgb>>8&255),float(a.rgb&255),255};
    Pixels page{a.width,a.height,std::vector<uint8_t>(size_t(a.width)*a.height*3)};
    if(a.style==4)studio(page,full,a,paint,live);
    const int begin=a.style==4 ? a.y:0;
    rows(a.height-begin,live,[&](int n){
        int y=n+begin;
        auto target=page.rgb.data()+size_t(y)*a.width*3;
        bool inPhoto=y>=a.y && y<a.y+full.h;
        if(inPhoto){
            std::memcpy(target+a.x*3,full.rgb.data()+size_t(y-a.y)*full.w*3,full.w*3);
            if(a.style==4)return; // The left panel already contains the portrait camera.
            for(int i=0;i<a.x;i++){put(target+i*3,paint);put(target+(a.width-i-1)*3,paint);}
        }else{
            for(int i=0;i<a.width;i++)put(target+i*3,paint);
            if((a.style==1 || a.style==3) && y>=a.height-a.layerH){
                auto ink=a.art+4*(size_t(y-a.height+a.layerH)*full.w);
                for(int x=0;x<full.w;x++,ink+=4)if(ink[3])put(target+(a.x+x)*3,load(ink)+paint*(1-ink[3]/255.f));
            }
        }
    });
    full=std::move(page);
    // For RGB the encoded range includes negative stops. Zero bytes
    // would darken artwork. Use the nearest representable code for 0 EV.
    auto neutral=byte(float(-255.*gain.low/(gain.high-gain.low)));
    pad(gain.pixels,gain.color?3:1,a,neutral);
    if(mask && !mask->rgb.empty())pad(*mask,1,a,0);
}
}
