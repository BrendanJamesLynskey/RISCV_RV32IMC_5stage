"""Decoder for the STFT demo's USB stream (rtl/board/stft_wf.v; doc/stft_demo.md).
Frame: A5 5A, 12 header bytes, nbins level bytes, checksum = sum of everything after the sync bytes mod 256.
Header: seq, flags, hz (u16), cycles (u24), load %, clip (u16), nbins, peak bin."""
import struct

SYNC = b"\xA5\x5A"
FLAG_NAMES = ["xbrvdsp", "cqt", "tone", "chirp", "echo", "dropped", "marker", "testpattern"]


def parse_header(h):
    seq, flags, hz = struct.unpack("<BBH", h[0:4])
    cyc = h[4] | (h[5] << 8) | (h[6] << 16)
    load = h[7]
    clip, nbins, peak = struct.unpack("<HBB", h[8:12])
    return dict(seq=seq, flags=flags, flag_names=[n for i, n in enumerate(FLAG_NAMES) if flags >> i & 1],
                peak_hz=hz, cycles=cyc, load_pct=load, clip=clip, nbins=nbins, peak_bin=peak)


def frames(data):
    """Yield (header dict, list of level bytes) for every valid frame in a bytes object; bad checksums are skipped."""
    i = 0
    while True:
        i = data.find(SYNC, i)
        if i < 0 or i + 14 > len(data):
            return
        hdr = parse_header(data[i + 2:i + 14])
        n = hdr["nbins"] or 128
        end = i + 14 + n + 1
        if end > len(data):
            return
        body = data[i + 2:end - 1]
        if sum(body) & 0xFF == data[end - 1]:
            yield hdr, list(data[i + 14:i + 14 + n])
            i = end
        else:
            i += 2


def take(buf):
    """Streaming use: parse as many whole frames as buf (a bytearray) holds, remove what was used, return the frames.
    Bytes before the first sync are dropped; an incomplete frame stays in buf for the next call."""
    out = []
    while True:
        i = buf.find(SYNC)
        if i < 0:
            del buf[:max(0, len(buf) - 1)]
            return out
        if i > 0:
            del buf[:i]
        if len(buf) < 14:
            return out
        hdr = parse_header(bytes(buf[2:14]))
        n = hdr["nbins"] or 128
        end = 14 + n + 1
        if len(buf) < end:
            return out
        if sum(buf[2:end - 1]) & 0xFF == buf[end - 1]:
            out.append((hdr, list(buf[14:14 + n])))
            del buf[:end]
        else:
            del buf[:2]


def read_sim_stream(path):
    """The testbench's byte file: 'hh time' per line."""
    return bytes(int(l.split()[0], 16) for l in open(path) if l.strip())
