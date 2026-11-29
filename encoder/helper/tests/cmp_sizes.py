#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""cmp_sizes.py A.csv B.csv: compares per-picture byte counts (helper_test.py csv: index,view,bytes,...;
vaenc-seq csv: pic,...,bytes,...) and reports the pictures that differ by more than 2 bytes."""
import csv, sys
def load(p):
    with open(p) as f:
        r = csv.DictReader(f)
        return {int(row.get('index', row.get('pic'))): int(row['bytes']) for row in r}
a, b = load(sys.argv[1]), load(sys.argv[2])
common = sorted(set(a) & set(b))
diff = [i for i in common if abs(a[i] - b[i]) > 2]
print(f'compared={len(common)} only_in_first={len(set(a)-set(b))} only_in_second={len(set(b)-set(a))} '
      f'size_mismatch={len(diff)} first={diff[:5]}')
