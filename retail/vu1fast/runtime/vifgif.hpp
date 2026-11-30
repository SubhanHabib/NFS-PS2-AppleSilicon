// vu1gpu: PS2_VIFGIF picks the code of the two runtime patches (vif.patch, gif.patch) at run time.
//   PS2_VIFGIF=old   the old work, as the plain files do it: vif.cpp's plain UNPACK loop, gif.cpp's hold buffer zero-filled first
//   anything else    the new code (default): NEON UNPACK, no zero-fill
// Read once, the first time it is asked (so a value set by the app before the game starts still counts).
#pragma once
#include <cstdlib>
#include <cstring>

namespace vu1fast {
inline bool vifgif_old() {
    static const bool old = [] {
        const char *v = std::getenv("PS2_VIFGIF");
        return v != nullptr && std::strcmp(v, "old") == 0;
    }();
    return old;
}
}
