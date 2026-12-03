// SPDX-License-Identifier: AGPL-3.0-only
//
// Frame generation on iPhone/iPad ProMotion screens: motion between two
// frames is estimated by block matching on small luma pictures (1/16, then
// refined at 1/8), and the in-between frame moves both halfway along it,
// falling back to a plain blend where that doesn't match. Same method as the
// Windows (D3D11) version.

#import "PBFrameGen.h"
#import <IOSurface/IOSurfaceRef.h>
#import <Metal/Metal.h>

static NSString *const kFrameGenSource = @
    "#include <metal_stdlib>\n"
     "using namespace metal;\n"
     "constexpr sampler lin(filter::linear, address::clamp_to_edge, coord::normalized);\n"
     "static float luma(float3 c) { return dot(c, float3(0.299, 0.587, 0.114)); }\n"
     "kernel void l8(texture2d<float, access::sample> src [[texture(0)]],\n"
     "               texture2d<float, access::write> dst [[texture(1)]], uint2 g [[thread_position_in_grid]]) {\n"
     "  if (g.x >= dst.get_width() || g.y >= dst.get_height()) return;\n"
     "  float2 inv = 1.0 / float2(src.get_width(), src.get_height());\n"
     "  float2 base = float2(g) * 8.0;\n"
     "  float s = 0.0;\n"
     "  for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++)\n"
     "    s += luma(src.sample(lin, (base + float2(x * 2 + 1, y * 2 + 1)) * inv, level(0)).rgb);\n"
     "  dst.write(float4(s / 16.0), g);\n"
     "}\n"
     "kernel void l2(texture2d<float, access::sample> src [[texture(0)]],\n"
     "               texture2d<float, access::write> dst [[texture(1)]], uint2 g [[thread_position_in_grid]]) {\n"
     "  if (g.x >= dst.get_width() || g.y >= dst.get_height()) return;\n"
     "  float2 inv = 1.0 / float2(src.get_width(), src.get_height());\n"
     "  dst.write(float4(src.sample(lin, (float2(g) * 2.0 + 1.0) * inv, level(0)).r), g);\n"
     "}\n"
     "static float sad(texture2d<float, access::read> a, texture2d<float, access::read> b, int2 p, int2 d, int2 hi) {\n"
     "  float s = 0.0;\n"
     "  for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {\n"
     "    int2 q = clamp(p + int2(x, y), int2(0), hi);\n"
     "    int2 r = clamp(p + int2(x, y) + d, int2(0), hi);\n"
     "    s += abs(a.read(uint2(q)).r - b.read(uint2(r)).r);\n"
     "  }\n"
     "  return s;\n"
     "}\n"
     "kernel void me(texture2d<float, access::read> a [[texture(0)]], texture2d<float, access::read> b [[texture(1)]],\n"
     "               texture2d<float, access::sample> coarse [[texture(2)]],\n"
     "               texture2d<float, access::write> dst [[texture(3)]], constant int2 &cfg [[buffer(0)]],\n"
     "               uint2 g [[thread_position_in_grid]]) {\n"
     "  if (g.x >= dst.get_width() || g.y >= dst.get_height()) return;\n"
     "  int2 p = int2(g);\n"
     "  int2 hi = int2(a.get_width(), a.get_height()) - 1;\n"
     "  float2 start = float2(0.0);\n"
     "  if (cfg.y != 0) {\n"
     "    float2 uv = (float2(g) + 0.5) / float2(dst.get_width(), dst.get_height());\n"
     "    start = round(coarse.sample(lin, uv, level(0)).xy * 2.0);\n"
     "  }\n"
     "  float2 bestd = float2(0.0);\n"
     "  float best = sad(a, b, p, int2(0), hi) - 0.03;\n"
     "  float s0 = sad(a, b, p, int2(start), hi) - 0.02;\n"
     "  if (s0 < best) { best = s0; bestd = start; }\n"
     "  for (int y = -cfg.x; y <= cfg.x; y++) for (int x = -cfg.x; x <= cfg.x; x++) {\n"
     "    float2 d = start + float2(x, y);\n"
     "    float s = sad(a, b, p, int2(d), hi);\n"
     "    if (s < best) { best = s; bestd = d; }\n"
     "  }\n"
     "  dst.write(float4(bestd, best, 1.0), g);\n"
     "}\n"
     "kernel void mid(texture2d<float, access::sample> a [[texture(0)]], texture2d<float, access::sample> b [[texture(1)]],\n"
     "                texture2d<float, access::sample> m [[texture(2)]],\n"
     "                texture2d<float, access::write> dst [[texture(3)]], uint2 g [[thread_position_in_grid]]) {\n"
     "  if (g.x >= dst.get_width() || g.y >= dst.get_height()) return;\n"
     "  float2 inv = 1.0 / float2(dst.get_width(), dst.get_height());\n"
     "  float2 uv = (float2(g) + 0.5) * inv;\n"
     "  float2 mv = m.sample(lin, uv, level(0)).xy * 8.0 * inv;\n"
     "  float3 pa = a.sample(lin, uv - mv * 0.5, level(0)).rgb;\n"
     "  float3 pb = b.sample(lin, uv + mv * 0.5, level(0)).rgb;\n"
     "  float3 a0 = a.sample(lin, uv, level(0)).rgb;\n"
     "  float3 b0 = b.sample(lin, uv, level(0)).rgb;\n"
     "  float e = dot(abs(pa - pb), float3(1.0));\n"
     "  float e0 = dot(abs(a0 - b0), float3(1.0));\n"
     "  float3 c = e <= e0 + 0.06 ? (pa + pb) * 0.5 : (a0 + b0) * 0.5;\n"
     "  dst.write(float4(c, 1.0), g);\n"
     "}\n";

@implementation PBFrameGen {
  id<MTLDevice> _dev;
  id<MTLCommandQueue> _queue;
  id<MTLComputePipelineState> _l8, _l2, _me, _mid;
  id<MTLTexture> _l8t[2], _l16t[2], _mv16, _mv8;
  int _cur; // which luma pyramid the next frame fills
  BOOL _prevOk;
  size_t _w, _h;
  CVPixelBufferPoolRef _pool;
}

- (nullable instancetype)init {
  if (!(self = [super init])) return nil;
  _dev = MTLCreateSystemDefaultDevice();
  if (!_dev) return nil;
  _queue = [_dev newCommandQueue];
  NSError *err = nil;
  id<MTLLibrary> lib = [_dev newLibraryWithSource:kFrameGenSource options:nil error:&err];
  if (!lib) {
    NSLog(@"PulseStream frame generation: %@", err);
    return nil;
  }
  id<MTLComputePipelineState> __strong *dst[4] = {&_l8, &_l2, &_me, &_mid};
  NSString *names[4] = {@"l8", @"l2", @"me", @"mid"};
  for (int i = 0; i < 4; i++) {
    id<MTLFunction> f = [lib newFunctionWithName:names[i]];
    *dst[i] = f ? [_dev newComputePipelineStateWithFunction:f error:&err] : nil;
    if (!*dst[i]) return nil;
  }
  return self;
}

- (void)dealloc {
  if (_pool) CVPixelBufferPoolRelease(_pool);
}

- (id<MTLTexture>)tex:(size_t)w h:(size_t)h fmt:(MTLPixelFormat)fmt {
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt width:w height:h mipmapped:NO];
  d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
  d.storageMode = MTLStorageModePrivate;
  return [_dev newTextureWithDescriptor:d];
}

// A Metal view of a BGRA, IOSurface-backed pixel buffer (no copy).
- (nullable id<MTLTexture>)wrap:(CVPixelBufferRef)pb write:(BOOL)write {
  IOSurfaceRef surf = CVPixelBufferGetIOSurface(pb);
  if (!surf || CVPixelBufferGetPixelFormatType(pb) != kCVPixelFormatType_32BGRA) return nil;
  MTLTextureDescriptor *d =
      [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                         width:CVPixelBufferGetWidth(pb)
                                                        height:CVPixelBufferGetHeight(pb)
                                                     mipmapped:NO];
  d.usage = write ? (MTLTextureUsageShaderWrite | MTLTextureUsageShaderRead) : MTLTextureUsageShaderRead;
  d.storageMode = MTLStorageModeShared;
  return [_dev newTextureWithDescriptor:d iosurface:surf plane:0];
}

- (BOOL)ensureSize:(size_t)w h:(size_t)h {
  if (w == _w && h == _h && _mv8) return YES;
  size_t w8 = (w + 7) / 8, h8 = (h + 7) / 8, w16 = (w8 + 1) / 2, h16 = (h8 + 1) / 2;
  for (int i = 0; i < 2; i++) {
    _l8t[i] = [self tex:w8 h:h8 fmt:MTLPixelFormatR16Float];
    _l16t[i] = [self tex:w16 h:h16 fmt:MTLPixelFormatR16Float];
  }
  _mv16 = [self tex:w16 h:h16 fmt:MTLPixelFormatRGBA16Float];
  _mv8 = [self tex:w8 h:h8 fmt:MTLPixelFormatRGBA16Float];
  if (_pool) CVPixelBufferPoolRelease(_pool);
  _pool = NULL;
  NSDictionary *attrs = @{
    (id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA),
    (id)kCVPixelBufferWidthKey : @(w),
    (id)kCVPixelBufferHeightKey : @(h),
    (id)kCVPixelBufferIOSurfacePropertiesKey : @{},
    (id)kCVPixelBufferMetalCompatibilityKey : @YES,
  };
  CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)attrs, &_pool);
  _w = w;
  _h = h;
  _prevOk = NO;
  return _pool && _mv8 && _l8t[1];
}

- (void)run:(id<MTLComputeCommandEncoder>)enc pipe:(id<MTLComputePipelineState>)pipe w:(size_t)w h:(size_t)h {
  [enc setComputePipelineState:pipe];
  MTLSize tg = MTLSizeMake(8, 8, 1);
  [enc dispatchThreadgroups:MTLSizeMake((w + 7) / 8, (h + 7) / 8, 1) threadsPerThreadgroup:tg];
}

- (nullable CVPixelBufferRef)newMidFrom:(CVPixelBufferRef)prev to:(CVPixelBufferRef)cur {
  size_t w = CVPixelBufferGetWidth(cur), h = CVPixelBufferGetHeight(cur);
  // any failure: the saved pyramid no longer matches the next "previous"
  _prevOk = _prevOk && CVPixelBufferGetWidth(prev) == w;
  if (w < 16 || h < 16 || CVPixelBufferGetWidth(prev) != w || CVPixelBufferGetHeight(prev) != h) {
    _prevOk = NO;
    return NULL;
  }
  BOOL sizeOk = [self ensureSize:w h:h];
  id<MTLTexture> ta = [self wrap:prev write:NO], tb = [self wrap:cur write:NO];
  CVPixelBufferRef out = NULL;
  if (!sizeOk || !ta || !tb || CVPixelBufferPoolCreatePixelBuffer(NULL, _pool, &out) != kCVReturnSuccess || !out) {
    _prevOk = NO;
    return NULL;
  }
  id<MTLTexture> to = [self wrap:out write:YES];
  if (!to) {
    _prevOk = NO;
    CVPixelBufferRelease(out);
    return NULL;
  }
  const int pv = 1 - _cur;
  size_t w8 = _l8t[0].width, h8 = _l8t[0].height, w16 = _l16t[0].width, h16 = _l16t[0].height;
  id<MTLCommandBuffer> cb = [_queue commandBuffer];
  id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
  // luma pyramids of both frames (the previous one is rebuilt when missing)
  for (int k = _prevOk ? 1 : 0; k < 2; k++) {
    int slot = k == 0 ? pv : _cur;
    [enc setTexture:(k == 0 ? ta : tb) atIndex:0];
    [enc setTexture:_l8t[slot] atIndex:1];
    [self run:enc pipe:_l8 w:w8 h:h8];
    [enc setTexture:_l8t[slot] atIndex:0];
    [enc setTexture:_l16t[slot] atIndex:1];
    [self run:enc pipe:_l2 w:w16 h:h16];
  }
  // motion: +-4 at 1/16 (+-64 px), refined +-1 at 1/8
  int cfg16[2] = {4, 0}, cfg8[2] = {1, 1};
  [enc setTexture:_l16t[pv] atIndex:0];
  [enc setTexture:_l16t[_cur] atIndex:1];
  [enc setTexture:_l16t[pv] atIndex:2]; // unused (no coarser field)
  [enc setTexture:_mv16 atIndex:3];
  [enc setBytes:cfg16 length:sizeof(cfg16) atIndex:0];
  [self run:enc pipe:_me w:w16 h:h16];
  [enc setTexture:_l8t[pv] atIndex:0];
  [enc setTexture:_l8t[_cur] atIndex:1];
  [enc setTexture:_mv16 atIndex:2];
  [enc setTexture:_mv8 atIndex:3];
  [enc setBytes:cfg8 length:sizeof(cfg8) atIndex:0];
  [self run:enc pipe:_me w:w8 h:h8];
  // the in-between frame
  [enc setTexture:ta atIndex:0];
  [enc setTexture:tb atIndex:1];
  [enc setTexture:_mv8 atIndex:2];
  [enc setTexture:to atIndex:3];
  [self run:enc pipe:_mid w:w h:h];
  [enc endEncoding];
  [cb commit];
  [cb waitUntilCompleted];
  // the current pyramid is the previous one for the next frame
  _prevOk = YES;
  _cur = pv;
  if (cb.status != MTLCommandBufferStatusCompleted) {
    _prevOk = NO;
    CVPixelBufferRelease(out);
    return NULL;
  }
  return out;
}

@end
