"""Extract files from a squashfs v4 root inside a remote OpenWrt sysupgrade tar,
fetching only the needed byte ranges over HTTP.

usage: sqfs_range.py URL OUTDIR PATH [PATH ...]
PATH may end in '/' to list a directory. Symlinks are followed.
"""
import lzma
import os
import struct
import sys
import urllib.request
import zlib


class RangeFile:
    CHUNK = 64 * 1024

    def __init__(self, url):
        self.url = url
        self.cache = {}
        self.fetched = 0

    def _chunk(self, i):
        if i not in self.cache:
            req = urllib.request.Request(self.url, headers={
                "Range": "bytes=%d-%d" % (i * self.CHUNK, (i + 1) * self.CHUNK - 1),
                "User-Agent": "Mozilla/5.0"})
            with urllib.request.urlopen(req, timeout=60) as r:
                if r.status != 206:
                    raise RuntimeError("server ignored Range: HTTP %d" % r.status)
                data = r.read()
            self.fetched += len(data)
            self.cache[i] = data
        return self.cache[i]

    def read(self, off, n):
        out = bytearray()
        while n > 0:
            c = self._chunk(off // self.CHUNK)
            s = off % self.CHUNK
            piece = c[s:s + n]
            if not piece:
                raise EOFError("read past end at %d" % off)
            out += piece
            off += len(piece)
            n -= len(piece)
        return bytes(out)


def find_root_member(f):
    off = 0
    while True:
        h = f.read(off, 512)
        if h[257:262] != b"ustar":
            raise RuntimeError("no tar member named root before offset %d" % off)
        name = h[0:100].rstrip(b"\0").decode()
        size = int(h[124:136].rstrip(b"\0 ") or b"0", 8)
        if name.endswith("/root"):
            return off + 512, size
        off += 512 + ((size + 511) // 512) * 512


class Squashfs:
    def __init__(self, f, base):
        self.f, self.base = f, base
        sb = f.read(base, 96)
        (magic, self.inodes, _, self.block_size, self.frag_count, self.comp, _, _,
         _, major, _, self.root_ref, self.bytes_used, _, _, self.inode_start,
         self.dir_start, self.frag_start, _) = struct.unpack("<IIiIIHHHHHHQQQQQQQQ", sb)
        if magic != 0x73717368 or major != 4:
            raise RuntimeError("not squashfs 4 at %d" % base)

    def decompress(self, data):
        if self.comp == 4:
            return lzma.decompress(data)
        if self.comp == 1:
            return zlib.decompress(data)
        if self.comp == 6:
            from compression import zstd
            return zstd.decompress(data)
        raise RuntimeError("compression %d not supported" % self.comp)

    def meta_block(self, pos):
        hdr = struct.unpack("<H", self.f.read(self.base + pos, 2))[0]
        n = hdr & 0x7FFF
        raw = self.f.read(self.base + pos + 2, n)
        return (raw if hdr & 0x8000 else self.decompress(raw)), pos + 2 + n

    def meta_read(self, table, block, offset, length):
        pos = table + block
        buf = b""
        while len(buf) < offset + length:
            data, pos = self.meta_block(pos)
            buf += data
        return buf[offset:offset + length]

    def inode(self, ref):
        block, offset = ref >> 16, ref & 0xFFFF
        raw = self.meta_read(self.inode_start, block, offset, 512)
        itype = struct.unpack("<H", raw[0:2])[0]
        b = raw[16:]
        if itype == 1:
            start, _, size, off, _ = struct.unpack("<IIHHI", b[:16])
            return {"type": "dir", "start": start, "size": size, "off": off}
        if itype == 8:
            _, size, start, _, _, off, _ = struct.unpack("<IIIIHHI", b[:24])
            return {"type": "dir", "start": start, "size": size, "off": off}
        if itype in (2, 9):
            if itype == 2:
                start, frag, foff, size = struct.unpack("<IIII", b[:16])
                rest_off = 16
            else:
                start, size, _, _, frag, foff, _ = struct.unpack("<QQQIIII", b[:40])
                rest_off = 40
            nblocks = size // self.block_size if frag != 0xFFFFFFFF else -(-size // self.block_size)
            need = rest_off + 4 * nblocks
            if need > len(b):
                b = self.meta_read(self.inode_start, block, offset, 16 + need)[16:]
            sizes = struct.unpack("<%dI" % nblocks, b[rest_off:rest_off + 4 * nblocks])
            return {"type": "file", "start": start, "size": size, "frag": frag,
                    "foff": foff, "blocks": sizes}
        if itype in (3, 10):
            _, tsize = struct.unpack("<II", b[:8])
            return {"type": "link", "target": b[8:8 + tsize].decode()}
        return {"type": "other%d" % itype}

    def listdir(self, ino):
        data = self.meta_read(self.dir_start, ino["start"], ino["off"], ino["size"] - 3)
        out, p = {}, 0
        while p < len(data):
            count, start, _ = struct.unpack("<III", data[p:p + 12])
            p += 12
            for _ in range(count + 1):
                off, _, _, nsize = struct.unpack("<HhHH", data[p:p + 8])
                name = data[p + 8:p + 9 + nsize].decode(errors="replace")
                out[name] = (start << 16) | off
                p += 9 + nsize
        return out

    def lookup(self, path, depth=0):
        if depth > 8:
            raise RuntimeError("symlink loop at " + path)
        ino = self.inode(self.root_ref)
        parts = [p for p in path.split("/") if p]
        cur = ""
        for i, part in enumerate(parts):
            if ino["type"] != "dir":
                return None, cur
            ents = self.listdir(ino)
            if part not in ents:
                return None, cur + "/" + part
            ino = self.inode(ents[part])
            cur += "/" + part
            if ino["type"] == "link":
                t = ino["target"]
                t = t if t.startswith("/") else os.path.normpath(os.path.dirname(cur) + "/" + t)
                rest = "/".join(parts[i + 1:])
                return self.lookup(t + ("/" + rest if rest else ""), depth + 1)
        return ino, cur

    def read_file(self, ino):
        out = bytearray()
        pos = ino["start"]
        for s in ino["blocks"]:
            n = s & 0xFFFFFF
            if n == 0:
                out += b"\0" * self.block_size
                continue
            raw = self.f.read(self.base + pos, n)
            out += raw if s & (1 << 24) else self.decompress(raw)
            pos += n
        if ino["frag"] != 0xFFFFFFFF:
            idx = ino["frag"]
            ptr = struct.unpack("<Q", self.f.read(self.base + self.frag_start + 8 * (idx // 512), 8))[0]
            ent = self.meta_read(ptr, 0, (idx % 512) * 16, 16)
            fstart, fsize, _ = struct.unpack("<QII", ent)
            raw = self.f.read(self.base + fstart, fsize & 0xFFFFFF)
            frag = raw if fsize & (1 << 24) else self.decompress(raw)
            out += frag[ino["foff"]:ino["foff"] + ino["size"] - len(out)]
        return bytes(out[:ino["size"]])


def main():
    url, outdir, paths = sys.argv[1], sys.argv[2], sys.argv[3:]
    os.makedirs(outdir, exist_ok=True)
    f = RangeFile(url)
    base, size = find_root_member(f)
    fs = Squashfs(f, base)
    print("root squashfs at %d, %d bytes, comp=%d, block=%d" % (base, size, fs.comp, fs.block_size))
    for p in paths:
        ino, real = fs.lookup(p.rstrip("/"))
        if ino is None:
            print("MISSING %s (at %s)" % (p, real))
            continue
        if p.endswith("/"):
            print("DIR %s -> %s: %s" % (p, real, " ".join(sorted(fs.listdir(ino)))))
            continue
        if ino["type"] != "file":
            print("NOT A FILE %s -> %s (%s)" % (p, real, ino["type"]))
            continue
        data = fs.read_file(ino)
        dst = os.path.join(outdir, real.strip("/").replace("/", "__"))
        with open(dst, "wb") as o:
            o.write(data)
        print("FILE %s -> %s, %d bytes -> %s" % (p, real, len(data), dst))
    print("downloaded %.2f MB" % (f.fetched / 1e6))


if __name__ == "__main__":
    main()
