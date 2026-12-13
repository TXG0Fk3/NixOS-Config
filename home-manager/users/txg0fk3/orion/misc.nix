{ config, pkgs, ... }:

let
  discordEacRpc = pkgs.writers.writePython3 "discord-eac-rpc" { } ''
    import json
    import os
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


    def find_game():
        for e in os.scandir("/proc"):
            if not e.name.isdigit():
                continue
            try:
                raw = open(f"/proc/{e.name}/cmdline", "rb").read()
                cmd0 = raw.split(b"\x00", 1)[0].decode("utf-8", "ignore")
                exe = cmd0.replace("\\", "/").rsplit("/", 1)[-1].lower()
                if exe in GAMES:
                    st = os.stat(f"/proc/{e.name}")
                    return int(e.name), GAMES[exe], int(st.st_ctime)
            except OSError:
                pass


    while True:
        found = find_game()
        if found and sock is None and os.path.exists(path):
            pid, app_id, start = found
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
            except OSError:
                s.close()
        elif sock and (not found or found[0] != active_pid):
            sock.close()
            sock = active_pid = None
        time.sleep(15)
  '';
in
{
  systemd.user.services.discord-eac-rpc = {
    Unit = {
      Description = "Discord IPC presence bridge for EAC games";
      After = [
        "equibop.service"
        config.wayland.systemd.target
      ];
      PartOf = [ config.wayland.systemd.target ];
      ConditionEnvironment = "WAYLAND_DISPLAY";
    };
    Service = {
      ExecStart = "${discordEacRpc}";
      Restart = "on-failure";
      RestartSec = "5s";
    };
    Install.WantedBy = [ config.wayland.systemd.target ];
  };
}
