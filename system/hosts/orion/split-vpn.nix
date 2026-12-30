{ pkgs, ... }:

let
  splitVpnCtl = pkgs.writers.writePython3Bin "split-vpn-ctl" { doCheck = false; } ''
    import contextlib
    import fcntl
    import ipaddress
    import json
    import os
    from pathlib import Path
    import re
    import subprocess
    import sys
    import tempfile
    import textwrap

    IP_BIN = "${pkgs.iproute2}/bin/ip"
    WG_BIN = "${pkgs.wireguard-tools}/bin/wg"
    NFT_BIN = "${pkgs.nftables}/bin/nft"
    SS_BIN = "${pkgs.iproute2}/bin/ss"

    IFACE = "wg-split"
    TABLE = "51820"
    RULE_PREF = "5182"
    MARK = "0x51820"
    WG_FWMARK = "0x51821"
    CONF_SRC = "/run/secrets/proton-wg-conf"
    STATE_DIR = "/run/split-vpn"
    CGROUPS_FILE = "/run/split-vpn/cgroups.json"
    LOCK_FILE = "/run/split-vpn.lock"

    STRIP_KEYS = {
        "address", "dns", "mtu", "table",
        "preup", "postup", "predown", "postdown", "saveconfig",
    }
    BROAD_TAIL = {
        "session.slice", "app.slice", "app-graphical.slice",
        "init.scope", "wayland-wm@hyprland.desktop.service",
    }
    LOCAL_NETS = tuple(
        ipaddress.ip_network(net)
        for net in (
            "127.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10",
            "169.254.0.0/16", "::1/128", "fe80::/10", "fc00::/7",
        )
    )


    def run(cmd, check=True, input_text=None):
        return subprocess.run(cmd, input=input_text, text=True, capture_output=True, check=check)


    def write_atomic(path, content, mode):
        os.makedirs(STATE_DIR, mode=0o755, exist_ok=True)
        fd, tmp_path = tempfile.mkstemp(dir=STATE_DIR, prefix=".tmp-")
        try:
            os.fchmod(fd, mode)
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                f.write(content)
            os.replace(tmp_path, path)
        except Exception:
            with contextlib.suppress(OSError):
                os.unlink(tmp_path)
            raise


    def sanitize_label(label, fallback):
        cleaned = re.sub(r"[\x00-\x1f\x7f]+", " ", label).strip()[:64]
        return cleaned or fallback


    def parse_wg_conf():
        if not os.path.isfile(CONF_SRC):
            raise RuntimeError(
                f"Missing {CONF_SRC} (create secrets/orion.yaml with sops and rebuild)"
            )
        raw = Path(CONF_SRC).read_text(encoding="utf-8")
        if not raw.strip():
            raise RuntimeError(f"{CONF_SRC} is empty")

        addresses, mtu, out_lines = [], 1420, []
        section, has_fwmark, has_keepalive = None, False, False

        def finish_section():
            if section == "interface" and not has_fwmark:
                out_lines.append(f"FwMark = {WG_FWMARK}")
            elif section == "peer" and not has_keepalive:
                out_lines.append("PersistentKeepalive = 25")

        for line in raw.splitlines():
            stripped = line.strip()
            if not stripped or stripped.startswith("#"):
                continue
            if stripped.startswith("[") and stripped.endswith("]"):
                finish_section()
                section = stripped[1:-1].strip().lower()
                if section == "peer":
                    has_keepalive = False
                out_lines.append(stripped)
                continue
            if "=" not in stripped:
                continue

            key, val = stripped.split("=", 1)
            k_norm, v_norm = key.strip().lower(), val.strip()
            if k_norm == "address":
                addresses.extend(c.strip() for c in v_norm.split(",") if c.strip())
                continue
            if k_norm == "mtu":
                with contextlib.suppress(ValueError):
                    mtu = int(v_norm)
                continue
            if k_norm in STRIP_KEYS:
                continue
            if section == "interface" and k_norm == "fwmark":
                out_lines.append(f"FwMark = {WG_FWMARK}")
                has_fwmark = True
                continue
            if section == "peer" and k_norm == "persistentkeepalive":
                has_keepalive = True
            out_lines.append(f"{key.strip()} = {v_norm}")

        finish_section()
        if not addresses:
            raise RuntimeError(f"No Address found in {CONF_SRC}")

        return addresses, mtu, any(":" in a for a in addresses), "\n".join(out_lines) + "\n"


    def load_cgroups():
        if not os.path.isfile(CGROUPS_FILE):
            return []
        with contextlib.suppress(OSError, json.JSONDecodeError):
            data = json.loads(Path(CGROUPS_FILE).read_text(encoding="utf-8"))
            if isinstance(data, list):
                return [
                    e for e in data
                    if isinstance(e, dict) and isinstance(e.get("cgroup"), str)
                ]
        return []


    def prune_entries(entries):
        return [e for e in entries if os.path.isdir(os.path.join("/sys/fs/cgroup", e["cgroup"]))]


    def resolve_pid_cgroup(pid):
        proc_dir = f"/proc/{pid}"
        cgroup_file = f"{proc_dir}/cgroup"
        if not os.path.isfile(cgroup_file):
            raise RuntimeError(f"Process {pid} no longer exists")

        sudo_uid = os.environ.get("SUDO_UID", "")
        if sudo_uid.isdigit():
            uid = int(sudo_uid)
            if os.stat(proc_dir).st_uid != uid:
                raise RuntimeError(f"Refusing PID {pid}: not owned by caller UID {uid}")
            expected_prefix = f"user.slice/user-{uid}.slice/user@{uid}.service/"
        else:
            expected_prefix = "user.slice/"

        rel = next(
            (line[3:].strip().lstrip("/") for line in Path(cgroup_file).read_text(encoding="utf-8").splitlines() if line.startswith("0::")),
            None,
        )
        if not rel or any(ch in rel for ch in ("\n", "\r", "\0")) or ".." in rel.split("/"):
            raise RuntimeError(f"Invalid or missing cgroup v2 for PID {pid}")
        if not os.path.isdir(os.path.join("/sys/fs/cgroup", rel)):
            raise RuntimeError(f"Cgroup directory missing: {rel}")

        parts = rel.split("/")
        if not rel.startswith(expected_prefix) or len(parts) < 5 or parts[-1] in BROAD_TAIL:
            raise RuntimeError(
                f"Refusing broad or foreign cgroup ({rel}); launch the app via Rofi or uwsm app --"
            )
        return rel


    def ensure_tunnel_up():
        if run([IP_BIN, "link", "show", "dev", IFACE], check=False).returncode == 0:
            res = run([IP_BIN, "-6", "addr", "show", "dev", IFACE], check=False)
            return "inet6 " in res.stdout

        addresses, mtu, has_ipv6, wg_conf = parse_wg_conf()
        os.makedirs(STATE_DIR, mode=0o755, exist_ok=True)
        fd, tmp_wg = tempfile.mkstemp(dir=STATE_DIR, prefix=".wg-")

        try:
            os.fchmod(fd, 0o600)
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                f.write(wg_conf)

            run([IP_BIN, "link", "add", "dev", IFACE, "type", "wireguard"])
            run([WG_BIN, "setconf", IFACE, tmp_wg])
            for addr in addresses:
                run([IP_BIN, "addr", "add", addr, "dev", IFACE])
            run([IP_BIN, "link", "set", "mtu", str(mtu), "up", "dev", IFACE])

            with contextlib.suppress(OSError):
                Path(f"/proc/sys/net/ipv4/conf/{IFACE}/rp_filter").write_text("2\n", encoding="utf-8")

            families = ("-4", "-6") if has_ipv6 else ("-4",)
            for fam in families:
                run([IP_BIN, fam, "route", "replace", "default", "dev", IFACE, "table", TABLE])
                while run([IP_BIN, fam, "rule", "del", "pref", RULE_PREF], check=False).returncode == 0:
                    pass
                run([IP_BIN, fam, "rule", "add", "fwmark", MARK, "lookup", TABLE, "pref", RULE_PREF])
        except Exception:
            teardown_tunnel()
            raise
        finally:
            with contextlib.suppress(OSError):
                os.unlink(tmp_wg)

        return has_ipv6


    def teardown_tunnel():
        run([NFT_BIN, "delete", "table", "inet", "splitvpn"], check=False)
        for fam in ("-4", "-6"):
            for pref in (RULE_PREF, TABLE):
                while run([IP_BIN, fam, "rule", "del", "pref", pref], check=False).returncode == 0:
                    pass
            run([IP_BIN, fam, "route", "flush", "table", TABLE], check=False)
        run([IP_BIN, "link", "del", "dev", IFACE], check=False)
        with contextlib.suppress(OSError):
            os.unlink(CGROUPS_FILE)


    def apply_nft(entries, has_ipv6):
        cgroup_rules = [
            f'        socket cgroupv2 level {len(e["cgroup"].split("/"))} '
            f'"{e["cgroup"].replace(chr(92), chr(92) * 2).replace(chr(34), chr(92) + chr(34))}" jump mark_vpn'
            for e in entries
        ]
        ipv6_block = "" if has_ipv6 else "        meta nfproto ipv6 reject with icmpv6 adm-prohibited\n"

        # Intentionally do NOT exclude 10.0.0.0/8 so Proton VPN's internal 10.2.0.x
        # tunnel addresses remain routed through wg-split.
        script = textwrap.dedent(f"""\
            add table inet splitvpn
            flush table inet splitvpn
            table inet splitvpn {{
                chain prerouting {{
                    type filter hook prerouting priority mangle; policy accept;
                    iifname "{IFACE}" ct mark {MARK} meta mark set {MARK}
                }}

                chain output {{
                    type route hook output priority mangle; policy accept;
                    oifname "lo" return
                    meta mark {WG_FWMARK} return
                    ip daddr {{ 127.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10, 169.254.0.0/16, 224.0.0.0/4, 255.255.255.255 }} return
                    ip6 daddr {{ ::1, fe80::/10, fc00::/7, ff00::/8 }} return
            {chr(10).join(cgroup_rules)}
                }}

                chain mark_vpn {{
            {ipv6_block}        meta mark set {MARK}
                    ct mark set {MARK}
                }}

                chain postrouting {{
                    type nat hook postrouting priority srcnat; policy accept;
                    oifname "{IFACE}" meta mark {MARK} masquerade
                }}

                chain killswitch {{
                    type filter hook postrouting priority mangle; policy accept;
                    oifname "{IFACE}" tcp flags syn tcp option maxseg size set rt mtu
                    meta mark {MARK} oifname != "{IFACE}" drop
                }}
            }}
        """)
        run([NFT_BIN, "-f", "-"], input_text=script)


    def sync_state(entries):
        if not entries:
            teardown_tunnel()
            return
        has_ipv6 = ensure_tunnel_up()
        write_atomic(CGROUPS_FILE, json.dumps(entries), 0o644)
        apply_nft(entries, has_ipv6)


    def kill_cgroup_tcp(rel):
        pids = set()
        for procs in Path("/sys/fs/cgroup", rel).rglob("cgroup.procs"):
            with contextlib.suppress(OSError):
                pids.update(p for p in procs.read_text(encoding="utf-8").split() if p.isdigit())
        if not pids:
            return

        res = run([SS_BIN, "-Htpn", "state", "established"], check=False)
        if res.returncode != 0:
            return

        def is_local(ip_str):
            try:
                addr = ipaddress.ip_address(ip_str)
            except ValueError:
                return True
            return any(addr in net for net in LOCAL_NETS)

        def fmt_ep(ep):
            host, port = ep.rsplit(":", 1)
            raw = host[1:-1] if host.startswith("[") and host.endswith("]") else host
            return raw, (f"[{raw}]" if ":" in raw else raw), port

        for line in res.stdout.splitlines():
            if not (set(re.findall(r"pid=(\d+)", line)) & pids):
                continue
            fields = line.split()
            if len(fields) < 4 or ":" not in fields[2] or ":" not in fields[3]:
                continue
            _, l_host, l_port = fmt_ep(fields[2])
            p_raw, p_host, p_port = fmt_ep(fields[3])
            if not is_local(p_raw):
                run([SS_BIN, "-K", "src", l_host, "sport", "=", l_port, "dst", p_host, "dport", "=", p_port], check=False)


    def main():
        if len(sys.argv) < 2:
            sys.stderr.write("Usage: split-vpn-ctl <toggle|add|prune|clear|status> ...\n")
            return 2

        cmd = sys.argv[1]
        if cmd == "status":
            print(json.dumps(prune_entries(load_cgroups())))
            return 0

        lock_fd = os.open(LOCK_FILE, os.O_CREAT | os.O_RDWR, 0o600)
        fcntl.flock(lock_fd, fcntl.LOCK_EX)
        try:
            entries = prune_entries(load_cgroups())

            if cmd == "clear":
                old = [e["cgroup"] for e in entries]
                teardown_tunnel()
                for rel in old:
                    kill_cgroup_tcp(rel)
                print("CLEARED")
                return 0

            if cmd == "prune":
                sync_state(entries)
                print(f"PRUNED:{len(entries)}")
                return 0

            if cmd in ("toggle", "add"):
                if len(sys.argv) < 3:
                    raise RuntimeError(f"{cmd} requires <pid> [label]")
                pid = int(sys.argv[2])
                label = sanitize_label(sys.argv[3] if len(sys.argv) > 3 else "", f"pid:{pid}")
                rel = resolve_pid_cgroup(pid)
                existing = next((e for e in entries if e["cgroup"] == rel), None)

                if cmd == "add":
                    if existing is None:
                        entries.append({"cgroup": rel, "label": label})
                    sync_state(entries)
                    print(f"ON:{label}")
                    return 0

                if existing is not None:
                    entries = [e for e in entries if e["cgroup"] != rel]
                    sync_state(entries)
                    kill_cgroup_tcp(rel)
                    print(f"OFF:{existing.get('label', label)}")
                    return 0

                entries.append({"cgroup": rel, "label": label})
                sync_state(entries)
                kill_cgroup_tcp(rel)
                print(f"ON:{label}")
                return 0

            raise RuntimeError(f"Unknown command: {cmd}")
        finally:
            fcntl.flock(lock_fd, fcntl.LOCK_UN)
            os.close(lock_fd)


    if __name__ == "__main__":
        try:
            sys.exit(main())
        except Exception as exc:
            sys.stderr.write(f"split-vpn-ctl: {exc}\n")
            sys.exit(1)
  '';

  splitVpnRun = pkgs.writeShellScript "split-vpn-run" ''
    set -euo pipefail
    cleanup() {
      sudo -n ${splitVpnCtl}/bin/split-vpn-ctl prune >/dev/null 2>&1 || true
      ${pkgs.procps}/bin/pkill -RTMIN+17 waybar 2>/dev/null || true
    }
    trap cleanup EXIT
    sudo -n ${splitVpnCtl}/bin/split-vpn-ctl add "$$" "$1" >/dev/null
    ${pkgs.procps}/bin/pkill -RTMIN+17 waybar 2>/dev/null || true
    "$@"
  '';

  splitVpnCli = pkgs.writeShellScriptBin "split-vpn" ''
    set -euo pipefail

    notify_bar() {
      ${pkgs.procps}/bin/pkill -RTMIN+17 waybar 2>/dev/null || true
    }

    cmd="''${1:-toggle}"
    case "$cmd" in
      toggle)
        win=$(${pkgs.hyprland}/bin/hyprctl activewindow -j 2>/dev/null) || win="{}"
        pid=$(printf '%s' "$win" | ${pkgs.jq}/bin/jq -r '.pid // empty')
        label=$(printf '%s' "$win" | ${pkgs.jq}/bin/jq -r '(.class // .title // "app") | if . == "" then "app" else . end')
        if [ -z "$pid" ] || [ "$pid" = "-1" ]; then
          ${pkgs.dunst}/bin/dunstify -a "split-vpn" -r 2597 -u normal -t 2500 "SPLIT VPN" "No active window"
          exit 1
        fi
        if ! out=$(sudo -n ${splitVpnCtl}/bin/split-vpn-ctl toggle "$pid" "$label" 2>&1); then
          ${pkgs.dunst}/bin/dunstify -a "split-vpn" -r 2597 -u critical -t 4000 "SPLIT VPN" "$out"
          exit 1
        fi
        notify_bar
        case "$out" in
          ON:*)
            ${pkgs.dunst}/bin/dunstify -a "split-vpn" -r 2597 -u normal -t 2200 "VPN ON" "''${out#ON:}"
            ;;
          OFF:*)
            ${pkgs.dunst}/bin/dunstify -a "split-vpn" -r 2597 -u low -t 2200 "VPN OFF" "''${out#OFF:}"
            ;;
        esac
        ;;
      clear)
        if ! out=$(sudo -n ${splitVpnCtl}/bin/split-vpn-ctl clear 2>&1); then
          ${pkgs.dunst}/bin/dunstify -a "split-vpn" -r 2597 -u critical -t 4000 "SPLIT VPN" "$out"
          exit 1
        fi
        notify_bar
        ${pkgs.dunst}/bin/dunstify -a "split-vpn" -r 2597 -u low -t 2200 "VPN OFF" "All apps disconnected"
        ;;
      prune)
        sudo -n ${splitVpnCtl}/bin/split-vpn-ctl prune >/dev/null 2>&1 || true
        notify_bar
        ;;
      status)
        if [ -f /run/split-vpn/cgroups.json ]; then
          ${pkgs.jq}/bin/jq -r '.[] | "\(.label)\t\(.cgroup)"' /run/split-vpn/cgroups.json
        fi
        ;;
      run)
        shift
        if [ "$#" -lt 1 ]; then
          echo "Usage: split-vpn run <command> [args...]" >&2
          exit 2
        fi
        exec ${pkgs.systemd}/bin/systemd-run --user --scope --quiet -- ${splitVpnRun} "$@"
        ;;
      *)
        echo "Usage: split-vpn [toggle|clear|prune|status|run <command>]" >&2
        exit 2
        ;;
    esac
  '';
in
{
  environment.systemPackages = [
    splitVpnCli
    pkgs.wireguard-tools
  ];

  # Required so NixOS rpfilter allows fwmark-routed WireGuard packets
  boot.kernel.sysctl."net.ipv4.conf.all.src_valid_mark" = 1;

  security.sudo-rs.extraRules = [
    {
      users = [ "TXG0Fk3" ];
      commands = [
        {
          command = "${splitVpnCtl}/bin/split-vpn-ctl";
          options = [ "NOPASSWD" ];
        }
      ];
    }
  ];

  systemd.services.split-vpn-cleanup = {
    description = "Tear down split-vpn WireGuard tunnel on shutdown";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.coreutils}/bin/true";
      ExecStop = "${splitVpnCtl}/bin/split-vpn-ctl clear";
    };
  };
}
