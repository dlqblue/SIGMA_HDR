// Reconstruct luminance before reducing RGB to one gain channel. Stay in
// linear sRGB and write zero offsets so a common gain preserves chromaticity.
static Gain highlightMap(const Photo &source) {
    auto base = decode(source.base, 2);
    auto gain = decode(source.map, 1);
    require(base.w==gain.w && base.h==gain.h, "主图与增益图尺寸不匹配");
    const size_t count = size_t(base.w) * base.h;
    constexpr double weights[] = {.2126,.7152,.0722};
    double weighted[3][256], boost[256];
    for(int k=0;k<256;k++){
        double v=k/255., linear=v<=.04045?v/12.92:std::pow((v+.055)/1.055,2.4);
        boost[k]=std::exp2(source.low+(source.high-source.low)*v);
        for(int c=0;c<3;c++) weighted[c][k]=weights[c]*linear;
    }
    std::vector<float> sdr(count), hdr(count);
    // Full-frame histogram. A second peak from supported 2x2 footprints lets
    // small coherent reflections count without letting one hot pixel set the knee.
    std::array<unsigned,8193> hist{};
    float cluster=0;
    for(size_t j=0;j<count;j++){
        double s=0,h=0;
        for(int c=0;c<3;c++){
            size_t i=j*3+c;
            double y=weighted[c][base.rgb[i]];
            s+=y;
            h+=(y+weights[c]*source.offset)*boost[gain.rgb[i]];
        }
        sdr[j]=s;
        hdr[j]=std::max(0.,h-source.offset);
        ++hist[std::min(8192u,unsigned(hdr[j]*1024))];
        if(j>=size_t(base.w) && j%base.w)
            cluster=std::max(cluster,std::min({hdr[j],hdr[j-1],hdr[j-base.w],hdr[j-base.w-1]}));
    }
    size_t q=8192, seen=0;
    for(;q>0;--q) if((seen+=hist[q])>count/10000) break;
    const double peak=std::max(double(cluster),q/1024.);
    // No global attenuation for bright scenes. Identity up to at least 3.5x
    // reference white, then a monotonic C1 shoulder for the strongest lights.
    const double knee=std::clamp(peak*.84,3.5,4.0);
    const double capacity=std::round(source.capacity*1e6)/1e6;
    require(capacity>0,"无法读取原厂显示余量");
    Pixels mono{base.w,base.h,std::vector<unsigned char>(count)};
    for(size_t j=0;j<count;j++) {
        double s=sdr[j], target=hdr[j];
        if(target<=s || s<=0.) continue;
        if(target>knee){
            double excess=target-knee;
            target=knee+excess/(1.+.14*excess);
        }
        // Regularize near black only, avoiding division noise and colored fringes.
        const double floor=source.offset*(1.-smoothStep(s,.002,.055));
        double stop=std::log2((target+floor)/(s+floor));
        mono.rgb[j]=static_cast<unsigned char>(std::clamp(std::nearbyint(stop*255./capacity),0.,255.));
    }
    return {std::move(mono),0,capacity,capacity,false};
}
