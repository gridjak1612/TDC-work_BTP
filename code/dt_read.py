#!/usr/bin/env python3
"""dt_read.py -- capture Step 4 dead-time frames (DT_MODE build, sw_src = 00).

    python dt_read.py COM19 --seconds 60 --out ..\\data\\dt_<hash>.csv
    python dt_read.py --from-bytes dt_sim_bytes.bin --out dt_sim.csv   (offline / simulation)

DT FRAME (8 bytes, 8N1, 2 Mbaud): 0xA8 | payload[47:0] MSB first (6 bytes) | CRC-8
  (poly 0x07, init 0, over the 7 bytes before it)
  payload: [47] ch (0 A, 1 B) [46] valid [45:35] fine [34:21] coarse
           [20:13] burst [12:10] idx [9:6] sel [5] ovf [4:1] npulse [0] 1
Sync: a frame is accepted after 3 good frames in a row (as read_tdc.py); a header or
CRC failure drops one byte and re-hunts. Normal v4 frames (0xA7) are NOT parsed here
-- if the counts stay at 0, check sw_src = 00 and that the board runs a DT_MODE build.
Output CSV columns: ch, valid, fine, coarse, burst, idx, sel, ovf, npulse, seg.
  seg = stream segment: 1 for the first lock, +1 at every re-lock after a lost frame.
  Frames of one segment are contiguous on the wire; at every segment boundary at least
  3 frames are missing (the broken one + the 2 frames used to re-lock). dt_analyse uses
  it to drop the bursts cut by a break. (CSVs without seg still work there.)
ASCII output only.
"""
import argparse, csv, sys, time

HEADER, FRAME_LEN = 0xA8, 8


def crc8(data):
    c = 0
    for byte in data:
        for b in range(7, -1, -1):
            bit = (byte >> b) & 1
            c = ((c << 1) & 0xFF) ^ (0x07 if ((c >> 7) & 1) ^ bit else 0)
    return c


def unpack(f, seg=0):
    p = int.from_bytes(f[1:7], "big")
    return dict(seg=seg, ch=(p >> 47) & 1, valid=(p >> 46) & 1, fine=(p >> 35) & 0x7FF,
                coarse=(p >> 21) & 0x3FFF, burst=(p >> 13) & 0xFF, idx=(p >> 10) & 7,
                sel=(p >> 6) & 0xF, ovf=(p >> 5) & 1, npulse=(p >> 1) & 0xF, marker=p & 1)


class Framer:
    LOCK_FRAMES = 3

    def __init__(self):
        self.buf = bytearray()
        self.locked = False
        self.streak = 0
        self.resyncs = 0
        self.crc_errors = 0
        self.seg = 0           # stream segment, +1 at every lock

    def _lose(self):
        if self.locked:
            self.resyncs += 1
        self.locked = False
        self.streak = 0

    def feed(self, chunk):
        self.buf.extend(chunk)
        out = []
        while len(self.buf) >= FRAME_LEN:
            if self.buf[0] != HEADER:
                del self.buf[0]
                self._lose()
                continue
            f = bytes(self.buf[:FRAME_LEN])
            if crc8(f[:FRAME_LEN - 1]) != f[FRAME_LEN - 1] or not (f[6] & 1):
                if self.locked:
                    self.crc_errors += 1
                del self.buf[0]
                self._lose()
                continue
            del self.buf[:FRAME_LEN]
            if self.locked:
                out.append(unpack(f, self.seg))
            else:
                self.streak += 1
                if self.streak >= self.LOCK_FRAMES:
                    self.locked = True
                    self.seg += 1
                    out.append(unpack(f, self.seg))
        return out


COLS = ["ch", "valid", "fine", "coarse", "burst", "idx", "sel", "ovf", "npulse", "seg"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("port", nargs="?")
    ap.add_argument("--baud", type=int, default=2000000)
    ap.add_argument("--seconds", type=float, default=60.0)
    ap.add_argument("--out", required=True)
    ap.add_argument("--from-bytes", help="parse a raw byte file instead of a serial port")
    a = ap.parse_args()

    fr = Framer()
    n = 0
    sels = {}
    with open(a.out, "w", newline="") as fh:
        w = csv.writer(fh)
        w.writerow(COLS)

        def emit(rows):
            nonlocal n
            for r in rows:
                w.writerow([r[c] for c in COLS])
                n += 1
                sels[r["sel"]] = sels.get(r["sel"], 0) + 1

        if a.from_bytes:
            emit(fr.feed(open(a.from_bytes, "rb").read()))
        else:
            if not a.port:
                sys.exit("give a serial port (e.g. COM19) or --from-bytes FILE")
            import serial
            ser = serial.Serial(a.port, a.baud, timeout=0.1)
            print(f"Listening on {a.port} @ {a.baud} 8N1, DT frames (0xA8, 8 bytes) for {a.seconds:g} s")
            t0 = time.time()
            try:
                while time.time() - t0 < a.seconds:
                    emit(fr.feed(ser.read(max(1, ser.in_waiting))))
            except KeyboardInterrupt:
                pass
            ser.close()
    print(f"{n} DT records -> {a.out}   (resyncs {fr.resyncs}, CRC errors while locked {fr.crc_errors}, "
          f"stream segments {fr.seg})")
    print("records per period setting (sel): " + ", ".join(f"{k}: {v}" for k, v in sorted(sels.items())))
    if n == 0:
        print("NO DT RECORDS: is sw_src = 00 (T2 down, U1 down) and is this a DT_MODE bitstream?")
        sys.exit(1)


if __name__ == "__main__":
    main()
