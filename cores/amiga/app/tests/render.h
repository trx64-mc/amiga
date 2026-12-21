// T239 D17: the Amiga 500's cases of the coreapp render bench, moved out of tests/coreapp/render/render.cc (2026-11-27). Its TOML B says
// render = true, so tests/coreapp/render/run.sh builds it as a render build of its own (RENDER_CORE=amiga, step 9 of its lane) and passes this file as RENDER_CORE_FILE;
// render.cc includes it three times: RENDER_PART 1 its headers, 2 the floors of its walks and the rows it adds to the shared walks, 3 its cases and the calls of main().
#if RENDER_PART == 1
#elif RENDER_PART == 2
static const Floors FLOOR = { 18, 414, 0, 648, 81, 1, 12, 38, 21, 27, 135, 3, 21, 21, 2 };   // T273 (2026-11-29): the input rows on their own tab, walk measured again
#define RENDER_RTC_CORE { &amiga_desc, "a500", "amiga" }      // its Settings page with the real-time clock row (rtc_menu, follow_menu)
#elif RENDER_PART == 3
#endif
