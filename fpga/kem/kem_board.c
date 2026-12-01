/*
 * kem_board.c — ML-KEM-512 over the UART: the board's side of the key exchange with the laptop.
 *
 * The host is the master: it sends a request frame, the board does the work and answers with one frame.
 * The framing (doc/kem_demo.md) is
 *
 *     0xC3 | type | len (2 bytes, little endian) | payload | CRC-16/CCITT-FALSE of type..payload (2 bytes, LE)
 *
 * Requests:  0x00 PING                         -> 0x80 HELLO  (build id, version)
 *            0x01 KEYGEN  d || z (64)          -> 0x81 EK     (the 800-byte encapsulation key); dk stays here
 *            0x02 DECAPS  ct (768)             -> 0x82 HASH   (SHA3-256 of the shared secret, 32 bytes)
 *            0x03 ENCAPS  m (32) || ek (800)   -> 0x83 CTHASH (ct (768) || SHA3-256 of the shared secret (32))
 *            0x04 TIMING                       -> 0x84 CYCLES (build id, then KeyGen, Encaps, Decaps in core cycles,
 *                                                 u32 LE each; 0xFFFFFFFF where that operation has not run yet)
 * Any request that cannot be served is answered 0xFF NAK with one byte of reason (1 bad CRC, 2 unknown type,
 * 3 bad length, 4 no key yet).
 *
 * The shared secret never leaves the board: only its SHA3-256 does (what both sides compare). The seeds d, z
 * and m come from the host because the board has no entropy source: a demo, not a deployment, and
 * doc/kem_demo.md says so.
 *
 * Each operation is timed with the core's own mcycle (read before and after, UART idle), so the cycle counts
 * do not depend on the baud rate. Built twice by build.sh: with the reference arithmetic (kem_ref) and with
 * the Xbrvdsp kernels (kem_ext, -DMLKEM_EXT); the build id in HELLO and CYCLES says which.
 */
#include <stdint.h>
#include "keccak.h"
#include "kem_data.h"

#define GPIO_BASE   0x20000000u
#define UART_BASE   0x20000100u
#define GPIO_OUT    (*(volatile uint32_t *)(GPIO_BASE + 0x00))
#define GPIO_DIR    (*(volatile uint32_t *)(GPIO_BASE + 0x08))
/* the running-demo code on the 7-segment display: two ASCII characters, see doc/board_bringup.md */
#define DEMO_CODE(a, b) (*(volatile uint32_t *)0x20000410u = ((uint32_t)(a) << 8) | (uint32_t)(b))
#define UART_TX     (*(volatile uint32_t *)(UART_BASE + 0x00))
#define UART_RX     (*(volatile uint32_t *)(UART_BASE + 0x04))
#define UART_STATUS (*(volatile uint32_t *)(UART_BASE + 0x08))   /* bit 0 tx busy, bit 1 rx valid, bit 2 rx overrun */

#ifdef MLKEM_EXT
#define BUILD_ID 1
#else
#define BUILD_ID 0
#endif

#define SYNC 0xC3
#define T_PING 0x00
#define T_KEYGEN 0x01
#define T_DECAPS 0x02
#define T_ENCAPS 0x03
#define T_TIMING 0x04
#define R_HELLO 0x80
#define R_EK 0x81
#define R_HASH 0x82
#define R_CTHASH 0x83
#define R_CYCLES 0x84
#define R_NAK 0xFF
#define E_CRC 1
#define E_TYPE 2
#define E_LEN 3
#define E_NOKEY 4

void kem_keygen(uint8_t *ek, uint8_t *dk, const uint8_t *d, const uint8_t *z);
void kem_encaps(uint8_t *key, uint8_t *c, const uint8_t *ek, const uint8_t *m);
void kem_decaps(uint8_t *key, const uint8_t *dk, const uint8_t *c);

static inline uint32_t rd_cycle(void) { uint32_t v; __asm__ volatile ("csrr %0, mcycle" : "=r"(v)); return v; }

static uint8_t  rx[32 + KEM_EK_BYTES];              /* the largest request: ENCAPS, m || ek */
static uint8_t  ek[KEM_EK_BYTES], dk[KEM_DK_BYTES], out[KEM_CT_BYTES + 32], key[32];
static uint32_t cyc[3];
static int      have_key;

static uint8_t get_byte(void) { while (!(UART_STATUS & 2)) ; return (uint8_t)UART_RX; }
static void put_byte(uint8_t c) { while (UART_STATUS & 1) ; UART_TX = c; }

/* CRC-16/CCITT-FALSE, a nibble at a time: fast enough to keep up with a byte arriving every 160 core clocks in the
   simulation (a 16-entry table, 32 bytes), and at 115200 baud (4340 clocks a byte) with a wide margin. */
static const uint16_t crc_tab[16] = {
  0x0000, 0x1021, 0x2042, 0x3063, 0x4084, 0x50A5, 0x60C6, 0x70E7,
  0x8108, 0x9129, 0xA14A, 0xB16B, 0xC18C, 0xD1AD, 0xE1CE, 0xF1EF };

static uint16_t crc_add(uint16_t crc, uint8_t b)
{
  crc = (uint16_t)((crc << 4) ^ crc_tab[((crc >> 12) ^ (b >> 4)) & 15]);
  crc = (uint16_t)((crc << 4) ^ crc_tab[((crc >> 12) ^ b) & 15]);
  return crc;
}

static void send(uint8_t type, const uint8_t *p, unsigned n)
{
  uint16_t crc = 0xFFFF;
  uint8_t hdr[3] = { type, (uint8_t)n, (uint8_t)(n >> 8) };
  put_byte(SYNC);
  for (int i = 0; i < 3; i++) { crc = crc_add(crc, hdr[i]); put_byte(hdr[i]); }
  for (unsigned i = 0; i < n; i++) { crc = crc_add(crc, p[i]); put_byte(p[i]); }
  put_byte((uint8_t)crc);
  put_byte((uint8_t)(crc >> 8));
}

static void nak(uint8_t why) { send(R_NAK, &why, 1); }
static void put_u32(uint8_t *p, uint32_t v) { for (int i = 0; i < 4; i++) p[i] = (uint8_t)(v >> (8 * i)); }

/* Read one frame: wait for SYNC (anything else before it is skipped), then the header, the payload and the CRC.
   Returns the type, -1 (CRC wrong: the whole frame has been consumed) or -2 (length too large: the payload is
   not read, so the host must let the line go quiet and resend; host.py does). */
static int recv(unsigned *len)
{
  uint16_t crc = 0xFFFF;
  while (get_byte() != SYNC) ;
  uint8_t type = get_byte(), lo = get_byte(), hi = get_byte();
  unsigned n = lo | ((unsigned)hi << 8);
  crc = crc_add(crc_add(crc_add(crc, type), lo), hi);
  if (n > sizeof rx) return -2;
  for (unsigned i = 0; i < n; i++) { rx[i] = get_byte(); crc = crc_add(crc, rx[i]); }
  uint16_t got = get_byte();
  got |= (uint16_t)get_byte() << 8;
  *len = n;
  return got == crc ? type : -1;
}

int main(void)
{
  /* crt.S does not clear .bss and the SRAM image holds only text and data: set the state explicitly */
  have_key = 0;
  cyc[0] = cyc[1] = cyc[2] = 0xFFFFFFFFu;
  DEMO_CODE('d', '3');
  GPIO_DIR = 0xFFFFFFFFu;
  GPIO_OUT = 0xCE00u << 16 | 0x0001u;                     /* display "ce00": the KEM program is up */
  uint8_t hello[2] = { BUILD_ID, 1 };
  send(R_HELLO, hello, 2);
  for (;;) {
    unsigned n = 0;
    int type = recv(&n);
    if (type == -1) { nak(E_CRC); continue; }
    if (type == -2) { nak(E_LEN); continue; }
    switch (type) {
    case T_PING:
      send(R_HELLO, hello, 2);
      break;
    case T_KEYGEN: {
      if (n != 64) { nak(E_LEN); break; }
      uint32_t t0 = rd_cycle();
      kem_keygen(ek, dk, rx, rx + 32);
      cyc[0] = rd_cycle() - t0;
      have_key = 1;
      send(R_EK, ek, KEM_EK_BYTES);
      break;
    }
    case T_DECAPS: {
      if (n != KEM_CT_BYTES) { nak(E_LEN); break; }
      if (!have_key) { nak(E_NOKEY); break; }
      uint32_t t0 = rd_cycle();
      kem_decaps(key, dk, rx);
      cyc[2] = rd_cycle() - t0;
      sha3_256(out, key, 32);
      send(R_HASH, out, 32);
      break;
    }
    case T_ENCAPS: {
      if (n != 32 + KEM_EK_BYTES) { nak(E_LEN); break; }
      uint32_t t0 = rd_cycle();
      kem_encaps(key, out, rx + 32, rx);
      cyc[1] = rd_cycle() - t0;
      sha3_256(out + KEM_CT_BYTES, key, 32);
      send(R_CTHASH, out, KEM_CT_BYTES + 32);
      break;
    }
    case T_TIMING: {
      uint8_t b[13];
      b[0] = BUILD_ID;
      for (int i = 0; i < 3; i++) put_u32(b + 1 + 4 * i, cyc[i]);
      send(R_CYCLES, b, 13);
      break;
    }
    default:
      nak(E_TYPE);
    }
    GPIO_OUT = ((cyc[2] & 0xFFFFu) << 16) | 0x00FFu;       /* the last Decaps's cycles, low 16 bits, on the display */
  }
}
