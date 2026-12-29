{ pkgs, ... }:

let
  pyEnv = pkgs.python3.withPackages (ps: [ ps.evdev ]);

  autoclickerDaemon = pkgs.writeShellScript "autoclicker-daemon" ''
    exec ${pyEnv}/bin/python3 - "$@" <<'PY'
import contextlib
import selectors
import signal
import sys
import time
from evdev import InputDevice, UInput, ecodes, list_devices

VIRTUAL_NAME = "autoclicker-virtual-mouse"
CPS = 20
HOLD = 0.015
RELEASE = max(0.005, (1.0 / CPS) - HOLD)

SIDE_BTN = ecodes.BTN_SIDE
BTNS = (ecodes.BTN_LEFT, ecodes.BTN_RIGHT)

running = True


def stop(_signum, _frame):
    global running
    running = False


signal.signal(signal.SIGTERM, stop)
signal.signal(signal.SIGINT, stop)


def open_physical_mice():
    devices = []
    for path in list_devices():
        try:
            dev = InputDevice(path)
        except OSError:
            continue
        caps = dev.capabilities().get(ecodes.EV_KEY, [])
        if dev.name != VIRTUAL_NAME and SIDE_BTN in caps and all(b in caps for b in BTNS):
            devices.append(dev)
        else:
            dev.close()
    return devices


def main():
    devices = open_physical_mice()
    if not devices:
        sys.stderr.write("autoclicker: no physical mouse with BTN_SIDE found\n")
        return 1

    # Grabbing the physical mouse while armed lets UInput be the sole pointer on the
    # Wayland seat so physically held LMB/RMB do not mask virtual clicks via refcounting.
    ui = UInput.from_device(*devices, name=VIRTUAL_NAME)
    sel = selectors.DefaultSelector()

    def emit(btn, val):
        ui.write(ecodes.EV_KEY, btn, val)
        ui.syn()

    def release(btn):
        emit(btn, 0)

    def cleanup(click_btn=None, fwd=()):
        if click_btn is not None:
            release(click_btn)
        for btn in list(fwd):
            release(btn)
        for dev in devices:
            with contextlib.suppress(OSError):
                dev.ungrab()
            with contextlib.suppress(OSError):
                dev.close()
        sel.close()
        ui.close()

    try:
        for dev in devices:
            dev.grab()
            sel.register(dev, selectors.EVENT_READ)
    except OSError as exc:
        sys.stderr.write(f"autoclicker: failed to grab mouse: {exc}\n")
        cleanup()
        return 1

    side_down = False
    down = set()
    fwd = set()
    click_btn = None
    next_edge = 0.0

    def target():
        if not side_down:
            return None
        return next((b for b in BTNS if b in down), None)

    try:
        while running:
            active = target()
            timeout = 0.5 if active is None else max(0.0, next_edge - time.monotonic())

            for key, _ in sel.select(timeout=timeout):
                dev = key.fileobj
                try:
                    for ev in dev.read():
                        if ev.type == ecodes.EV_KEY and ev.code == SIDE_BTN:
                            if ev.value == 1:
                                side_down = True
                                for btn in list(fwd):
                                    release(btn)
                                    fwd.discard(btn)
                            elif ev.value == 0:
                                side_down = False
                                if click_btn is not None:
                                    release(click_btn)
                                    click_btn = None
                                next_edge = 0.0
                            continue

                        if ev.type == ecodes.EV_KEY and ev.code in BTNS:
                            if ev.value == 1:
                                down.add(ev.code)
                            elif ev.value == 0:
                                down.discard(ev.code)
                            if side_down:
                                if ev.value == 0 and click_btn == ev.code:
                                    release(click_btn)
                                    click_btn = None
                                continue
                            if ev.value == 1:
                                fwd.add(ev.code)
                            elif ev.value == 0:
                                fwd.discard(ev.code)

                        ui.write_event(ev)
                except OSError:
                    sel.unregister(dev)
                    with contextlib.suppress(OSError):
                        dev.ungrab()
                    dev.close()

            if not running:
                break

            active = target()
            if active is None:
                if click_btn is not None:
                    release(click_btn)
                    click_btn = None
                next_edge = 0.0
                continue

            if click_btn is not None and click_btn != active:
                release(click_btn)
                click_btn = None
                next_edge = 0.0

            now = time.monotonic()
            if click_btn is None and now >= next_edge:
                emit(active, 1)
                click_btn = active
                next_edge = now + HOLD
            elif click_btn is not None and now >= next_edge:
                release(click_btn)
                click_btn = None
                next_edge = now + RELEASE
    finally:
        cleanup(click_btn, fwd)

    return 0


sys.exit(main())
PY
  '';

  autoclickerToggle = pkgs.writeShellScriptBin "autoclicker" ''
    set -euo pipefail
    pid_file="''${XDG_RUNTIME_DIR:-/tmp}/autoclicker.pid"

    if [ -f "$pid_file" ]; then
      pid=$(<"$pid_file")
      if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        kill -TERM "$pid" 2>/dev/null || true
        rm -f "$pid_file"
        ${pkgs.procps}/bin/pkill -RTMIN+16 waybar 2>/dev/null || true
        ${pkgs.dunst}/bin/dunstify -a "autoclicker" -r 2596 -u low -t 1800 "AUTOCLICKER" "OFF"
        exit 0
      fi
      rm -f "$pid_file"
    fi

    if [ ! -w /dev/uinput ]; then
      ${pkgs.dunst}/bin/dunstify -a "autoclicker" -r 2596 -u critical -t 4000 "AUTOCLICKER" "No permission on /dev/uinput (relog after rebuild)"
      exit 1
    fi

    ${pkgs.util-linux}/bin/setsid ${autoclickerDaemon} </dev/null >/dev/null 2>&1 &
    pid=$!
    sleep 0.15
    if kill -0 "$pid" 2>/dev/null; then
      printf '%s' "$pid" > "$pid_file"
      ${pkgs.procps}/bin/pkill -RTMIN+16 waybar 2>/dev/null || true
      ${pkgs.dunst}/bin/dunstify -a "autoclicker" -r 2596 -u normal -t 2000 "AUTOCLICKER" "ARMED (hold back + LMB/RMB)"
    else
      ${pkgs.dunst}/bin/dunstify -a "autoclicker" -r 2596 -u critical -t 4000 "AUTOCLICKER" "Failed to start (check mouse permissions)"
      exit 1
    fi
  '';
in
{
  home.packages = [ autoclickerToggle ];
}
