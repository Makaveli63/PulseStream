// SPDX-License-Identifier: AGPL-3.0-only
// POSIX <strings.h> for MSVC / clang-cl (Pylux targets GCC-like toolchains).
#ifndef PSCLOUD_COMPAT_STRINGS_H
#define PSCLOUD_COMPAT_STRINGS_H
#include <string.h>
#ifndef strcasecmp
#define strcasecmp _stricmp
#endif
#ifndef strncasecmp
#define strncasecmp _strnicmp
#endif
#endif
