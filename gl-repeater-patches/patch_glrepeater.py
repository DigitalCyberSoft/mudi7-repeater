#!/usr/bin/env python3
"""Apply the Mudi 7 gl-repeater fixes to GL.iNet's compiled Lua 5.4 modules.

Input:  repeater.lua and repeater-vendor.lua exactly as shipped in
        gl-sdk4-repeater-v2 git-2026.218.35957-775d1bf-1 (GL bytecode).
Output: patched copies in GL's header format (for the router) and in stock
        Lua 5.4 header format (*.stock.luac, for `luac -l -l` review).

The script refuses to run on any other input (SHA-256 pinned) and checks
every instruction it touches against the expected disassembly before
changing it. New code is appended after each function's last instruction
and entered through a JMP that replaces one instruction (trampoline), so
no existing jump offset changes.

Usage: patch_glrepeater.py [--keep-ap [--gw-count]] ORIG_DIR OUT_DIR

Without options the output is fixes 2 to 4 (installed 2026-12-01; hashes in
router/patched.sha256). --keep-ap adds fix 5 (2026-12-03): the gateway-check
reconnect no longer restarts the Mudi's own AP. --gw-count (with --keep-ap)
adds fix 6: the gateway check also counts the checks that find no wwan
gateway, so a dead uplink with wwan down is reconnected too.
"""

import hashlib
import struct
import sys
from dataclasses import dataclass, field
from pathlib import Path

INPUT_SHA256 = {
    "repeater.lua": "dec8c469c32a779e1300e62b9119b0fb4235fe18614fce0889df4c279576c991",
    "repeater-vendor.lua": "8612a60520b90d3ef88e3f3d9c7ce00d3e4ed0d749247051a255ab3dba6ca5c5",
}

# Lua 5.4 lopcodes.h numbering (only the opcodes this script reads or writes).
OP = {"MOVE": 0, "LOADK": 3, "GETUPVAL": 9, "GETTABUP": 11, "GETFIELD": 14,
      "SETFIELD": 18, "SELF": 20, "ADDI": 21, "MMBINI": 47, "CLOSE": 54,
      "JMP": 56, "EQ": 57, "EQK": 60, "TEST": 66, "CALL": 68, "RETURN0": 71,
      "FORLOOP": 73, "FORPREP": 74, "TFORPREP": 75, "TFORLOOP": 77}

SIGNATURE_PREFIX = b"\x1bLua\x54\x00\x19\x93\r\n\x1a\n\x04\x08\x08"
STOCK_INT_NUM = struct.pack("<q", 0x5678) + struct.pack("<d", 370.5)
GL_INT_NUM = b"\x00"   # GL writes one zero byte where stock writes LUAC_INT, LUAC_NUM

ABSLINEINFO = -0x80
LIMLINEDIFF = 0x80
MAXIWTHABS = 128

STR_SHORT, STR_LONG = 4, 20
LUAI_MAXSHORTLEN = 40


class PatchError(Exception):
    pass


# ---------------------------------------------------------------- chunk I/O

class Reader:
    def __init__(self, data, pos=0):
        self.data, self.pos = data, pos

    def take(self, n):
        if self.pos + n > len(self.data):
            raise PatchError("truncated chunk")
        b = self.data[self.pos:self.pos + n]
        self.pos += n
        return b

    def byte(self):
        return self.take(1)[0]

    def size(self):                     # lundump.c loadUnsigned
        x = 0
        while True:
            b = self.byte()
            x = (x << 7) | (b & 0x7F)
            if b & 0x80:
                return x

    def string(self):                   # None for a NULL string
        n = self.size()
        return None if n == 0 else self.take(n - 1)


def w_size(x):                          # ldump.c dumpSize
    out = [x & 0x7F]
    x >>= 7
    while x:
        out.append(x & 0x7F)
        x >>= 7
    out.reverse()
    out[-1] |= 0x80
    return bytes(out)


def w_string(s):
    return w_size(0) if s is None else w_size(len(s) + 1) + s


@dataclass
class Proto:
    source: object
    linedefined: int
    lastlinedefined: int
    numparams: int
    is_vararg: int
    maxstacksize: int
    code: list
    constants: list                     # (tag, value) pairs
    upvalues: list                      # (instack, idx, kind)
    protos: list
    lineinfo: list                      # signed bytes
    abslineinfo: list                   # (pc, line)
    locvars: list                       # (name, startpc, endpc)
    upvalue_names: list
    lines: list = field(default_factory=list)   # absolute line per pc (derived)


def read_proto(r):
    p = Proto(source=r.string(), linedefined=r.size(), lastlinedefined=r.size(),
              numparams=r.byte(), is_vararg=r.byte(), maxstacksize=r.byte(),
              code=[], constants=[], upvalues=[], protos=[], lineinfo=[],
              abslineinfo=[], locvars=[], upvalue_names=[])
    n = r.size()
    p.code = list(struct.unpack("<%dI" % n, r.take(4 * n)))
    for _ in range(r.size()):
        tag = r.byte()
        if tag in (0, 1, 17):
            p.constants.append((tag, None))
        elif tag == 19:
            p.constants.append((tag, r.take(8)))
        elif tag == 3:
            p.constants.append((tag, r.take(8)))
        elif tag in (STR_SHORT, STR_LONG):
            p.constants.append((tag, r.string()))
        else:
            raise PatchError("unknown constant tag %d" % tag)
    p.upvalues = [(r.byte(), r.byte(), r.byte()) for _ in range(r.size())]
    p.protos = [read_proto(r) for _ in range(r.size())]
    n = r.size()
    p.lineinfo = [b - 256 if b > 127 else b for b in r.take(n)]
    p.abslineinfo = [(r.size(), r.size()) for _ in range(r.size())]
    p.locvars = [(r.string(), r.size(), r.size()) for _ in range(r.size())]
    p.upvalue_names = [r.string() for _ in range(r.size())]
    p.lines = decode_lines(p)
    return p


def write_proto(p):
    out = [w_string(p.source), w_size(p.linedefined), w_size(p.lastlinedefined),
           bytes([p.numparams, p.is_vararg, p.maxstacksize]),
           w_size(len(p.code)), struct.pack("<%dI" % len(p.code), *p.code),
           w_size(len(p.constants))]
    for tag, val in p.constants:
        out.append(bytes([tag]))
        if tag in (3, 19):
            out.append(val)
        elif tag in (STR_SHORT, STR_LONG):
            out.append(w_string(val))
    out.append(w_size(len(p.upvalues)))
    for u in p.upvalues:
        out.append(bytes(u))
    out.append(w_size(len(p.protos)))
    out.extend(write_proto(c) for c in p.protos)
    out.append(w_size(len(p.lineinfo)))
    out.append(bytes(b & 0xFF for b in p.lineinfo))
    out.append(w_size(len(p.abslineinfo)))
    for pc, line in p.abslineinfo:
        out.append(w_size(pc) + w_size(line))
    out.append(w_size(len(p.locvars)))
    for name, start, end in p.locvars:
        out.append(w_string(name) + w_size(start) + w_size(end))
    out.append(w_size(len(p.upvalue_names)))
    out.extend(w_string(n) for n in p.upvalue_names)
    return b"".join(out)


def read_chunk(data):
    if data[:15] != SIGNATURE_PREFIX:
        raise PatchError("not a Lua 5.4 chunk with 4/8/8 sizes")
    if data[15:31] == STOCK_INT_NUM:
        fmt, pos = "stock", 31
    elif data[15:16] == GL_INT_NUM:
        fmt, pos = "gl", 16
    else:
        raise PatchError("unknown header variant")
    r = Reader(data, pos)
    nupvals = r.byte()
    main = read_proto(r)
    if r.pos != len(data):
        raise PatchError("trailing bytes after main function")
    return fmt, nupvals, main


def write_chunk(fmt, nupvals, main):
    head = SIGNATURE_PREFIX + (STOCK_INT_NUM if fmt == "stock" else GL_INT_NUM)
    return head + bytes([nupvals]) + write_proto(main)


# ---------------------------------------------------------------- line info

def decode_lines(p):
    """Absolute line of every instruction, from lineinfo + abslineinfo."""
    lines, prev, absq = [], p.linedefined, dict(p.abslineinfo)
    for pc, d in enumerate(p.lineinfo):
        prev = absq[pc] if d == ABSLINEINFO else prev + d
        lines.append(prev)
    return lines


def encode_lines(p):
    """Rebuild lineinfo/abslineinfo from p.lines with lcode.c savelineinfo rules,
    keeping the original encoding for the untouched prefix."""
    n_orig = len(p.lineinfo)
    # replay savelineinfo over the original prefix to recover its state
    prev, iwthabs = p.linedefined, 0
    for pc in range(n_orig):
        if p.lineinfo[pc] == ABSLINEINFO:
            iwthabs = 1
        else:
            iwthabs += 1
        prev = p.lines[pc]
    for pc in range(n_orig, len(p.lines)):
        line = p.lines[pc]
        diff = line - prev
        if abs(diff) >= LIMLINEDIFF or iwthabs >= MAXIWTHABS:
            p.abslineinfo.append((pc, line))
            p.lineinfo.append(ABSLINEINFO)
            iwthabs = 1
        else:
            p.lineinfo.append(diff)
            iwthabs += 1
        prev = line


def getfuncline(p, pc):
    """ldebug.c luaG_getfuncline / getbaseline, with the index checks that the
    C code only asserts in debug builds."""
    if not p.abslineinfo or pc < p.abslineinfo[0][0]:
        basepc, base = -1, p.linedefined
    else:
        i = pc // MAXIWTHABS - 1
        if i >= len(p.abslineinfo) or (i >= 0 and p.abslineinfo[i][0] > pc):
            raise PatchError("abslineinfo estimate invalid at pc %d" % pc)
        while i + 1 < len(p.abslineinfo) and pc >= p.abslineinfo[i + 1][0]:
            i += 1
        basepc, base = p.abslineinfo[i]
    while basepc < pc:
        basepc += 1
        if p.lineinfo[basepc] == ABSLINEINFO:
            raise PatchError("walked onto ABSLINEINFO at pc %d" % basepc)
        base += p.lineinfo[basepc]
    return base


def check_lines(p, label):
    for pc, want in enumerate(p.lines):
        got = getfuncline(p, pc)
        if got != want:
            raise PatchError("%s: pc %d resolves to line %d, want %d" % (label, pc, got, want))


# ---------------------------------------------------------------- instructions

def opcode(i): return i & 0x7F
def arg_a(i): return (i >> 7) & 0xFF
def arg_k(i): return (i >> 15) & 1
def arg_b(i): return (i >> 16) & 0xFF
def arg_c(i): return (i >> 24) & 0xFF
def arg_bx(i): return (i >> 15) & 0x1FFFF
def arg_sj(i): return ((i >> 7) & 0x1FFFFFF) - 0xFFFFFF


def abc(op, a, b, c, k=0):
    return OP[op] | (a << 7) | (k << 15) | (b << 16) | (c << 24)


def abx(op, a, bx):
    return OP[op] | (a << 7) | (bx << 15)


def jmp(frm, to):
    return OP["JMP"] | (((to - (frm + 1)) + 0xFFFFFF) << 7)


def add_const(p, tag, value, label=""):
    """Index of constant (tag, value) in p, appended if absent. B/C operands
    hold 8 bits, so the index must stay below 256."""
    if (tag, value) in p.constants:
        idx = p.constants.index((tag, value))
    else:
        p.constants.append((tag, value))
        idx = len(p.constants) - 1
    if idx > 255:
        raise PatchError("%s: constant index %d does not fit an operand" % (label, idx))
    return idx


# opcodes that conditionally skip the next instruction (lvm.c docondjump, LFALSESKIP)
SKIP_NEXT = {6, 57, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67}


def jump_edges(p):
    """(from, to) for every way to enter a pc other than falling through."""
    e = []
    for pc, i in enumerate(p.code):
        o = opcode(i)
        if o == OP["JMP"]:
            e.append((pc, pc + 1 + arg_sj(i)))
        elif o in (OP["FORLOOP"], OP["TFORLOOP"]):
            e.append((pc, pc + 1 - arg_bx(i)))
        elif o == OP["FORPREP"]:
            e.append((pc, pc + 2 + arg_bx(i)))
        elif o == OP["TFORPREP"]:
            e.append((pc, pc + 1 + arg_bx(i)))
        elif o in SKIP_NEXT:
            e.append((pc, pc + 2))
    return e


def jump_targets(p):
    """pcs that can be entered other than by falling through from pc-1."""
    return {to for _, to in jump_edges(p)}


def entries(p, pc):
    """pcs that jump or skip to pc (falling through from pc-1 not included)."""
    return sorted(frm for frm, to in jump_edges(p) if to == pc)


def expect(p, pc, op, a=None, b=None, c=None, k=None, sj=None, label=""):
    i = p.code[pc]
    got = (opcode(i), arg_a(i), arg_b(i), arg_c(i), arg_k(i))
    ok = got[0] == OP[op]
    ok = ok and (a is None or got[1] == a) and (b is None or got[2] == b)
    ok = ok and (c is None or got[3] == c) and (k is None or got[4] == k)
    ok = ok and (sj is None or arg_sj(i) == sj)
    if not ok:
        raise PatchError("%s pc %d: expected %s a=%s b=%s c=%s k=%s sj=%s, got op=%d a=%d b=%d c=%d k=%d"
                         % (label, pc, op, a, b, c, k, sj, *got))


def expect_const(p, idx, value, label=""):
    tag, val = p.constants[idx]
    if tag not in (STR_SHORT, STR_LONG) or val != value:
        raise PatchError("%s: constant %d is %r, expected %r" % (label, idx, val, value))


def expect_upval(p, idx, name, label=""):
    if p.upvalue_names[idx] != name:
        raise PatchError("%s: upvalue %d is %r, expected %r" % (label, idx, p.upvalue_names[idx], name))


def find_proto(main, first, last):
    hits = []

    def walk(p):
        if p.linedefined == first and p.lastlinedefined == last:
            hits.append(p)
        for c in p.protos:
            walk(c)
    walk(main)
    if len(hits) != 1:
        raise PatchError("function %d-%d found %d times" % (first, last, len(hits)))
    return hits[0]


def trampoline(p, at, body, body_lines, label):
    """Replace instruction `at` with a JMP to `body` + the displaced instruction,
    appended after the function's end, then JMP back to at+1."""
    start = len(p.code)
    displaced = p.code[at]
    p.code[at] = jmp(at, start)
    p.code.extend(body + [displaced])
    p.lines.extend(body_lines + [p.lines[at]])
    p.code.append(jmp(len(p.code), at + 1))
    p.lines.append(p.lines[at])
    return start


# ---------------------------------------------------------------- the fixes

MULTI_DOWN_OLD = b"/sbin/wifi multi_down %s %s"
MULTI_DOWN_NEW = (b'set -- %s %s; /etc/init.d/wpa-supplicant_qcacld.init stop "$2";'
                  b' /sbin/wifi multi_down "$1" "$2"')


def patch_vendor(main):
    if main.source != b"@./files/lib/repeater-nl80211.lua":
        raise PatchError("vendor: unexpected source name %r" % main.source)

    # Fix 2: listen_event's inner loop (repeater-nl80211.lua:798-846) drops every
    # CTRL-EVENT-DISCONNECTED whose bssid differs from the BSS it was asked to
    # join. Once the driver may roam, the current AP can differ, so also accept
    # the event when this connection attempt has reached CONNECTED.
    lab = "listen_event loop"
    p = find_proto(main, 798, 846)
    if len(p.code) != 119 or p.maxstacksize < 5:
        raise PatchError("%s: size %d / stack %d" % (lab, len(p.code), p.maxstacksize))
    expect(p, 30, "GETTABUP", a=3, b=5, c=9, label=lab)        # bss.bssid
    expect(p, 31, "EQ", a=2, b=3, k=0, label=lab)              # bssid == bss.bssid ?
    expect(p, 32, "JMP", sj=-33, label=lab)                    # no: next event
    expect(p, 33, "SELF", a=3, b=0, c=6, k=1, label=lab)       # yes: data:match(reason)
    expect_const(p, 16, b"connected", lab)
    expect_const(p, 9, b"bssid", lab)
    expect_upval(p, 1, b"ctx", lab)
    expect_upval(p, 5, b"bss", lab)
    if 32 in jump_targets(p):
        raise PatchError("%s: pc 32 is a jump target" % lab)
    start = len(p.code)
    p.code[32] = jmp(32, start)
    body = [abc("GETTABUP", 4, 1, 16),     # R4 = ctx.connected
            abc("TEST", 4, 0, 0, k=0),     # falsy: take next JMP (drop event)
            jmp(start + 2, 0),             #   back to recv loop, as before
            jmp(start + 3, 33)]            # truthy: handle the disconnect
    p.code.extend(body)
    p.lines.extend([p.lines[31]] * len(body))

    # Fix 4: disconnect() (repeater-nl80211.lua:504-590) runs
    # "/sbin/wifi multi_down <radio> <ifname>". The QSDK script matches the
    # ifname against wifi-iface sections in order, and GL renames guest APs to
    # the STA ifnames, so it can tear down guestXg instead of the STA and leave
    # that STA's wpa_supplicant running. Stop the STA supplicant explicitly
    # first, as the QSDK sta teardown path would.
    lab = "disconnect"
    p = find_proto(main, 504, 590)
    expect_const(p, 20, MULTI_DOWN_OLD, lab)
    users = [pc for pc, i in enumerate(p.code)
             if opcode(i) == OP["LOADK"] and arg_bx(i) == 20]
    if users != [76]:
        raise PatchError("%s: constant 20 used at %r, expected [76]" % (lab, users))
    expect(p, 77, "MOVE", a=8, b=3, label=lab)                 # radio (dev.sid)
    expect(p, 78, "MOVE", a=9, b=2, label=lab)                 # ifname (dev.iface)
    tag = STR_LONG if len(MULTI_DOWN_NEW) > LUAI_MAXSHORTLEN else STR_SHORT
    p.constants[20] = (tag, MULTI_DOWN_NEW)


# Fix 5 marks the network object that gl-repeater hands to the vendor
# disconnect(); both modules must use the same field name.
KEEP_AP_FIELD = b"mudi_keep_ap"
KEEP_AP_LOG = b"gateway-check reconnect: keep the AP up"
LUA_VNIL, LUA_VTRUE = 0, 17


def patch_vendor_keep_ap(main):
    # Fix 5, vendor side: disconnect() (repeater-nl80211.lua:504-590) ends by
    # restarting the Mudi's own AP on the uplink's radio (hostapd_cli
    # disassociate, multi_down, 1.5 s, multi_up; lines 575-583), which drops
    # every client on that band. When the caller marked the network object,
    # skip that block and go straight to the uci commits (line 587), which is
    # where the original goes when the block does not apply.
    lab = "disconnect keep-ap"
    p = find_proto(main, 504, 590)
    if len(p.code) != 219 or p.numparams != 1 or p.maxstacksize < 8:
        raise PatchError("%s: size %d / params %d / stack %d"
                         % (lab, len(p.code), p.numparams, p.maxstacksize))
    if p.locvars[0][0] != b"net":
        raise PatchError("%s: param is %r" % (lab, p.locvars[0][0]))
    expect(p, 167, "TFORLOOP", a=6, label=lab)                 # wifi-iface loop end
    expect(p, 168, "CLOSE", a=6, label=lab)                    # line 573
    expect(p, 169, "EQK", a=4, b=14, k=1, label=lab)           # line 575: mode == "wds"
    expect(p, 210, "SELF", a=6, b=1, c=53, k=1, label=lab)     # line 587: cursor:commit
    expect_const(p, 14, b"wds", lab)
    expect_const(p, 16, b"info", lab)
    expect_const(p, 44, b"hostapd_cli", lab)
    expect_const(p, 52, b"multi_up", lab)
    expect_const(p, 53, b"commit", lab)
    expect_upval(p, 5, b"log", lab)
    if 168 in jump_targets(p):
        raise PatchError("%s: pc 168 is a jump target" % lab)
    flag = add_const(p, STR_SHORT, KEEP_AP_FIELD, lab)
    msg = add_const(p, STR_SHORT, KEEP_AP_LOG, lab)
    start = len(p.code)
    displaced = p.code[168]
    p.code[168] = jmp(168, start)
    body = [displaced,                          # CLOSE 6, as before
            abc("TEST", 0, 0, 0, k=0),          # net falsy: take the next JMP
            jmp(start + 2, 169),                #   -> original path (line 575)
            abc("GETFIELD", 6, 0, flag),        # R6 = net.mudi_keep_ap
            abc("TEST", 6, 0, 0, k=0),          # not marked: take the next JMP
            jmp(start + 5, 169),                #   -> original path (line 575)
            abc("GETTABUP", 6, 5, 16),          # log.info
            abx("LOADK", 7, msg),
            abc("CALL", 6, 2, 1),
            jmp(start + 9, 210)]                # -> uci commits (line 587)
    p.code.extend(body)
    p.lines.extend([p.lines[168]] * len(body))


def patch_repeater_keep_ap(main):
    # Fix 5, caller side: the connection inactivity check (repeater.lua:351-449)
    # reconnects after cfg.inactive_check_cnt failed gateway ARP probes by
    # calling self:disconnect() (line 426), then switch(0) to the same network.
    # Mark the network object (local `net`, which line 392-393 just checked is
    # still self.net) for exactly that call, and clear the mark afterwards.
    lab = "inactivity check keep-ap"
    p = find_proto(main, 351, 449)
    if len(p.code) != 168 or p.numparams != 3:
        raise PatchError("%s: size %d / params %d" % (lab, len(p.code), p.numparams))
    name, startpc, endpc = p.locvars[3]
    if name != b"net" or startpc > 13 or endpc < 136:
        raise PatchError("%s: local 3 is %r live %d-%d" % (lab, name, startpc, endpc))
    expect(p, 12, "GETFIELD", a=3, b=0, c=3, label=lab)        # net = self.net
    expect(p, 81, "SETFIELD", a=0, b=14, c=15, k=1, label=lab)  # fail_cnt = 0 (opcode check)
    expect(p, 133, "SELF", a=11, b=0, c=31, k=1, label=lab)    # self:disconnect
    expect(p, 134, "CALL", a=11, b=2, c=1, label=lab)
    expect(p, 135, "GETFIELD", a=11, b=0, c=32, label=lab)     # self.cond_status
    expect_const(p, 3, b"net", lab)
    expect_const(p, 31, b"disconnect", lab)
    expect_const(p, 32, b"cond_status", lab)
    targets = jump_targets(p)
    for pc in (133, 135):
        if pc in targets:
            raise PatchError("%s: pc %d is a jump target" % (lab, pc))
    flag = add_const(p, STR_SHORT, KEEP_AP_FIELD, lab)
    true_k = add_const(p, LUA_VTRUE, None, lab)
    nil_k = add_const(p, LUA_VNIL, None, lab)
    trampoline(p, 133, [abc("SETFIELD", 3, flag, true_k, k=1)], [p.lines[133]], lab)
    trampoline(p, 135, [abc("SETFIELD", 3, flag, nil_k, k=1)], [p.lines[135]], lab)


GW_COUNT_LOG = b"The connection inactivity check: no wwan gateway"


def patch_repeater_gw_count(main):
    # Fix 6: the connection inactivity check (repeater.lua:351-449) returns
    # early when wwan has no gateway (lines 374-377): it re-arms the timer
    # and never counts a failure, so a link that lost its lease (wwan down)
    # is never reconnected by this check (walk test 2026-12-03, 12:49:57 to
    # 12:55:47). Count that case as a failed check, log it, and continue
    # where a failed gateway probe continues (line 412: the 1 s interval
    # when PMF is off, then the threshold test and the reconnect).
    lab = "inactivity check gw-count"
    p = find_proto(main, 351, 449)
    if p.numparams != 3 or p.maxstacksize < 16:
        raise PatchError("%s: params %d / stack %d" % (lab, p.numparams, p.maxstacksize))
    if p.locvars[3][0] != b"net" or p.locvars[4][0] != b"dev" or p.locvars[4][1] > 24:
        raise PatchError("%s: locals 3/4 are %r/%r" % (lab, p.locvars[3], p.locvars[4]))
    # the no-gateway branch (lines 374-377)
    expect(p, 35, "GETUPVAL", a=6, b=2, label=lab)             # get_wwan_gateway
    expect(p, 38, "TEST", a=6, k=1, label=lab)                 # gw: take the next JMP
    expect(p, 39, "JMP", sj=4, label=lab)                      #   -> pc 44, the probe
    expect(p, 40, "SELF", a=7, b=1, c=9, k=1, label=lab)       # no gw: tm:set
    expect(p, 41, "GETUPVAL", a=9, b=3, label=lab)             #   ASSOC_INACTIVITY_INTERVAL
    expect(p, 42, "CALL", a=7, b=3, c=1, label=lab)
    expect(p, 43, "RETURN0", label=lab)
    # the failed-probe path (lines 407-412)
    expect(p, 93, "GETFIELD", a=9, b=0, c=14, label=lab)       # self.inactivity_check_fail_cnt
    expect(p, 94, "ADDI", a=9, b=9, label=lab)                 #   + 1
    expect(p, 95, "MMBINI", a=9, label=lab)                    #   (its metamethod fallback)
    expect(p, 96, "SETFIELD", a=0, b=14, c=9, k=0, label=lab)  # store it
    expect(p, 97, "GETTABUP", a=9, b=6, c=20, label=lab)       # log.err
    expect(p, 108, "GETFIELD", a=9, b=0, c=16, label=lab)      # line 412: pmf mode
    for idx, s in ((6, b"iface"), (9, b"set"), (14, b"inactivity_check_fail_cnt"),
                   (16, b"inactivity_check_pmf_mode"), (20, b"err"), (22, b"/"),
                   (23, b"cfg"), (24, b"inactive_check_cnt")):
        expect_const(p, idx, s, lab)
    expect_upval(p, 2, b"get_wwan_gateway", lab)
    expect_upval(p, 3, b"ASSOC_INACTIVITY_INTERVAL", lab)
    expect_upval(p, 6, b"log", lab)
    # pc 40 is entered only by the TEST at 38, and pcs 41-43 become dead code
    if entries(p, 40) != [38]:
        raise PatchError("%s: pc 40 entered from %r" % (lab, entries(p, 40)))
    for pc in (41, 42, 43, 108):
        if entries(p, pc):
            raise PatchError("%s: pc %d entered from %r" % (lab, pc, entries(p, pc)))
    tag = STR_LONG if len(GW_COUNT_LOG) > LUAI_MAXSHORTLEN else STR_SHORT
    msg = add_const(p, tag, GW_COUNT_LOG, lab)
    start = len(p.code)
    p.code[40] = jmp(40, start)
    body = p.code[93:97] + [                    # fail_cnt = fail_cnt + 1
        abc("GETTABUP", 9, 6, 20),              # log.err(
        abx("LOADK", 10, msg),                  #   "... no wwan gateway",
        abc("GETFIELD", 11, 0, 14),             #   fail_cnt,
        abx("LOADK", 12, 22),                   #   "/",
        abc("GETFIELD", 13, 0, 23),             #   self.cfg
        abc("GETFIELD", 13, 13, 24),            #     .inactive_check_cnt,
        abx("LOADK", 14, 6),                    #   "iface",
        abc("GETFIELD", 15, 4, 6),              #   dev.iface)
        abc("CALL", 9, 7, 1)]
    body.append(jmp(start + len(body), 108))    # -> line 412
    p.code.extend(body)
    p.lines.extend([p.lines[40]] * len(body))


def patch_repeater(main):
    if main.source != b"@./files/lib/repeater.lua":
        raise PatchError("repeater: unexpected source name %r" % main.source)

    # Fix 3: check_status (repeater.lua:826-950) cancels the connect timeout on
    # every wake-up of cond_status. A wake-up that carries no event (a stale
    # signal from recover_from_no_ip or on_disconnect of the previous attempt)
    # then leaves the attempt waiting with no timeout at all (observed: 11 min).
    # Keep the timeout armed across such wake-ups; cancel it where the original
    # handled a real event: the connected and disconnected branches. The key
    # branch and every break already reach the cancel at the loop exit (pc 185).
    lab = "check_status"
    p = find_proto(main, 826, 950)
    if len(p.code) != 213 or p.maxstacksize < 8:
        raise PatchError("%s: size %d / stack %d" % (lab, len(p.code), p.maxstacksize))
    expect_const(p, 5, b"cancel", lab)
    expect_const(p, 30, b"CONNECTED", lab)
    expect_const(p, 11, b"bss", lab)
    expect_const(p, 29, b"connected", lab)
    expect_const(p, 60, b"disconnected", lab)
    expect_upval(p, 3, b"states", lab)
    if p.locvars[3][0] != b"tmr_timeout":
        raise PatchError("%s: local 3 is %r" % (lab, p.locvars[3][0]))
    expect(p, 22, "SELF", a=6, b=3, c=5, k=1, label=lab)       # tmr_timeout:cancel
    expect(p, 23, "CALL", a=6, b=2, c=1, label=lab)
    expect(p, 78, "GETFIELD", a=6, b=1, c=29, label=lab)       # ctx.connected
    expect(p, 81, "GETTABUP", a=6, b=3, c=30, label=lab)       # connected branch entry
    expect(p, 166, "GETFIELD", a=6, b=1, c=60, label=lab)      # ctx.disconnected
    expect(p, 169, "GETFIELD", a=6, b=1, c=11, label=lab)      # disconnected branch entry
    expect(p, 185, "SELF", a=6, b=3, c=5, k=1, label=lab)      # exit-path cancel
    # pc 23 becomes dead code, so nothing may enter it except from pc 22;
    # pcs 81 and 169 are entered by the TEST skips at 79 and 167, which the
    # trampoline JMP preserves, so only explicit jumps to them are ruled out
    targets = jump_targets(p)
    if 23 in targets:
        raise PatchError("%s: pc 23 can be entered directly" % lab)
    for pc in (81, 169):
        if pc in targets - {pc for pc0 in (79, 167) for pc in (pc0 + 2,)}:
            raise PatchError("%s: pc %d is a jump target" % (lab, pc))
    cancel = [p.code[22], p.code[23]]
    cancel_lines = [p.lines[22], p.lines[23]]
    p.code[22] = jmp(22, 24)              # skip the unconditional cancel
    trampoline(p, 81, list(cancel), list(cancel_lines), lab)
    trampoline(p, 169, list(cancel), list(cancel_lines), lab)


# ---------------------------------------------------------------- driver

def all_protos(p):
    yield p
    for c in p.protos:
        yield from all_protos(c)


def process(name, data, fixer):
    fmt, nup, main = read_chunk(data)
    if fmt != "gl":
        raise PatchError("%s: expected GL header format" % name)
    if write_chunk(fmt, nup, main) != data:
        raise PatchError("%s: parse/serialize round trip differs" % name)
    for p in all_protos(main):
        check_lines(p, "%s original %d-%d" % (name, p.linedefined, p.lastlinedefined))
    fixer(main)
    for p in all_protos(main):
        if len(p.lines) != len(p.code):
            raise PatchError("%s: line table length mismatch" % name)
        if len(p.lineinfo) < len(p.code):
            encode_lines(p)
        check_lines(p, "%s patched %d-%d" % (name, p.linedefined, p.lastlinedefined))
    gl = write_chunk("gl", nup, main)
    stock = write_chunk("stock", nup, main)
    if write_chunk(*read_chunk(gl)) != gl:
        raise PatchError("%s: patched chunk does not round trip" % name)
    return gl, stock


def main(argv):
    args = argv[1:]
    keep_ap = "--keep-ap" in args
    if keep_ap:
        args.remove("--keep-ap")
    gw_count = "--gw-count" in args
    if gw_count:
        args.remove("--gw-count")
    if len(args) != 2 or (gw_count and not keep_ap):
        sys.stderr.write(__doc__)
        return 2
    src, out = Path(args[0]), Path(args[1])
    out.mkdir(parents=True, exist_ok=True)

    def vendor(main):
        patch_vendor(main)
        if keep_ap:
            patch_vendor_keep_ap(main)

    def repeater(main):
        patch_repeater(main)
        if keep_ap:
            patch_repeater_keep_ap(main)
        if gw_count:
            patch_repeater_gw_count(main)

    for name, fixer in (("repeater-vendor.lua", vendor), ("repeater.lua", repeater)):
        data = (src / name).read_bytes()
        digest = hashlib.sha256(data).hexdigest()
        if digest != INPUT_SHA256[name]:
            raise PatchError("%s: sha256 %s is not the reviewed input" % (name, digest))
        gl, stock = process(name, data, fixer)
        (out / name).write_bytes(gl)
        (out / (name[:-4] + ".stock.luac")).write_bytes(stock)
        print("%s: %d -> %d bytes, sha256 %s" % (name, len(data), len(gl), hashlib.sha256(gl).hexdigest()))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except PatchError as e:
        sys.stderr.write("patch_glrepeater: %s\n" % e)
        sys.exit(1)
