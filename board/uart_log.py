#!/usr/bin/env python3
"""uart_log.py — read the board's UART for N seconds and print it: board/uart_log.py [seconds] [port]"""
import sys, time, serial
secs = float(sys.argv[1]) if len(sys.argv) > 1 else 10
port = sys.argv[2] if len(sys.argv) > 2 else "/dev/serial/by-id/usb-Digilent_Digilent_USB_Device_210292AE3B73-if01-port0"
s = serial.Serial(port, 115200, timeout=0.2)
end = time.time() + secs
while time.time() < end:
    d = s.read(256)
    if d:
        sys.stdout.write(d.decode("latin-1")); sys.stdout.flush()
