{
  description = "My machines, on SuccubiOS";

  # The OS: every module, the installer, the deploy tools. flake.lock pins
  # the commit this machine runs, and through it nixpkgs and the rest, as
  # that commit was tested. The bar's Deploy moves it to the latest
  # (`nix flake update succubi-os` does the same by hand).
  inputs.succubi-os.url = "github:hellenast/succubi-os";

  # One machine per folder in hosts/, named after it. More inputs and
  # outputs of your own can go next to these.
  outputs = inputs: inputs.succubi-os.lib.mkFlake { inherit inputs; root = ./.; };
}
