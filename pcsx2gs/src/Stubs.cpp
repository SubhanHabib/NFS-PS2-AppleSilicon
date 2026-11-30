// pcsx2gs: link-time stand-ins for the parts of PCSX2 the GS hardware renderer calls
// but this app does not have (UI, settings, dumps, capture, texture replacement, VM).
// Wrapped-memory and alpha min/max are copied from PCSX2 GS/GS.cpp (GPL-3.0+).
// SPDX-License-Identifier: GPL-3.0+
#include "GS/GS.h"
#include "GS/GSCapture.h"
#include "GS/GSDump.h"
#include "GS/GSPng.h"
#include "GS/GSVector.h"
#include "GS/Renderers/HW/GSRendererHW.h"
#include "GS/Renderers/HW/GSTextureReplacements.h"
#include "GSDumpReplayer.h"
#include "Host.h"
#include "ImGui/FullscreenUI.h"
#include "ImGui/ImGuiManager.h"
#include "PerformanceMetrics.h"
#include "VMManager.h"
#include "Config.h"
#include "common/CocoaTools.h"
#include "common/Image.h"
#include "imgui_freetype.h"
#include <mach/mach.h>
#include <cstdio>
#include <cstdlib>

Pcsx2Config::GSOptions GSConfig;
bool FMVstarted = false;
GSRendererType pcsx2gs_current_renderer = GSRendererType::Metal;

GSRendererType GSGetCurrentRenderer() { return pcsx2gs_current_renderer; }
bool GSIsHardwareRenderer() { return pcsx2gs_current_renderer != GSRendererType::SW; }
std::string GetDefaultAdapter() { return "(Default)"; }
u32 GSGetMaxUpscaleMultiplier(u32 max_texture_size) { return std::max(max_texture_size / 1280, 1u); }
bool GSreopen(bool, bool, GSRendererType, std::optional<const Pcsx2Config::GSOptions*>) { return true; }

// The GS local memory is mapped `repeat` times in a row so wrapped reads work.
// Mach VM remap works the same on macOS and iOS (shm_open is not allowed in the iOS sandbox).
void* GSAllocateWrappedMemory(size_t size, size_t repeat)
{
	vm_address_t base = 0;
	if (vm_allocate(mach_task_self(), &base, size * repeat, VM_FLAGS_ANYWHERE) != KERN_SUCCESS)
		return nullptr;
	for (size_t i = 1; i < repeat; i++)
	{
		vm_address_t target = base + size * i;
		vm_prot_t cur, max;
		if (vm_remap(mach_task_self(), &target, size, 0, VM_FLAGS_FIXED | VM_FLAGS_OVERWRITE, mach_task_self(), base,
				false, &cur, &max, VM_INHERIT_SHARE) != KERN_SUCCESS || target != base + size * i)
		{
			fprintf(stderr, "pcsx2gs: wrapped memory remap %zu failed\n", i);
			vm_deallocate(mach_task_self(), base, size * repeat);
			return nullptr;
		}
	}
	return reinterpret_cast<void*>(base);
}

void GSFreeWrappedMemory(void* ptr, size_t size, size_t repeat)
{
	if (ptr)
		vm_deallocate(mach_task_self(), reinterpret_cast<vm_address_t>(ptr), size * repeat);
}

std::pair<u8, u8> GSGetRGBA8AlphaMinMax(const void* data, u32 width, u32 height, u32 stride)
{
	GSVector4i minc = GSVector4i::xffffffff();
	GSVector4i maxc = GSVector4i::zero();

	const u8* ptr = static_cast<const u8*>(data);
	if ((width % 4) == 0)
	{
		for (u32 r = 0; r < height; r++)
		{
			const u8* rptr = ptr;
			for (u32 c = 0; c < width; c += 4)
			{
				const GSVector4i v = GSVector4i::load<false>(rptr);
				rptr += sizeof(GSVector4i);
				minc = minc.min_u32(v);
				maxc = maxc.max_u32(v);
			}

			ptr += stride;
		}
	}
	else
	{
		const u32 aligned_width = Common::AlignDownPow2(width, 4);
		static constexpr const GSVector4i masks[3][2] = {
			{GSVector4i::cxpr(0xFFFFFFFF, 0, 0, 0), GSVector4i::cxpr(0, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF)},
			{GSVector4i::cxpr(0xFFFFFFFF, 0xFFFFFFFF, 0, 0), GSVector4i::cxpr(0, 0, 0xFFFFFFFF, 0xFFFFFFFF)},
			{GSVector4i::cxpr(0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0), GSVector4i::cxpr(0, 0, 0, 0xFFFFFFFF)},
		};
		const u32 unaligned_pixels = width & 3;
		const GSVector4i last_mask_and = masks[unaligned_pixels - 1][0];
		const GSVector4i last_mask_or = masks[unaligned_pixels - 1][1];

		for (u32 r = 0; r < height; r++)
		{
			const u8* rptr = ptr;
			for (u32 c = 0; c < aligned_width; c += 4)
			{
				const GSVector4i v = GSVector4i::load<false>(rptr);
				rptr += sizeof(GSVector4i);
				minc = minc.min_u32(v);
				maxc = maxc.max_u32(v);
			}

			GSVector4i v;
			u32 vu;
			if (unaligned_pixels == 3)
			{
				v = GSVector4i::loadl(rptr);
				std::memcpy(&vu, rptr + sizeof(u32) * 2, sizeof(vu));
				v = v.insert32<2>(vu);
			}
			else if (unaligned_pixels == 2)
			{
				v = GSVector4i::loadl(rptr);
			}
			else
			{
				std::memcpy(&vu, rptr, sizeof(vu));
				v = GSVector4i::load(vu);
			}

			minc = minc.min_u32(v | last_mask_or);
			maxc = maxc.max_u32(v & last_mask_and);

			ptr += stride;
		}
	}

	return std::make_pair<u8, u8>(static_cast<u8>(minc.minv_u32() >> 24),
		static_cast<u8>(maxc.maxv_u32() >> 24));
}

std::optional<float> CocoaTools::GetViewRefreshRate(const WindowInfo&) { return std::nullopt; }

namespace EmuFolders
{
	std::string Resources;
	std::string Snapshots;
	std::string Videos;
}

std::unique_ptr<GSDumpBase> GSDumpBase::CreateUncompressedDump(const std::string&, const std::string&, u32, u32, u32, const u32*, const freezeData&, const GSPrivRegSet*) { return {}; }
std::unique_ptr<GSDumpBase> GSDumpBase::CreateXzDump(const std::string&, const std::string&, u32, u32, u32, const u32*, const freezeData&, const GSPrivRegSet*) { return {}; }
std::unique_ptr<GSDumpBase> GSDumpBase::CreateZstDump(const std::string&, const std::string&, u32, u32, u32, const u32*, const freezeData&, const GSPrivRegSet*) { return {}; }
void GSDumpBase::ReadFIFO(u32) {}
void GSDumpBase::Transfer(int, const u8*, size_t) {}
bool GSDumpBase::VSync(int, bool, const GSPrivRegSet*) { return false; }

bool GSDumpReplayer::IsReplayingDump() { return false; }
bool GSDumpReplayer::IsRunner() { return false; }
void GSDumpReplayer::RenderUI() {}

bool GSCapture::BeginCapture(float, GSVector2i, float, std::string) { return false; }
bool GSCapture::DeliverVideoFrame(GSTexture*) { return false; }
void GSCapture::EndCapture() {}
bool GSCapture::IsCapturingVideo() { return false; }
GSVector2i GSCapture::GetSize() { return GSVector2i(0, 0); }

bool GSPng::Save(GSPng::Format, const std::string&, const u8*, int, int, int, int, bool) { return false; }

RGBA8Image::RGBA8Image() = default;
RGBA8Image::RGBA8Image(RGBA8Image&& move) : Image(std::move(move)) {}
bool RGBA8Image::SaveToFile(const char*, u8) const { return false; }

namespace isa_native
{
	// No software rasterizer (it needs a JIT). Every "draw this on the CPU" request says no,
	// so the hardware path draws it.
	class GSRendererHWFunctions
	{
	public:
		static bool SwPrimRender(GSRendererHW&, bool, bool) { return false; }
		static void Populate(GSRendererHW& renderer) { renderer.SwPrimRender = SwPrimRender; }
	};
	void GSRendererHWPopulateFunctions(GSRendererHW& renderer) { GSRendererHWFunctions::Populate(renderer); }
}

void FullscreenUI::Render() {}
void ImGuiManager::NewFrame() {}
void ImGuiManager::RenderOSD() {}
void ImGuiManager::SkipFrame() {}
const ImFontLoader* ImGuiFreeType::GetFontLoader() { return nullptr; }

void PerformanceMetrics::OnGPUPresent(float, u64, u64) {}
PerformanceMetrics::InternalFPSMethod PerformanceMetrics::GetInternalFPSMethod() { return InternalFPSMethod::None; }
void PerformanceMetrics::Update(bool, bool, bool) {}

void GSTextureReplacements::Initialize() {}
void GSTextureReplacements::Shutdown() {}
bool GSTextureReplacements::HasAnyReplacementTextures() { return false; }
bool GSTextureReplacements::HasReplacementTextureWithOtherPalette(const GSTextureCache::HashCacheKey&) { return false; }
GSTexture* GSTextureReplacements::LookupReplacementTexture(const GSTextureCache::HashCacheKey&, bool, bool* pending, std::pair<u8, u8>*)
{
	if (pending)
		*pending = false;
	return nullptr;
}
void GSTextureReplacements::ProcessAsyncLoadedTextures() {}
void GSTextureReplacements::DumpTexture(const GSTextureCache::HashCacheKey&, const GIFRegTEX0&, const GIFRegTEXA&, GSTextureCache::SourceRegion, GSLocalMemory&, u32) {}

static bool quiet() { static const bool q = getenv("PCSX2GS_QUIET") != nullptr; return q; }
void Host::ReportErrorAsync(const std::string_view title, const std::string_view message)
{
	fprintf(stderr, "pcsx2gs error: %.*s: %.*s\n", int(title.size()), title.data(), int(message.size()), message.data());
}
void Host::AddKeyedOSDMessage(std::string key, std::string message, float)
{
	if (!quiet())
		fprintf(stderr, "pcsx2gs osd %s: %s\n", key.c_str(), message.c_str());
}
void Host::AddIconOSDMessage(std::string key, const char*, const std::string_view message, float)
{
	if (!quiet())
		fprintf(stderr, "pcsx2gs osd %s: %.*s\n", key.c_str(), int(message.size()), message.data());
}
std::string_view Host::TranslateToStringView(const std::string_view, const std::string_view msg) { return msg; }
bool Host::GetBaseBoolSettingValue(const char*, const char*, bool default_value) { return default_value; }
std::string Host::GetStringSettingValue(const char*, const char*, const char* default_value) { return default_value ? default_value : ""; }
std::optional<WindowInfo> Host::AcquireRenderWindow(bool) { return WindowInfo{}; }
void Host::ReleaseRenderWindow() {}
void Host::BeginPresentFrame() {}

std::string VMManager::GetDiscSerial() { return {}; }
std::string VMManager::GetTitle(bool) { return {}; }
u32 VMManager::GetDiscCRC() { return 0; }

// Pcsx2Config pieces EmuConfig needs (from PCSX2 Pcsx2Config.cpp).
TraceLogsEE::TraceLogsEE() { bitset = 0; }
TraceLogsIOP::TraceLogsIOP() { bitset = 0; }
TraceLogsMISC::TraceLogsMISC() { bitset = 0; }
