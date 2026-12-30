{ config, pkgs, ... }:

let
  discordCustomRpc = pkgs.writers.writePython3 "discord-custom-rpc" { } ''
    import json
    import os
    import select
    import socket
    import struct
    import time
    import uuid

    GAMES = {
        "fortniteclient-win64-shipping.exe": "1402418703554842694",
    }
    runtime = os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
    path = os.path.join(runtime, "discord-ipc-0")
    sock = active_pid = None


    def send(s, op, payload):
        data = json.dumps(payload).encode()
        s.sendall(struct.pack("<II", op, len(data)) + data)
        hdr = s.recv(8)
        if len(hdr) < 8:
            raise EOFError
        n = struct.unpack("<II", hdr)[1]
        if n:
            s.recv(n)


    def is_alive(s):
        try:
            r, _, _ = select.select([s], [], [], 0)
            if r:
                return bool(s.recv(4096))
            return True
        except OSError:
            return False


    def find_game():
        for e in os.scandir("/proc"):
            if not e.name.isdigit():
                continue
            try:
                with open(f"/proc/{e.name}/cmdline", "rb") as f:
                    raw = f.read()
                cmd0 = raw.split(b"\x00", 1)[0].decode("utf-8", "ignore")
                exe = cmd0.replace("\\", "/").rsplit("/", 1)[-1].lower()
                if exe in GAMES:
                    st = os.stat(f"/proc/{e.name}")
                    return int(e.name), GAMES[exe], int(st.st_ctime)
            except OSError:
                pass


    while True:
        found = find_game()
        if sock is not None and (
            not found or found[0] != active_pid or not is_alive(sock)
        ):
            sock.close()
            sock = active_pid = None
        if found and sock is None and os.path.exists(path):
            pid, app_id, start = found
            s = None
            try:
                s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                s.settimeout(5)
                s.connect(path)
                send(s, 0, {"v": 1, "client_id": app_id})
                send(s, 1, {
                    "cmd": "SET_ACTIVITY",
                    "args": {
                        "pid": pid,
                        "activity": {"timestamps": {"start": start}},
                    },
                    "nonce": str(uuid.uuid4()),
                })
                sock, active_pid = s, pid
            except (OSError, EOFError):
                if s is not None:
                    s.close()
        time.sleep(15)
  '';
in
{
  systemd.user.services.discord-custom-rpc = {
    Unit = {
      Description = "Custom Discord IPC presence bridge for games";
      After = [
        "equibop.service"
        config.wayland.systemd.target
      ];
      PartOf = [ config.wayland.systemd.target ];
      ConditionEnvironment = "WAYLAND_DISPLAY";
    };
    Service = {
      ExecStart = "${discordCustomRpc}";
      Restart = "on-failure";
      RestartSec = "5s";
    };
    Install.WantedBy = [ config.wayland.systemd.target ];
  };
}
