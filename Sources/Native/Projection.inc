// Coordinates describe pixel edges in the unit square. Sample both layers at
// their own pixel centers. Aligned crops and quarter-turns use exact samples.
namespace projection {
static void validate(const SigmaWarp& m){
    require(m.width>0 && m.height>0 && m.width<=65535 && m.height<=65535 &&
            int64_t(m.width)*m.height<=50000000,"构图输出尺寸无效");
    for(double y:{0.,1.})for(double x:{0.,1.}){
        double z=m.g*x+m.h*y+m.i;
        double u=(m.a*x+m.b*y+m.c)/z,v=(m.d*x+m.e*y+m.f)/z;
        require(z>1e-8 && u>=-1e-6 && u<=1.000001 && v>=-1e-6 && v<=1.000001,"请将裁剪框移入照片范围");
    }
}
static inline void cubic(float t,float *k){
    k[0]=-.5f*t*(1-t)*(1-t);
    k[1]=1+t*t*(1.5f*t-2.5f);
    k[2]=t*(.5f+t*(2-1.5f*t));
    k[3]=-.5f*t*t*(1-t);
}
template<int channels> static Pixels sample(const Pixels& src,const SigmaWarp& m,int w,int h,bool parallel=false){
    require(src.w>0 && src.h>0 && src.rgb.size()==size_t(src.w)*src.h*channels,"构图图层尺寸错误");
    Pixels dst{w,h,std::vector<uint8_t>(size_t(w)*h*channels)};
    auto rowJob=[&](int j){
        const double y=(j+.5)/h,u=m.b*y+m.c,v=m.e*y+m.f,q=m.h*y+m.i;
        auto out=dst.rgb.data()+size_t(j)*w*channels;
        for(int i=0;i<w;i++,out+=channels){
            const double x=(i+.5)/w,iz=1./(m.g*x+q);
            const double sx=(m.a*x+u)*iz*src.w-.5,sy=(m.d*x+v)*iz*src.h-.5;
            const int rx=std::clamp(int(sx+.5),0,src.w-1),ry=std::clamp(int(sy+.5),0,src.h-1);
            if(std::abs(sx-rx)<1e-6 && std::abs(sy-ry)<1e-6){
                std::memcpy(out,src.rgb.data()+channels*(size_t(ry)*src.w+rx),channels);
                continue;
            }
            const int ix=int(std::floor(sx)),iy=int(std::floor(sy));
            float dx[4],dy[4],sum[channels]={};
            cubic(float(sx-ix),dx);cubic(float(sy-iy),dy);
            int xs[4];
            for(int k=0;k<4;k++)xs[k]=std::clamp(ix+k-1,0,src.w-1)*channels;
            for(int k=0;k<4;k++){
                int ty=std::clamp(iy+k-1,0,src.h-1);
                auto row=src.rgb.data()+size_t(ty)*src.w*channels;
                for(int c=0;c<channels;c++){
                    float a=0;
                    for(int n=0;n<4;n++)a+=dx[n]*row[xs[n]+c];
                    sum[c]+=a*dy[k];
                }
            }
            for(int c=0;c<channels;c++)out[c]=uint8_t(std::clamp(sum[c]+.5f,0.f,255.f));
        }
    };
    if(parallel)concurrent(h,rowJob);
    else for(int j=0;j<h;j++)rowJob(j);
    return dst;
}

// Preserve the camera's TIFF offsets, maker notes, capture parameters and GPS.
// Invalidate and erase the old embedded thumbnail so it can't reveal the crop.
static std::string metadata(V source,int width,int height,bool upright=true){
    V t=source.substr(6);
    std::string result(source);
    auto set=[&](size_t offset,unsigned value,int bytes){
        part(t,offset,bytes);
        for(int i=0;i<bytes;i++)result[6+offset+i]=char(value>>(8*i));
    };
    size_t main=readInt(t,4,4,true),exif=readInt(entry(t,main,0x8769),8,4,true);
    for(auto dir:{main,exif}){
        size_t n=readInt(t,dir,2,true);
        for(size_t k=0;k<n;k++){
            size_t off=dir+2+12*k;
            auto tag=readInt(t,off,2,true),type=readInt(t,off+2,2,true);
            if((type!=3 && type!=4) || readInt(t,off+4,4,true)!=1)continue;
            if((tag==0x112 && upright) || tag==0x100 || tag==0x101 || tag==0xa002 || tag==0xa003)
                set(off+8,tag==0x112 ? 1 : (tag==0x100 || tag==0xa002 ? width : height),type==3 ? 2 : 4);
        }
    }
    size_t next=main+2+12*readInt(t,main,2,true),thumb=readInt(t,next,4,true);
    if(thumb){
        set(next,0,4);
        unsigned n=readInt(t,thumb,2,true);
        size_t start=0,len=0;
        for(unsigned k=0;k<n;k++){
            auto e=part(t,thumb+2+12*k,12);
            if(readInt(e,0,2,true)==0x201)start=readInt(e,8,4,true);
            if(readInt(e,0,2,true)==0x202)len=readInt(e,8,4,true);
        }
        if(start && len && starts(part(t,start,len),soi))
            std::fill_n(result.begin()+6+start,len,char(0));
    }
    return result;
}
}
