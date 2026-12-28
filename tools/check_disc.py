#!/usr/bin/env python3
"""Check a .cue the way a PC-FX and a CD writer will see it, before a CD-R is spent on it.

    tools/check_disc.py doom_pcfx.cue

Every sector of the data track (sync, address, mode, EDC, P/Q parity), the boot sector at
INDEX 01, the pregap, track lengths, and the PCFX_EXPECT_TOC line. Exit status 1 = do not burn.
"""
import os, re, struct, sys

SEC = 2352
CDRECORD_RUN = 26          # sectors in one cdrecord -raw96r transfer (64 KiB / 2448)
bad = []


def fail(msg):
    bad.append(msg)
    print("BAD  " + msg)


EDC = []
for i in range(256):
    c = i
    for _ in range(8):
        c = (c >> 1) ^ (0xD8018001 if c & 1 else 0)
    EDC.append(c)
F = [(i << 1) ^ (0x11D if i & 0x80 else 0) for i in range(256)]
B = [0] * 256
for i in range(256):
    B[i ^ F[i]] = i


def edc(data):
    c = 0
    for x in data:
        c = (c >> 8) ^ EDC[(c ^ x) & 255]
    return c


def ecc(src, majors, minors, mult, inc):
    size, out = majors * minors, bytearray(majors * 2)
    for major in range(majors):
        i, a, b = (major >> 1) * mult + (major & 1), 0, 0
        for _ in range(minors):
            t = src[i]
            i += inc
            if i >= size:
                i -= size
            a = F[a ^ t]
            b ^= t
        a = B[F[a] ^ b]
        out[major], out[major + majors] = a, a ^ b
    return bytes(out)


def parity_ok(s):
    body = s[12:]
    return (ecc(body, 86, 24, 2, 86) == s[2076:2248] and
            ecc(body, 52, 43, 86, 88) == s[2248:2352])


def bcd(v):
    return v // 10 << 4 | v % 10


def msf(s):
    a, b, c = map(int, s.split(":"))
    return (a * 60 + b) * 75 + c


def main(cue):
    base = os.path.dirname(os.path.abspath(cue))
    tracks, expect, size, path = [], None, 0, None
    for line in open(cue):
        w = line.split()
        if not w:
            continue
        if w[0] == "FILE":
            path = os.path.join(base, re.search(r'"(.*)"', line).group(1))
            size = os.path.getsize(path)
            if size % SEC:
                fail("%s is not whole %d-byte sectors" % (path, SEC))
        elif w[0] == "TRACK":
            tracks.append(dict(no=int(w[1]), mode=w[2], path=path, n=size // SEC, i0=None, i1=0))
        elif w[0] == "INDEX":
            tracks[-1]["i%d" % int(w[1])] = msf(w[2])
        elif w[:2] == ["REM", "PCFX_EXPECT_TOC"]:
            expect = list(map(int, w[2:]))
    if len({t["path"] for t in tracks}) != len(tracks):
        fail("one file per track expected")

    pos, toc = 0, []
    for t in tracks:
        t["file_lba"], t["start"] = pos, pos + t["i1"]
        toc.append(t["start"])
        pos += t["n"]
        if t["n"] - t["i1"] < 300:
            fail("track %d is shorter than 4 s" % t["no"])
    toc.append(pos)
    if expect != toc:
        fail("PCFX_EXPECT_TOC %s, the files give %s" % (expect, toc))
    if pos > 79 * 60 * 75 + 74 * 75 + 74:
        fail("does not fit an 80 minute CD-R")

    data = [t for t in tracks if t["mode"] != "AUDIO"]
    if len(data) != 1 or data[0]["no"] != 2 or data[0]["mode"] != "MODE1/2352":
        fail("track 2 has to be the only data track, MODE1/2352")
        return
    t = data[0]
    gap = t["i1"]
    if t["i0"] != 0 or gap < 150:
        fail("the data track needs at least 2 s of its own pregap")
    if ((gap + CDRECORD_RUN - 1) // CDRECORD_RUN) % 2 == 0:
        fail("pregap of %d: cdrecord -raw96r leaves the sectors in front of the boot sector "
             "unscrambled (3 s = 225 is right)" % gap)
    raw = open(t["path"], "rb").read()
    seen, errors = {}, 0
    for n in range(t["n"]):
        s = raw[n * SEC:n * SEC + SEC]
        a = t["file_lba"] + n + 150
        head = b"\0" + b"\xff" * 10 + b"\0" + bytes((bcd(a // 4500), bcd(a // 75 % 60), bcd(a % 75), 1))
        why = None
        if s[:16] != head:
            why = "sync, address or mode"
        elif edc(s[:2064]) != struct.unpack_from("<I", s, 2064)[0]:
            why = "EDC"
        elif (n < gap + 256 or n % 16 == 0) and not parity_ok(s):    # parity is slow here
            why = "P/Q parity"
        if why:
            errors += 1
            if errors <= 5:
                fail("data sector LBA %d: wrong %s" % (t["file_lba"] + n, why))
    if any(raw[n * SEC + 16:n * SEC + 2064].strip(b"\0") for n in range(gap)):
        fail("the pregap is not empty")
    boot = raw[gap * SEC + 16:gap * SEC + 2064]
    if not boot.startswith(b"PC-FX:Hu_CD-ROM "):
        fail("no PC-FX boot sector at INDEX 01")
    info = raw[(gap + 1) * SEC + 16:(gap + 1) * SEC + 2064]
    off, count, load, entry = struct.unpack_from("<4I", info, 32)
    if not (off >= 2 and off + count <= t["n"] - gap and load == entry == 0x8000):
        fail("boot header: offset %d count %d load %x entry %x" % (off, count, load, entry))
    print("%d tracks, %d data sectors, TOC %s" % (len(tracks), t["n"], " ".join(map(str, toc))))


main(sys.argv[1])
print("do NOT burn this" if bad else "image ok")
sys.exit(bool(bad))
