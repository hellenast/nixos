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

# --- Formatting NIXCFG ---

# format_nixcfg READY [ERROR]: the script's Format-Nixcfg on its own, with
# stand-ins for Windows' storage commands. The partition gets its volume at
# the READYth time it's asked for (0: never); before that there's none, or
# with ERROR, asking fails with it. Formatting what has no volume fails as
# Windows does.
format_nixcfg() {
    FILE=$repo/prepare-usb.ps1 READY=$1 ERROR=${2-} run pwsh -NoProfile -Command '
        $ErrorActionPreference = "Stop"
        $ast = [Management.Automation.Language.Parser]::ParseFile($env:FILE, [ref]$null, [ref]$null)
        $fn = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Format-Nixcfg" }, $true)
        . ([scriptblock]::Create($fn.Extent.Text))
        $script:asked = 0
        function Die([string]$Message) { Write-Host "!! $Message"; exit 1 }
        function Start-Sleep { param($Milliseconds) }
        function Update-HostStorageCache { [CmdletBinding()] param() }
        function Get-Volume {
            [CmdletBinding()] param([Parameter(ValueFromPipeline)]$Partition)
            process {
                $script:asked++
                if ([int]$env:READY -and $script:asked -ge [int]$env:READY) { return "volume of $Partition" }
                if ($env:ERROR) { throw $env:ERROR }
            }
        }
        function Format-Volume {
            [CmdletBinding()] param([Parameter(ValueFromPipeline)]$Volume, $FileSystem, $NewFileSystemLabel, [switch]$Force, [switch]$Confirm)
            process { Write-Host "formatted $Volume as $FileSystem named $NewFileSystemLabel" }
        }
        Format-Nixcfg "the partition"
        Write-Host "asked $script:asked times"
    '
}

@test "NIXCFG: a partition Windows has made no volume on yet is waited for, then formatted" {
    format_nixcfg 4
    [ "$status" -eq 0 ]
    [ "$output" = "formatted volume of the partition as FAT32 named NIXCFG
asked 4 times" ]
}

@test "NIXCFG: Windows failing to find the volume is waited out too" {
    format_nixcfg 3 'No MSFT_Volume objects found'
    [ "$status" -eq 0 ]
    [[ $output == "formatted volume of the partition as FAT32 named NIXCFG"* ]]
}

@test "NIXCFG: a volume that never comes ends with why, and what to do" {
    format_nixcfg 0 'No MSFT_Volume objects found'
    [ "$status" -eq 1 ]
    [[ $output == "!! Couldn't format NIXCFG: No MSFT_Volume objects found The ISO is on the stick"* ]]
    [[ $output != *formatted* ]]
}

@test "NIXCFG: the stick is formatted through that, not by handing Format-Volume the partition" {
    ! grep -n 'part | Format-Volume' "$repo/prepare-usb.ps1"
    grep -q '^Format-Nixcfg \$part$' "$repo/prepare-usb.ps1"
}
