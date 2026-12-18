{ lib, pkgs, ... }:

let
  # Inject GStreamer plugins and extensions (nautilus-open-any-terminal) into Nautilus
  gstPluginPath = lib.makeSearchPath "lib/gstreamer-1.0" (
    with pkgs.gst_all_1;
    [
      gst-plugins-good
      gst-plugins-bad
      gst-plugins-ugly
      gst-libav
    ]
  );

  nautilusWrapped = pkgs.symlinkJoin {
    name = "nautilus-wrapped";
    paths = [
      pkgs.nautilus
      pkgs.nautilus-python
      pkgs.nautilus-open-any-terminal
    ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      rm -f "$out/bin/nautilus"
      makeWrapper "${pkgs.nautilus}/bin/nautilus" "$out/bin/nautilus" \
        --prefix GST_PLUGIN_SYSTEM_PATH_1_0 : "${gstPluginPath}" \
        --set NAUTILUS_4_EXTENSION_DIR "$out/lib/nautilus/extensions-4" \
        --prefix XDG_DATA_DIRS : "${pkgs.nautilus-open-any-terminal}/share:${pkgs.nautilus-open-any-terminal}/share/gsettings-schemas/${pkgs.nautilus-open-any-terminal.name}"

      for svc in "$out"/share/dbus-1/services/*.service; do
        [ -e "$svc" ] || continue
        target=$(readlink -f "$svc")
        rm -f "$svc"
        substitute "$target" "$svc" \
          --replace-fail "${pkgs.nautilus}/bin/nautilus" "$out/bin/nautilus"
      done
    '';
  };
in
{
  home.packages = with pkgs; [
    nautilusWrapped
    ffmpegthumbnailer
    gdk-pixbuf
    libheif.out
    webp-pixbuf-loader
  ];

  dconf.settings = {
    "org/gnome/desktop/privacy" = {
      remember-recent-files = false;
    };
    "com/github/stunkymonkey/nautilus-open-any-terminal" = {
      terminal = "kitty";
    };
  };

  systemd.user.tmpfiles.rules = [
    "e %h/.local/share/Trash/files - - - 30d -"
    "e %h/.local/share/Trash/info - - - 30d -"
  ];

  xdg.mimeApps = {
    enable = true;
    defaultApplications."inode/directory" = "org.gnome.Nautilus.desktop";
  };
}
