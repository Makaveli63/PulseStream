//
//  Generated file. Do not edit.
//

// clang-format off

#include "generated_plugin_registrant.h"

#include <playbridge_core/playbridge_core_plugin.h>

void fl_register_plugins(FlPluginRegistry* registry) {
  g_autoptr(FlPluginRegistrar) playbridge_core_registrar =
      fl_plugin_registry_get_registrar_for_plugin(registry, "PlaybridgeCorePlugin");
  playbridge_core_plugin_register_with_registrar(playbridge_core_registrar);
}
