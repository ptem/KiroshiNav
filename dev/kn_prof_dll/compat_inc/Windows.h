#pragma once
#include <windows.h>
#include <intrin.h>
#include <cmath>

#if defined(__MINGW32__) || defined(__GNUC__)
#ifndef InterlockedExchange8
inline char InterlockedExchange8(volatile char* target, char value) noexcept
{
    return __atomic_exchange_n(target, value, __ATOMIC_SEQ_CST);
}
#endif
#ifndef _InterlockedExchangeAdd8
inline char _InterlockedExchangeAdd8(volatile char* target, char value) noexcept
{
    return __atomic_fetch_add(target, value, __ATOMIC_SEQ_CST);
}
#endif
// MinGW GCC ignores MSVC __declspec(align(N)); map it to __attribute__((aligned(N))) so
// RED4ext.SDK struct alignments and RED4EXT_ASSERT_SIZE/OFFSET checks match MSVC exactly.
#define KN_MAP_ALIGN_IMPL_align(n) aligned(n)
#endif
