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
  // dual screen: window stretched over every monitor
  gboolean dual;
  gint saved_x, saved_y, saved_w, saved_h;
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

static FlValue* rect_value(int x, int y, int w, int h) {
  FlValue* m = fl_value_new_map();
  fl_value_set_string_take(m, "x", fl_value_new_float(x));
  fl_value_set_string_take(m, "y", fl_value_new_float(y));
  fl_value_set_string_take(m, "w", fl_value_new_float(w));
  fl_value_set_string_take(m, "h", fl_value_new_float(h));
  return m;
}

/** Stretches the window over all monitors (or restores it). Returns the
 *  monitors in window coordinates, the one holding the window first. */
static FlValue* set_dual_screen(PlaybridgeCorePlugin* self, gboolean on) {
  FlValue* list = fl_value_new_list();
  GtkWindow* window = get_window(self);
  if (!window) return list;
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  int n = gdk_display_get_n_monitors(display);
  if (on && n >= 2) {
    GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(window));
    GdkMonitor* current = gdk_window ? gdk_display_get_monitor_at_window(display, gdk_window) : nullptr;
    GdkRectangle all = {0, 0, 0, 0};
    std::vector<GdkRectangle> rects;
    for (int i = 0; i < n; i++) {
      GdkRectangle g;
      gdk_monitor_get_geometry(gdk_display_get_monitor(display, i), &g);
      if (i == 0) all = g; else gdk_rectangle_union(&all, &g, &all);
      rects.push_back(g);
    }
    if (!self->dual) {
      gtk_window_get_position(window, &self->saved_x, &self->saved_y);
      gtk_window_get_size(window, &self->saved_w, &self->saved_h);
    }
    gtk_window_unfullscreen(window);
    gtk_window_unmaximize(window);
    gtk_window_set_decorated(window, FALSE);
    gtk_window_move(window, all.x, all.y);
    gtk_window_resize(window, all.width, all.height);
    self->dual = TRUE;
    // monitor of the window first (the game), then the others
    for (int pass = 0; pass < 2; pass++) {
      for (int i = 0; i < n; i++) {
        bool is_current = gdk_display_get_monitor(display, i) == current || (!current && i == 0);
        if ((pass == 0) != is_current) continue;
        const GdkRectangle& g = rects[i];
        fl_value_append_take(list, rect_value(g.x - all.x, g.y - all.y, g.width, g.height));
      }
    }
  } else if (!on && self->dual) {
    gtk_window_set_decorated(window, TRUE);
    gtk_window_resize(window, self->saved_w, self->saved_h);
    gtk_window_move(window, self->saved_x, self->saved_y);
    self->dual = FALSE;
  }
  return list;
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
  } else if (strcmp(method, "setDualScreen") == 0) {
    gboolean on = args && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL && fl_value_get_bool(args);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(set_dual_screen(self, on)));
  } else if (strcmp(method, "setAppIcon") == 0) {
    const gchar* variant = args && fl_value_get_type(args) == FL_VALUE_TYPE_STRING ? fl_value_get_string(args) : "light";
    gboolean ok = FALSE;
    GtkWindow* window = get_window(self);
    g_autofree gchar* exe = g_file_read_link("/proc/self/exe", nullptr);
    if (window && exe) {
      g_autofree gchar* dir = g_path_get_dirname(exe);
      g_autofree gchar* name = g_strdup_printf("app_icon_%s.png", variant);
      g_autofree gchar* icon = g_build_filename(dir, "data", "flutter_assets", "assets", "icon", name, nullptr);
      ok = gtk_window_set_icon_from_file(window, icon, nullptr);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(fl_value_new_bool(ok)));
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

static void playbridge_core_plugin_init(PlaybridgeCorePlugin* self) {
  self->video = nullptr;
  self->dual = FALSE;
}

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
