// NFS Build 28: appended to the runtime's dispatch.cpp (CMakeLists.txt), so the safety net (Interp.cpp) sees the dispatcher's tables.

namespace ps2::interp {

const UnitInfo *unit_at(const Place &p, std::uint32_t pc, std::uint32_t &unit_base) {
    if (p.kind == Kind::Main) {
        const UnitInfo *u = unit_for(pc);
        if (u) unit_base = u->base;
        return u;
    }
    if (p.kind == Kind::Module && p.module) {
        const UnitInfo *u = module_unit(*p.module, pc - p.base);
        if (u) unit_base = p.base + u->base;
        return u;
    }
    return nullptr;
}

std::uint16_t raw_entry(const Place &p, std::uint32_t pc, const UnitInfo *&unit, std::uint32_t &unit_base) {
    unit = unit_at(p, pc, unit_base);
    return unit ? unit->entries[(pc - unit_base) >> 2] : 0;
}

Place main_place() {
    Place p;
    p.kind = Kind::Main;
    p.lo = g_origin;
    p.hi = g_index.empty() ? g_origin : g_origin + static_cast<std::uint32_t>(g_index.size()) * g_unit_size;
    return p;
}

Place module_place(std::uint32_t base, const ModuleInfo *m) {
    Place p;
    p.kind = Kind::Module;
    p.module = m;
    p.base = base;
    p.lo = base;
    p.hi = base + m->size;
    return p;
}

bool place_for_miss(std::uint32_t pc, Place &out) {
    if (const Instance *i = instance_for(pc)) {  // a module in place covers pc, but has no code for it
        out = module_place(i->base, i->module);
        return true;
    }
    if (unit_for(pc)) {
        out = main_place();
        return true;
    }
    std::uint32_t lo = UINT32_MAX, hi = 0;  // a code window that no module of the build holds now
    for (const ModuleInfo &m : g_modules)
        if (m.fixed_base && pc - m.fixed_base < m.size) {
            lo = std::min(lo, m.fixed_base);
            hi = std::max(hi, m.fixed_base + m.size);
        }
    out = Place{};
    if (lo < hi) {
        out.kind = Kind::Raw;
        out.lo = lo;
        out.hi = hi;
        return true;
    }
    // Code in RAM outside everything the build knows (an overlay larger than its windows, code the game copied somewhere): the gap
    // around pc between the main program's units, the fixed windows and the modules in place. Leaving it goes back to the dispatcher.
    if (pc >= kRamSize) return false;
    std::uint32_t glo = 0, ghi = kRamSize;
    const auto cut = [&](std::uint32_t a, std::uint32_t b) {
        if (b <= pc) glo = std::max(glo, b);
        else if (a > pc) ghi = std::min(ghi, a);
    };
    for (std::size_t k = 0; k < g_index.size(); ++k)
        if (g_index[k]) cut(g_origin + static_cast<std::uint32_t>(k) * g_unit_size, g_origin + static_cast<std::uint32_t>(k + 1) * g_unit_size);
    for (const ModuleInfo &m : g_modules)
        if (m.fixed_base) cut(m.fixed_base, m.fixed_base + m.size);
    for (const Instance &i : g_instances) cut(i.base, i.base + i.module->size);
    out.kind = Kind::Gap;
    out.lo = glo;
    out.hi = ghi;
    return true;
}

void record(std::uint32_t pc) { record_miss(pc); }

}
