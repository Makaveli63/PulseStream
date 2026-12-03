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
#include <thread>

extern "C" {
#include "pb_internal.h"
}

namespace {

constexpr int kSurfaces = 3;

struct Surface {
	ID3D11Texture2D *tex = nullptr;
	HANDLE handle = nullptr;
	ID3D11VideoProcessorOutputView *out_view = nullptr;
	ID3D11RenderTargetView *rtv = nullptr;
};

// Like PXPlay: the decoder textures are created with SRV binding and drawn
// straight into the output with a YUV->RGB pixel shader (no video processor).
const char kShader[] = R"(
Texture2DArray<float> texY : register(t0);
Texture2DArray<float2> texC : register(t1);
SamplerState smp : register(s0);
cbuffer C : register(b0) { float4 scale; };
struct V { float4 pos : SV_Position; float2 uv : TEXCOORD0; };
V vs(uint id : SV_VertexID)
{
	V o;
	float2 t = float2((id << 1) & 2, id & 2);
	o.pos = float4(t * float2(2, -2) + float2(-1, 1), 0, 1);
	o.uv = t * scale.xy;
	return o;
}
float4 ps(V i) : SV_Target
{
	float y = (texY.Sample(smp, float3(i.uv, 0)) - 0.0627451) * 1.1643836;
	float2 c = (texC.Sample(smp, float3(i.uv, 0)) - 0.5019608) * 1.1383929;
	float3 rgb = float3(y + 1.5748 * c.y, y - 0.1873 * c.x - 0.4681 * c.y, y + 1.8556 * c.x);
	return float4(saturate(rgb), 1);
}
)";

struct Shader {
	bool tried = false, ok = false;
	ID3D11VertexShader *vs = nullptr;
	ID3D11PixelShader *ps = nullptr;
	ID3D11SamplerState *smp = nullptr;
	ID3D11RasterizerState *rs = nullptr;
	ID3D11Buffer *cb = nullptr;
	float cb_scale[2] = { 0, 0 };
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

void free_surfaces()
{
	for(auto &s : g_surf)
	{
		release(s.out_view);
		release(s.rtv);
		release(s.tex);
		s.handle = nullptr;
	}
	g_surf_w = g_surf_h = 0;
	g_front = -1;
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

// Next surface to write: neither the one shown nor the one Flutter is opening.
int pick_back()
{
	std::lock_guard<std::mutex> lock(g_mutex);
	for(int i = 1; i <= kSurfaces; i++)
	{
		int c = (g_front + i + kSurfaces) % kSurfaces;
		if(c != g_front && c != g_in_use)
			return c;
	}
	return 0;
}

void publish(int idx, int w, int h)
{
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
		auto until = std::chrono::steady_clock::now() + std::chrono::milliseconds(40);
		while(g_ctx->GetData(g_done, nullptr, 0, 0) == S_FALSE && std::chrono::steady_clock::now() < until)
			std::this_thread::yield();
	}
	else
		g_ctx->Flush();
	{
		std::lock_guard<std::mutex> lock(g_mutex);
		g_front = idx;
		(void)w;
		(void)h;
	}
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
	bd.ByteWidth = 16;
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
	float scale[4] = { (float)w / (float)sd.Width, (float)h / (float)sd.Height, 0, 0 };
	if(scale[0] != g_sh.cb_scale[0] || scale[1] != g_sh.cb_scale[1])
	{
		g_ctx->UpdateSubresource(g_sh.cb, 0, nullptr, scale, 0, 0);
		g_sh.cb_scale[0] = scale[0];
		g_sh.cb_scale[1] = scale[1];
	}
	D3D11_VIEWPORT vp = { 0, 0, (float)w, (float)h, 0, 1 };
	ID3D11ShaderResourceView *views[2] = { g_sh.y[index], g_sh.c[index] };
	g_ctx->OMSetRenderTargets(1, &s.rtv, nullptr);
	g_ctx->RSSetViewports(1, &vp);
	g_ctx->RSSetState(g_sh.rs);
	g_ctx->IASetInputLayout(nullptr);
	g_ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
	g_ctx->VSSetShader(g_sh.vs, nullptr, 0);
	g_ctx->VSSetConstantBuffers(0, 1, &g_sh.cb);
	g_ctx->PSSetShader(g_sh.ps, nullptr, 0);
	g_ctx->PSSetShaderResources(0, 2, views);
	g_ctx->PSSetSamplers(0, 1, &g_sh.smp);
	g_ctx->Draw(3, 0);
	ID3D11ShaderResourceView *none[2] = { nullptr, nullptr };
	g_ctx->PSSetShaderResources(0, 2, none);
	ID3D11RenderTargetView *no_rtv = nullptr;
	g_ctx->OMSetRenderTargets(1, &no_rtv, nullptr);
	if(!logged)
	{
		logged = true;
		CHIAKI_LOGI(&pb_log, "D3D11 shader renderer: decoder textures drawn directly (%ux%u, %s)", sd.Width, sd.Height,
				sd.Format == DXGI_FORMAT_P010 ? "P010" : "NV12");
	}
	return true;
}

} // namespace

extern "C" {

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
	if(!ensure_surfaces(w, h))
		return false;
	int idx = pick_back();
	Surface &s = g_surf[idx];
	if(g_sh.ok || !g_sh.tried)
	{
		if(draw_shader(src, sd, index, s, w, h))
		{
			publish(idx, w, h);
			return true;
		}
	}
	if(!ensure_processor(sd.Width, sd.Height, (UINT)w, (UINT)h))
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
	g_vctx->VideoProcessorSetStreamSourceRect(g_vp, 0, TRUE, &r);
	g_vctx->VideoProcessorSetStreamDestRect(g_vp, 0, TRUE, &r);
	g_vctx->VideoProcessorSetOutputTargetRect(g_vp, TRUE, &r);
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
