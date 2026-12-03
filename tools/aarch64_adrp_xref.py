# usage: python3 -I aarch64_adrp_xref.py OBJDUMP_OUTPUT HEXADDR... (finds adrp+add pairs that build those addresses)
# find adrp+add (or adrp+ldr-free) references to given absolute addresses in objdump output
import re, sys
dis, targets = sys.argv[1], [int(t, 16) for t in sys.argv[2:]]
line_re = re.compile(r'^\s*([0-9a-f]+):\s+[0-9a-f]{8}\s+(\S+)\s*(.*)$')
pages = {}
hits = []
with open(dis) as f:
    for ln in f:
        m = line_re.match(ln)
        if not m:
            continue
        addr, mn, ops = int(m.group(1), 16), m.group(2), m.group(3)
        if mn == 'adrp':
            r, page = [x.strip() for x in ops.split(',')[:2]]
            pages[r] = int(page.split()[0], 16)
        elif mn == 'add':
            p = [x.strip() for x in ops.split(',')]
            if len(p) >= 3 and p[1] in pages and p[2].startswith('#'):
                v = pages[p[1]] + int(p[2][1:].split()[0], 0)
                if v in targets:
                    hits.append((addr, p[0], v))
for a, r, v in hits:
    print(hex(a), r, hex(v))
