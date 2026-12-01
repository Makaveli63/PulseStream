// SPDX-License-Identifier: AGPL-3.0-only
#ifndef PB_ANDROID_H
#define PB_ANDROID_H

#include <android/native_window.h>

/** Takes ownership of `window` (may be NULL to detach). */
void pb_android_set_window(ANativeWindow *window);

#endif
