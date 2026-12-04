{ pkgs, ... }:

# Mission Center, a graphical system monitor: CPU (per core), memory, disks,
# network and GPU graphs (usage, video memory, temperature, encode/decode),
# fans, and the apps and processes with what each one is using, which can be
# stopped from there. A libadwaita app like GNOME Calculator, so
# caelestia's GTK theming (home/apps/calculator.nix explains it) colours it
# too. btop stays as the terminal one, behind the dots' sysmon key
# (home/terminal.nix).
{
  home.packages = [ pkgs.mission-center ];
}
