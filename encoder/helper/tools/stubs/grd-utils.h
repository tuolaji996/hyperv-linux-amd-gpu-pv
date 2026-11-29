/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Minimal stub of gnome-remote-desktop's grd-utils.h: only what grd-avc-sw-utils.c uses. */
#pragma once
#include <glib.h>
#include <stdint.h>
static inline uint32_t grd_get_aligned_size (uint32_t size, uint32_t alignment)
{
  return size + (size % alignment ? alignment - size % alignment : 0);
}
