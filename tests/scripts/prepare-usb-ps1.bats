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

# --- NIXCFG, through its drive letter ---

# nixcfg WHAT: the script's own functions for NIXCFG, with stand-ins for
# Windows' storage commands and format.com, then WHAT (PowerShell). The
# stick: its ISO's boot partition (1) and the new one (2), neither with a
# letter. Windows gives a letter from the LETTER_AT-th time it's asked (0:
# never), and format.com fails its first FORMAT_FAILS times, and for as
# long as the partition is offline, where its label doesn't show either.
nixcfg() {
    FILE=$repo/prepare-usb.ps1 WHAT=$1 run pwsh -NoProfile -Command '
        $ErrorActionPreference = "Stop"
        Set-StrictMode -Version 2
        $ast = [Management.Automation.Language.Parser]::ParseFile($env:FILE, [ref]$null, [ref]$null)
        foreach ($name in "Get-Letter", "Get-Label", "Get-NixcfgRoot", "Format-Nixcfg") {
            $fn = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }.GetNewClosure(), $true)
            . ([scriptblock]::Create($fn.Extent.Text))
        }
        $Disk = 3
        $script:parts = @(
            [pscustomobject]@{ PartitionNumber = 1; Offset = 137216; MbrType = 0xEF; DriveLetter = [char]0; Label = ""; IsOffline = $false },
            [pscustomobject]@{ PartitionNumber = 2; Offset = 1628438528; MbrType = 0x0C; DriveLetter = [char]0; Label = ""; IsOffline = $false })
        $script:asked = 0
        $script:log = @()
        function Start-Sleep { param($Milliseconds) }
        function Update-HostStorageCache { [CmdletBinding()] param() }
        function Get-Partition {
            [CmdletBinding()] param($DiskNumber, $PartitionNumber)
            if ($DiskNumber -ne 3) { throw "another disk: $DiskNumber" }
            $script:parts | Where-Object { -not $PartitionNumber -or $_.PartitionNumber -eq $PartitionNumber }
        }
        function Add-PartitionAccessPath {
            [CmdletBinding()] param([Parameter(ValueFromPipeline)]$Partition, [switch]$AssignDriveLetter)
            process {
                $script:asked++
                if (-not [int]$env:LETTER_AT -or $script:asked -lt [int]$env:LETTER_AT) { throw "not ready" }
                $script:log += "letter for $($Partition.PartitionNumber)"
                $Partition.DriveLetter = [char]([int][char]"D" + $Partition.PartitionNumber)
                "noise"
            }
        }
        function Set-Partition {
            [CmdletBinding()] param([Parameter(ValueFromPipeline)]$Partition, $IsOffline)
            process {
                $script:log += "partition $($Partition.PartitionNumber) offline: $IsOffline"
                ($script:parts | Where-Object PartitionNumber -eq $Partition.PartitionNumber).IsOffline = $IsOffline
                "noise"
            }
        }
        function Get-Label([string]$Letter) { ($script:parts | Where-Object { [string]$_.DriveLetter -eq $Letter -and -not $_.IsOffline }).Label }
        function format.com {
            $to = $args[0]; $label = ($args -like "/V:*").Substring(3)
            $script:log += "format $args"
            $offline = ($script:parts | Where-Object { "$($_.DriveLetter):" -eq $to }).IsOffline
            if ($offline) { $global:LASTEXITCODE = 4; "Invalid media or Track 0 bad - disk unusable."; "Format failed."; return }
            if ($script:log.Where({ $_ -like "format *" }).Count -le [int]$env:FORMAT_FAILS) { $global:LASTEXITCODE = 1; "Formatting..."; "The volume is in use."; return }
            ($script:parts | Where-Object { "$($_.DriveLetter):" -eq $to }).Label = $label
            $global:LASTEXITCODE = 0
            "Format complete."
        }
        $result = . ([scriptblock]::Create($env:WHAT))
        Write-Host "returned [$result]"
        $script:log | ForEach-Object { Write-Host $_ }
    '
}

@test "NIXCFG: the new partition is given a drive letter, and formatted through it" {
    LETTER_AT=1 nixcfg 'Format-Nixcfg $script:parts[1]'
    [ "$status" -eq 0 ]
    [ "$output" = "returned []
letter for 2
format F: /FS:FAT32 /V:NIXCFG /Q /Y" ]
}

@test "NIXCFG: a letter Windows only gives after a while is waited for" {
    LETTER_AT=5 nixcfg 'Format-Nixcfg $script:parts[1]'
    [ "$status" -eq 0 ]
    [ "$output" = "returned []
letter for 2
format F: /FS:FAT32 /V:NIXCFG /Q /Y" ]
}

@test "NIXCFG: a format that fails at first is tried again" {
    LETTER_AT=1 FORMAT_FAILS=2 nixcfg 'Format-Nixcfg $script:parts[1]'
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "returned []" ]
    [ "$(grep -c '^format F:' <<<"$output")" -eq 3 ]
    [ "$(grep -c '^letter for' <<<"$output")" -eq 1 ]
}

@test "NIXCFG: a partition Windows gives no letter is given up on, with why, and nothing formatted" {
    LETTER_AT=0 nixcfg 'Format-Nixcfg $script:parts[1]'
    [ "$status" -eq 0 ]
    [ "$output" = "returned [Windows gave the new partition no drive letter.]" ]
}

@test "NIXCFG: a format that keeps failing is given up on, with what format said last" {
    LETTER_AT=1 FORMAT_FAILS=1000 nixcfg 'Format-Nixcfg $script:parts[1]'
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "returned [format F: failed: Formatting... The volume is in use.]" ]
}

@test "NIXCFG: a partition Windows has offline is brought online, then formatted" {
    LETTER_AT=1 nixcfg '$script:parts[1].IsOffline = $true; Format-Nixcfg $script:parts[1]'
    [ "$status" -eq 0 ]
    [ "$output" = "returned []
partition 2 offline: False
letter for 2
format F: /FS:FAT32 /V:NIXCFG /Q /Y" ]
}

@test "NIXCFG: one that's offline with a letter already is brought online too, to format and to find" {
    LETTER_AT=1 nixcfg '$script:parts[1].IsOffline = $true; $script:parts[1].DriveLetter = [char]"D"; Format-Nixcfg $script:parts[1]'
    [ "$output" = "returned []
partition 2 offline: False
format D: /FS:FAT32 /V:NIXCFG /Q /Y" ]
    LETTER_AT=1 nixcfg '$script:parts[1].IsOffline = $true; $script:parts[1].DriveLetter = [char]"D"; $script:parts[1].Label = "NIXCFG"; Get-NixcfgRoot'
    [ "$output" = 'returned [D:\]
partition 2 offline: False' ]
}

@test "NIXCFG: found by its label, through a letter, with no volume listed by Windows" {
    LETTER_AT=1 nixcfg '$script:parts[1].Label = "NIXCFG"; Get-NixcfgRoot'
    [ "$status" -eq 0 ]
    # The ISO's boot partition is left without a letter.
    [ "$output" = 'returned [F:\]
letter for 2' ]
}

@test "NIXCFG: a stick without one has none, whatever its partitions hold" {
    LETTER_AT=1 nixcfg '$script:parts[1].Label = "DATA"; Get-NixcfgRoot'
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "returned []" ]
}

@test "NIXCFG: nothing goes through Windows' volumes, and a stick it couldn't format still has its ISO read back" {
    # On a stick with the ISO, Get-Volume and Format-Volume find none.
    ! grep -v '^ *#' "$repo/prepare-usb.ps1" | grep -n -E 'Get-Volume|Format-Volume'
    grep -q '^\$why = Format-Nixcfg \$part$' "$repo/prepare-usb.ps1"
    # Between the failure and giving up: what Windows shows, and the ISO checked.
    sed -n '/^if (\$why) {$/,/^}$/p' "$repo/prepare-usb.ps1" >"$T/failed"
    grep -q 'Show-StickState' "$T/failed"
    grep -q 'Test-Iso' "$T/failed"
}

# Show-StickState's lines as PowerShell runs them here, where none of
# Windows' commands exist: each fails on its own, and none ends the script.
@test "what Windows shows of the stick: a line that fails leaves the others, and the script going" {
    FILE=$repo/prepare-usb.ps1 run pwsh -NoProfile -Command '
        $ErrorActionPreference = "Stop"
        Set-StrictMode -Version 2
        $ast = [Management.Automation.Language.Parser]::ParseFile($env:FILE, [ref]$null, [ref]$null)
        $fn = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Show-StickState" }, $true)
        . ([scriptblock]::Create($fn.Extent.Text))
        $Disk = 3
        function Get-Disk { param($Number) [pscustomobject]@{ Number = $Number; FriendlyName = "A stick"; BusType = "USB"; PartitionStyle = "MBR"; IsOffline = $false; IsReadOnly = $false; Size = 8GB } }
        Show-StickState
        Write-Host "still going"
    '
    [ "$status" -eq 0 ]
    [[ $output == *"What Windows shows of the stick"* ]]
    [[ $output == *"FriendlyName"*": A stick"* ]]
    [[ $output == *"(The term 'Get-Partition' is not recognized"* ]]
    [[ ${lines[-1]} == "still going" ]]
}
