/* SPDX-License-Identifier: GPL-2.0-or-later */

#include <stddef.h>
#include <stdint.h>

#include "grd-clipboard-dib.h"

int
LLVMFuzzerTestOneInput (const uint8_t *data,
                        size_t         size)
{
  uint32_t output_size;

  if (size <= UINT32_MAX)
    {
      g_free (grd_clipboard_dib_to_png (data, size, &output_size));
      g_free (grd_clipboard_dib_to_bmp (data, size, &output_size));
    }
  return 0;
}
