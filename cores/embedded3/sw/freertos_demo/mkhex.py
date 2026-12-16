import struct
import sys

src, even_path, odd_path, words = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
data = open(src, "rb").read()
if len(data) > words * 4:
    sys.exit(f"image too large: {len(data)} bytes > ROM {words * 4} bytes")
data = data + b"\x00" * (words * 4 - len(data))
w = struct.unpack("<%dI" % words, data)
with open(even_path, "w") as fe:
    fe.write("\n".join("%08x" % v for v in w[0::2]) + "\n")
with open(odd_path, "w") as fo:
    fo.write("\n".join("%08x" % v for v in w[1::2]) + "\n")
print(f"ROM image: {len(data.rstrip(bytes(1)))} bytes used of {words * 4} ({100.0 * len(data.rstrip(bytes(1))) / (words * 4):.1f}%)")
