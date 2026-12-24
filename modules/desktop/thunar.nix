{ config, pkgs, inputs, username, ... }:

let
  dots = inputs.caelestia-dots-src;

  # The dots' "Open Terminal Here" custom action, with `foot` swapped for
  # `kitty` (the terminal this setup uses).
  thunarUcaKitty = pkgs.writeText "uca.xml" ''
    <?xml version="1.0" encoding="UTF-8"?>
    <actions>
    <action>
    	<icon>utilities-terminal</icon>
    	<name>Open Terminal Here</name>
    	<submenu></submenu>
    	<unique-id>1710575157271461-1</unique-id>
    	<command>kitty -d %f</command>
    	<description>Open the current directory in kitty</description>
    	<range></range>
    	<patterns>*</patterns>
    	<startup-notify/>
    	<directories/>
    </action>
    </actions>
  '';
in
{
  # Thunar with the archive plugin (right-click Compress.../Extract Here).
  # Thunar only loads plugins from its own wrapper, so the plugin has to be
  # built in here — installing it next to Thunar as a separate package does
  # nothing.
  programs.thunar = {
    enable = true;
    plugins = [ pkgs.thunar-archive-plugin ];
  };

  # gvfs gives Thunar a trash:// backend. Without it, Delete permanently
  # deletes instead of moving to the trash. It also enables browsing
  # network locations (sftp://, smb://, ...).
  services.gvfs.enable = true;

  # gvfs mounts its FUSE view in $XDG_RUNTIME_DIR/gvfs. A gvfs started
  # without that variable (a program run with a cleared environment finds
  # no session bus, GLib starts a private one with dbus-launch, and that
  # bus starts its own gvfs) falls back to ~/.gvfs. When that gvfs went
  # away, the mount stayed behind dead, and every GTK file picker failed
  # on the home folder: "Error when getting information for file
  # ~/.gvfs: Transport endpoint is not connected", in Drawing after a
  # screenshot.
  #
  # So ~/.gvfs is an empty folder owned by root that nobody can write to:
  # fusermount3 won't mount on a folder the user can't write to, and that
  # gvfs goes on without its FUSE view, which only programs that don't use
  # GIO read. The session's own gvfs is unaffected. Made again at every
  # boot and deploy, a leftover folder of the user's included.
  systemd.tmpfiles.rules = [
    "d ${config.users.users.${username}.home}/.gvfs 0555 root root -"
  ];

  home-manager.users.${username} = {
    home.packages = with pkgs; [
      # The archive manager the plugin drives. It only works with the few
      # managers it ships wrapper scripts for (ark, engrampa, file-roller);
      # anything else, e.g. xarchiver, fails with "No suitable archive
      # manager found". engrampa is the lightest of those.
      engrampa
      # The format tools engrampa uses.
      unzip  # extracts .zip
      zip    # creates .zip
      p7zip  # .7z and many other formats
    ];

    # Folders open in Thunar ("Open folder" in a browser's downloads, in
    # qBittorrent, in a notification). VSCodium also says it opens folders,
    # and was picked for them when nothing was declared.
    xdg.mimeApps.defaultApplications."inode/directory" = [ "thunar.desktop" ];

    # The dots' Thunar config: custom actions and volume-manager settings.
    # Listed file by file (instead of linking ${dots}/thunar as a whole) so
    # uca.xml can be the kitty version above. Colours don't come from here:
    # caelestia themes Thunar at runtime through the GTK theme.
    xdg.configFile."Thunar/thunar-volman.xml".source = "${dots}/thunar/thunar-volman.xml";
    xdg.configFile."Thunar/uca.xml".source = thunarUcaKitty;
  };
}
