#!/usr/bin/env python3
import sys, time, threading, glob, os
try:
    import serial
    from serial.tools import list_ports
except ImportError:
    print("pyserial not installed. Run: python3 -m pip install pyserial", file=sys.stderr)
    sys.exit(1)

BAUD = 9600
BREAK_INTERVAL_SEC = 0.25         # how often to send break
BREAK_DURATION_SEC = 0.25         # length of each break (POSIX: multiples of ~0.25s)
EXCLUDE_HINTS = ("Bluetooth", "cu.", "tty.Bluetooth")  # skip junk devices

def pick_port(cli_arg: str | None) -> str:
    if cli_arg:
        return cli_arg
    # Prefer real USB serial devices
    candidates = []
    # Use list_ports if available for nicer descriptions
    for p in list_ports.comports():
        if p.device and all(h not in (p.device or "") and h not in (p.description or "") for h in EXCLUDE_HINTS):
            if "usb" in p.device.lower() or "usb" in (p.description or "").lower():
                candidates.append(p.device)

    # Fallback globs
    if not candidates:
        patterns = [
            "/dev/tty.usbserial*",
            "/dev/tty.usbmodem*",
            "/dev/tty.SLAB_USBtoUART*",
            "/dev/tty.usb*",
            "/dev/tty.*",  # last resort
        ]
        for pat in patterns:
            for dev in glob.glob(pat):
                if any(h in dev for h in EXCLUDE_HINTS):
                    continue
                candidates.append(dev)

    # Deduplicate while preserving order
    seen = set()
    uniq = [c for c in candidates if not (c in seen or seen.add(c))]
    if not uniq:
        print("No USB serial device found. Plug it in, or specify a path like /dev/tty.usbserial-XXXX", file=sys.stderr)
        sys.exit(2)
    return uniq[0]

def reader_thread(ser: serial.Serial):
    # Read raw bytes and print safely
    while True:
        try:
            data = ser.read(ser.in_waiting or 1)
            if data:
                try:
                    sys.stdout.write(data.decode("utf-8", errors="replace"))
                    sys.stdout.flush()
                except Exception:
                    # last-ditch: hex dump non-unicode chaos
                    sys.stdout.write(" ".join(f"{b:02x}" for b in data) + "\n")
                    sys.stdout.flush()
        except serial.SerialException as e:
            print(f"\n[serial error] {e}", file=sys.stderr)
            break
        except Exception as e:
            print(f"\n[reader err] {e}", file=sys.stderr)
            break

def main():
    dev = pick_port(sys.argv[1] if len(sys.argv) > 1 else None)
    print(f"Using {dev} @ {BAUD} baud. Ctrl+C to stop.")
    try:
        ser = serial.Serial(
            dev,
            BAUD,
            bytesize=serial.EIGHTBITS,
            parity=serial.PARITY_NONE,
            stopbits=serial.STOPBITS_ONE,
            timeout=0.05,
            write_timeout=0.5,
            xonxoff=False,
            rtscts=False,
            dsrdtr=False,
        )
    except serial.SerialException as e:
        print(f"Failed to open {dev}: {e}", file=sys.stderr)
        sys.exit(3)

    t = threading.Thread(target=reader_thread, args=(ser,), daemon=True)
    t.start()

    try:
        # Continuous BREAK spam while we print incoming bytes
        while True:
            # POSIX note: send_break(duration) often uses 0.25s units under the hood
            ser.send_break(duration=BREAK_DURATION_SEC)
            time.sleep(BREAK_INTERVAL_SEC)
    except KeyboardInterrupt:
        pass
    finally:
        try:
            ser.close()
        except Exception:
            pass
        print("\nClosed.")

if __name__ == "__main__":
    # Be a decent program for once
    if os.name != "posix":
        print("This is meant for macOS/Unix. On Windows, COM ports need a tweak.", file=sys.stderr)
    main()
