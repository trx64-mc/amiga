// SPDX-License-Identifier: GPL-3.0-or-later
// T362: the shared folder's window for FS-UAE (share_window.cc).
#ifndef SHARE_WINDOW_H
#define SHARE_WINDOW_H
bool share_window_on(void);
unsigned share_window_rd(unsigned off, unsigned long long us);
void share_window_wr(unsigned off, unsigned v, unsigned long long us);
void share_window_reset(int hard);
#endif
