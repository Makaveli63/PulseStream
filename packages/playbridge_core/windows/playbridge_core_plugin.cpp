// SPDX-License-Identifier: AGPL-3.0-only
//
// Windows side of the PulseStream plugin: exposes decoded video frames as a
// Flutter pixel-buffer texture and toggles borderless fullscreen.

#include "playbridge_core_plugin.h"

#include <flutter/standard_method_codec.h>

#include <cstring>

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

void PlaybridgeCorePlugin::HandleMethodCall(const flutter::MethodCall<flutter::EncodableValue>& call,
                                            std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  if (method == "createVideoTexture") {
    DisposeVideo();
    texture_ = std::make_unique<flutter::TextureVariant>(flutter::PixelBufferTexture(
        [this](size_t width, size_t height) { return CopyPixelBuffer(width, height); }));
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
