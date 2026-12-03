"""Extract files from the squashfs root volume of a UBI image embedded in a remote
firmware file (QSDK FIT images), fetching only the needed byte ranges.

usage: ubi_range.py URL OUTDIR PATH [PATH ...]
"""
import http.client
import os
import struct
import sys
import urllib.parse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sqfs_range import Squashfs  # noqa: E402


class KeepAliveRange:
    CHUNK = 64 * 1024

    def __init__(self, url):
        u = urllib.parse.urlsplit(url)
        self.host, self.path = u.netloc, u.path
        self.conn = http.client.HTTPSConnection(self.host, timeout=60)
        self.cache = {}
        self.fetched = 0
        self.requests = 0

    def raw(self, start, end):
        for attempt in range(3):
            try:
                self.conn.request("GET", self.path, headers={
                    "Range": "bytes=%d-%d" % (start, end), "User-Agent": "Mozilla/5.0"})
                r = self.conn.getresponse()
                data = r.read()
                if r.status != 206:
                    raise RuntimeError("HTTP %d for range" % r.status)
                self.fetched += len(data)
                self.requests += 1
                return data
            except (http.client.HTTPException, OSError):
                if attempt == 2:
                    raise
                self.conn.close()
                self.conn = http.client.HTTPSConnection(self.host, timeout=60)

    def read(self, off, n):
        out = bytearray()
        while n > 0:
            i = off // self.CHUNK
            if i not in self.cache:
                self.cache[i] = self.raw(i * self.CHUNK, (i + 1) * self.CHUNK - 1)
            c = self.cache[i]
            s = off % self.CHUNK
            piece = c[s:s + n]
            if not piece:
                raise EOFError(off)
            out += piece
            off += len(piece)
            n -= len(piece)
        return bytes(out)


class Ubi:
    def __init__(self, f, base, peb):
        self.f, self.base, self.peb = f, base, peb
        ec = f.raw(base, base + 63)
        if ec[:4] != b"UBI#":
            raise RuntimeError("no UBI EC header at %d" % base)
        self.vid_off, self.data_off = struct.unpack(">II", ec[16:24])
        self.leb = peb - self.data_off
        self.vid_cache = {}

    def vid(self, k):
        if k not in self.vid_cache:
            p = self.base + k * self.peb + self.vid_off
            h = self.f.raw(p, p + 31)
            if h[:4] != b"UBI!":
                self.vid_cache[k] = None
            else:
                vol_id, lnum = struct.unpack(">II", h[8:16])
                self.vid_cache[k] = (vol_id, lnum)
        return self.vid_cache[k]

    def volumes(self):
        p = self.base + self.data_off
        tbl = self.f.raw(p, p + 128 * 172 - 1)
        vols = {}
        for i in range(128):
            rec = tbl[i * 172:(i + 1) * 172]
            reserved, _, _, vtype, _, nlen = struct.unpack(">IIIBBH", rec[:16])
            if reserved:
                vols[i] = rec[16:16 + nlen].decode()
        return vols

    def first_peb(self, vol_id, npebs):
        # Volumes are laid out in ascending vol_id after the two layout PEBs;
        # binary search for the first PEB of vol_id, then verify it is lnum 0.
        lo, hi = 2, npebs - 1
        while lo < hi:
            mid = (lo + hi) // 2
            v = self.vid(mid)
            if v is None or v[0] >= vol_id:
                hi = mid
            else:
                lo = mid + 1
        v = self.vid(lo)
        if v != (vol_id, 0):
            raise RuntimeError("PEB %d holds %r, expected (%d, 0)" % (lo, v, vol_id))
        return lo


class UbiVolume:
    def __init__(self, ubi, vol_id, first):
        self.ubi, self.vol_id, self.first = ubi, vol_id, first

    def read(self, off, n):
        out = bytearray()
        while n > 0:
            lnum, within = divmod(off, self.ubi.leb)
            k = self.first + lnum
            if self.ubi.vid(k) != (self.vol_id, lnum):
                raise RuntimeError("PEB %d is %r, expected (%d, %d)" % (k, self.ubi.vid(k), self.vol_id, lnum))
            take = min(n, self.ubi.leb - within)
            out += self.ubi.f.read(self.ubi.base + k * self.ubi.peb + self.ubi.data_off + within, take)
            off += take
            n -= take
        return bytes(out)


def main():
    url, outdir, paths = sys.argv[1], sys.argv[2], sys.argv[3:]
    os.makedirs(outdir, exist_ok=True)
    f = KeepAliveRange(url)
    head = f.raw(0, 8191)
    base = head.find(b"UBI#")
    total = struct.unpack(">I", head[4:8])[0]
    ubi = Ubi(f, base, 131072)
    vols = ubi.volumes()
    print("UBI at %d, vid_off %d, data_off %d, volumes %r" % (base, ubi.vid_off, ubi.data_off, vols))
    npebs = (total - base) // ubi.peb
    vol_id = next(i for i, n in vols.items() if n in ("ubi_rootfs", "rootfs"))
    first = ubi.first_peb(vol_id, npebs)
    vol = UbiVolume(ubi, vol_id, first)
    fs = Squashfs(vol, 0)
    print("volume %d (%s) starts at PEB %d; squashfs comp=%d block=%d bytes_used=%d"
          % (vol_id, vols[vol_id], first, fs.comp, fs.block_size, fs.bytes_used))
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
    print("downloaded %.2f MB in %d requests" % (f.fetched / 1e6, f.requests))


if __name__ == "__main__":
    main()
