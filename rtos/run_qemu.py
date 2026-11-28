#!/usr/bin/env python3
"""run_qemu.py - run the RTOS ELF on the QEMU model (-M brv32p) and type into its UART.

  rtos/run_qemu.py <elf> <outdir> [text]      text defaults to RTOS; env QEMU = the qemu-system-riscv32 binary

The harness types the first character when the demo prints "[ctl] ready", and each next one when the demo has
printed the "[rx] byte n" line for the one before: the guest's virtual time runs ahead of the host's, so typing on
a host timer would not be in step with the guest. Writes <outdir>/qemu.uart. Exit status: QEMU's (0 = PASS).
"""
import os, subprocess, sys, threading, time

elf, out = sys.argv[1], sys.argv[2]
text = sys.argv[3] if len(sys.argv) > 3 else "RTOS"
qemu = os.environ.get("QEMU", os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..",
                      "QEMU_BRV32P", "build", "qemu", "qemu-system-riscv32"))
os.makedirs(out, exist_ok=True)
p = subprocess.Popen([qemu, "-M", "brv32p", "-cpu", "brv32p", "-display", "none", "-monitor", "none", "-serial", "stdio",
                      "-no-reboot", "-icount", "shift=3", "-kernel", elf],
                     stdin=subprocess.PIPE, stdout=subprocess.PIPE)
sent = 0
buf = b""
lines = []
deadline = time.time() + float(os.environ.get("QEMU_TIMEOUT", "120"))
timer = threading.Timer(float(os.environ.get("QEMU_TIMEOUT", "120")), p.kill)
timer.start()
def send():
    global sent
    if sent < len(text):
        p.stdin.write(text[sent].encode()); p.stdin.flush(); sent += 1
while True:
    c = p.stdout.read(1)
    if not c:
        break
    buf += c
    if c == b"\n":
        line = buf.decode("latin-1").rstrip("\n"); buf = b""; lines.append(line)
        if line.startswith("[ctl] ready"):
            send()
        elif line.startswith("[rx] byte"):
            send()
rc = p.wait()
timer.cancel()
with open(os.path.join(out, "qemu.uart"), "w") as f:
    f.write("\n".join(lines) + ("\n" if lines else ""))
print("QEMU exit status", rc)
sys.exit(rc)
