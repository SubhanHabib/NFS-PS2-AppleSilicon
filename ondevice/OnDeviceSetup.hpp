#pragma once
// What the app tells the on-device translation before a game starts: where its compiler files are and where libraries go.
#include <string>

extern "C" {
// resources: the folder the app ships the compiler files in (stubs/, empty/, std-O0.pch, std-O1.pch ...).
// cache: a folder of the app's own data that survives restarts (Library/Application Support/...): translated libraries live there.
void ps2_ondevice_setup(const char *resources, const char *cache);
// Signs a library with the certificate the app was installed with, so that iOS loads it without JIT. Set by the app (PS3
// thread's signer); null leaves libraries unsigned, which only a debugger-attached (JIT) run or the Mac accepts.
void ps2_ondevice_set_signer(int (*sign)(const char *dylib, char *error, unsigned long error_size));
}

namespace ondevice {
std::string cache_for(const std::string &game);  // empty: on-device translation is not set up
}
