# ML-KEM-512 key exchange over the UART: the board and a laptop

The interview demo's key-exchange stage. A laptop and the board agree a shared secret with ML-KEM-512 (FIPS 203)
over the board's USB-UART, in either direction, and print the SHA3-256 of the secret they each hold. The board times
KeyGen, Encaps and Decaps with its own cycle counter, for the reference C and for the Xbrvdsp build.

**What is done:** the board program, the host script, the protocol, and the whole exchange in simulation: Icarus
runs the board's top level (`rtl/board/nexys_a7_top.v`, the real UART RTL, the real core) with `host.py` on the other
end of the UART pins. **On the board (30 Nov 2026, Xbrvdsp build, 50 MHz, full `vivado_board.tcl` bitstream at main d9138f3):**
both directions agreed a shared secret with the laptop; the board's `ek` and `ct` equalled the model's; `--tamper`
gave implicit rejection equal to the model's `J(z || ct')`; `--selftest` was answered with a NAK for a bad CRC.
With `--seed 1` from a fresh load, the board's cycles were **KeyGen 1,289,817, Encaps 1,311,253, Decaps
1,397,493**, exactly equal to an Icarus simulation of the same RTL and firmware (and the secret hashes equal
the `6337605a...`/`f979bf40...` below). A run that follows other exchanges differs by up to a few hundred
cycles, because the predictor and caches start warm. The table below is an older simulation (before later core
changes); the reference-C build has not been run on the board.

**Constant time on the board (1 Dec 2026).** The same Xbrvdsp image, loaded afresh over JTAG before every run (cold
predictor and caches), `--direction board-keygen --seed N` with and without `--tamper` (one ciphertext byte, offset 100, XOR 0x5A),
for 6 keys: the board's Decaps took the same core cycles for the valid and the tampered ciphertext for every key (seed 1:
1,397,493, twice each way; seeds 2 to 6: 1,397,620, 1,397,767, 1,397,861, 1,397,909, 1,481,245), every valid run matched
and every tampered run was rejected with the model's J(z || ct'). The count changes with the key (the rejection sampling of the public matrix
A from its public seed; the check is in [constant_time.md](constant_time.md#on-the-board-1-dec-2026)), not with the
ciphertext. Reference-C build: not run on the board. Logs: [board_evidence/2026-12-01/](board_evidence/2026-12-01/); the 30 Nov cycle counts are in
[board_evidence/2026-11-30/d3_board_kem_seed1_cold_2026-11-30.json](board_evidence/2026-11-30/d3_board_kem_seed1_cold_2026-11-30.json).

| Where | What |
|---|---|
| `fpga/kem/kem_board.c` | the board program: UART frame handling and the three operations, timed with `mcycle` |
| `fpga/kem/build.sh` | builds `kem_ref` and `kem_ext` (same sources, flags and 128 KB link script as `tests/bench/run_kem.sh`) |
| `fpga/kem/host.py` | the laptop's side: protocol, the host's ML-KEM (the repo's `tests/bench/mlkem.py`), `--sim` and serial modes |
| `fpga/kem/tb_kem_uart.v`, `fpga/kem/sim.sh` | the testbench that plays the host on the UART pins from files, and its build |

## What the exchange shows

Two directions, each a full KEM round:

1. **Board KeyGen.** The host sends a 64-byte seed `d || z`. The board runs KeyGen and sends the 800-byte encapsulation
   key `ek`, keeping the decapsulation key. The host runs Encaps on `ek`, sends the 768-byte ciphertext `ct`; the
   board Decaps and answers with SHA3-256 of its shared secret. The host compares it with the hash of the secret
   its own Encaps produced.
2. **Host KeyGen.** The host runs KeyGen and sends `m || ek`. The board Encaps, answers `ct` and the hash of its
   secret. The host Decaps `ct` and compares hashes.

The host also checks the board's work against the model, not only against itself: the board's `ek` must equal the
model's KeyGen for the same seed, and the board's `ct` must equal the model's Encaps (these are deterministic given
the seeds). `--tamper` flips one ciphertext byte after Encaps (with a valid frame CRC): FIPS 203's implicit rejection
must then give a different secret, and the board's hash must equal the model's `J(z || ct')`; it prints that as a pass.

Only the hash of the shared secret ever crosses the wire. The seeds `d`, `z`, `m` come from the host (the board has
no entropy source, so a board-side KeyGen from a fixed seed would be a toy): this is a demonstration of the
arithmetic, the cycle cost and the protocol, not a deployment, and the host's randomness is `os.urandom` unless
`--seed` is given.

## The protocol

Every message, both ways, is one frame:

| Field | Bytes | Meaning |
|---|---|---|
| sync | 1 | `0xC3` |
| type | 1 | request or reply type |
| length | 2 | payload bytes, little endian |
| payload | 0 to 832 | |
| CRC | 2 | CRC-16/CCITT-FALSE (polynomial 0x1021, initial 0xFFFF) over type, length and payload, little endian |

The host is the master: one request, one reply.

| Request | Payload | Reply | Payload |
|---|---|---|---|
| `0x00` PING | none | `0x80` HELLO | build id (0 reference, 1 extension), protocol version (1) |
| `0x01` KEYGEN | `d \|\| z`, 64 | `0x81` EK | `ek`, 800 |
| `0x02` DECAPS | `ct`, 768 | `0x82` HASH | SHA3-256 of the secret, 32 |
| `0x03` ENCAPS | `m \|\| ek`, 832 | `0x83` CTHASH | `ct \|\| ` SHA3-256 of the secret, 800 |
| `0x04` TIMING | none | `0x84` CYCLES | build id, then KeyGen, Encaps, Decaps as u32 LE core cycles (`0xFFFFFFFF` if not run yet), 13 |
| any | | `0xFF` NAK | reason: 1 bad CRC, 2 unknown type, 3 bad length, 4 no key yet |

**Why it is framed, with a length and a checksum.** A UART detects only a bad stop bit. A flipped bit inside a
ciphertext is not an error to ML-KEM: Decaps happily returns a different, random-looking secret (implicit rejection
is designed to), and the demo would show two hashes that differ with no way to tell noise from an attack or a bug.
The CRC turns a corrupted frame into a NAK and a retry, so a hash mismatch means something else. The length lets the
frames differ in size (800-byte `ek`, 768-byte `ct`, 13-byte timings) with no end marker to escape in binary data.
The sync byte lets either side find the next frame start after noise or a half-sent frame. If a reply is lost, the
host sends zero bytes (more than the longest request), which finish any half-received request at the board (it sees
a bad CRC, answers NAK) and are skipped otherwise, drains the replies, and resends. `--inject-error` flips one bit
of the first request to show the NAK and retry; `--selftest` exercises the other error replies.

**Timing is the core's own.** The board reads `mcycle` before and after each operation, with the UART idle, so the
cycle counts do not depend on the baud rate and the simulation (fast baud) gives the same counts as the board
(115200 baud). The receive routine keeps up with a byte every 4340 core clocks (50 MHz at 115200 baud) with a wide
margin: a nibble-table CRC, about 120 clocks worst case measured in simulation from byte arrival to the core reading
it (the UART has a one-byte buffer, so a slower reader would lose bytes and hang a frame).

## Running it

Simulation (Icarus, one backend per run; about 5 to 10 minutes of wall clock per KEM operation, since Icarus runs
the core at a few thousand cycles per second):

```
fpga/kem/host.py --sim --backend ref --direction both --seed 1 --selftest --save fpga/kem/build/t_ref.json
fpga/kem/host.py --sim --backend ext --direction both --seed 1 --save fpga/kem/build/t_ext.json
fpga/kem/host.py --load fpga/kem/build/t_ref.json fpga/kem/build/t_ext.json --table
```

On the board: load `build/kem_ref.hex` or `kem_ext.hex` as the SRAM image the way
`doc/board_bringup.md` loads a program, then

```
fpga/kem/host.py --port /dev/serial/by-id/usb-Digilent_Digilent_USB_Device_210292AE3B73-if01-port0 --direction both
```

at 115200 baud (the board build's divisor; `host.py --baud` for another). `host.py` uses pyserial if it is installed
and plain termios if not. The board build is `board/sw/build.sh`'s link script with the same sources as the CI
ML-KEM run, so the two programs (reference and extension) differ only in the polynomial back end; to show them side
by side on the board, run each in turn and merge with `--save` and `--load ... --table`.

## Measured cycles (simulation)

Both builds, both directions, through the real UART RTL (a baud divisor of 15 instead of the board's 433, to keep
the run short; 50 MHz core clock), seeds from `--seed 1`. In all four exchanges the shared secrets matched end to
end (SHA3-256 of K: `6337605a...7688ec8a` for board KeyGen, `f979bf40...ddcd83ef` for host KeyGen, the same for both
builds), the board's `ek` equalled the model's KeyGen and its `ct` equalled the model's Encaps. Cycles are the board
program's own `mcycle` differences:

| ML-KEM-512, core cycles | reference C | Xbrvdsp ext | speed-up |
|---|---:|---:|---:|
| KeyGen | 1,438,189 | 1,293,115 | 1.11x |
| Encaps | 1,541,136 | 1,316,071 | 1.17x |
| Decaps | 1,724,384 | 1,403,373 | 1.23x |

At 50 MHz that is 29 ms, 31 ms and 34 ms per operation for the reference build and 26, 26 and 28 ms for the extension.
These agree with `doc/cpi_breakdown.md` (reference KeyGen 1,440,092 cycles measured by markers in `run_kem.sh`; this run
is 0.1 % lower) and are the whole operation including SHA-3, not only the polynomial arithmetic, which is why the
extension gains 11 to 23 % and not the kernel-level factors in `doc/dsp_extension.md`. The counts depend slightly on the
seed (rejection sampling in SampleNTT) and on the memory layout of the program (the data cache's conflicts), so a
different seed or a rebuilt image moves them by about 1 to 2 % in simulation (on the board, six seeds moved Decaps by 0.01 % to 6 %: the largest step is the extra Keccak work of one seed, `constant_time.md`).

Two more simulation runs (ext build, board KeyGen and Decaps): `--inject-error` flipped one bit of the KEYGEN request,
the board answered NAK (bad CRC), the host resent and the exchange went on; `--tamper` flipped a ciphertext byte
(with a valid CRC) and the board's hash differed from the honest one and equalled the model's `J(z || ct')`. The
`--selftest` error replies (unknown type, bad length, no key yet, bad CRC) all came back as designed on both builds.
The first version of the board program read uninitialised `.bss` (`crt.S` does not clear it, and the SRAM image holds
only text and data), which the simulation exposed as a DECAPS answered before any KeyGen: the program now sets its
state explicitly.

## Limits

- Seeds come from the host; no on-board entropy source. A real device would use a hardware random number generator.
- No authentication: nothing stops an attacker who sits on the line from swapping `ek` (the usual unauthenticated
  KEM caveat); the CRC is for accidents, not adversaries.
- The reference and extension builds are separate programs on the board (one backend per image), not one program
  with both; the side-by-side table merges two runs.
- The D1 dashboard (the D-cache-bound profile while ML-KEM runs) is the performance-dashboard branch's work and is
  not wired here.
