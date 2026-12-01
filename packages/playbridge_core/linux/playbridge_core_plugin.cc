// SPDX-License-Identifier: AGPL-3.0-only
//
// Linux side of the PulseStream plugin: exposes the decoded video as a
// Flutter pixel-buffer texture and handles window fullscreen.
// Everything else goes through dart:ffi directly into libplaybridge_core.

#include "include/playbridge_core/playbridge_core_plugin.h"

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include <cstring>
#include <vector>

#include "pb_core.h"

// ---------------------------------------------------------------------------
// Video texture
// ---------------------------------------------------------------------------

G_DECLARE_FINAL_TYPE(PbVideoTexture, pb_video_texture, PB, VIDEO_TEXTURE, FlPixelBufferTexture)

struct _PbVideoTexture {
  FlPixelBufferTexture parent_instance;
  std::vector<uint8_t>* buffer;
  uint32_t width;
  uint32_t height;
};

G_DEFINE_TYPE(PbVideoTexture, pb_video_texture, fl_pixel_buffer_texture_get_type())

static gboolean pb_video_texture_copy_pixels(FlPixelBufferTexture* texture, const uint8_t** out_buffer,
                                             uint32_t* width, uint32_t* height, GError** error) {
  PbVideoTexture* self = PB_VIDEO_TEXTURE(texture);
  const uint8_t* rgba = nullptr;
  int32_t w = 0, h = 0;
  if (pb_video_acquire_frame(&rgba, &w, &h) && rgba && w > 0 && h > 0) {
    size_t size = static_cast<size_t>(w) * static_cast<size_t>(h) * 4;
    self->buffer->resize(size);
    memcpy(self->buffer->data(), rgba, size);
    self->width = static_cast<uint32_t>(w);
    self->height = static_cast<uint32_t>(h);
  }
  pb_video_release_frame();
  if (self->buffer->empty()) {  // nothing decoded yet: 1x1 black pixel
    self->buffer->assign({0, 0, 0, 255});
    self->width = self->height = 1;
  }
  *out_buffer = self->buffer->data();
  *width = self->width;
  *height = self->height;
  return TRUE;
}

static void pb_video_texture_dispose(GObject* object) {
  PbVideoTexture* self = PB_VIDEO_TEXTURE(object);
  delete self->buffer;
  self->buffer = nullptr;
  G_OBJECT_CLASS(pb_video_texture_parent_class)->dispose(object);
}

static void pb_video_texture_class_init(PbVideoTextureClass* klass) {
  FL_PIXEL_BUFFER_TEXTURE_CLASS(klass)->copy_pixels = pb_video_texture_copy_pixels;
  G_OBJECT_CLASS(klass)->dispose = pb_video_texture_dispose;
}

static void pb_video_texture_init(PbVideoTexture* self) {
  self->buffer = new std::vector<uint8_t>();
  self->width = self->height = 0;
}

// ---------------------------------------------------------------------------
// Plugin
// ---------------------------------------------------------------------------

#define PLAYBRIDGE_CORE_PLUGIN(obj) \
  (G_TYPE_CHECK_INSTANCE_CAST((obj), playbridge_core_plugin_get_type(), PlaybridgeCorePlugin))

struct _PlaybridgeCorePlugin {
  GObject parent_instance;
  FlPluginRegistrar* registrar;
  FlTextureRegistrar* textures;
  PbVideoTexture* video;
};

G_DEFINE_TYPE(PlaybridgeCorePlugin, playbridge_core_plugin, g_object_get_type())

static void on_frame(void* user) {
  auto* self = static_cast<PlaybridgeCorePlugin*>(user);
  PbVideoTexture* video = self->video;
  if (video) fl_texture_registrar_mark_texture_frame_available(self->textures, FL_TEXTURE(video));
}

static GtkWindow* get_window(PlaybridgeCorePlugin* self) {
  FlView* view = fl_plugin_registrar_get_view(self->registrar);
  if (!view) return nullptr;
  return GTK_WINDOW(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

static void dispose_video(PlaybridgeCorePlugin* self) {
  if (!self->video) return;
  pb_video_set_frame_listener(nullptr, nullptr);
  fl_texture_registrar_unregister_texture(self->textures, FL_TEXTURE(self->video));
  g_object_unref(self->video);
  self->video = nullptr;
}

static void method_call_cb(FlMethodChannel* channel, FlMethodCall* call, gpointer user_data) {
  auto* self = PLAYBRIDGE_CORE_PLUGIN(user_data);
  const gchar* method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (strcmp(method, "createVideoTexture") == 0) {
    dispose_video(self);
    self->video = PB_VIDEO_TEXTURE(g_object_new(pb_video_texture_get_type(), nullptr));
    fl_texture_registrar_register_texture(self->textures, FL_TEXTURE(self->video));
    pb_video_set_frame_listener(on_frame, self);
    int64_t id = fl_texture_get_id(FL_TEXTURE(self->video));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(fl_value_new_int(id)));
  } else if (strcmp(method, "disposeVideoTexture") == 0) {
    dispose_video(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (strcmp(method, "setFullscreen") == 0) {
    GtkWindow* window = get_window(self);
    gboolean on = args && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL && fl_value_get_bool(args);
    if (window) {
      if (on)
        gtk_window_fullscreen(window);
      else
        gtk_window_unfullscreen(window);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (strcmp(method, "setKeepScreenOn") == 0 || strcmp(method, "rumble") == 0 ||
             strcmp(method, "setGamepadCapture") == 0) {
    // Not needed on Linux (SDL handles rumble natively).
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(call, response, nullptr);
}

static void playbridge_core_plugin_dispose(GObject* object) {
  auto* self = PLAYBRIDGE_CORE_PLUGIN(object);
  dispose_video(self);
  G_OBJECT_CLASS(playbridge_core_plugin_parent_class)->dispose(object);
}

static void playbridge_core_plugin_class_init(PlaybridgeCorePluginClass* klass) {
  G_OBJECT_CLASS(klass)->dispose = playbridge_core_plugin_dispose;
}

static void playbridge_core_plugin_init(PlaybridgeCorePlugin* self) { self->video = nullptr; }

void playbridge_core_plugin_register_with_registrar(FlPluginRegistrar* registrar) {
  auto* plugin = PLAYBRIDGE_CORE_PLUGIN(g_object_new(playbridge_core_plugin_get_type(), nullptr));
  plugin->registrar = registrar;
  plugin->textures = fl_plugin_registrar_get_texture_registrar(registrar);

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel = fl_method_channel_new(
      fl_plugin_registrar_get_messenger(registrar), "playbridge_core", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_call_cb, g_object_ref(plugin), g_object_unref);
  g_object_unref(plugin);
}
