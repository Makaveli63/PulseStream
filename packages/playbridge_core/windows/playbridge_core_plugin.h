// SPDX-License-Identifier: AGPL-3.0-only
#ifndef FLUTTER_PLUGIN_PLAYBRIDGE_CORE_PLUGIN_H_
#define FLUTTER_PLUGIN_PLAYBRIDGE_CORE_PLUGIN_H_

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/texture_registrar.h>
#include <windows.h>

#include <memory>
#include <mutex>
#include <vector>

namespace playbridge_core {

class PlaybridgeCorePlugin : public flutter::Plugin {
 public:
  static void RegisterWithRegistrar(flutter::PluginRegistrarWindows* registrar);

  explicit PlaybridgeCorePlugin(flutter::PluginRegistrarWindows* registrar);
  ~PlaybridgeCorePlugin() override;

  PlaybridgeCorePlugin(const PlaybridgeCorePlugin&) = delete;
  PlaybridgeCorePlugin& operator=(const PlaybridgeCorePlugin&) = delete;

 private:
  void HandleMethodCall(const flutter::MethodCall<flutter::EncodableValue>& call,
                        std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  const FlutterDesktopPixelBuffer* CopyPixelBuffer(size_t width, size_t height);
  const FlutterDesktopGpuSurfaceDescriptor* ObtainSurface(size_t width, size_t height);
  void DisposeVideo();
  void SetFullscreen(bool fullscreen);
  flutter::EncodableValue SetDualScreen(bool on);
  static void OnFrame(void* user);

  flutter::PluginRegistrarWindows* registrar_;
  flutter::TextureRegistrar* textures_;
  std::unique_ptr<flutter::TextureVariant> texture_;
  int64_t texture_id_ = -1;

  std::mutex buffer_mutex_;
  std::vector<uint8_t> buffer_;
  FlutterDesktopPixelBuffer pixel_buffer_{};
  FlutterDesktopGpuSurfaceDescriptor surface_{};

  bool fullscreen_ = false;
  LONG_PTR saved_style_ = 0;
  RECT saved_rect_{};

  bool dual_ = false;
  LONG_PTR dual_saved_style_ = 0;
  RECT dual_saved_rect_{};
};

}  // namespace playbridge_core

#endif  // FLUTTER_PLUGIN_PLAYBRIDGE_CORE_PLUGIN_H_
