{ pkgs, ... }:

# The tools for making and uploading VRChat avatars. VRChat itself is a
# Steam game; this is only the creator side. Sign-ins and the Unity editor
# download happen inside the apps on first use — see docs/gaming.md.
{
  environment.systemPackages = [
    # Unity Hub: signs in to a (free) Unity account, activates the Personal
    # licence and installs the editor version VRChat's SDK asks for. Runs in
    # its own FHS environment, which the editors it starts inherit.
    pkgs.unityhub

    # ALCOM and its command-line twin vrc-get create VRChat SDK projects and
    # manage their packages. VRChat's own Creator Companion is Windows-only.
    pkgs.alcom
    pkgs.vrc-get

    # Blender, for rigging and exporting models. ~/Documents/roblox-to-vrchat runs it
    # headless to turn Roblox avatars into FBX files.
    pkgs.blender
  ];
}
