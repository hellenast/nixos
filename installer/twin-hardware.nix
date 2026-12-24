# A stand-in hardware-configuration.nix for the "twin" machines the install
# stick is worked out from (installer/default.nix, build-deps.py): one whose
# initrd modules differ from every machine's in hosts/, as a machine being
# installed has its own. Never built or booted.
{ config, lib, ... }:
{
  boot.initrd.availableKernelModules = [ "xhci_pci" "ehci_pci" "ahci" "sdhci_pci" "sd_mod" "sr_mod" ];
  boot.kernelModules = [ "kvm-intel" "kvm-amd" ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.intel.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
  hardware.cpu.amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
}
