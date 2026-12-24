# A flat, matte X-Ray bump pair (4x4 DXT5, header of ed\ed_dummy_bump) for a texture whose bump is missing.
# _bump : R = gloss (shader: gloss = R^2), G = normal z, B = normal y, A = normal x
# _bump#: RGB = normal error (normal = bump.AGB... + bump#.RGB - 1), A = height
# Values chosen so that x = A + E.r - 255 ~ 0, y = B + E.g - 255 ~ 0, z > 0, gloss ~ 11/255 as the real hand bumps
import struct, sys
header = open(sys.argv[1], 'rb').read()[:128]
assert header[:4] == b'DDS ' and header[84:88] == b'DXT5'
def c565(r5, g6, b5): return (r5 << 11) | (g6 << 5) | b5
def block(a, c0, c1, idx):
    alpha = bytes([a, a]) + b'\0' * 6                 # both endpoints = a, all indices 0
    bits = 0
    for k in range(16): bits |= idx << (2 * k)
    return alpha + struct.pack('<HHI', c0, c1, bits)
# _bump: color0 R5=2, color1 R5=1 -> index 3 = (c0 + 2*c1)/3 -> R ~ 11; G6=63 (255), B5=16 (131.6); A = 123
bump = block(123, c565(2, 63, 16), c565(1, 63, 16), 3)
# _bump#: R5=16 (131.6) -> x = 123 + 131.6 - 255 ~ 0; G6=31 (125.5) -> y = 131.6 + 125.5 - 255 ~ +2; B5=16 -> z = 131.6
# height A = 127 (real hand bump# mean)
bumpx = block(127, c565(16, 31, 16), c565(16, 31, 16), 0)
open(sys.argv[2], 'wb').write(header + bump)
open(sys.argv[3], 'wb').write(header + bumpx)
