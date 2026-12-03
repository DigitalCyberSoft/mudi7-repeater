#!/usr/bin/env python3
# Replay the adaptive-roaming motion detector (chosen 2026-12-03, see
# ../adaptive-roaming/README.md) over a diag/probe.sh log: "moving" when the
# trailing-10 s signal range is >= 6 dB on two consecutive samples; "still"
# again once no such trigger has occurred for 120 s and the last 120 s have a
# standard deviation < 2 dB.
# usage: python3 -I diag/motion-replay.py <probe.log>
import re, sys, statistics
IN_WIN, IN_DB, OUT_WIN, OUT_SD = 10, 6, 120, 2.0
pts = []
for line in open(sys.argv[1]):
    m = re.match(r'(\d\d):(\d\d):(\d\d) .*iw=\[(\S+) (\S+) (-?\d+)\]', line)
    if m:
        h, mi, s = map(int, m.group(1, 2, 3))
        pts.append((h*3600+mi*60+s, int(m.group(6)), m.group(4)[-5:]))
state, hits, last = 'still', 0, None
def fmt(t): return '%02d:%02d:%02d' % (t//3600, t//60%60, t%60)
for i, (t, sig, b) in enumerate(pts):
    w10 = [p[1] for p in pts if t - IN_WIN < p[0] <= t]
    rng = max(w10) - min(w10)
    hits = hits + 1 if rng >= IN_DB else 0
    if hits >= 2:
        last = t
    if state == 'still' and hits >= 2:
        state = 'moving'; print(fmt(t), '-> moving  sig', sig, 'range10', rng, 'bss', b)
    elif state == 'moving':
        w = [p[1] for p in pts if t - OUT_WIN < p[0] <= t]
        if t - last >= OUT_WIN and len(w) >= 60 and statistics.pstdev(w) < OUT_SD:
            state = 'still'; print(fmt(t), '-> still   sig', sig, 'sd120 %.2f' % statistics.pstdev(w))
print('end', fmt(pts[-1][0]), state, 'samples', len(pts))
