#pragma once

#if defined(_WIN32)
#if defined(BUILDING_POW_LINKS)
#define POW_LINKS_EXPORT __declspec(dllexport)
#else
#define POW_LINKS_EXPORT __declspec(dllimport)
#endif
#elif defined(__GNUC__) || defined(__clang__)
#define POW_LINKS_EXPORT __attribute__((visibility("default")))
#else
#define POW_LINKS_EXPORT
#endif

#ifdef __cplusplus
extern "C" {
#endif

POW_LINKS_EXPORT char* generatePoW(char* data, char* difficulty);
POW_LINKS_EXPORT char* benchmark(char* difficulty);

#ifdef __cplusplus
}
#endif
