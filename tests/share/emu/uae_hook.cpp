// SPDX-License-Identifier: GPL-3.0-or-later
// T362: FS-UAE run by a script. The file SHARE_CMD gets a line per command; after each one <SHARE_CMD>.done says how many are done. A command begins when the one before has ended:
//   goto X Y   the pointer to the place IntuitionBase calls X, Y       down | up   the left button      click | dbl   once, twice
//   key N      raw key N pressed and released       keys N M ...       one after the other              hold N | free N
//   df N PATH  a disk into DFN, without PATH out    reset | quit       wait N                           N frames
//   mouse      writes the pointer's place to <SHARE_CMD>.done too
#include "sysconfig.h"
#include "sysdeps.h"
#include "options.h"
#include "uae.h"
#include "memory.h"
#include "custom.h"
#include "newcpu.h"
#include "events.h"
#include "disk.h"
#include "inputdevice.h"
#include "keybuf.h"
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <string>
#include <vector>

extern "C" int amiga_send_input_event(int input_event, int state);

unsigned long long share_hook_us(void)
{
    static unsigned long long total;
    static unsigned long last;
    const unsigned long now = get_cycles();
    total += now - last;
    last = now;
    return total / CYCLE_UNIT * 1000 / 3546;                 // colour clocks of PAL
}

static uae_u32 intuition(void)
{
    uae_u32 exec = get_long(4);
    if (exec < 0x100 || !valid_address(exec, 700)) return 0;
    uae_u32 n = get_long(exec + 378);
    for (int i = 0; i < 100 && valid_address(n, 14) && get_long(n); i++, n = get_long(n)) {
        uae_u32 name = get_long(n + 10);
        if (valid_address(name, 20) && !strcmp((char *)get_real_address(name), "intuition.library")) return n;
    }
    return 0;
}

static std::vector<std::string> todo;                       // steps of one frame each
static int waiting, done;
static bool going;
static int gx, gy, tries;

static void button(int on) { amiga_send_input_event(INPUTEVENT_JOY1_FIRE_BUTTON, on); }
static void key(int code, int up) { record_key((uae_u8)(code << 1 | up)); }

static bool step(const std::string &s)                       // true: the command has ended
{
    char w[20] = "";
    int a = 0, b = 0;
    sscanf(s.c_str(), "%19s %d %d", w, &a, &b);
    if (!strcmp(w, "goto")) {
        uae_u32 ib = intuition();
        if (!ib) return ++tries > 3000;
        const int my = (uae_s16)get_word(ib + 68), mx = (uae_s16)get_word(ib + 70), dx = a - mx, dy = b - my;
        if ((abs(dx) <= 1 && abs(dy) <= 1) || ++tries > 3000) return true;
        if (tries % 3 == 0) {                                // slowly: the preferences may have acceleration on
            auto part = [](int d) { return d == 0 ? 0 : abs(d) <= 3 ? (d > 0 ? 1 : -1) : d > 12 ? 6 : d < -12 ? -6 : d / 2; };
            if (abs(dx) > 1) amiga_send_input_event(INPUTEVENT_MOUSE1_HORIZ, part(dx));
            if (abs(dy) > 1) amiga_send_input_event(INPUTEVENT_MOUSE1_VERT, part(dy));
        }
        return false;
    }
    if (!strcmp(w, "down")) button(1);
    if (!strcmp(w, "up")) button(0);
    if (!strcmp(w, "hold")) key(a, 0);
    if (!strcmp(w, "free")) key(a, 1);
    if (!strcmp(w, "wait")) { if (++tries < a) return false; }
    if (!strcmp(w, "reset")) uae_reset(0, 0);
    if (!strcmp(w, "quit")) uae_quit();
    if (!strcmp(w, "df")) {
        const char *p = strchr(s.c_str() + 3, ' ');
        if (p && p[1]) disk_insert(a, p + 1); else disk_eject(a);
    }
    if (!strcmp(w, "done") || !strcmp(w, "mouse")) {
        if (!strcmp(w, "done")) done++;
        uae_u32 ib = intuition();
        std::string n = std::string(getenv("SHARE_CMD")) + ".done", t = n + "~";
        if (FILE *f = fopen(t.c_str(), "w")) {
            fprintf(f, "%d %d %d\n", done, ib ? (uae_s16)get_word(ib + 70) : -1, ib ? (uae_s16)get_word(ib + 68) : -1);
            fclose(f);
            rename(t.c_str(), n.c_str());
        }
    }
    return true;
}

void share_hook_vsync(void)
{
    static const char *path = getenv("SHARE_CMD");
    static FILE *f;
    share_hook_us();
    if (!path || (!f && !(f = fopen(path, "r")))) return;
    if (todo.empty()) {
        char line[600];
        clearerr(f);
        if (!fgets(line, sizeof(line), f)) return;
        line[strcspn(line, "\n")] = 0;
        std::string s = line;
        auto add = [&](const char *x) { todo.push_back(x); };
        if (s == "click" || s == "dbl") {
            for (int i = 0; i < (s == "dbl" ? 2 : 1); i++) { add("down"); add("wait 4"); add("up"); add("wait 5"); }
        } else if (!s.compare(0, 4, "keys") || !s.compare(0, 4, "key ")) {
            char *p = line + 4;
            for (char *t = strtok(p, " "); t; t = strtok(0, " ")) {
                add((std::string("hold ") + t).c_str()); add("wait 2"); add((std::string("free ") + t).c_str()); add("wait 2");
            }
        } else {
            todo.push_back(s);
        }
        add("done");
        tries = 0;
    }
    if (step(todo.front())) {
        todo.erase(todo.begin());
        tries = 0;
    }
}
