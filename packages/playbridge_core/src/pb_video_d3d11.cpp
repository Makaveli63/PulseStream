// SPDX-License-Identifier: AGPL-3.0-only
//
// Windows zero-copy video path: FFmpeg decodes with D3D11VA on our own
// D3D11 device (created on Flutter's adapter), the GPU video processor
// converts NV12/P010 -> BGRA into DXGI shared textures, and Flutter samples
// them directly (GpuSurfaceTexture). No frame ever goes through the CPU,
// like PXPlay's D3D11 renderer. Software-decoded frames are uploaded into the
// same textures, so the plugin always uses the GPU surface once this is set up.

#ifdef _WIN32

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <dxgi.h>

#include <chrono>
#include <mutex>
#include <atomic>
#include <initializer_list>
#include <thread>

extern "C" {
#include "pb_internal.h"
}

namespace {

constexpr int kSurfaces = 8; // shown + Flutter's + up to 3 waiting + 2 being drawn (frame + generated one) + spare

struct Surface {
	ID3D11Texture2D *tex = nullptr;
	HANDLE handle = nullptr;
	ID3D11VideoProcessorOutputView *out_view = nullptr;
	ID3D11RenderTargetView *rtv = nullptr;
	ID3D11ShaderResourceView *srv = nullptr; // frame generation reads it back
};

// Like PXPlay: the decoder textures are created with SRV binding and drawn
// straight into the output with a YUV->RGB pixel shader (no video processor).
const char kShader[] = R"(
Texture2DArray<float> texY : register(t0);
Texture2DArray<float2> texC : register(t1);
SamplerState smp : register(s0);
cbuffer C : register(b0) { float4 scale; float4 src; float4 opt; }; // src: size, 1/size; opt.x: sharpness
Texture2D<float4> texRGB : register(t5); // FSR passes
struct V { float4 pos : SV_Position; float2 uv : TEXCOORD0; };
V vs(uint id : SV_VertexID)
{
	V o;
	float2 t = float2((id << 1) & 2, id & 2);
	o.pos = float4(t * float2(2, -2) + float2(-1, 1), 0, 1);
	o.uv = t * scale.xy;
	return o;
}
// opt.w: anti-banding on; opt.z: this pass writes the final picture
// (then dithered). Interleaved gradient noise: blue-noise-like, no texture.
float ign(float2 p) { return frac(52.9829189 * frac(dot(p, float2(0.06711056, 0.00583715)))); }
float3 finish(float3 c, float2 p)
{
	if(opt.w > 0.5 && opt.z > 0.5)
		c += (ign(p) - 0.5) / 255.0; // dither: no steps when written in 8 bits
	return saturate(c);
}
float4 ps(V i) : SV_Target
{
	float y = texY.Sample(smp, float3(i.uv, 0));
	float2 c = texC.Sample(smp, float3(i.uv, 0));
	if(opt.w > 0.5)
	{
		// deband (like mpv / PXPlay): 4 points 8-16 px away at a random angle;
		// where they all are within a few levels (a smooth gradient the
		// encoder turned into steps), use their average
		float a = ign(i.pos.xy) * 6.2831853;
		float r = 8.0 + 8.0 * ign(i.pos.yx + 17.0);
		float2 d = float2(cos(a), sin(a)) * r * src.zw * scale.xy;
		float2 e = float2(-d.y, d.x);
		float y1 = texY.Sample(smp, float3(i.uv + d, 0)), y2 = texY.Sample(smp, float3(i.uv - d, 0));
		float y3 = texY.Sample(smp, float3(i.uv + e, 0)), y4 = texY.Sample(smp, float3(i.uv - e, 0));
		float dy = max(max(abs(y1 - y), abs(y2 - y)), max(abs(y3 - y), abs(y4 - y)));
		if(dy < 3.0 / 255.0)
			y = (y1 + y2 + y3 + y4) * 0.25;
		float2 c1 = texC.Sample(smp, float3(i.uv + d, 0)), c2 = texC.Sample(smp, float3(i.uv - d, 0));
		float2 c3 = texC.Sample(smp, float3(i.uv + e, 0)), c4 = texC.Sample(smp, float3(i.uv - e, 0));
		float2 dc2 = max(max(abs(c1 - c), abs(c2 - c)), max(abs(c3 - c), abs(c4 - c)));
		if(max(dc2.x, dc2.y) < 2.0 / 255.0)
			c = (c1 + c2 + c3 + c4) * 0.25;
	}
	y = (y - 0.0627451) * 1.1643836;
	c = (c - 0.5019608) * 1.1383929;
	float3 rgb = float3(y + 1.5748 * c.y, y - 0.1873 * c.x - 0.4681 * c.y, y + 1.8556 * c.x);
	return float4(finish(rgb, i.pos.xy), 1);
}

// FSR-style upscale (like PXPlay's FSR 1): 4x4 Catmull-Rom, clamped to the
// 2x2 neighbourhood to avoid ringing (the EASU idea).
float cr(float x)
{
	x = abs(x);
	return x < 1 ? (1.5 * x - 2.5) * x * x + 1 : (x < 2 ? ((-0.5 * x + 2.5) * x - 4) * x + 2 : 0);
}
float3 ld(int2 p)
{
	return texRGB.Load(int3(clamp(p, int2(0, 0), int2(src.xy) - 1), 0)).rgb;
}
float4 ps_up(V i) : SV_Target
{
	float2 pos = i.uv * src.xy - 0.5;
	int2 b = int2(floor(pos));
	float2 f = pos - floor(pos);
	float3 acc = 0, mn = 1, mx = 0;
	float ws = 0;
	[unroll] for(int y = -1; y <= 2; y++)
	[unroll] for(int x = -1; x <= 2; x++)
	{
		float3 c = ld(b + int2(x, y));
		float w = cr(x - f.x) * cr(y - f.y);
		acc += c * w;
		ws += w;
		if(x >= 0 && x <= 1 && y >= 0 && y <= 1)
		{
			mn = min(mn, c);
			mx = max(mx, c);
		}
	}
	return float4(finish(clamp(acc / ws, mn, mx), i.pos.xy), 1);
}

// ---- Frame generation (like Asobi's optical flow): motion between the last
// two frames is estimated on small luma pictures (1/16 then 1/8 of the
// size, block matching), then the in-between frame is drawn by moving both
// halfway along it. t2: previous / input, t3: current, t4: motion field.
Texture2D<float4> fgA : register(t2);
Texture2D<float4> fgB : register(t3);
Texture2D<float4> fgM : register(t4);
float luma(float3 c) { return dot(c, float3(0.299, 0.587, 0.114)); }
// 1/8 luma of an RGB picture: 16 bilinear taps (2x2 averages) per 8x8 block
float4 ps_l8(V i) : SV_Target
{
	float2 base = floor(i.pos.xy) * 8.0;
	float s = 0;
	[unroll] for(int y = 0; y < 4; y++)
	[unroll] for(int x = 0; x < 4; x++)
		s += luma(fgA.SampleLevel(smp, (base + float2(x * 2 + 1, y * 2 + 1)) * src.zw, 0).rgb);
	return s / 16.0;
}
// half size of a luma picture
float4 ps_l2(V i) : SV_Target
{
	float2 p = floor(i.pos.xy) * 2.0 + 1.0;
	return fgA.SampleLevel(smp, p * src.zw, 0).r;
}
float sad(int2 p, int2 d)
{
	int2 hi = int2(src.xy) - 1;
	float s = 0;
	[unroll] for(int y = -1; y <= 1; y++)
	[unroll] for(int x = -1; x <= 1; x++)
	{
		int2 a = clamp(p + int2(x, y), int2(0, 0), hi);
		int2 b = clamp(p + int2(x, y) + d, int2(0, 0), hi);
		s += abs(fgA.Load(int3(a, 0)).r - fgB.Load(int3(b, 0)).r);
	}
	return s;
}
// block matching: previous(p) ~ current(p + d). opt.y: search radius,
// opt.z: 1 = start from the coarser field (fgM, twice smaller)
float4 ps_me(V i) : SV_Target
{
	int2 p = int2(i.pos.xy);
	float2 start = float2(0, 0);
	if(opt.z > 0.5)
		start = round(fgM.SampleLevel(smp, (float2(p) + 0.5) * src.zw, 0).xy * 2.0);
	int r = (int)opt.y;
	float2 best_d = float2(0, 0);
	float best = sad(p, int2(0, 0)) - 0.03; // still picture wins ties
	float s0 = sad(p, int2(start)) - 0.02;
	if(s0 < best)
	{
		best = s0;
		best_d = start;
	}
	[loop] for(int y = -r; y <= r; y++)
	[loop] for(int x = -r; x <= r; x++)
	{
		float2 d = start + float2(x, y);
		float s = sad(p, int2(d));
		if(s < best)
		{
			best = s;
			best_d = d;
		}
	}
	return float4(best_d, best, 1);
}
// the in-between frame (output size): fgA previous, fgB current, fgM the
// 1/8 motion field in 1/8 pixels
float4 ps_mid(V i) : SV_Target
{
	float2 uv = i.uv;
	float2 mv = fgM.SampleLevel(smp, uv, 0).xy * 8.0 * src.zw;
	float3 a = fgA.SampleLevel(smp, uv - mv * 0.5, 0).rgb;
	float3 b = fgB.SampleLevel(smp, uv + mv * 0.5, 0).rgb;
	float3 a0 = fgA.SampleLevel(smp, uv, 0).rgb;
	float3 b0 = fgB.SampleLevel(smp, uv, 0).rgb;
	float e = dot(abs(a - b), float3(1, 1, 1));
	float e0 = dot(abs(a0 - b0), float3(1, 1, 1));
	// where moving doesn't match (things appearing / hidden), the plain blend
	float3 c = e <= e0 + 0.06 ? (a + b) * 0.5 : (a0 + b0) * 0.5;
	return float4(c, 1);
}

// RCAS (FSR 1 robust contrast-adaptive sharpening) at output resolution.
float4 ps_rcas(V i) : SV_Target
{
	int2 c = int2(i.pos.xy);
	float3 e = ld(c), b = ld(c + int2(0, -1)), d = ld(c + int2(-1, 0)), f = ld(c + int2(1, 0)), h = ld(c + int2(0, 1));
	float3 mn4 = min(min(b, d), min(f, h));
	float3 mx4 = max(max(b, d), max(f, h));
	float3 hitMin = mn4 / (4.0 * mx4 + 1e-5);
	float3 hitMax = (1.0 - mx4) / (4.0 * mn4 - 4.0 - 1e-5);
	float3 l = max(-hitMin, hitMax);
	float lobe = max(-0.1875, min(max(l.r, max(l.g, l.b)), 0.0)) * opt.x;
	float3 col = (lobe * (b + d + f + h) + e) / (4.0 * lobe + 1.0);
	return float4(finish(col, i.pos.xy), 1);
}
)";

struct Shader {
	bool tried = false, ok = false;
	ID3D11VertexShader *vs = nullptr;
	ID3D11PixelShader *ps = nullptr;
	ID3D11PixelShader *ps_up = nullptr;
	ID3D11PixelShader *ps_rcas = nullptr;
	ID3D11PixelShader *ps_l8 = nullptr, *ps_l2 = nullptr, *ps_me = nullptr, *ps_mid = nullptr;
	ID3D11SamplerState *smp = nullptr;
	ID3D11RasterizerState *rs = nullptr;
	ID3D11Buffer *cb = nullptr;

	ID3D11Texture2D *src = nullptr; // decoder pool the views below belong to
	static constexpr int kViews = 64;
	ID3D11ShaderResourceView *y[kViews] = {};
	ID3D11ShaderResourceView *c[kViews] = {};
} g_sh;



std::mutex g_mutex; // front / in_use / dimensions
ID3D11Query *g_done = nullptr; // GPU work finished on a surface
ID3D11Device *g_dev = nullptr;
ID3D11DeviceContext *g_ctx = nullptr;
ID3D11VideoDevice *g_vdev = nullptr;
ID3D11VideoContext *g_vctx = nullptr;
ID3D11VideoProcessorEnumerator *g_venum = nullptr;
ID3D11VideoProcessor *g_vp = nullptr;
UINT g_vp_in_w = 0, g_vp_in_h = 0, g_vp_out_w = 0, g_vp_out_h = 0;

Surface g_surf[kSurfaces];
int g_surf_w = 0, g_surf_h = 0;
int g_front = -1;
int g_in_use = -1;

// Frame pacing (like PXPlay's 2-frame buffer + vsync): decoded frames wait in
// a small queue and one is shown per screen refresh, so bursts from the
// network come out evenly spaced instead of as stutters.
int g_queue[kSurfaces];
int g_qn = 0;
int g_backlog = 0; // refreshes in a row with a frame still waiting
int g_drawing = -1; // surface being drawn, not yet queued

// Frame generation: on, and the screen refreshes at least ~1.7x faster than
// the stream (e.g. 120/144 Hz screen, 60 fps stream).
std::atomic<bool> g_fg_wanted{ false };
std::atomic<bool> g_fg_live{ false };
std::atomic<float> g_refresh_ms{ 16.7f };
float g_stream_ms = 1000.0f / 60.0f;
std::atomic<bool> g_pacer_on{ false };
std::thread g_pacer;

bool queued(int c)
{
	for(int i = 0; i < g_qn; i++)
		if(g_queue[i] == c)
			return true;
	return false;
}
bool g_failed_once = false;
bool g_enabled = false; // off in compatibility mode: frames then go through the CPU buffer

template <typename T> void release(T *&p)
{
	if(p)
	{
		p->Release();
		p = nullptr;
	}
}

// FSR-style output (0 = off): drawn at the window's size, then sharpened.
int g_fsr_w = 0, g_fsr_h = 0;
float g_fsr_sharp = 0;
bool g_deband = true; // anti-banding + dithering
struct Target {
	ID3D11Texture2D *tex = nullptr;
	ID3D11RenderTargetView *rtv = nullptr;
	ID3D11ShaderResourceView *srv = nullptr;
	int w = 0, h = 0;
} g_mid, g_up;

void free_target(Target &t)
{
	release(t.srv);
	release(t.rtv);
	release(t.tex);
	t.w = t.h = 0;
}

bool ensure_target(Target &t, int w, int h, DXGI_FORMAT fmt = DXGI_FORMAT_B8G8R8A8_UNORM)
{
	if(t.tex && t.w == w && t.h == h)
		return true;
	free_target(t);
	D3D11_TEXTURE2D_DESC d = {};
	d.Width = (UINT)w;
	d.Height = (UINT)h;
	d.MipLevels = 1;
	d.ArraySize = 1;
	d.Format = fmt;
	d.SampleDesc.Count = 1;
	d.Usage = D3D11_USAGE_DEFAULT;
	d.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
	if(FAILED(g_dev->CreateTexture2D(&d, nullptr, &t.tex)) || FAILED(g_dev->CreateRenderTargetView(t.tex, nullptr, &t.rtv))
			|| FAILED(g_dev->CreateShaderResourceView(t.tex, nullptr, &t.srv)))
	{
		free_target(t);
		return false;
	}
	t.w = w;
	t.h = h;
	return true;
}

void free_surfaces()
{
	for(auto &s : g_surf)
	{
		release(s.out_view);
		release(s.rtv);
		release(s.srv);
		release(s.tex);
		s.handle = nullptr;
	}
	g_surf_w = g_surf_h = 0;
	std::lock_guard<std::mutex> lock(g_mutex);
	g_front = -1;
	g_qn = 0;
}

void free_processor()
{
	for(auto &s : g_surf)
		release(s.out_view);
	release(g_vp);
	release(g_venum);
	g_vp_in_w = g_vp_in_h = g_vp_out_w = g_vp_out_h = 0;
}

bool ensure_surfaces(int w, int h)
{
	if(g_surf_w == w && g_surf_h == h && g_surf[0].tex)
		return true;
	free_surfaces();
	for(auto &s : g_surf)
	{
		D3D11_TEXTURE2D_DESC desc = {};
		desc.Width = (UINT)w;
		desc.Height = (UINT)h;
		desc.MipLevels = 1;
		desc.ArraySize = 1;
		desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
		desc.SampleDesc.Count = 1;
		desc.Usage = D3D11_USAGE_DEFAULT;
		desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
		desc.MiscFlags = D3D11_RESOURCE_MISC_SHARED;
		if(FAILED(g_dev->CreateTexture2D(&desc, nullptr, &s.tex)))
		{
			CHIAKI_LOGE(&pb_log, "D3D11: shared texture creation failed");
			free_surfaces();
			return false;
		}
		IDXGIResource *res = nullptr;
		if(FAILED(s.tex->QueryInterface(__uuidof(IDXGIResource), (void **)&res)) || FAILED(res->GetSharedHandle(&s.handle)))
		{
			release(res);
			CHIAKI_LOGE(&pb_log, "D3D11: no shared handle");
			free_surfaces();
			return false;
		}
		release(res);
	}
	g_surf_w = w;
	g_surf_h = h;
	return true;
}

bool ensure_processor(UINT in_w, UINT in_h, UINT out_w, UINT out_h)
{
	if(g_vp && g_vp_in_w == in_w && g_vp_in_h == in_h && g_vp_out_w == out_w && g_vp_out_h == out_h)
		return true;
	free_processor();
	D3D11_VIDEO_PROCESSOR_CONTENT_DESC cd = {};
	cd.InputFrameFormat = D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE;
	cd.InputWidth = in_w;
	cd.InputHeight = in_h;
	cd.OutputWidth = out_w;
	cd.OutputHeight = out_h;
	cd.InputFrameRate.Numerator = 60;
	cd.InputFrameRate.Denominator = 1;
	cd.OutputFrameRate = cd.InputFrameRate;
	cd.Usage = D3D11_VIDEO_USAGE_OPTIMAL_SPEED;
	if(FAILED(g_vdev->CreateVideoProcessorEnumerator(&cd, &g_venum)) || FAILED(g_vdev->CreateVideoProcessor(g_venum, 0, &g_vp)))
	{
		CHIAKI_LOGE(&pb_log, "D3D11: video processor unavailable");
		free_processor();
		return false;
	}
	g_vp_in_w = in_w;
	g_vp_in_h = in_h;
	g_vp_out_w = out_w;
	g_vp_out_h = out_h;

	// The console streams BT.709, limited range; Flutter wants full-range RGB.
	D3D11_VIDEO_PROCESSOR_COLOR_SPACE in_cs = {};
	in_cs.YCbCr_Matrix = 1;
	in_cs.Nominal_Range = D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_16_235;
	g_vctx->VideoProcessorSetStreamColorSpace(g_vp, 0, &in_cs);
	D3D11_VIDEO_PROCESSOR_COLOR_SPACE out_cs = {};
	out_cs.RGB_Range = 0;
	out_cs.Nominal_Range = D3D11_VIDEO_PROCESSOR_NOMINAL_RANGE_0_255;
	g_vctx->VideoProcessorSetOutputColorSpace(g_vp, &out_cs);
	g_vctx->VideoProcessorSetStreamFrameFormat(g_vp, 0, D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE);
	g_vctx->VideoProcessorSetStreamAutoProcessingMode(g_vp, 0, FALSE);
	return true;
}

// Next surface to write: not shown, not opened by Flutter, not waiting.
int pick_back()
{
	std::lock_guard<std::mutex> lock(g_mutex);
	for(int i = 1; i <= kSurfaces; i++)
	{
		int c = (g_front + i + kSurfaces) % kSurfaces;
		if(c != g_front && c != g_in_use && c != g_drawing && !queued(c))
			return c;
	}
	// all busy: reuse the oldest waiting frame (it is dropped)
	if(g_qn > 0)
	{
		int c = g_queue[0];
		for(int i = 1; i < g_qn; i++)
			g_queue[i - 1] = g_queue[i];
		g_qn--;
		return c;
	}
	return 0;
}

void publish(int idx, int w, int h, int before = -1)
{
	(void)w;
	(void)h;
	// Flutter reads the surface from another D3D11 device with no keyed
	// mutex: wait until the GPU has really finished writing it, otherwise
	// half-drawn frames can show up.
	if(!g_done)
	{
		D3D11_QUERY_DESC qd = { D3D11_QUERY_EVENT, 0 };
		g_dev->CreateQuery(&qd, &g_done);
	}
	if(g_done)
	{
		g_ctx->End(g_done);
		g_ctx->Flush();
		auto t0 = std::chrono::steady_clock::now();
		auto until = t0 + std::chrono::milliseconds(40);
		while(g_ctx->GetData(g_done, nullptr, 0, 0) == S_FALSE && std::chrono::steady_clock::now() < until)
			std::this_thread::yield();
		// Journal: the GPU is the bottleneck (upscaling + frame generation
		// too heavy for this card at this window size).
		static float worst = 0;
		static int frames = 0;
		static auto last_log = t0;
		float ms = std::chrono::duration<float, std::milli>(std::chrono::steady_clock::now() - t0).count();
		static float sum = 0;
		worst = ms > worst ? ms : worst;
		sum += ms;
		frames++;
		if(std::chrono::steady_clock::now() - last_log > std::chrono::seconds(5))
		{
			const float avg = frames ? sum / frames : 0;
			if(worst > 12.0f)
				CHIAKI_LOGW(&pb_log, "Carte graphique lente : %.1f ms par image en moyenne, jusqu'à %.0f ms (%d images).",
						avg, worst, frames);
			// Too slow to keep up with 60 fps: lighten the work by itself,
			// frame generation first, then the upscaling (until the next stream).
			if(avg > 9.0f && frames > 30)
			{
				if(g_fg_wanted)
				{
					g_fg_wanted = false;
					CHIAKI_LOGW(&pb_log, "Génération d'images coupée : la carte graphique ne suit pas");
				}
				else if(g_fsr_w)
				{
					g_fsr_w = g_fsr_h = 0;
					CHIAKI_LOGW(&pb_log, "Mise à l'échelle FSR coupée : la carte graphique ne suit pas");
				}
			}
			worst = 0;
			sum = 0;
			frames = 0;
			last_log = std::chrono::steady_clock::now();
		}
	}
	else
		g_ctx->Flush();
	if(g_pacer_on)
	{
		std::lock_guard<std::mutex> lock(g_mutex);
		g_drawing = -1;
		// never more than 2 real frames (33 ms) behind; lowest latency: newest only
		const int cap = g_fg_live ? 3 : (pb_low_latency ? 1 : 2);
		for(int f : { before, idx })
		{
			if(f < 0)
				continue;
			if(g_qn >= cap)
			{
				for(int i = 1; i < g_qn; i++)
					g_queue[i - 1] = g_queue[i];
				g_qn--;
			}
			g_queue[g_qn++] = f;
		}
		return;
	}
	{
		std::lock_guard<std::mutex> lock(g_mutex);
		g_drawing = -1;
		g_front = idx;
	}
	pb_video_notify_frame();
}

// Shows the next waiting frame on each refresh of the desktop compositor
// (DwmFlush returns right after it composed a frame, i.e. on vsync).
void pacer_loop()
{
	typedef HRESULT(WINAPI * DwmFlushFn)(void);
	HMODULE dwm = LoadLibraryW(L"dwmapi.dll");
	DwmFlushFn flush = dwm ? (DwmFlushFn)GetProcAddress(dwm, "DwmFlush") : nullptr;
	if(!flush)
	{
		g_pacer_on = false;
		return;
	}
	CHIAKI_LOGI(&pb_log, "D3D11 frame pacing on the display refresh (2-frame buffer)");
	int fast = 0;
	auto last_vsync = std::chrono::steady_clock::now();
	while(g_pacer_on)
	{
		auto t0 = std::chrono::steady_clock::now();
		HRESULT hr = flush();
		auto now = std::chrono::steady_clock::now();
		auto dt = now - t0;
		// no compositor to wait for (or it returned at once): don't spin
		if(FAILED(hr) || dt < std::chrono::microseconds(1500))
		{
			if(++fast > 30)
				std::this_thread::sleep_for(std::chrono::milliseconds(4));
		}
		else
		{
			fast = 0;
			// screen refresh period (time between two compositions)
			float period = std::chrono::duration<float, std::milli>(now - last_vsync).count();
			if(period > 3.0f && period < 40.0f)
				g_refresh_ms = g_refresh_ms * 0.95f + period * 0.05f;
			const bool live = g_fg_wanted && g_refresh_ms < g_stream_ms * 0.6f;
			if(live != g_fg_live)
			{
				g_fg_live = live;
				CHIAKI_LOGI(&pb_log, live ? "Frame generation on: %.0f Hz screen, %.0f -> %.0f fps"
										  : "Frame generation off (%.0f Hz screen, stream %.0f fps)",
						1000.0f / g_refresh_ms, 1000.0f / g_stream_ms, 2000.0f / g_stream_ms);
			}
		}
		last_vsync = now;
		bool show = false;
		{
			std::lock_guard<std::mutex> lock(g_mutex);
			if(g_qn > 0)
			{
				// A frame still waiting after this one for a whole second means
				// we run one refresh late for good: catch up by skipping one.
				int take = 0;
				if(pb_low_latency && !g_fg_live)
					take = g_qn - 1; // newest frame right away
				else if(g_qn > (g_fg_live ? 2 : 1))
				{
					if(++g_backlog > 20)
					{
						take = 1;
						g_backlog = 0;
					}
				}
				else
					g_backlog = 0;
				int c = g_queue[take];
				for(int i = take + 1; i < g_qn; i++)
					g_queue[i - take - 1] = g_queue[i];
				g_qn -= take + 1;
				g_front = c;
				show = true;
			}
		}
		if(show)
			pb_video_notify_frame();
	}
}

void start_pacer()
{
	if(g_pacer_on)
		return;
	g_pacer_on = true;
	g_pacer = std::thread(pacer_loop);
	g_pacer.detach();
}

void free_views()
{
	for(int i = 0; i < Shader::kViews; i++)
	{
		release(g_sh.y[i]);
		release(g_sh.c[i]);
	}
	g_sh.src = nullptr;
}

bool init_shader()
{
	if(g_sh.tried)
		return g_sh.ok;
	g_sh.tried = true;
	typedef HRESULT(WINAPI * CompileFn)(LPCVOID, SIZE_T, LPCSTR, const D3D_SHADER_MACRO *, ID3DInclude *, LPCSTR, LPCSTR,
			UINT, UINT, ID3DBlob **, ID3DBlob **);
	HMODULE lib = LoadLibraryW(L"d3dcompiler_47.dll");
	CompileFn compile = lib ? (CompileFn)GetProcAddress(lib, "D3DCompile") : nullptr;
	if(!compile)
	{
		CHIAKI_LOGW(&pb_log, "D3D11: no shader compiler, using the video processor");
		return false;
	}
	ID3DBlob *vsb = nullptr, *psb = nullptr, *err = nullptr;
	HRESULT hr = compile(kShader, sizeof(kShader) - 1, "pb_yuv", nullptr, nullptr, "vs", "vs_4_0", D3DCOMPILE_OPTIMIZATION_LEVEL3, 0, &vsb, &err);
	if(SUCCEEDED(hr))
	{
		release(err);
		hr = compile(kShader, sizeof(kShader) - 1, "pb_yuv", nullptr, nullptr, "ps", "ps_4_0", D3DCOMPILE_OPTIMIZATION_LEVEL3, 0, &psb, &err);
	}
	if(FAILED(hr))
	{
		CHIAKI_LOGW(&pb_log, "D3D11: shader compile failed: %s", err ? (const char *)err->GetBufferPointer() : "?");
		release(err);
		release(vsb);
		release(psb);
		return false;
	}
	hr = g_dev->CreateVertexShader(vsb->GetBufferPointer(), vsb->GetBufferSize(), nullptr, &g_sh.vs);
	if(SUCCEEDED(hr))
		hr = g_dev->CreatePixelShader(psb->GetBufferPointer(), psb->GetBufferSize(), nullptr, &g_sh.ps);
	release(vsb);
	release(psb);
	// FSR passes (optional: the plain picture works without them)
	const char *extra[6] = { "ps_up", "ps_rcas", "ps_l8", "ps_l2", "ps_me", "ps_mid" };
	ID3D11PixelShader **dst[6] = { &g_sh.ps_up, &g_sh.ps_rcas, &g_sh.ps_l8, &g_sh.ps_l2, &g_sh.ps_me, &g_sh.ps_mid };
	for(int i = 0; i < 6 && SUCCEEDED(hr); i++)
	{
		ID3DBlob *b = nullptr, *e = nullptr;
		if(SUCCEEDED(compile(kShader, sizeof(kShader) - 1, "pb_fsr", nullptr, nullptr, extra[i], "ps_4_0", D3DCOMPILE_OPTIMIZATION_LEVEL3, 0, &b, &e)))
			g_dev->CreatePixelShader(b->GetBufferPointer(), b->GetBufferSize(), nullptr, dst[i]);
		else
			CHIAKI_LOGW(&pb_log, "D3D11: FSR shader %s: %s", extra[i], e ? (const char *)e->GetBufferPointer() : "?");
		release(b);
		release(e);
	}
	D3D11_SAMPLER_DESC sd = {};
	sd.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
	sd.AddressU = sd.AddressV = sd.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
	sd.MaxLOD = D3D11_FLOAT32_MAX;
	if(SUCCEEDED(hr))
		hr = g_dev->CreateSamplerState(&sd, &g_sh.smp);
	D3D11_RASTERIZER_DESC rd = {};
	rd.FillMode = D3D11_FILL_SOLID;
	rd.CullMode = D3D11_CULL_NONE;
	rd.DepthClipEnable = TRUE;
	if(SUCCEEDED(hr))
		hr = g_dev->CreateRasterizerState(&rd, &g_sh.rs);
	D3D11_BUFFER_DESC bd = {};
	bd.ByteWidth = 48;
	bd.Usage = D3D11_USAGE_DEFAULT;
	bd.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
	if(SUCCEEDED(hr))
		hr = g_dev->CreateBuffer(&bd, nullptr, &g_sh.cb);
	if(FAILED(hr))
	{
		CHIAKI_LOGW(&pb_log, "D3D11: shader setup failed (0x%08lx)", (unsigned long)hr);
		return false;
	}
	g_sh.ok = true;
	return true;
}

// Draws one decoder slice into the surface with the YUV shader.
// Returns false (and the video processor takes over) if anything is missing.
bool draw_shader(ID3D11Texture2D *src, const D3D11_TEXTURE2D_DESC &sd, int index, Surface &s, int w, int h)
{
	static bool logged = false;
	if(!(sd.BindFlags & D3D11_BIND_SHADER_RESOURCE) || index < 0 || index >= Shader::kViews)
		return false;
	DXGI_FORMAT fy, fc;
	if(sd.Format == DXGI_FORMAT_NV12)
		fy = DXGI_FORMAT_R8_UNORM, fc = DXGI_FORMAT_R8G8_UNORM;
	else if(sd.Format == DXGI_FORMAT_P010)
		fy = DXGI_FORMAT_R16_UNORM, fc = DXGI_FORMAT_R16G16_UNORM;
	else
		return false;
	if(!init_shader())
		return false;
	if(g_sh.src != src)
	{
		free_views();
		g_sh.src = src;
	}
	if(!g_sh.y[index])
	{
		D3D11_SHADER_RESOURCE_VIEW_DESC vd = {};
		vd.ViewDimension = D3D11_SRV_DIMENSION_TEXTURE2DARRAY;
		vd.Texture2DArray.MipLevels = 1;
		vd.Texture2DArray.FirstArraySlice = (UINT)index;
		vd.Texture2DArray.ArraySize = 1;
		vd.Format = fy;
		HRESULT hr = g_dev->CreateShaderResourceView(src, &vd, &g_sh.y[index]);
		vd.Format = fc;
		if(SUCCEEDED(hr))
			hr = g_dev->CreateShaderResourceView(src, &vd, &g_sh.c[index]);
		if(FAILED(hr))
		{
			CHIAKI_LOGW(&pb_log, "D3D11: decoder SRV failed (0x%08lx), using the video processor", (unsigned long)hr);
			free_views();
			g_sh.ok = false; // don't retry every frame
			return false;
		}
	}
	if(!s.rtv && FAILED(g_dev->CreateRenderTargetView(s.tex, nullptr, &s.rtv)))
		return false;
	// passes: YUV -> RGB (video size), then optionally FSR upscale to the
	// window size and RCAS sharpening, the last one into the shared surface
	const bool fsr = g_fsr_sharp > 0.001f || (g_fsr_w > w && g_fsr_h > h);
	const bool up = fsr && g_sh.ps_up && g_fsr_w > w && g_fsr_h > h;
	const bool sharp = fsr && g_sh.ps_rcas && g_fsr_sharp > 0.001f;
	const int ow = up ? g_fsr_w : w, oh = up ? g_fsr_h : h;
	if((up || sharp) && !ensure_target(g_mid, w, h))
		return false;
	if(up && sharp && !ensure_target(g_up, ow, oh))
		return false;
	auto pass = [&](ID3D11RenderTargetView *rtv, int tw, int th, ID3D11PixelShader *ps, ID3D11ShaderResourceView *const *views, UINT nviews,
						float sx, float sy, int srcw, int srch) {
		const bool last = rtv == s.rtv;
		float cb[12] = { sx, sy, 0, 0, (float)srcw, (float)srch, 1.0f / (float)srcw, 1.0f / (float)srch, g_fsr_sharp, 0,
			last ? 1.0f : 0.0f, g_deband ? 1.0f : 0.0f };
		g_ctx->UpdateSubresource(g_sh.cb, 0, nullptr, cb, 0, 0);
		D3D11_VIEWPORT vp = { 0, 0, (float)tw, (float)th, 0, 1 };
		g_ctx->OMSetRenderTargets(1, &rtv, nullptr);
		g_ctx->RSSetViewports(1, &vp);
		g_ctx->RSSetState(g_sh.rs);
		g_ctx->IASetInputLayout(nullptr);
		g_ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
		g_ctx->VSSetShader(g_sh.vs, nullptr, 0);
		g_ctx->VSSetConstantBuffers(0, 1, &g_sh.cb);
		g_ctx->PSSetShader(ps, nullptr, 0);
		g_ctx->PSSetConstantBuffers(0, 1, &g_sh.cb);
		// YUV pass: t0/t1; FSR passes: their single picture on t5
		ID3D11ShaderResourceView *bind[6] = { views[0], nviews > 1 ? views[1] : nullptr, nullptr, nullptr, nullptr,
			nviews > 1 ? nullptr : views[0] };
		g_ctx->PSSetShaderResources(0, 6, bind);
		g_ctx->PSSetSamplers(0, 1, &g_sh.smp);
		g_ctx->Draw(3, 0);
		ID3D11ShaderResourceView *none[6] = {};
		g_ctx->PSSetShaderResources(0, 6, none);
		ID3D11RenderTargetView *no_rtv = nullptr;
		g_ctx->OMSetRenderTargets(1, &no_rtv, nullptr);
	};
	ID3D11ShaderResourceView *yuv[2] = { g_sh.y[index], g_sh.c[index] };
	const float sx = (float)w / (float)sd.Width, sy = (float)h / (float)sd.Height;
	if(!up && !sharp)
		pass(s.rtv, w, h, g_sh.ps, yuv, 2, sx, sy, w, h);
	else
	{
		pass(g_mid.rtv, w, h, g_sh.ps, yuv, 2, sx, sy, w, h);
		if(up && sharp)
		{
			pass(g_up.rtv, ow, oh, g_sh.ps_up, &g_mid.srv, 1, 1, 1, w, h);
			pass(s.rtv, ow, oh, g_sh.ps_rcas, &g_up.srv, 1, 1, 1, ow, oh);
		}
		else if(up)
			pass(s.rtv, ow, oh, g_sh.ps_up, &g_mid.srv, 1, 1, 1, w, h);
		else
			pass(s.rtv, w, h, g_sh.ps_rcas, &g_mid.srv, 1, 1, 1, w, h);
	}
	if(!logged)
	{
		logged = true;
		CHIAKI_LOGI(&pb_log, "D3D11 shader renderer: decoder textures drawn directly (%ux%u, %s)", sd.Width, sd.Height,
				sd.Format == DXGI_FORMAT_P010 ? "P010" : "NV12");
	}
	return true;
}

// ---- frame generation ----------------------------------------------------
Target g_l8[2], g_l16[2], g_mv16, g_mv8, g_prev;
int g_fg_cur = 0;      // which of the two luma pyramids the next frame fills
bool g_fg_prev_ok = false;

void fg_pass(ID3D11RenderTargetView *rtv, int tw, int th, ID3D11PixelShader *ps, ID3D11ShaderResourceView *a,
		ID3D11ShaderResourceView *b, ID3D11ShaderResourceView *m, int srcw, int srch, float oy, float oz)
{
	float cb[12] = { 1, 1, 0, 0, (float)srcw, (float)srch, 1.0f / (float)srcw, 1.0f / (float)srch, 0, oy, oz, 0 };
	g_ctx->UpdateSubresource(g_sh.cb, 0, nullptr, cb, 0, 0);
	D3D11_VIEWPORT vp = { 0, 0, (float)tw, (float)th, 0, 1 };
	g_ctx->OMSetRenderTargets(1, &rtv, nullptr);
	g_ctx->RSSetViewports(1, &vp);
	g_ctx->RSSetState(g_sh.rs);
	g_ctx->IASetInputLayout(nullptr);
	g_ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
	g_ctx->VSSetShader(g_sh.vs, nullptr, 0);
	g_ctx->VSSetConstantBuffers(0, 1, &g_sh.cb);
	g_ctx->PSSetShader(ps, nullptr, 0);
	g_ctx->PSSetConstantBuffers(0, 1, &g_sh.cb);
	ID3D11ShaderResourceView *views[3] = { a, b, m };
	g_ctx->PSSetShaderResources(2, 3, views);
	g_ctx->PSSetSamplers(0, 1, &g_sh.smp);
	g_ctx->Draw(3, 0);
	ID3D11ShaderResourceView *none[3] = { nullptr, nullptr, nullptr };
	g_ctx->PSSetShaderResources(2, 3, none);
	ID3D11RenderTargetView *no_rtv = nullptr;
	g_ctx->OMSetRenderTargets(1, &no_rtv, nullptr);
}

// After a frame is drawn into surface cur_idx: draws the frame between the
// previous one and it into another surface. Returns that surface, or -1.
int generate_mid(int cur_idx)
{
	const int w = g_surf_w, h = g_surf_h;
	if(!g_fg_live || !g_sh.ok || !g_sh.ps_l8 || !g_sh.ps_l2 || !g_sh.ps_me || !g_sh.ps_mid || w < 16 || h < 16)
	{
		g_fg_prev_ok = false;
		return -1;
	}
	Surface &cur = g_surf[cur_idx];
	if(!cur.srv && FAILED(g_dev->CreateShaderResourceView(cur.tex, nullptr, &cur.srv)))
		return -1;
	const int w8 = (w + 7) / 8, h8 = (h + 7) / 8, w16 = (w8 + 1) / 2, h16 = (h8 + 1) / 2;
	const int c = g_fg_cur, pv = 1 - c;
	if(!ensure_target(g_l8[c], w8, h8, DXGI_FORMAT_R16_FLOAT) || !ensure_target(g_l16[c], w16, h16, DXGI_FORMAT_R16_FLOAT)
			|| !ensure_target(g_mv16, w16, h16, DXGI_FORMAT_R16G16B16A16_FLOAT)
			|| !ensure_target(g_mv8, w8, h8, DXGI_FORMAT_R16G16B16A16_FLOAT) || !ensure_target(g_prev, w, h))
	{
		g_fg_prev_ok = false;
		return -1;
	}
	// luma pyramid of the new frame
	fg_pass(g_l8[c].rtv, w8, h8, g_sh.ps_l8, cur.srv, nullptr, nullptr, w, h, 0, 0);
	fg_pass(g_l16[c].rtv, w16, h16, g_sh.ps_l2, g_l8[c].srv, nullptr, nullptr, w8, h8, 0, 0);
	int mid = -1;
	if(g_fg_prev_ok && g_l8[pv].w == w8 && g_l8[pv].h == h8 && g_l16[pv].w == w16 && g_prev.w == w && g_prev.h == h)
	{
		// motion: coarse search (+-4 at 1/16 = +-64 px), then refined at 1/8
		fg_pass(g_mv16.rtv, w16, h16, g_sh.ps_me, g_l16[pv].srv, g_l16[c].srv, nullptr, w16, h16, 4, 0);
		fg_pass(g_mv8.rtv, w8, h8, g_sh.ps_me, g_l8[pv].srv, g_l8[c].srv, g_mv16.srv, w8, h8, 1, 1);
		{
			std::lock_guard<std::mutex> lock(g_mutex);
			g_drawing = cur_idx;
		}
		mid = pick_back();
		Surface &m = g_surf[mid];
		if(mid != cur_idx && (m.rtv || SUCCEEDED(g_dev->CreateRenderTargetView(m.tex, nullptr, &m.rtv))))
			fg_pass(m.rtv, w, h, g_sh.ps_mid, g_prev.srv, cur.srv, g_mv8.srv, w, h, 0, 0);
		else
			mid = -1;
	}
	g_ctx->CopyResource(g_prev.tex, cur.tex);
	g_fg_prev_ok = true;
	g_fg_cur = pv;
	return mid;
}

} // namespace

extern "C" {

PB_API void pb_video_d3d11_set_deband(int32_t on)
{
	g_deband = on != 0;
}

PB_API void pb_video_d3d11_set_framegen(int32_t on, float stream_fps)
{
	g_fg_wanted = on != 0;
	if(stream_fps >= 10.0f && stream_fps <= 240.0f)
		g_stream_ms = 1000.0f / stream_fps;
}

PB_API void pb_video_d3d11_set_fsr(int32_t width, int32_t height, float sharpness)
{
	// called from the UI thread; read by the decoder thread (plain values)
	if(width > 3840 || height > 2160 || width < 0 || height < 0)
		width = height = 0;
	g_fsr_w = width & ~1;
	g_fsr_h = height & ~1;
	g_fsr_sharp = sharpness < 0 ? 0 : (sharpness > 1 ? 1 : sharpness);
}

PB_API void pb_video_d3d11_disable(void)
{
	g_enabled = false;
}

PB_API int32_t pb_video_d3d11_setup(void *adapter)
{
	g_enabled = false;
	if(g_dev)
	{
		g_enabled = true;
		return 1;
	}
	if(g_failed_once)
		return 0;
	IDXGIAdapter *a = static_cast<IDXGIAdapter *>(adapter);
	UINT flags = D3D11_CREATE_DEVICE_VIDEO_SUPPORT | D3D11_CREATE_DEVICE_BGRA_SUPPORT;
	D3D_FEATURE_LEVEL levels[] = { D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_1, D3D_FEATURE_LEVEL_10_0 };
	HRESULT hr = D3D11CreateDevice(a, a ? D3D_DRIVER_TYPE_UNKNOWN : D3D_DRIVER_TYPE_HARDWARE, nullptr, flags,
			levels, sizeof(levels) / sizeof(levels[0]), D3D11_SDK_VERSION, &g_dev, nullptr, &g_ctx);
	if(FAILED(hr))
		hr = D3D11CreateDevice(a, a ? D3D_DRIVER_TYPE_UNKNOWN : D3D_DRIVER_TYPE_HARDWARE, nullptr, flags,
				levels + 1, 3, D3D11_SDK_VERSION, &g_dev, nullptr, &g_ctx);
	if(FAILED(hr) || FAILED(g_dev->QueryInterface(__uuidof(ID3D11VideoDevice), (void **)&g_vdev))
			|| FAILED(g_ctx->QueryInterface(__uuidof(ID3D11VideoContext), (void **)&g_vctx)))
	{
		CHIAKI_LOGW(&pb_log, "D3D11 video device unavailable (0x%08lx): CPU copy path", (unsigned long)hr);
		release(g_vctx);
		release(g_vdev);
		release(g_ctx);
		release(g_dev);
		g_failed_once = true;
		return 0;
	}
	// FFmpeg decodes on this device from its own thread.
	ID3D10Multithread *mt = nullptr;
	if(SUCCEEDED(g_ctx->QueryInterface(__uuidof(ID3D10Multithread), (void **)&mt)))
	{
		mt->SetMultithreadProtected(TRUE);
		mt->Release();
	}
	CHIAKI_LOGI(&pb_log, "D3D11 renderer ready: frames stay on the GPU");
	g_enabled = true;
	start_pacer();
	return 1;
}

PB_API void *pb_video_d3d11_acquire(int32_t *width, int32_t *height)
{
	std::lock_guard<std::mutex> lock(g_mutex);
	if(g_front < 0 || !g_surf[g_front].handle)
	{
		*width = *height = 0;
		return nullptr;
	}
	g_in_use = g_front;
	*width = g_surf_w;
	*height = g_surf_h;
	return g_surf[g_front].handle;
}

PB_API void pb_video_d3d11_release(void)
{
	std::lock_guard<std::mutex> lock(g_mutex);
	g_in_use = -1;
}

void pb_d3d11_reset_pacing(void)
{
	std::lock_guard<std::mutex> lock(g_mutex);
	g_qn = 0;
	g_backlog = 0;
	g_fg_prev_ok = false;
}

void *pb_d3d11_device(void)
{
	return g_enabled ? g_dev : nullptr;
}

bool pb_d3d11_present_texture(void *texture, int index, int w, int h)
{
	if(!g_dev || !texture || w <= 0 || h <= 0)
		return false;
	ID3D11Texture2D *src = static_cast<ID3D11Texture2D *>(texture);
	D3D11_TEXTURE2D_DESC sd;
	src->GetDesc(&sd);
	// FSR: the shared surface is the window's size (Flutter then shows it 1:1)
	const bool shader_path = (g_sh.ok || !g_sh.tried) && (sd.BindFlags & D3D11_BIND_SHADER_RESOURCE);
	const bool fsr_up = shader_path && g_fsr_w > w && g_fsr_h > h && init_shader() && g_sh.ps_up;
	if(!ensure_surfaces(fsr_up ? g_fsr_w : w, fsr_up ? g_fsr_h : h))
		return false;
	int idx = pick_back();
	Surface &s = g_surf[idx];
	if(shader_path)
	{
		if(draw_shader(src, sd, index, s, w, h))
		{
			const int mid = generate_mid(idx);
			publish(idx, w, h, mid);
			return true;
		}
	}
	if(!ensure_processor(sd.Width, sd.Height, (UINT)g_surf_w, (UINT)g_surf_h))
		return false;
	if(!s.out_view)
	{
		D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC od = {};
		od.ViewDimension = D3D11_VPOV_DIMENSION_TEXTURE2D;
		if(FAILED(g_vdev->CreateVideoProcessorOutputView(s.tex, g_venum, &od, &s.out_view)))
			return false;
	}
	D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC id = {};
	id.ViewDimension = D3D11_VPIV_DIMENSION_TEXTURE2D;
	id.Texture2D.ArraySlice = (UINT)index;
	ID3D11VideoProcessorInputView *in_view = nullptr;
	if(FAILED(g_vdev->CreateVideoProcessorInputView(src, g_venum, &id, &in_view)))
	{
		CHIAKI_LOGW(&pb_log, "D3D11: input view failed");
		return false;
	}
	RECT r = { 0, 0, w, h };
	RECT o = { 0, 0, g_surf_w, g_surf_h };
	g_vctx->VideoProcessorSetStreamSourceRect(g_vp, 0, TRUE, &r);
	g_vctx->VideoProcessorSetStreamDestRect(g_vp, 0, TRUE, &o);
	g_vctx->VideoProcessorSetOutputTargetRect(g_vp, TRUE, &o);
	D3D11_VIDEO_PROCESSOR_STREAM stream = {};
	stream.Enable = TRUE;
	stream.pInputSurface = in_view;
	HRESULT hr = g_vctx->VideoProcessorBlt(g_vp, s.out_view, 0, 1, &stream);
	in_view->Release();
	if(FAILED(hr))
	{
		CHIAKI_LOGW(&pb_log, "D3D11: VideoProcessorBlt failed (0x%08lx)", (unsigned long)hr);
		return false;
	}
	publish(idx, w, h);
	return true;
}

bool pb_d3d11_present_bgra(const uint8_t *bgra, int w, int h)
{
	if(!g_dev || !bgra || w <= 0 || h <= 0)
		return false;
	if(!ensure_surfaces(w, h))
		return false;
	int idx = pick_back();
	g_ctx->UpdateSubresource(g_surf[idx].tex, 0, nullptr, bgra, (UINT)w * 4, 0);
	publish(idx, w, h);
	return true;
}

} // extern "C"

#endif // _WIN32
