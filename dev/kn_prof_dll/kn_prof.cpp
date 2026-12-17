// Local-only high-resolution RED4ext profiler timer plugin for KiroshiNav.
// Exposes QueryPerformanceCounter (microseconds), QueryThreadCycleTime (CPU cycles),
// Win32 thread IDs, update/draw handoff tracking, and 64 native phase accumulators
// directly to CET Lua via Game.KNProf_*().
//
// Strictly for local performance investigation; never bundled in release archives.

#define WIN32_LEAN_AND_MEAN
#include <Windows.h>

#include <atomic>
#include <cmath>
#include <cstdint>
#include <memory>
#include <shared_mutex>
#include <string>
#include <vector>

#if defined(__MINGW32__) || defined(__GNUC__)
#define align(n) aligned(n)
#endif
#include <RED4ext/RED4ext.hpp>
#if defined(__MINGW32__) || defined(__GNUC__)
#undef align
#endif

namespace
{
constexpr int32_t MAX_SLOTS = 64;

struct ScopeSlot
{
    int64_t startQpc = 0;
    uint64_t startCycles = 0;
    double wallUs = 0.0;
    double cycles = 0.0;
    double maxUs = 0.0;
    int32_t calls = 0;
};

int64_t g_qpcFreq = 1;
int64_t g_qpcOrigin = 0;
double g_ticksToUs = 0.0;

ScopeSlot g_slots[MAX_SLOTS];

// Update / Draw cross-thread cadence & lock-handoff state.
std::atomic<int64_t> g_lastUpdStartQpc{0};
std::atomic<int64_t> g_lastUpdEndQpc{0};
std::atomic<int64_t> g_lastDrawStartQpc{0};
std::atomic<int64_t> g_lastDrawEndQpc{0};

uint64_t g_updStartCycles = 0;
uint64_t g_drawStartCycles = 0;

std::atomic<double> g_updWallUs{0.0};
std::atomic<double> g_updCycles{0.0};
std::atomic<double> g_updPeriodUs{0.0};
std::atomic<uint32_t> g_updTid{0};

std::atomic<double> g_drawWallUs{0.0};
std::atomic<double> g_drawCycles{0.0};
std::atomic<double> g_drawPeriodUs{0.0};
std::atomic<uint32_t> g_drawTid{0};

std::atomic<double> g_handoffUpdToDrawUs{-1.0};
std::atomic<double> g_handoffDrawToUpdUs{-1.0};

inline int64_t readQpc() noexcept
{
    LARGE_INTEGER li;
    QueryPerformanceCounter(&li);
    return li.QuadPart;
}

inline uint64_t readThreadCycles() noexcept
{
    ULONG64 cycles = 0;
    QueryThreadCycleTime(GetCurrentThread(), &cycles);
    return static_cast<uint64_t>(cycles);
}

inline double qpcToUs(int64_t deltaTicks) noexcept
{
    return static_cast<double>(deltaTicks) * g_ticksToUs;
}

inline void skipParamEnd(RED4ext::CStackFrame* aFrame) noexcept
{
    if (aFrame && aFrame->code)
    {
        aFrame->code++;
    }
}

void initClock() noexcept
{
    LARGE_INTEGER freq;
    LARGE_INTEGER now;
    if (QueryPerformanceFrequency(&freq) && freq.QuadPart > 0)
    {
        g_qpcFreq = freq.QuadPart;
        g_ticksToUs = 1000000.0 / static_cast<double>(freq.QuadPart);
    }
    else
    {
        g_qpcFreq = 1000000;
        g_ticksToUs = 1.0;
    }
    QueryPerformanceCounter(&now);
    g_qpcOrigin = now.QuadPart;
}

void KNProf_Ping(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, int32_t* aOut, int64_t)
{
    skipParamEnd(aFrame);
    if (aOut)
    {
        *aOut = 1;
    }
}

void KNProf_Noop(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, void*, int64_t)
{
    skipParamEnd(aFrame);
}

void KNProf_NowUs(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, double* aOut, int64_t)
{
    skipParamEnd(aFrame);
    if (aOut)
    {
        *aOut = qpcToUs(readQpc() - g_qpcOrigin);
    }
}

void KNProf_Cycles(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, double* aOut, int64_t)
{
    skipParamEnd(aFrame);
    if (aOut)
    {
        *aOut = static_cast<double>(readThreadCycles());
    }
}

void KNProf_Tid(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, uint32_t* aOut, int64_t)
{
    skipParamEnd(aFrame);
    if (aOut)
    {
        *aOut = static_cast<uint32_t>(GetCurrentThreadId());
    }
}

void KNProf_QpcFreq(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, double* aOut, int64_t)
{
    skipParamEnd(aFrame);
    if (aOut)
    {
        *aOut = static_cast<double>(g_qpcFreq);
    }
}

void KNProf_BeginUpdate(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, void*, int64_t)
{
    skipParamEnd(aFrame);
    const int64_t now = readQpc();
    const uint64_t cyc = readThreadCycles();
    const int64_t prevStart = g_lastUpdStartQpc.exchange(now, std::memory_order_relaxed);
    if (prevStart > 0)
    {
        g_updPeriodUs.store(qpcToUs(now - prevStart), std::memory_order_relaxed);
    }
    const int64_t lastDrawEnd = g_lastDrawEndQpc.load(std::memory_order_relaxed);
    if (lastDrawEnd > 0 && now >= lastDrawEnd)
    {
        g_handoffDrawToUpdUs.store(qpcToUs(now - lastDrawEnd), std::memory_order_relaxed);
    }
    g_updTid.store(static_cast<uint32_t>(GetCurrentThreadId()), std::memory_order_relaxed);
    g_updStartCycles = cyc;
}

void KNProf_EndUpdate(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, double* aOut, int64_t)
{
    skipParamEnd(aFrame);
    const int64_t now = readQpc();
    const uint64_t cyc = readThreadCycles();
    const int64_t start = g_lastUpdStartQpc.load(std::memory_order_relaxed);
    const double wallUs = (start > 0 && now >= start) ? qpcToUs(now - start) : 0.0;
    const double dCyc = (cyc >= g_updStartCycles) ? static_cast<double>(cyc - g_updStartCycles) : 0.0;
    g_updWallUs.store(wallUs, std::memory_order_relaxed);
    g_updCycles.store(dCyc, std::memory_order_relaxed);
    g_lastUpdEndQpc.store(now, std::memory_order_relaxed);
    if (aOut)
    {
        *aOut = wallUs;
    }
}

void KNProf_BeginDraw(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, void*, int64_t)
{
    skipParamEnd(aFrame);
    const int64_t now = readQpc();
    const uint64_t cyc = readThreadCycles();
    const int64_t prevStart = g_lastDrawStartQpc.exchange(now, std::memory_order_relaxed);
    if (prevStart > 0)
    {
        g_drawPeriodUs.store(qpcToUs(now - prevStart), std::memory_order_relaxed);
    }
    const int64_t lastUpdEnd = g_lastUpdEndQpc.load(std::memory_order_relaxed);
    if (lastUpdEnd > 0 && now >= lastUpdEnd)
    {
        g_handoffUpdToDrawUs.store(qpcToUs(now - lastUpdEnd), std::memory_order_relaxed);
    }
    g_drawTid.store(static_cast<uint32_t>(GetCurrentThreadId()), std::memory_order_relaxed);
    g_drawStartCycles = cyc;
}

void KNProf_EndDraw(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, double* aOut, int64_t)
{
    skipParamEnd(aFrame);
    const int64_t now = readQpc();
    const uint64_t cyc = readThreadCycles();
    const int64_t start = g_lastDrawStartQpc.load(std::memory_order_relaxed);
    const double wallUs = (start > 0 && now >= start) ? qpcToUs(now - start) : 0.0;
    const double dCyc = (cyc >= g_drawStartCycles) ? static_cast<double>(cyc - g_drawStartCycles) : 0.0;
    g_drawWallUs.store(wallUs, std::memory_order_relaxed);
    g_drawCycles.store(dCyc, std::memory_order_relaxed);
    g_lastDrawEndQpc.store(now, std::memory_order_relaxed);
    if (aOut)
    {
        *aOut = wallUs;
    }
}

void KNProf_UpdWallUs(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, double* aOut, int64_t)
{
    skipParamEnd(aFrame);
    if (aOut) *aOut = g_updWallUs.load(std::memory_order_relaxed);
}

void KNProf_UpdCycles(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, double* aOut, int64_t)
{
    skipParamEnd(aFrame);
    if (aOut) *aOut = g_updCycles.load(std::memory_order_relaxed);
}

void KNProf_UpdPeriodUs(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, double* aOut, int64_t)
{
    skipParamEnd(aFrame);
    if (aOut) *aOut = g_updPeriodUs.load(std::memory_order_relaxed);
}

void KNProf_UpdTid(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, uint32_t* aOut, int64_t)
{
    skipParamEnd(aFrame);
    if (aOut) *aOut = g_updTid.load(std::memory_order_relaxed);
}

void KNProf_DrawWallUs(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, double* aOut, int64_t)
{
    skipParamEnd(aFrame);
    if (aOut) *aOut = g_drawWallUs.load(std::memory_order_relaxed);
}

void KNProf_DrawCycles(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, double* aOut, int64_t)
{
    skipParamEnd(aFrame);
    if (aOut) *aOut = g_drawCycles.load(std::memory_order_relaxed);
}

void KNProf_DrawPeriodUs(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, double* aOut, int64_t)
{
    skipParamEnd(aFrame);
    if (aOut) *aOut = g_drawPeriodUs.load(std::memory_order_relaxed);
}

void KNProf_DrawTid(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, uint32_t* aOut, int64_t)
{
    skipParamEnd(aFrame);
    if (aOut) *aOut = g_drawTid.load(std::memory_order_relaxed);
}

void KNProf_HandoffUpdToDrawUs(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, double* aOut, int64_t)
{
    skipParamEnd(aFrame);
    if (aOut) *aOut = g_handoffUpdToDrawUs.load(std::memory_order_relaxed);
}

void KNProf_HandoffDrawToUpdUs(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, double* aOut, int64_t)
{
    skipParamEnd(aFrame);
    if (aOut) *aOut = g_handoffDrawToUpdUs.load(std::memory_order_relaxed);
}

void KNProf_ScopeBegin(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, void*, int64_t)
{
    int32_t slot = -1;
    RED4ext::GetParameter(aFrame, &slot);
    skipParamEnd(aFrame);
    if (slot >= 0 && slot < MAX_SLOTS)
    {
        g_slots[slot].startQpc = readQpc();
        g_slots[slot].startCycles = readThreadCycles();
    }
}

void KNProf_ScopeEnd(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, double* aOut, int64_t)
{
    int32_t slot = -1;
    RED4ext::GetParameter(aFrame, &slot);
    skipParamEnd(aFrame);
    double dtUs = 0.0;
    if (slot >= 0 && slot < MAX_SLOTS)
    {
        const int64_t now = readQpc();
        const uint64_t cyc = readThreadCycles();
        ScopeSlot& s = g_slots[slot];
        if (s.startQpc > 0 && now >= s.startQpc)
        {
            dtUs = qpcToUs(now - s.startQpc);
            s.wallUs += dtUs;
            if (dtUs > s.maxUs)
            {
                s.maxUs = dtUs;
            }
        }
        if (cyc >= s.startCycles)
        {
            s.cycles += static_cast<double>(cyc - s.startCycles);
        }
        s.calls += 1;
        s.startQpc = 0;
    }
    if (aOut)
    {
        *aOut = dtUs;
    }
}

void KNProf_SlotWallUs(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, double* aOut, int64_t)
{
    int32_t slot = -1;
    RED4ext::GetParameter(aFrame, &slot);
    skipParamEnd(aFrame);
    if (aOut)
    {
        *aOut = (slot >= 0 && slot < MAX_SLOTS) ? g_slots[slot].wallUs : 0.0;
    }
}

void KNProf_SlotCycles(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, double* aOut, int64_t)
{
    int32_t slot = -1;
    RED4ext::GetParameter(aFrame, &slot);
    skipParamEnd(aFrame);
    if (aOut)
    {
        *aOut = (slot >= 0 && slot < MAX_SLOTS) ? g_slots[slot].cycles : 0.0;
    }
}

void KNProf_SlotCalls(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, int32_t* aOut, int64_t)
{
    int32_t slot = -1;
    RED4ext::GetParameter(aFrame, &slot);
    skipParamEnd(aFrame);
    if (aOut)
    {
        *aOut = (slot >= 0 && slot < MAX_SLOTS) ? g_slots[slot].calls : 0;
    }
}

void KNProf_SlotMaxUs(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, double* aOut, int64_t)
{
    int32_t slot = -1;
    RED4ext::GetParameter(aFrame, &slot);
    skipParamEnd(aFrame);
    if (aOut)
    {
        *aOut = (slot >= 0 && slot < MAX_SLOTS) ? g_slots[slot].maxUs : 0.0;
    }
}

void KNProf_SlotResetAll(RED4ext::IScriptable*, RED4ext::CStackFrame* aFrame, void*, int64_t)
{
    skipParamEnd(aFrame);
    for (int32_t i = 0; i < MAX_SLOTS; ++i)
    {
        g_slots[i].startQpc = 0;
        g_slots[i].startCycles = 0;
        g_slots[i].wallUs = 0.0;
        g_slots[i].cycles = 0.0;
        g_slots[i].maxUs = 0.0;
        g_slots[i].calls = 0;
    }
}

RED4ext::CGlobalFunction* createGlobalFunction(const char* name, void* fn)
{
    RED4ext::Memory::RTTIFunctionAllocator allocator;
    auto* memory = allocator.Alloc<RED4ext::CGlobalFunction>();
    if (!memory)
    {
        return nullptr;
    }

    auto fullName = RED4ext::CNamePool::Add(name);
    auto shortName = fullName;

    // CP2077 2.51 dropped CGlobalFunction_ctor (0xFA6B24D0) from the address map.
    // Construct via CBaseFunction_ctor (0xD6550B7D), CGlobalFunction vftable (0xD8D00C4E),
    // and the global native handler table (count 0xF4D5130C, table 0x39532858).
    using BaseCtor_t = RED4ext::CBaseFunction* (*)(RED4ext::CBaseFunction*, RED4ext::CName, RED4ext::CName, uint32_t);
    static RED4ext::UniversalRelocFunc<BaseCtor_t> baseCtor(0xD6550B7Du);
    static const uintptr_t vftable = RED4ext::UniversalRelocBase::Resolve(0xD8D00C4Eu);
    static auto* handlerCount = reinterpret_cast<uint32_t*>(RED4ext::UniversalRelocBase::Resolve(0xF4D5130Cu));
    static auto* handlerTable = reinterpret_cast<void**>(RED4ext::UniversalRelocBase::Resolve(0x39532858u));

    baseCtor(memory, fullName, shortName, 0x3u);
    *reinterpret_cast<uintptr_t*>(memory) = vftable;

    const uint32_t idx = (*handlerCount) + 0xFFu;
    (*handlerCount)++;
    handlerTable[idx] = fn;
    memory->regIndex = idx;

    return memory;
}

template<typename RetPtr>
void regZeroArg(RED4ext::CRTTISystem* rtti, const char* name, RED4ext::ScriptingFunction_t<RetPtr> fn,
                const char* retType)
{
    auto* f = createGlobalFunction(name, reinterpret_cast<void*>(fn));
    if (!f)
    {
        return;
    }
    RED4ext::CBaseFunction::Flags flags{};
    flags.isNative = true;
    flags.isStatic = true;
    f->flags = flags;
    if (retType)
    {
        f->SetReturnType(retType);
    }
    rtti->RegisterFunction(f);
}

template<typename RetPtr>
void regSlotArg(RED4ext::CRTTISystem* rtti, const char* name, RED4ext::ScriptingFunction_t<RetPtr> fn,
                const char* retType)
{
    auto* f = createGlobalFunction(name, reinterpret_cast<void*>(fn));
    if (!f)
    {
        return;
    }
    RED4ext::CBaseFunction::Flags flags{};
    flags.isNative = true;
    flags.isStatic = true;
    f->flags = flags;
    f->AddParam("Int32", "slot");
    if (retType)
    {
        f->SetReturnType(retType);
    }
    rtti->RegisterFunction(f);
}

void RegisterTypes()
{
}

void PostRegisterTypes()
{
    auto* rtti = RED4ext::CRTTISystem::Get();
    if (!rtti)
    {
        return;
    }

    regZeroArg(rtti, "KNProf_Ping", &KNProf_Ping, "Int32");
    regZeroArg(rtti, "KNProf_Noop", &KNProf_Noop, nullptr);
    regZeroArg(rtti, "KNProf_NowUs", &KNProf_NowUs, "Double");
    regZeroArg(rtti, "KNProf_Cycles", &KNProf_Cycles, "Double");
    regZeroArg(rtti, "KNProf_Tid", &KNProf_Tid, "Uint32");
    regZeroArg(rtti, "KNProf_QpcFreq", &KNProf_QpcFreq, "Double");

    regZeroArg(rtti, "KNProf_BeginUpdate", &KNProf_BeginUpdate, nullptr);
    regZeroArg(rtti, "KNProf_EndUpdate", &KNProf_EndUpdate, "Double");
    regZeroArg(rtti, "KNProf_BeginDraw", &KNProf_BeginDraw, nullptr);
    regZeroArg(rtti, "KNProf_EndDraw", &KNProf_EndDraw, "Double");

    regZeroArg(rtti, "KNProf_UpdWallUs", &KNProf_UpdWallUs, "Double");
    regZeroArg(rtti, "KNProf_UpdCycles", &KNProf_UpdCycles, "Double");
    regZeroArg(rtti, "KNProf_UpdPeriodUs", &KNProf_UpdPeriodUs, "Double");
    regZeroArg(rtti, "KNProf_UpdTid", &KNProf_UpdTid, "Uint32");

    regZeroArg(rtti, "KNProf_DrawWallUs", &KNProf_DrawWallUs, "Double");
    regZeroArg(rtti, "KNProf_DrawCycles", &KNProf_DrawCycles, "Double");
    regZeroArg(rtti, "KNProf_DrawPeriodUs", &KNProf_DrawPeriodUs, "Double");
    regZeroArg(rtti, "KNProf_DrawTid", &KNProf_DrawTid, "Uint32");

    regZeroArg(rtti, "KNProf_HandoffUpdToDrawUs", &KNProf_HandoffUpdToDrawUs, "Double");
    regZeroArg(rtti, "KNProf_HandoffDrawToUpdUs", &KNProf_HandoffDrawToUpdUs, "Double");

    regSlotArg(rtti, "KNProf_ScopeBegin", &KNProf_ScopeBegin, nullptr);
    regSlotArg(rtti, "KNProf_ScopeEnd", &KNProf_ScopeEnd, "Double");
    regSlotArg(rtti, "KNProf_SlotWallUs", &KNProf_SlotWallUs, "Double");
    regSlotArg(rtti, "KNProf_SlotCycles", &KNProf_SlotCycles, "Double");
    regSlotArg(rtti, "KNProf_SlotCalls", &KNProf_SlotCalls, "Int32");
    regSlotArg(rtti, "KNProf_SlotMaxUs", &KNProf_SlotMaxUs, "Double");
    regZeroArg(rtti, "KNProf_SlotResetAll", &KNProf_SlotResetAll, nullptr);
}
} // namespace

RED4EXT_C_EXPORT bool RED4EXT_CALL Main(RED4ext::v1::PluginHandle aHandle, RED4ext::v1::EMainReason aReason,
                                        const RED4ext::v1::Sdk* aSdk)
{
    RED4EXT_UNUSED_PARAMETER(aHandle);
    RED4EXT_UNUSED_PARAMETER(aSdk);

    if (aReason == RED4ext::v1::EMainReason::Load)
    {
        initClock();
        auto* rtti = RED4ext::CRTTISystem::Get();
        if (rtti)
        {
            rtti->AddRegisterCallback(RegisterTypes);
            rtti->AddPostRegisterCallback(PostRegisterTypes);
        }
    }
    return true;
}

RED4EXT_C_EXPORT void RED4EXT_CALL Query(RED4ext::v1::PluginInfo* aInfo)
{
    aInfo->name = L"KiroshiNavProf";
    aInfo->author = L"KiroshiNav Local Dev";
    aInfo->version = RED4EXT_V1_SEMVER(0, 1, 2);
    aInfo->runtime = RED4EXT_V1_FILEVER(3, 0, 88, 65183); // CP2077 2.51
    aInfo->sdk = RED4EXT_V1_SDK_VERSION_CURRENT;
}

RED4EXT_C_EXPORT uint32_t RED4EXT_CALL Supports()
{
    return RED4EXT_API_VERSION_1;
}
