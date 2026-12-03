#!/usr/bin/env python3
"""Write one function of a GL gl-repeater module as a standalone stock Lua 5.4
chunk, so the tests can call it with mocked upvalues.

Usage: extract_proto.py MODULE FIRST_LINE LAST_LINE OUT
"""

import importlib.util
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("patch_glrepeater", HERE.parent / "patch_glrepeater.py")
pg = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pg)


def main(argv):
    if len(argv) != 5:
        sys.stderr.write(__doc__)
        return 2
    module, first, last, out = Path(argv[1]), int(argv[2]), int(argv[3]), Path(argv[4])
    _, _, top = pg.read_chunk(module.read_bytes())
    p = pg.find_proto(top, first, last)
    p.source = top.source
    out.write_bytes(pg.write_chunk("stock", len(p.upvalues), p))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except pg.PatchError as e:
        sys.stderr.write("extract_proto: %s\n" % e)
        sys.exit(1)
