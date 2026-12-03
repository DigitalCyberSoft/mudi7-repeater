"""Find uci method calls with constant arguments in Lua 5.1 bytecode.

usage: lua51_calls.py FILE [METHOD ...]
Prints each SELF <obj>:<method>(...) whose following LOADKs/MOVEs build the
argument registers, with string constants resolved and the source line.
"""
import struct
import sys

OPS = ("MOVE LOADK LOADBOOL LOADNIL GETUPVAL GETGLOBAL GETTABLE SETGLOBAL SETUPVAL "
       "SETTABLE NEWTABLE SELF ADD SUB MUL DIV MOD POW UNM NOT LEN CONCAT JMP EQ LT LE "
       "TEST TESTSET CALL TAILCALL RETURN FORLOOP FORPREP TFORLOOP SETLIST CLOSE CLOSURE "
       "VARARG").split()


class Reader:
    def __init__(self, b):
        self.b, self.p = b, 0
        h = b[:12]
        if h[:5] != b"\x1bLuaQ":
            raise RuntimeError("not Lua 5.1 bytecode")
        self.e = "<" if h[6] == 1 else ">"
        self.si, self.ss, self.sn, self.sint = h[7], h[8], h[10], h[11]
        self.p = 12

    def byte(self):
        v = self.b[self.p]
        self.p += 1
        return v

    def int(self):
        v = int.from_bytes(self.b[self.p:self.p + self.si], "little" if self.e == "<" else "big", signed=True)
        self.p += self.si
        return v

    def size(self):
        v = int.from_bytes(self.b[self.p:self.p + self.ss], "little" if self.e == "<" else "big")
        self.p += self.ss
        return v

    def string(self):
        n = self.size()
        s = self.b[self.p:self.p + n]
        self.p += n
        return s[:-1].decode(errors="replace") if n else None

    def function(self, parent_src=None):
        f = {}
        f["source"] = self.string() or parent_src
        f["line"] = self.int()
        self.int()
        self.p += 4
        n = self.int()
        f["code"] = struct.unpack(self.e + "%dI" % n, self.b[self.p:self.p + 4 * n])
        self.p += 4 * n
        n = self.int()
        ks = []
        for _ in range(n):
            t = self.byte()
            if t == 0:
                ks.append(None)
            elif t == 1:
                ks.append(bool(self.byte()))
            elif t == 3:
                ks.append(struct.unpack(self.e + "d", self.b[self.p:self.p + 8])[0])
                self.p += 8
            elif t == 4:
                ks.append(self.string())
            else:  # OpenWrt LNUM integer constant
                ks.append(int.from_bytes(self.b[self.p:self.p + self.sint], "little", signed=True))
                self.p += self.sint
        f["k"] = ks
        n = self.int()
        f["protos"] = [self.function(f["source"]) for _ in range(n)]
        n = self.int()
        f["lines"] = struct.unpack(self.e + "%di" % n, self.b[self.p:self.p + 4 * n])
        self.p += 4 * n
        for _ in range(self.int()):
            self.string()
            self.int()
            self.int()
        f["upnames"] = [self.string() for _ in range(self.int())]
        return f


def rk(f, x):
    return repr(f["k"][x & 0xFF]) if x & 0x100 else "r%d" % x


def scan(f, methods, path):
    code, ks = f["code"], f["k"]
    for pc, ins in enumerate(code):
        op = ins & 0x3F
        if OPS[op] != "SELF":
            continue
        a, c = (ins >> 6) & 0xFF, (ins >> 14) & 0x1FF
        if not c & 0x100 or ks[c & 0xFF] not in methods:
            continue
        args = {}
        for ins2 in code[pc + 1:pc + 12]:
            op2, a2 = ins2 & 0x3F, (ins2 >> 6) & 0xFF
            name = OPS[op2]
            if name == "LOADK":
                args[a2] = repr(ks[(ins2 >> 14) & 0x3FFFF])
            elif name in ("MOVE", "GETUPVAL", "GETTABLE", "GETGLOBAL"):
                b2, c2 = (ins2 >> 23) & 0x1FF, (ins2 >> 14) & 0x1FF
                if name == "MOVE":
                    args[a2] = "r%d" % b2
                elif name == "GETUPVAL":
                    up = f["upnames"][b2] if b2 < len(f["upnames"]) else b2
                    args[a2] = "upval:%s" % up
                elif name == "GETGLOBAL":
                    args[a2] = "global:%s" % ks[(ins2 >> 14) & 0x3FFFF]
                else:
                    args[a2] = "r%d[%s]" % (b2, rk(f, c2))
            elif name == "CALL":
                if a2 == a:
                    nargs = ((ins2 >> 23) & 0x1FF) - 1
                    shown = [args.get(a + 2 + i, "?") for i in range(max(nargs - 1, 0))]
                    line = f["lines"][pc] if pc < len(f["lines"]) else "?"
                    print("%s line %s pc %d: :%s(%s)" % (path, line, pc, ks[c & 0xFF], ", ".join(shown)))
                    break
            elif name in ("SELF",):
                break
    for i, p in enumerate(f["protos"]):
        scan(p, methods, "%s/%d" % (path, i))


def main():
    data = open(sys.argv[1], "rb").read()
    r = Reader(data)
    top = r.function()
    if r.p != len(data):
        raise RuntimeError("parse ended at %d of %d bytes: format mismatch" % (r.p, len(data)))
    scan(top, set(sys.argv[2:]) or {"set", "delete"}, "main")


if __name__ == "__main__":
    main()
