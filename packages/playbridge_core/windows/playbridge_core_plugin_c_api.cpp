#include "include/playbridge_core/playbridge_core_plugin_c_api.h"

#include <flutter/plugin_registrar_windows.h>

#include "playbridge_core_plugin.h"

void PlaybridgeCorePluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  playbridge_core::PlaybridgeCorePlugin::RegisterWithRegistrar(
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar));
}
