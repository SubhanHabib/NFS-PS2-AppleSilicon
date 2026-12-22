// pcsx2gs: the runtime's side of PCSX2's hardware GS renderer (see include/pcsx2gs.h).
// It does what PCSX2's GS.cpp and MTGS do (open, transfers, vsync, freeze), on the runtime's drawing thread,
// and reads each picture back from the Metal device for the app.
// SPDX-License-Identifier: GPL-3.0+
#include "GS/GS.h"
#include "GS/GSState.h"
#include "GS/GSPerfMon.h"
#include "GS/Renderers/Common/GSRenderer.h"
#include "GS/Renderers/HW/GSRendererHW.h"
#include "GS/Renderers/HW/GSTextureCache.h"
#include "GS/Renderers/Metal/GSDeviceMTL.h"
#include "GS/Renderers/Metal/GSTextureMTL.h"
#include "GS/Renderers/Metal/GSMetalCPPAccessible.h"
#include "Config.h"
#include "pcsx2gs.h"
#include <atomic>
#include <cctype>
#include <climits>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <pthread.h>
#include <string>
#include <thread>
#include <unordered_set>
#include <vector>
#include <dlfcn.h>
#include <libgen.h>

namespace {

// ---- settings -------------------------------------------------------------------------------------------------

// The GameIndex.yaml hardware fixes of the four games (PCSX2 v2.8.2), applied as PCSX2's GameDB does.
struct Fixes { const char* serial; int bilinear, hpo, native, target_clut, overscan; };
constexpr Fixes kFixes[] = {
	// Most Wanted (PAL, PAL Black Edition, NTSC). cpuCLUTRender 1 needs PCSX2's software rasterizer: left off.
	{"SLES53559", 2, 5, 2, 1, -1}, {"SLES53558", 2, 5, 2, 1, -1}, {"SLUS21351", 2, 5, 2, 1, -1},
	{"SLES51967", -1, 2, -1, -1, 1},  // Underground
	{"SLES52725", -1, 5, 1, -1, -1},  // Underground 2
	{"SLES50731", -1, 2, -1, -1, -1}, {"SLUS20362", -1, 2, -1, -1, -1},  // Hot Pursuit 2
};

std::string g_serial;  // letters and digits only (SLES53559)

int env_int(const char* name, int fallback)
{
	const char* v = std::getenv(name);
	return v && *v ? std::atoi(v) : fallback;
}

int wanted_scale() { return std::clamp(env_int("PS2_SCALE", 2), 1, 4); }

void set_serial(const char* serial);

void configure(int scale)
{
	if (g_serial.empty())
		for (const char* name : {"PCSX2GS_SERIAL", "NFS_CHECK_SERIAL"})
			if (const char* e = std::getenv(name); e && *e)
			{
				set_serial(e);
				break;
			}
	Pcsx2Config::GSOptions c;  // PCSX2 defaults
	c.Renderer = GSRendererType::Metal;
	c.UpscaleMultiplier = static_cast<float>(scale);
	c.LinearPresent = GSPostBilinearMode::Off;  // the app scales the picture itself
	c.OsdShowGPU = false;
	c.UserHacks_CPUCLUTRender = 0;
	const char* found = "none";
	for (const Fixes& f : kFixes)
	{
		if (g_serial != f.serial)
			continue;
		found = f.serial;
		if (f.bilinear >= 0) c.UserHacks_BilinearHack = static_cast<GSBilinearDirtyMode>(f.bilinear);
		if (f.hpo >= 0) c.UserHacks_HalfPixelOffset = static_cast<GSHalfPixelOffset>(f.hpo);
		if (f.native >= 0) c.UserHacks_NativeScaling = static_cast<GSNativeScaling>(f.native);
		if (f.target_clut >= 0) c.UserHacks_GPUTargetCLUTMode = static_cast<GSGPUTargetCLUTMode>(f.target_clut);
		if (f.overscan >= 0) c.PCRTCOverscan = f.overscan > 0;
		c.UserHacks_DrawBuffering = true;  // all four have drawBuffering: 1
	}
	if (const char* e = std::getenv("PCSX2GS_NO_FIXES"); e && e[0] == '1')
		found = "off (PCSX2GS_NO_FIXES)", c = Pcsx2Config::GSOptions{}, c.Renderer = GSRendererType::Metal,
		c.UpscaleMultiplier = static_cast<float>(scale), c.LinearPresent = GSPostBilinearMode::Off;
	if (const char* e = std::getenv("PCSX2GS_DRAW_BUFFERING"))
		c.UserHacks_DrawBuffering = e[0] == '1';
	// Blending accuracy stays at PCSX2's default (1, Basic). GameIndex recommends 3 (High) for Hot Pursuit 2 ("improves road
	// quality") and Underground ("improves reflection quality"), but PCSX2's GameDB only warns about it and changes nothing.
	// PCSX2GS_BLEND=0…5 sets it for a device A/B test. A level above 1 needs pipeline keys that are not in the shipped list,
	// so they compile on first use.
	if (const char* e = std::getenv("PCSX2GS_BLEND"); e && *e)
		c.AccurateBlendingUnit = static_cast<AccBlendLevel>(std::clamp(std::atoi(e), 0, static_cast<int>(AccBlendLevel::Maximum)));
	c.MaskUpscalingHacks();  // PCSX2 drops the upscaling fixes at 1x
	GSConfig = c;
	std::fprintf(stderr, "[pcsx2gs] scale %dx, game fixes %s (serial %s), blend %d\n", scale, found,
		g_serial.empty() ? "unset" : g_serial.c_str(), static_cast<int>(c.AccurateBlendingUnit));
}

// ---- device and renderer --------------------------------------------------------------------------------------

alignas(64) u8 g_regs_mem[0x2000];
bool g_open = false, g_failed = false;
int g_scale = 0;

GSDeviceMTL* mtl() { return static_cast<GSDeviceMTL*>(g_gs_device.get()); }

std::string resources_folder()
{
	if (const char* e = std::getenv("PCSX2GS_RESOURCES"))
		return e;
	// Next to the executable (a Mac test build). An app bundle finds Metal23.metallib in its main bundle first.
	Dl_info info{};
	if (dladdr(reinterpret_cast<const void*>(&resources_folder), &info) && info.dli_fname)
	{
		std::string p = info.dli_fname;
		if (const auto slash = p.rfind('/'); slash != std::string::npos)
			return p.substr(0, slash);
	}
	return ".";
}

bool open_renderer()
{
	g_gs_renderer = std::make_unique<GSRendererHW>();
	std::memset(g_regs_mem, 0, sizeof g_regs_mem);
	g_gs_renderer->SetRegsMem(g_regs_mem);
	g_gs_renderer->ResetPCRTC();
	g_gs_renderer->UpdateRenderFixes();
	g_perfmon.Reset();
	return true;
}

// ---- pipelines made ahead -------------------------------------------------------------------------------------

// PCSX2 makes a HW pipeline the first time a draw needs it, on the drawing thread. On iOS one compile can take 100+ ms,
// and a new effect can need many at once (a 4.4 s stop in the first MW pursuit run on the iPhone). The keys seen before
// are made at start on a low-priority thread: the list in the app (pcsx2gs-pipelines.txt, from test runs) and the keys
// this device has learned (Caches/pcsx2gs-pipelines.txt). A draw that needs a key not made yet compiles it as before.
// PCSX2GS_PIPELINES=<file> uses that list only ("none": make nothing ahead). PCSX2GS_LEARNED=<file> moves the learned
// list ("none": keep nothing). PCSX2GS_PIPELINE_LOG=1 prints each new key.
constexpr const char* kKeyHeader = "# pcsx2gs pipelines 1";
static_assert(sizeof(PipelineSelectorMTL) == 24, "pipeline list format: 24-byte keys");

struct Ahead
{
	std::atomic<u32> made{0}, failed{0}, total{0};
	std::atomic<bool> done{false};
	std::atomic<double> ms{0};
};
Ahead g_ahead;
size_t g_keys_saved = 0;
u32 g_drawn_printed = 0;
double g_drawn_ms_printed = 0;
std::string g_learned;

std::string key_text(const PipelineSelectorMTL& k)
{
	u8 b[sizeof k];
	std::memcpy(b, &k, sizeof k);
	char out[2 * sizeof k + 1];
	for (size_t i = 0; i < sizeof k; ++i)
		std::snprintf(out + 2 * i, 3, "%02x", b[i]);
	return out;
}

bool key_from_text(const char* t, PipelineSelectorMTL& k)
{
	u8 b[sizeof k];
	for (size_t i = 0; i < sizeof k; ++i)
	{
		unsigned v;
		if (!std::isxdigit(static_cast<unsigned char>(t[2 * i])) || !std::isxdigit(static_cast<unsigned char>(t[2 * i + 1])) ||
			std::sscanf(t + 2 * i, "%2x", &v) != 1)
			return false;
		b[i] = static_cast<u8>(v);
	}
	std::memcpy(&k, b, sizeof k);
	return true;
}

void read_keys(const std::string& path, std::vector<PipelineSelectorMTL>& keys, std::unordered_set<PipelineSelectorMTL>& seen)
{
	FILE* f = path.empty() ? nullptr : std::fopen(path.c_str(), "r");
	if (!f)
		return;
	char line[256];
	if (std::fgets(line, sizeof line, f) && std::strncmp(line, kKeyHeader, std::strlen(kKeyHeader)) == 0)
		while (std::fgets(line, sizeof line, f))
			if (PipelineSelectorMTL k; key_from_text(line, k) && seen.insert(k).second)
				keys.push_back(k);
	std::fclose(f);
}

std::string shipped_list()
{
	if (const char* e = std::getenv("PCSX2GS_PIPELINES"); e && *e)
		return std::strcmp(e, "none") == 0 ? std::string() : std::string(e);
	if (NSString* p = [[NSBundle mainBundle] pathForResource:@"pcsx2gs-pipelines" ofType:@"txt"])
		return [p UTF8String];
	return EmuFolders::Resources + "/pcsx2gs-pipelines.txt";
}

std::string learned_list()
{
	if (const char* e = std::getenv("PCSX2GS_LEARNED"); e && *e)
		return std::strcmp(e, "none") == 0 ? std::string() : std::string(e);
#if TARGET_OS_IPHONE
	NSArray<NSString*>* dirs = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
	if ([dirs count])
		return std::string([[dirs objectAtIndex:0] UTF8String]) + "/pcsx2gs-pipelines.txt";
#endif
	return {};  // Mac test runs keep nothing unless asked
}

// On the drawing thread, before the first draw (m_fn_constants is still the device's own).
void start_ahead()
{
	std::vector<PipelineSelectorMTL> keys;
	std::unordered_set<PipelineSelectorMTL> seen;
	const bool only_list = std::getenv("PCSX2GS_PIPELINES") != nullptr;
	read_keys(shipped_list(), keys, seen);
	const size_t shipped = keys.size();
	g_learned = learned_list();
	if (!only_list)
		read_keys(g_learned, keys, seen);
	std::fprintf(stderr, "[pcsx2gs] pipelines to make ahead: %zu from the app list, %zu learned\n", shipped, keys.size() - shipped);
	g_ahead.total = static_cast<u32>(keys.size());
	if (keys.empty())
	{
		g_ahead.done = true;
		return;
	}
	GSDeviceMTL* dev = mtl();
	MTLFunctionConstantValues* base = [dev->m_fn_constants.Get() copy];
	std::thread([dev, base, keys = std::move(keys)] {
		pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);
		const auto from = std::chrono::steady_clock::now();
		std::unordered_map<GSHWDrawConfig::PSSelector, MRCOwned<id<MTLFunction>>, GSHWDrawConfig::PSSelectorHash> fns;
		for (const PipelineSelectorMTL& k : keys)
		{
			@autoreleasepool {
				id<MTLFunction> ps = nil;
				if (auto f = fns.find(k.ps); f != fns.end())
					ps = f->second;
				else
				{
					GSDeviceMTL::SetPSConstants(base, k.ps);
					const bool eft = k.ps.HasColorROV() && !k.ps.HasDepthROV() && !k.ps.HasDepthOutput();
					NSError* err = nil;
					auto fn = MRCTransfer([dev->m_dev.shaders newFunctionWithName:eft ? @"ps_main_rov_eft" : @"ps_main" constantValues:base error:&err]);
					ps = fn;
					if (fn)
						fns.emplace(k.ps, std::move(fn));
				}
				id<MTLFunction> vs = dev->m_hw_vs[GSDeviceMTL::MTLVSKey(k.vs)];
				if (!ps || !vs)
				{
					++g_ahead.failed;
					continue;
				}
				MRCOwned<MTLRenderPipelineDescriptor*> desc = dev->HWPipelineDesc(k);
				[desc setLabel:GSDeviceMTL::HWPipelineName(k)];
				[desc setVertexFunction:vs];
				[desc setFragmentFunction:ps];
				NSError* err = nil;
				auto made = MRCTransfer([dev->m_dev.dev newRenderPipelineStateWithDescriptor:desc error:&err]);
				if (!made)
				{
					++g_ahead.failed;
					continue;
				}
				std::lock_guard<std::mutex> lock(dev->m_ahead_mutex);
				dev->m_ahead.emplace(k, std::move(made));
				++g_ahead.made;
			}
		}
		[base release];
		g_ahead.ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - from).count();
		g_ahead.done = true;
		std::fprintf(stderr, "[pcsx2gs] made %u pipelines ahead in %.0f ms (%u failed)\n", g_ahead.made.load(), g_ahead.ms.load(), g_ahead.failed.load());
	}).detach();
}

// Every 500 pictures, on the drawing thread: the pipeline counts, and the new keys added to the learned list.
std::string pipeline_report()
{
	GSDeviceMTL* dev = mtl();
	const u32 drawn = dev->m_drawn_builds - g_drawn_printed;
	const double drawn_ms = dev->m_drawn_build_ms - g_drawn_ms_printed;
	g_drawn_printed = dev->m_drawn_builds, g_drawn_ms_printed = dev->m_drawn_build_ms;
	char text[256];
	std::snprintf(text, sizeof text, "; pipelines made while drawing %u (%.0f ms, most %.0f ms so far), made ahead %u/%u%s, used %u%s", drawn, drawn_ms,
		dev->m_drawn_build_most_ms, g_ahead.made.load(), g_ahead.total.load(), g_ahead.done ? "" : " (busy)", dev->m_ahead_used,
		dev->m_key_mismatch ? " KEY MISMATCH" : "");
	const std::vector<PipelineSelectorMTL>& keys = dev->m_drawn_keys;
	if (keys.size() > g_keys_saved)
	{
		static const bool log = env_int("PCSX2GS_PIPELINE_LOG", 0) != 0;
		if (log)
			for (size_t i = g_keys_saved; i < keys.size(); ++i)
				std::fprintf(stderr, "[pcsx2gs] key %s\n", key_text(keys[i]).c_str());
		if (!g_learned.empty())
		{
			FILE* f = std::fopen(g_learned.c_str(), "a+");
			if (f)
			{
				std::fseek(f, 0, SEEK_END);
				if (std::ftell(f) == 0)
					std::fprintf(f, "%s\n", kKeyHeader);
				for (size_t i = g_keys_saved; i < keys.size(); ++i)
					std::fprintf(f, "%s\n", key_text(keys[i]).c_str());
				std::fclose(f);
			}
		}
		g_keys_saved = keys.size();
	}
	return text;
}

bool open_all()
{
	if (g_open)
		return true;
	if (g_failed)
		return false;
	@autoreleasepool {
		EmuFolders::Resources = resources_folder();
		g_scale = wanted_scale();
		configure(g_scale);
		g_gs_device = std::unique_ptr<GSDevice>(MakeGSDeviceMTL());
		if (!g_gs_device->Create(GSVSyncMode::Disabled, false))
		{
			std::fprintf(stderr, "[pcsx2gs] Metal device could not be made (shaders from %s)\n", EmuFolders::Resources.c_str());
			g_gs_device.reset();
			g_failed = true;
			return false;
		}
		g_gs_device->SetGPUTimingEnabled(true);
		const u32 most = GSGetMaxUpscaleMultiplier(g_gs_device->GetMaxTextureSize());
		if (GSConfig.UpscaleMultiplier > most)
			GSConfig.UpscaleMultiplier = static_cast<float>(most), g_scale = static_cast<int>(most);
		open_renderer();
		g_open = true;
		// At exit the C++ statics (renderer, texture cache, device) would be destroyed in link order, which
		// crashes (the texture cache frees its textures through the device). The process ends anyway: leak them.
		std::atexit([] {
			(void)g_gs_renderer.release();
			(void)g_texture_cache.release();
			(void)g_gs_device.release();
		});
		std::fprintf(stderr, "[pcsx2gs] open: %s, %dx, texture barrier %d, framebuffer fetch %d\n", [[mtl()->m_dev.dev name] UTF8String], g_scale,
			g_gs_device->Features().texture_barrier, g_gs_device->Features().framebuffer_fetch);
		start_ahead();
	}
	return true;
}

// ---- display read back ----------------------------------------------------------------------------------------

struct Job
{
	id<MTLBuffer> buffer = nil;
	size_t bytes = 0;
	std::atomic<int> status{0};  // 1 done, -1 failed
};

bool g_defer = false;
thread_local Job* g_pending = nullptr;
std::atomic<int> g_live_copies{0};
std::atomic<u64> g_gpu_done{0};
u64 g_gpu_sent = 0;
std::vector<u32> g_sync_frame;

struct Stats { double waited_ms = 0; unsigned skipped = 0, waits = 0; u64 pictures = 0, most = 0; };
Stats g_stats;

std::mutex g_gpu_mutex;
double g_gpu_total_ms = 0;

void wait_job(Job* job)
{
	while (!job->status.load(std::memory_order_acquire))
		std::this_thread::sleep_for(std::chrono::microseconds(200));
}

// One more picture. Every 500: the waits, the copies skipped and the pipeline counts (both the deferred and the waiting path).
void count_picture()
{
	Stats& st = g_stats;
	if (++st.pictures % 500 == 0)
	{
		std::fprintf(stderr, "[pcsx2gs] pictures %llu: last 500 waited %.0f ms in %u waits, most unfinished %llu, copies skipped %u, gpu %.1f ms so far%s\n",
			static_cast<unsigned long long>(st.pictures), st.waited_ms, st.waits, static_cast<unsigned long long>(st.most), st.skipped, pcsx2gs_gpu_ms(),
			pipeline_report().c_str());
		st = Stats{0, 0, 0, st.pictures, 0};
	}
}

void hold_gpu_lead()
{
	static const int ahead = env_int("NFS_PS2_GPU_AHEAD", 2);
	Stats& st = g_stats;
	const u64 behind = g_gpu_sent - g_gpu_done.load(std::memory_order_acquire);
	st.most = std::max(st.most, behind);
	if (ahead > 0 && behind > static_cast<u64>(ahead))
	{
		const auto from = std::chrono::steady_clock::now();
		++st.waits;
		while (g_gpu_sent - g_gpu_done.load(std::memory_order_acquire) > static_cast<u64>(ahead))
			std::this_thread::sleep_for(std::chrono::microseconds(250));
		st.waited_ms += std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - from).count();
	}
	count_picture();
}

// After the picture's drawing is sent: one more command buffer copies the picture into shared memory.
// Same queue, and PCSX2's textures are hazard tracked, so the copy runs after the drawing.
Job* send_copy(GSTexture* current, bool copy)
{
	GSDeviceMTL* dev = mtl();
	dev->FlushEncoders();
	dev->FrameCompleted();
	id<MTLCommandBuffer> cb = [dev->m_queue.Get() commandBuffer];
	[cb setLabel:@"pcsx2gs picture copy"];
	Job* job = nullptr;
	if (copy)
	{
		const u32 w = static_cast<u32>(current->GetWidth()), h = static_cast<u32>(current->GetHeight());
		job = new Job;
		job->bytes = static_cast<size_t>(w) * h * 4;
		job->buffer = [dev->m_dev.dev newBufferWithLength:job->bytes options:MTLResourceStorageModeShared];
		id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
		[blit copyFromTexture:static_cast<GSTextureMTL*>(current)->GetTexture()
		          sourceSlice:0
		          sourceLevel:0
		         sourceOrigin:MTLOriginMake(0, 0, 0)
		           sourceSize:MTLSizeMake(w, h, 1)
		             toBuffer:job->buffer
		    destinationOffset:0
		destinationBytesPerRow:w * 4
		destinationBytesPerImage:job->bytes];
		[blit endEncoding];
	}
	[cb addCompletedHandler:^(id<MTLCommandBuffer> done) {
		mtl()->AccumulateCommandBufferTime(done);
		if (job)
			job->status.store([done status] == MTLCommandBufferStatusCompleted ? 1 : -1, std::memory_order_release);
		g_gpu_done.fetch_add(1, std::memory_order_release);
	}];
	[cb commit];
	++g_gpu_sent;
	return job;
}

void free_job(Job* job)
{
	[job->buffer release];
	delete job;
}

// ---- state ----------------------------------------------------------------------------------------------------

// GSState keeps the vertex registers and Q protected; these name them through a derived class.
struct Peek : GSState
{
	static constexpr GSVertex GSState::*v = &Peek::m_v;
	static constexpr float GSState::*q = &Peek::m_q;
};

template <typename T>
void put(u8*& p, const T& v)
{
	std::memcpy(p, &v, sizeof v);
	p += sizeof v;
}

void set_serial(const char* serial)
{
	g_serial.clear();
	for (const char* c = serial ? serial : ""; *c; ++c)
		if (std::isalnum(static_cast<unsigned char>(*c)))
			g_serial += static_cast<char>(std::toupper(static_cast<unsigned char>(*c)));
}

} // namespace

extern "C" {

int pcsx2gs_on(void)
{
	static const int on = [] {
		const char* v = std::getenv("PS2_GS");
		return v && std::strcmp(v, "pcsx2") == 0 ? 1 : 0;
	}();
	return on;
}

int pcsx2gs_open(void) { return open_all() ? 1 : 0; }
int pcsx2gs_scale(void) { return g_scale; }

void pcsx2gs_set_serial(const char* serial) { set_serial(serial); }

void pcsx2gs_defer_display(int enable) { g_defer = enable != 0; }

void pcsx2gs_transfer(int path, const void* data, uint32_t qwc)
{
	if (!open_all() || !qwc)
		return;
	const u8* mem = static_cast<const u8*>(data);
	switch (path)
	{
		case 1: g_gs_renderer->Transfer<0>(mem, qwc); break;
		case 2: g_gs_renderer->Transfer<1>(mem, qwc); break;
		default: g_gs_renderer->Transfer<2>(mem, qwc); break;
	}
}

void pcsx2gs_end_packet(int path)
{
	if (!open_all())
		return;
	// The runtime ended a runaway PATH1 packet: the next kick starts with a tag of its own.
	g_gs_renderer->m_path[(path & 3) == 1 ? 0 : (path & 3) - 1].nloop = 0;
}

void pcsx2gs_gif_reset(void)
{
	if (open_all())
		g_gs_renderer->SoftReset(7);
}

void pcsx2gs_reset(int hardware)
{
	if (!open_all())
		return;
	@autoreleasepool {
		if (hardware)
		{
			// A new session may want another scale or game: make the renderer again (the device stays).
			const int scale = wanted_scale();
			static std::string last_serial = g_serial;
			if (scale != g_scale || last_serial != g_serial)
			{
				last_serial = g_serial;
				g_gs_renderer->Flush(GSState::GSFlushReason::RESET);
				g_gs_renderer->Destroy();
				g_gs_renderer.reset();
				g_gs_device->ClearCurrent();
				g_gs_device->PurgePool();
				g_scale = scale;
				configure(scale);
				const u32 most = GSGetMaxUpscaleMultiplier(g_gs_device->GetMaxTextureSize());
				if (GSConfig.UpscaleMultiplier > most)
					GSConfig.UpscaleMultiplier = static_cast<float>(most), g_scale = static_cast<int>(most);
				open_renderer();
			}
		}
		g_gs_renderer->Reset(hardware != 0);
		if (hardware)
			std::memset(g_gs_renderer->m_mem.m_vm8, 0, g_gs_renderer->m_mem.m_vmsize);
	}
}

void pcsx2gs_read_fifo(void* target, uint32_t qwc)
{
	std::memset(target, 0, static_cast<size_t>(qwc) * 16);
	if (!open_all() || !qwc)
		return;
	@autoreleasepool {
		u8* mem = static_cast<u8*>(target);
		g_gs_renderer->InitReadFIFO(mem, qwc);
		g_gs_renderer->ReadFIFO(mem, qwc);
	}
}

void pcsx2gs_transfer_regs(uint64_t* bitbltbuf, uint64_t* trxpos, uint64_t* trxreg)
{
	if (!open_all())
	{
		*bitbltbuf = *trxpos = *trxreg = 0;
		return;
	}
	*bitbltbuf = g_gs_renderer->m_env.BITBLTBUF.U64;
	*trxpos = g_gs_renderer->m_env.TRXPOS.U64;
	*trxreg = g_gs_renderer->m_env.TRXREG.U64;
}

int pcsx2gs_vsync(const pcsx2gs_regs* r, uint32_t* width, uint32_t* height, uint32_t* (*resize)(void* ctx, size_t words), void* ctx)
{
	*width = *height = 0;
	if (!open_all())
		return 0;
	@autoreleasepool {
		GSPrivRegSet& p = *reinterpret_cast<GSPrivRegSet*>(g_regs_mem);
		p.PMODE.U64 = r->pmode;
		p.SMODE1.U64 = r->smode1;
		p.SMODE2.U64 = r->smode2;
		p.SRFSH.U64 = r->srfsh;
		p.SYNCH1.U64 = r->synch1;
		p.SYNCH2.U64 = r->synch2;
		p.SYNCV.U64 = r->syncv;
		for (int i = 0; i < 2; i++)
		{
			p.DISP[i].DISPFB.U64 = r->dispfb[i];
			p.DISP[i].DISPLAY.U64 = r->display[i];
		}
		p.EXTBUF.U64 = r->extbuf;
		p.EXTDATA.U64 = r->extdata;
		p.EXTWRITE.U64 = r->extwrite;
		p.BGCOLOR.U64 = r->bgcolor;
		p.CSR.U64 = r->csr;
		p.IMR.U64 = r->imr;
		p.BUSDIR.U64 = r->busdir;
		p.SIGLBLID.U64 = r->siglblid;
		// The BIOS call SetGsCrt (high level in the runtime) sets only SMODE2. PCSX2 reads the video mode from SMODE1,
		// so it gets the values the BIOS writes for that mode (the PAL and NTSC sets in GSRegs.h).
		if (!p.SMODE1.CMOD && !p.SMODE1.LC)
		{
			GSRegSMODE1 s{};
			s.RC = 4, s.LC = 32, s.T1248 = 1, s.PRST = 1, s.SPML = 4, s.CLKSEL = 1, s.NVCK = 1, s.SLCK2 = 1, s.VCKSEL = 1;
			switch (r->crt_mode)
			{
				case 2: s.CMOD = 2; break;
				case 0x50: s.CMOD = 0, s.SPML = 2, s.VHP = 1; break;
				case 0x51: case 0x52: s.CMOD = 0, s.LC = 22; break;
				default: s.CMOD = 3; break;
			}
			p.SMODE1 = s;
			if (s.CMOD && !p.SYNCV.VFP)
				p.SYNCV.VFP = 1;
		}

		GSRendererHW& gs = *static_cast<GSRendererHW*>(g_gs_renderer.get());
		gs.PCRTCDisplays.SetVideoMode(gs.GetVideoMode());
		gs.PCRTCDisplays.EnableDisplays(p.PMODE, p.SMODE2, gs.isReallyInterlaced());
		gs.PCRTCDisplays.SetRects(0, p.DISP[0].DISPLAY, p.DISP[0].DISPFB);
		gs.PCRTCDisplays.SetRects(1, p.DISP[1].DISPLAY, p.DISP[1].DISPFB);
		gs.PCRTCDisplays.CheckSameSource();
		gs.PCRTCDisplays.CalculateDisplayOffset(gs.m_scanmask_used);
		gs.PCRTCDisplays.CalculateFramebufferOffset(gs.m_scanmask_used, p.DISP[0].DISPFB, p.DISP[1].DISPFB);
		// A small vertical start below the video mode's standard one (MW PAL: DY 75, so 3 lines) leaves black lines on top and
		// cuts as many at the bottom. The painter starts the picture at the first displayed line; do the same (both circuits move
		// together, so their offset from each other stays). PCSX2GS_KEEP_OFFSET=1 keeps PCSX2's placement.
		if (static const bool keep = env_int("PCSX2GS_KEEP_OFFSET", 0) != 0; !keep)
		{
			auto& d = gs.PCRTCDisplays.PCRTCDisplays;
			int top = INT_MAX;
			for (int i = 0; i < 2; i++)
				if (d[i].enabled)
					top = std::min(top, d[i].displayRect.y);
			if (top > 0 && top <= 8)
				for (int i = 0; i < 2; i++)
					if (d[i].enabled)
						d[i].displayRect.y -= top, d[i].displayRect.w -= top;
		}
		gs.Flush(GSState::VSYNC);
		const u32 field = (r->csr & 0x2000) ? 0 : 1;  // as PCSX2's MTGS
		gs.VSync(field, true, gs.IsIdleFrame());

		GSTexture* current = g_gs_device->GetCurrent();
		const GSVector2i real = gs.GetInternalResolution();
		if (static const int every = env_int("PCSX2GS_DEBUG", 0); every > 0)
		{
			static int n = 0;
			if (!(n++ % every))
			{
				const auto& d = gs.PCRTCDisplays;
				std::fprintf(stderr, "[pcsx2gs] vsync %d field %u pmode %llx smode2 %llx (int %d ffmd %d) mode %d", n - 1, field,
					(unsigned long long)r->pmode, (unsigned long long)r->smode2, d.interlaced, d.FFMD, d.videomode);
				for (int i = 0; i < 2; i++)
				{
					const auto& c = d.PCRTCDisplays[i];
					std::fprintf(stderr, " | c%d %d disp %llx fb %llx off %d,%d rect %d,%d,%d,%d fbrect %d,%d,%d,%d", i, c.enabled,
						(unsigned long long)r->display[i], (unsigned long long)r->dispfb[i], c.displayOffset.x, c.displayOffset.y,
						c.displayRect.x, c.displayRect.y, c.displayRect.z, c.displayRect.w,
						c.framebufferRect.x, c.framebufferRect.y, c.framebufferRect.z, c.framebufferRect.w);
				}
				std::fprintf(stderr, " | out %dx%d\n", current ? current->GetWidth() : 0, current ? current->GetHeight() : 0);
			}
		}
		const bool shown = current && real.x > 0 && real.y > 0;
		const bool copy = shown && (!g_defer || (!g_pending && [] {
			static const int copies = env_int("NFS_PS2_COPY_LIMIT", 2);
			if (copies <= 0 || g_live_copies.load(std::memory_order_acquire) < copies)
				return true;
			++g_stats.skipped;
			return false;
		}()));
		Job* job = send_copy(current, copy);
		if (!shown)
		{
			hold_gpu_lead();
			return 0;
		}
		*width = static_cast<u32>(current->GetWidth());
		*height = static_cast<u32>(current->GetHeight());
		if (g_defer)
		{
			if (job)
				g_pending = job, g_live_copies.fetch_add(1, std::memory_order_relaxed);
			hold_gpu_lead();
			return 1;
		}
		// Not deferred: wait for this picture.
		wait_job(job);
		count_picture();
		const size_t words = static_cast<size_t>(*width) * *height;
		u32* out = resize ? resize(ctx, words) : nullptr;
		if (out && job->status.load() == 1)
		{
			const u32* in = static_cast<const u32*>([job->buffer contents]);
			for (size_t i = 0; i < words; i++)
				out[i] = in[i] | 0xFF000000u;
		}
		free_job(job);
		return out ? 1 : 0;
	}
}

void* pcsx2gs_take_display(void)
{
	Job* job = g_pending;
	g_pending = nullptr;
	return job;
}

const void* pcsx2gs_map_display(void* handle)
{
	Job* job = static_cast<Job*>(handle);
	wait_job(job);
	return job->status.load(std::memory_order_relaxed) == 1 ? [job->buffer contents] : nullptr;
}

void pcsx2gs_release_display(void* handle)
{
	Job* job = static_cast<Job*>(handle);
	wait_job(job);
	free_job(job);
	g_live_copies.fetch_sub(1, std::memory_order_release);
}

size_t pcsx2gs_display_depth(void*, float* jx, float* jy)
{
	*jx = *jy = 0;
	return 0;
}

double pcsx2gs_gpu_ms(void)
{
	std::lock_guard lock(g_gpu_mutex);
	if (g_gs_device)
		g_gpu_total_ms += g_gs_device->GetAndResetAccumulatedGPUTime();
	return g_gpu_total_ms;
}

void pcsx2gs_save_state(pcsx2gs_env* e, uint8_t* vram)
{
	std::memset(e, 0, sizeof *e);
	if (!open_all())
		return;
	@autoreleasepool {
		GSState& gs = *g_gs_renderer;
		gs.Flush(GSState::GSFlushReason::SAVESTATE);
		gs.ReadbackTextureCache();  // the picture memory as drawn on the GPU
		const GSDrawingEnvironment& v = gs.m_env;
		const GSVertex& m = gs.*Peek::v;
		e->prim = v.PRIM.U64;
		e->prmode = v.PRIM.U64 & 0x7F8;  // PCSX2 keeps PRMODE inside PRIM
		e->prmodecont = v.PRMODECONT.U64;
		e->rgbaq = m.RGBAQ.U64;
		e->st = m.ST.U64;
		e->uv = m.UV;
		e->fog = static_cast<u64>(m.FOG & 0xFF) << 56;
		e->texclut = v.TEXCLUT.U64;
		e->scanmsk = v.SCANMSK.U64;
		e->texa = v.TEXA.U64;
		e->fogcol = v.FOGCOL.U64;
		e->dimx = v.DIMX.U64;
		e->dthe = v.DTHE.U64;
		e->colclamp = v.COLCLAMP.U64;
		e->pabe = v.PABE.U64;
		e->bitbltbuf = v.BITBLTBUF.U64;
		e->trxpos = v.TRXPOS.U64;
		e->trxreg = v.TRXREG.U64;
		e->trxdir = v.TRXDIR.U64;
		for (int i = 0; i < 2; i++)
		{
			const GSDrawingContext& c = v.CTXT[i];
			const u64 regs[13] = {c.TEX0.U64, c.CLAMP.U64, c.TEX1.U64, 0, c.XYOFFSET.U64, c.MIPTBP1.U64, c.MIPTBP2.U64,
				c.SCISSOR.U64, c.ALPHA.U64, c.TEST.U64, c.FBA.U64, c.FRAME.U64, c.ZBUF.U64};
			std::memcpy(e->ctx[i], regs, sizeof regs);
		}
		e->q = gs.*Peek::q;
		std::memcpy(vram, gs.m_mem.m_vm8, std::min<size_t>(gs.m_mem.m_vmsize, 4u << 20));
	}
}

void pcsx2gs_load_state(const pcsx2gs_env* e, const uint8_t* vram)
{
	if (!open_all())
		return;
	@autoreleasepool {
		// A PCSX2 freeze blob, version 8 (no transfer in flight, GIF paths idle), loaded with PCSX2's own Defrost:
		// it resets the renderer and its texture cache and sets up the contexts and the palette again.
		freezeData fd{0, nullptr};
		g_gs_renderer->Freeze(&fd, true);
		std::vector<u8> blob(static_cast<size_t>(fd.size) + 64, 0);
		u8* p = blob.data();
		put(p, u32{8});
		const u64 top[15] = {e->prim, e->prmodecont, e->texclut, e->scanmsk, e->texa, e->fogcol, e->dimx, e->dthe, e->colclamp, e->pabe,
			e->bitbltbuf, e->trxdir, e->trxpos, e->trxreg, e->trxreg};
		for (u64 x : top)
			put(p, x);
		for (int i = 0; i < 2; i++)
		{
			const uint64_t* c = e->ctx[i];  // tex0, clamp, tex1, tex2, xyoffset, miptbp1, miptbp2, scissor, alpha, test, fba, frame, zbuf
			const u64 regs[12] = {c[4], c[0], c[2], c[1], c[5], c[6], c[7], c[8], c[9], c[10], c[11], c[12]};
			for (u64 x : regs)
				put(p, x);
		}
		put(p, u64{e->rgbaq});
		put(p, u64{e->st});
		put(p, static_cast<u32>(e->uv & 0x3FFF3FFFu));
		put(p, static_cast<u32>((e->fog >> 56) & 0xFF));
		put(p, u64{0});  // XYZ
		put(p, u64{0});  // obsolete
		put(p, s32{0});  // transfer x, y
		put(p, s32{0});
		const size_t vm = g_gs_renderer->m_mem.m_vmsize;
		std::memcpy(p, vram, std::min<size_t>(vm, 4u << 20));
		p += vm;
		for (int i = 0; i < 4; i++)
		{
			p += sizeof(GIFTag);
			put(p, u32{0});
		}
		put(p, e->q);
		if (static_cast<size_t>(p - blob.data()) > blob.size())
		{
			std::fprintf(stderr, "[pcsx2gs] state blob too large\n");
			std::abort();
		}
		g_gs_renderer->Flush(GSState::GSFlushReason::LOADSTATE);
		g_gs_device->ClearCurrent();
		fd.size = static_cast<int>(blob.size());
		fd.data = blob.data();
		if (g_gs_renderer->Defrost(&fd) != 0)
			std::fprintf(stderr, "[pcsx2gs] state load failed\n");
		// GIF paths start idle, as the runtime's do after a state load.
		for (GIFPath& path : g_gs_renderer->m_path)
			std::memset(&path, 0, sizeof path);
	}
}

} // extern "C"
