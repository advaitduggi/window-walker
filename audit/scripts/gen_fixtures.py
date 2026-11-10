#!/usr/bin/env python3 -I
"""Generates hostile / malformed GIF fixtures into the directory given as argv[1] (never into ~/.window-walker)."""
import struct, sys, os
out = sys.argv[1]; os.makedirs(out, exist_ok=True)
def gif(w, h, frames, delay_cs=10, fw=1, fh=1):
    hdr = b'GIF89a' + struct.pack('<HHBBB', w, h, 0x80, 0, 0) + bytes([0,0,0, 255,255,255])
    body = b''
    # minimal LZW for fw*fh pixels of index 0 (clear, then pixels, end) with min code size 2 (3-bit codes)
    n = fw * fh
    # build codes: clear=4, then n x '0' index codes, end=5 (no table growth beyond: acceptable for tiny n)
    codes = [4] + [0]*min(n, 1) + [5]
    bits = ''.join(format(c, '03b')[::-1] for c in codes)
    bits += '0' * (-len(bits) % 8)
    data = bytes(int(bits[i:i+8][::-1], 2) for i in range(0, len(bits), 8))
    for _ in range(frames):
        body += b'\x21\xf9\x04\x09' + struct.pack('<H', delay_cs) + b'\x00\x00'
        body += b'\x2c' + struct.pack('<HHHHB', 0, 0, fw, fh, 0) + b'\x02' + bytes([len(data)]) + data + b'\x00'
    return hdr + body + b'\x3b'
files = {
 'empty.gif': b'',
 'garbage.gif': os.urandom(4096),
 'png_named_gif.gif': bytes.fromhex('89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000d49444154789c6360000002000001e221bc330000000049454e44ae426082'),
 'bomb_canvas_65535sq_1frame.gif': gif(65535, 65535, 1),
 'bomb_canvas_30000sq_2frames.gif': gif(30000, 30000, 2),
 'bomb_5000frames_small.gif': gif(64, 64, 5000),
 'bomb_20000frames_tiny.gif': gif(16, 16, 20000),
 'zero_delay_10ms.gif': gif(32, 32, 4, delay_cs=0),
 'delay_1cs.gif': gif(32, 32, 4, delay_cs=1),
}
for k, v in files.items():
    open(os.path.join(out, k), 'wb').write(v)
src = os.path.expanduser('~/.window-walker/sprites/Berkserk/Guts Aura.gif')
if os.path.exists(src):
    d = open(src, 'rb').read(); open(os.path.join(out, 'truncated_half.gif'), 'wb').write(d[:len(d)//2])
    open(os.path.join(out, 'truncated_header_only.gif'), 'wb').write(d[:20])
print('\n'.join(sorted(os.listdir(out))))
