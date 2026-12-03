// SPDX-License-Identifier: AGPL-3.0-only
//
// Windows side of the PulseStream plugin: exposes decoded video frames as a
// D3D11 shared texture (GPU path) or
// Flutter pixel-buffer texture and toggles borderless fullscreen.

#include "playbridge_core_plugin.h"

#include <dxgi.h>

#include <flutter/standard_method_codec.h>

#include <cstring>
#include <vector>

#include "pb_core.h"

namespace playbridge_core {

void PlaybridgeCorePlugin::RegisterWithRegistrar(flutter::PluginRegistrarWindows* registrar) {
  auto channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      registrar->messenger(), "playbridge_core", &flutter::StandardMethodCodec::GetInstance());
  auto plugin = std::make_unique<PlaybridgeCorePlugin>(registrar);
  channel->SetMethodCallHandler([plugin_pointer = plugin.get()](const auto& call, auto result) {
    plugin_pointer->HandleMethodCall(call, std::move(result));
  });
  registrar->AddPlugin(std::move(plugin));
}

PlaybridgeCorePlugin::PlaybridgeCorePlugin(flutter::PluginRegistrarWindows* registrar)
    : registrar_(registrar), textures_(registrar->texture_registrar()) {}

PlaybridgeCorePlugin::~PlaybridgeCorePlugin() { DisposeVideo(); }

void PlaybridgeCorePlugin::OnFrame(void* user) {
  auto* self = static_cast<PlaybridgeCorePlugin*>(user);
  if (self->texture_id_ >= 0) self->textures_->MarkTextureFrameAvailable(self->texture_id_);
}

const FlutterDesktopPixelBuffer* PlaybridgeCorePlugin::CopyPixelBuffer(size_t, size_t) {
  buffer_mutex_.lock();  // released by release_callback once Flutter uploaded the buffer
  const uint8_t* rgba = nullptr;
  int32_t w = 0, h = 0;
  if (pb_video_acquire_frame(&rgba, &w, &h) && rgba && w > 0 && h > 0) {
    size_t size = static_cast<size_t>(w) * static_cast<size_t>(h) * 4;
    buffer_.resize(size);
    std::memcpy(buffer_.data(), rgba, size);
    pixel_buffer_.width = static_cast<size_t>(w);
    pixel_buffer_.height = static_cast<size_t>(h);
  }
  pb_video_release_frame();
  if (buffer_.empty()) {
    buffer_ = {0, 0, 0, 255};
    pixel_buffer_.width = pixel_buffer_.height = 1;
  }
  pixel_buffer_.buffer = buffer_.data();
  pixel_buffer_.release_context = &buffer_mutex_;
  pixel_buffer_.release_callback = [](void* ctx) { static_cast<std::mutex*>(ctx)->unlock(); };
  return &pixel_buffer_;
}

const FlutterDesktopGpuSurfaceDescriptor* PlaybridgeCorePlugin::ObtainSurface(size_t, size_t) {
  int32_t w = 0, h = 0;
  void* handle = pb_video_d3d11_acquire(&w, &h);
  if (!handle || w <= 0 || h <= 0) {
    pb_video_d3d11_release();
    return nullptr;
  }
  surface_.struct_size = sizeof(FlutterDesktopGpuSurfaceDescriptor);
  surface_.handle = handle;
  surface_.width = surface_.visible_width = static_cast<size_t>(w);
  surface_.height = surface_.visible_height = static_cast<size_t>(h);
  surface_.format = kFlutterDesktopPixelFormatBGRA8888;
  surface_.release_context = nullptr;
  surface_.release_callback = [](void*) { pb_video_d3d11_release(); };
  return &surface_;
}

void PlaybridgeCorePlugin::DisposeVideo() {
  pb_video_set_frame_listener(nullptr, nullptr);
  if (texture_id_ >= 0) {
    textures_->UnregisterTexture(texture_id_);
    texture_id_ = -1;
  }
  texture_.reset();
}

void PlaybridgeCorePlugin::SetFullscreen(bool fullscreen) {
  auto* view = registrar_->GetView();
  if (!view) return;
  HWND hwnd = GetAncestor(view->GetNativeWindow(), GA_ROOT);
  if (!hwnd || fullscreen == fullscreen_) return;
  if (fullscreen) {
    saved_style_ = GetWindowLongPtr(hwnd, GWL_STYLE);
    GetWindowRect(hwnd, &saved_rect_);
    MONITORINFO mi{sizeof(mi)};
    GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &mi);
    SetWindowLongPtr(hwnd, GWL_STYLE, saved_style_ & ~(WS_CAPTION | WS_THICKFRAME));
    SetWindowPos(hwnd, HWND_TOP, mi.rcMonitor.left, mi.rcMonitor.top, mi.rcMonitor.right - mi.rcMonitor.left,
                 mi.rcMonitor.bottom - mi.rcMonitor.top, SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
  } else {
    SetWindowLongPtr(hwnd, GWL_STYLE, saved_style_);
    SetWindowPos(hwnd, nullptr, saved_rect_.left, saved_rect_.top, saved_rect_.right - saved_rect_.left,
                 saved_rect_.bottom - saved_rect_.top, SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
  }
  fullscreen_ = fullscreen;
}

namespace {
struct MonitorEntry {
  HMONITOR monitor;
  RECT rect;
};

BOOL CALLBACK CollectMonitor(HMONITOR monitor, HDC, LPRECT rect, LPARAM data) {
  reinterpret_cast<std::vector<MonitorEntry>*>(data)->push_back({monitor, *rect});
  return TRUE;
}

flutter::EncodableValue RectValue(double x, double y, double w, double h) {
  return flutter::EncodableValue(flutter::EncodableMap{
      {flutter::EncodableValue("x"), flutter::EncodableValue(x)},
      {flutter::EncodableValue("y"), flutter::EncodableValue(y)},
      {flutter::EncodableValue("w"), flutter::EncodableValue(w)},
      {flutter::EncodableValue("h"), flutter::EncodableValue(h)},
  });
}
}  // namespace

flutter::EncodableValue PlaybridgeCorePlugin::SetDualScreen(bool on) {
  flutter::EncodableList list;
  auto* view = registrar_->GetView();
  if (!view) return flutter::EncodableValue(list);
  HWND hwnd = GetAncestor(view->GetNativeWindow(), GA_ROOT);
  if (!hwnd) return flutter::EncodableValue(list);
  std::vector<MonitorEntry> monitors;
  EnumDisplayMonitors(nullptr, nullptr, CollectMonitor, reinterpret_cast<LPARAM>(&monitors));
  if (on && monitors.size() >= 2) {
    if (fullscreen_) SetFullscreen(false);
    HMONITOR current = MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY);
    RECT all = monitors[0].rect;
    for (const auto& m : monitors) UnionRect(&all, &all, &m.rect);
    if (!dual_) {
      dual_saved_style_ = GetWindowLongPtr(hwnd, GWL_STYLE);
      GetWindowRect(hwnd, &dual_saved_rect_);
    }
    SetWindowLongPtr(hwnd, GWL_STYLE, dual_saved_style_ & ~(WS_CAPTION | WS_THICKFRAME | WS_MAXIMIZE));
    SetWindowPos(hwnd, HWND_TOP, all.left, all.top, all.right - all.left, all.bottom - all.top,
                 SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
    dual_ = true;
    const double scale = GetDpiForWindow(hwnd) / 96.0;
    for (int pass = 0; pass < 2; pass++) {
      for (const auto& m : monitors) {
        if ((pass == 0) != (m.monitor == current)) continue;
        list.push_back(RectValue((m.rect.left - all.left) / scale, (m.rect.top - all.top) / scale,
                                 (m.rect.right - m.rect.left) / scale, (m.rect.bottom - m.rect.top) / scale));
      }
    }
  } else if (!on && dual_) {
    SetWindowLongPtr(hwnd, GWL_STYLE, dual_saved_style_);
    SetWindowPos(hwnd, nullptr, dual_saved_rect_.left, dual_saved_rect_.top,
                 dual_saved_rect_.right - dual_saved_rect_.left, dual_saved_rect_.bottom - dual_saved_rect_.top,
                 SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
    dual_ = false;
  }
  return flutter::EncodableValue(list);
}

void PlaybridgeCorePlugin::HandleMethodCall(const flutter::MethodCall<flutter::EncodableValue>& call,
                                            std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  if (method == "createVideoTexture") {
    DisposeVideo();
    // Like PXPlay's D3D11 renderer: decode, convert and display on the GPU.
    // Falls back to the CPU pixel buffer when the device can't be created
    // (or when "gpu" is false: compatibility mode in the settings).
    bool gpu = true;
    if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
      auto it = args->find(flutter::EncodableValue("gpu"));
      if (it != args->end()) {
        if (const auto* b = std::get_if<bool>(&it->second)) gpu = *b;
      }
    }
    IDXGIAdapter* adapter = nullptr;
    if (gpu) registrar_->GetGraphicsAdapter(&adapter);
    if (!gpu) pb_video_d3d11_disable();
    const bool use_gpu = gpu && pb_video_d3d11_setup(adapter) != 0;
    if (adapter) adapter->Release();
    if (use_gpu) {
      texture_ = std::make_unique<flutter::TextureVariant>(flutter::GpuSurfaceTexture(
          kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle,
          [this](size_t width, size_t height) { return ObtainSurface(width, height); }));
    } else {
      texture_ = std::make_unique<flutter::TextureVariant>(flutter::PixelBufferTexture(
          [this](size_t width, size_t height) { return CopyPixelBuffer(width, height); }));
    }
    texture_id_ = textures_->RegisterTexture(texture_.get());
    pb_video_set_frame_listener(&PlaybridgeCorePlugin::OnFrame, this);
    result->Success(flutter::EncodableValue(texture_id_));
  } else if (method == "disposeVideoTexture") {
    DisposeVideo();
    result->Success();
  } else if (method == "setFullscreen") {
    const auto* on = std::get_if<bool>(call.arguments());
    SetFullscreen(on && *on);
    result->Success();
  } else if (method == "setDualScreen") {
    const auto* on = std::get_if<bool>(call.arguments());
    result->Success(SetDualScreen(on && *on));
  } else if (method == "setAppIcon") {
    // Window / taskbar icon (the .exe icon itself can't change at runtime).
    const auto* v = std::get_if<std::string>(call.arguments());
    std::string variant = v ? *v : "light";
    wchar_t exe[MAX_PATH];
    GetModuleFileNameW(nullptr, exe, MAX_PATH);
    std::wstring path(exe);
    path = path.substr(0, path.find_last_of(L"\\/") + 1) + L"data\\flutter_assets\\assets\\icon\\app_icon_" +
           std::wstring(variant.begin(), variant.end()) + L".ico";
    bool ok = false;
    if (auto* view = registrar_->GetView()) {
      HWND hwnd = GetAncestor(view->GetNativeWindow(), GA_ROOT);
      HICON big = static_cast<HICON>(LoadImageW(nullptr, path.c_str(), IMAGE_ICON, GetSystemMetrics(SM_CXICON),
                                                GetSystemMetrics(SM_CYICON), LR_LOADFROMFILE));
      HICON little = static_cast<HICON>(LoadImageW(nullptr, path.c_str(), IMAGE_ICON, GetSystemMetrics(SM_CXSMICON),
                                                  GetSystemMetrics(SM_CYSMICON), LR_LOADFROMFILE));
      if (hwnd && big && little) {
        SendMessageW(hwnd, WM_SETICON, ICON_BIG, reinterpret_cast<LPARAM>(big));
        SendMessageW(hwnd, WM_SETICON, ICON_SMALL, reinterpret_cast<LPARAM>(little));
        ok = true;
      }
    }
    result->Success(flutter::EncodableValue(ok));
  } else if (method == "setKeepScreenOn") {
    const auto* on = std::get_if<bool>(call.arguments());
    SetThreadExecutionState(on && *on ? (ES_CONTINUOUS | ES_DISPLAY_REQUIRED | ES_SYSTEM_REQUIRED) : ES_CONTINUOUS);
    result->Success();
  } else if (method == "rumble" || method == "setGamepadCapture") {
    result->Success();  // handled natively by SDL on desktop
  } else {
    result->NotImplemented();
  }
}

}  // namespace playbridge_core
