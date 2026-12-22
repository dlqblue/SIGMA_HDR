#pragma once
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// Homography from the upright output unit square to native camera coordinates.
// Use the same mapping on the primary, auxiliary map and diagnostic view.
typedef struct {
    int width, height;
    double a,b,c,d,e,f,g,h,i;
} SigmaWarp;
// Optional one-channel preview of absolute base and gain change, before JPEG encoding.
// The caller owns both output buffers and releases each with free().
typedef struct { uint8_t *bytes; int width, height; } SigmaPreview;
// One cache per previewed photo. A pulse without bytes polls cancellation.
// Draft bytes are valid only for the duration of the synchronous callback.
typedef struct SigmaLive SigmaLive;
SigmaLive *sigma_live_create(void);
void sigma_live_destroy(SigmaLive *cache);
typedef int (*SigmaPulse)(void *owner,const void *data,size_t bytes);
typedef struct {
    SigmaLive *cache;
    SigmaPulse pulse;
    void *owner;
    int draft;
    int parallel; // A single export can use the row workers without retaining a preview cache.
} SigmaRequest;
// Optional sRGB premultiplied RGBA layer. Coordinates use upright pixel edges.
// For the studio layout the layer is the cut-out camera and the LCD is in layer pixels.
typedef struct {
    int style,width,height,x,y,layerW,layerH;
    int lcdX,lcdY,lcdW,lcdH,isFP2;
    uint32_t rgb;
    const uint8_t *art;
} SigmaArt;
// mode -4 isolates the converted primary, -3 returns the SDR primary, -1 checks the camera and container, 0/1 preserve the 3.4 renderers.
int sigma_transform(const void *p, size_t len, const void *icc, size_t iccLen, int mode, int strength, int evTenths, const SigmaWarp *warp,
                    const SigmaArt *art,const SigmaRequest *request, SigmaPreview *preview, void **out, size_t *outLen, char *why, size_t whyLen);
#ifdef __cplusplus
}
#endif
