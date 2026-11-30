#pragma once
// NFS Build 28: the safety net (Interp.cpp). Code the build has no translation for runs in an interpreter with the semantics of the
// translated code, and goes back to translated code at the first place that has some. PS2_INTERP=0 turns it off (a miss stops the
// game as before), PS2_INTERP=force runs every block of the game in the interpreter (to compare pictures with the translated run;
// PS2_INTERP_LABELS names the labels file of the game, perf21/interp/labels-<game>.txt, which says where the translation flushes the
// cycle count and which entries a register jump may take inside a unit).

#include "ps2/generated.hpp"

#include <cstdint>

namespace ps2 {

bool has_code(std::uint32_t pc);  // dispatch.cpp: translated code would run at pc now

namespace interp {

enum class Mode { Off, On, Force };
Mode mode();

// Where code runs: the main program, a module in place in a code window, or code of a window that no module of the build holds now.
enum class Kind { Main, Module, Raw, Gap };  // Gap: RAM outside the main program, the windows and the modules in place
struct Place {
    Kind kind = Kind::Main;
    const ModuleInfo *module = nullptr;  // Kind::Module
    std::uint32_t base = 0;              // Kind::Module: where its instance sits
    std::uint32_t lo = 0, hi = 0;        // the addresses of the place
};

// dispatch.cpp (InterpHooks.inc).
// The unit of a place that holds pc, and the address of its first word (Main and Module only).
const UnitInfo *unit_at(const Place &p, std::uint32_t pc, std::uint32_t &unit_base);
// The entry of the translated tables at pc, as a translated unit's direct jump or call takes it (no checks): 0 when there is none.
std::uint16_t raw_entry(const Place &p, std::uint32_t pc, const UnitInfo *&unit, std::uint32_t &unit_base);
// The place of code without a translation; false when pc is not inside anything the build knows (then the miss stops the game).
bool place_for_miss(std::uint32_t pc, Place &out);
Place main_place();
Place module_place(std::uint32_t base, const ModuleInfo *m);
// The miss file of the run (record_miss): the address, for adding it to the tables offline.
void record(std::uint32_t pc);

// The hooks of dispatch(). 0: not taken (the translated code runs, or the miss stops the game as before); 1: done (return);
// 2: dispatch must run again for c.pc (as a translated unit's tail call into the dispatcher).
int run_force(Cpu &c, std::uint32_t depth, const Place &p);
int run_miss(Cpu &c, std::uint32_t depth);

}
}
