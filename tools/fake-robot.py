#!/usr/bin/env python3
"""Minimal FRC robot stand-in for testing a Driver Station without hardware.

Usage: fake-robot.py SECONDS LOGFILE   (then set the DS team number to 127.0.0.1)
"""
import socket, sys, time
dur = float(sys.argv[1]); log = open(sys.argv[2], "w")
rx = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); rx.bind(("127.0.0.1", 1110)); rx.settimeout(0.5)
tx = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
end = time.time() + dur; n = 0; last_ctrl = None; t0 = time.time()
while time.time() < end:
    try:
        d, (ip, _) = rx.recvfrom(2048)
    except socket.timeout:
        continue
    n += 1
    seq, ctrl = d[0:2], d[3]
    if ctrl != last_ctrl:
        mode = {0: "teleop", 1: "test", 2: "auto"}.get(ctrl & 3)
        print(f"t={time.time()-t0:6.1f}s ctrl=0x{ctrl:02x} enabled={bool(ctrl & 4)} mode={mode} estop={bool(ctrl & 0x80)}", file=log, flush=True)
        last_ctrl = ctrl
    # status: seq, comm ver, echoed control, trace (0x20 robot code | 0x10 roboRIO | mode bits), battery 12.5V, no date request
    trace = 0x30 | (0x02 if ctrl & 4 else 0x01)
    tx.sendto(seq + bytes([0x01, ctrl, trace, 12, 128, 0x00]), (ip, 1150))
print(f"received {n} control packets", file=log, flush=True)
