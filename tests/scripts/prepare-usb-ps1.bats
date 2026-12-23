#!/usr/bin/env bats
# prepare-usb.ps1, as far as it runs outside Windows: PowerShell reads it,
# and the first thing only Windows has (asking who's an administrator)
# fails in a way the script has no message for. Which is the case to test:
# an error nobody foresaw.

load helpers

setup() {
    common_setup
    repo=$T/repo
    mkdir -p "$repo"
    cp "$PREPARE_USB_PS1" "$repo/prepare-usb.ps1"
    echo '{ }' >"$repo/flake.nix"
    # PowerShell's own files, and no question to Microsoft.
    export XDG_CACHE_HOME=$T/cache XDG_DATA_HOME=$T/data XDG_CONFIG_HOME=$T/config
    export POWERSHELL_TELEMETRY_OPTOUT=1 POWERSHELL_UPDATECHECK=Off
}

@test "an error the script has no message for is shown, and the elevated window waits for Enter" {
    run pwsh -NoProfile -File "$repo/prepare-usb.ps1" -Folder "$T/out" -Elevated <<<''
    [ "$status" -eq 1 ]
    [[ $output == *"!! Unexpected error at line "* ]]
    [[ $output == *"don't install from it"* ]]
    # After the message: the window closes with the script.
    [[ ${output##*"don't install from it"} == *"Press Enter to close"* ]]
}

@test "the script parses: a syntax error would stop it before its first line, message and all" {
    FILE=$repo/prepare-usb.ps1 run pwsh -NoProfile -Command '$e = $null; [void][Management.Automation.Language.Parser]::ParseFile($env:FILE, [ref]$null, [ref]$e); $e | ForEach-Object { "$_" }; exit @($e).Count'
    [ "$status" -eq 0 ]
}
