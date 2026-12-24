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

# --- what goes on NIXCFG: a config repo, never the OS ---

# config_fns WHAT: the script's own functions for telling a config repo
# from a copy of the OS, then WHAT (PowerShell), with $Config from CONFIG.
config_fns() {
    FILE=$repo/prepare-usb.ps1 WHAT=$1 run pwsh -NoProfile -Command '
        $ErrorActionPreference = "Stop"
        Set-StrictMode -Version 2
        $ast = [Management.Automation.Language.Parser]::ParseFile($env:FILE, [ref]$null, [ref]$null)
        foreach ($name in "Test-Config", "Test-OsCopy", "Remove-OsCopies") {
            $fn = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }.GetNewClosure(), $true)
            . ([scriptblock]::Create($fn.Extent.Text))
        }
        function Die([string]$Message) { Write-Host "!! $Message"; exit 1 }
        $Config = $env:CONFIG
        . ([scriptblock]::Create($env:WHAT))
    '
}

# config_repo DIR / os_copy DIR: a config repo, and a copy of the OS as a
# stick made before has it, with the machines inside.
config_repo() {
    mkdir -p "$1/hosts/box"
    echo '{ inputs.succubi-os.url = "github:hellenast/succubi-os"; }' >"$1/flake.nix"
}
os_copy() {
    mkdir -p "$1/hosts/box"
    echo '{ description = "succubi-os, older"; }' >"$1/flake.nix"
    echo 'echo installing' >"$1/fresh-install.sh"
}

@test "-Config: a config repo is a flake with the OS as an input and hosts, and the OS isn't one" {
    config_repo "$T/mine"
    os_copy "$T/os"
    mkdir -p "$T/other/hosts" "$T/bare"
    echo '{ }' >"$T/other/flake.nix"
    echo '{ inputs.succubi-os.url = "x"; }' >"$T/bare/flake.nix"
    DIRS="$T/mine $T/os $T/other $T/bare $T/nowhere" config_fns '
        foreach ($dir in -split $env:DIRS) { Write-Host "$(Split-Path -Leaf $dir): $(Test-Config $dir)" }'
    [ "$status" -eq 0 ]
    [ "$output" = "mine: True
os: False
other: False
bare: False
nowhere: False" ]
}

@test "-Config: one that isn't a config repo is refused before anything else" {
    mkdir "$T/empty"
    run pwsh -NoProfile -File "$repo/prepare-usb.ps1" -Folder "$T/out" -Config "$T/empty"
    [ "$status" -eq 1 ]
    [[ $output == *"!! $T/empty isn't a config repo (a flake.nix with succubi-os as an input, next to hosts)."* ]]
    run pwsh -NoProfile -File "$repo/prepare-usb.ps1" -Folder "$T/out" -Config "$T/nowhere"
    [ "$status" -eq 1 ]
    [[ $output == *"!! -Config: no folder at $T/nowhere."* ]]
    run pwsh -NoProfile -File "$repo/prepare-usb.ps1" -Folder "$T/out" -ConfigOnly
    [ "$status" -eq 1 ]
    [[ $output == *"!! Nothing to refresh: -ConfigOnly copies a config repo again, and none was given (-Config DIR)."* ]]
    [ ! -e "$T/out" ]
}

@test "the stick: a copy of the OS from before, under either name, goes, and nothing else does" {
    os_copy "$T/stick/succubi-os"
    os_copy "$T/stick/nixos"
    config_repo "$T/stick/mine"
    mkdir -p "$T/stick/personal-secrets" && echo token >"$T/stick/personal-secrets/env"
    DEST=$T/stick CONFIG='' config_fns 'Remove-OsCopies $env:DEST -OnStick'
    [ "$status" -eq 0 ]
    [ "$output" = "    nixos held a copy of the OS, from when the machines lived inside it: removed (the ISO brings the OS).
    succubi-os held a copy of the OS, from when the machines lived inside it: removed (the ISO brings the OS)." ]
    [ "$(LC_ALL=C ls "$T/stick")" = "mine
personal-secrets" ]
    [ "$(cat "$T/stick/personal-secrets/env")" = token ]
}

@test "-Folder: a copy of the OS where the config's copy goes is theirs to move, and one called nixos stays" {
    os_copy "$T/out/succubi-os"
    os_copy "$T/out/nixos"
    config_repo "$T/mine"
    DEST=$T/out CONFIG=$T/mine config_fns 'Remove-OsCopies $env:DEST'
    [ "$status" -eq 1 ]
    [ "$output" = "!! $T/out/succubi-os, where the config's copy goes, is a copy of the OS: move it away, or pick another folder." ]
    # With no config to copy, nothing goes there: both stay.
    DEST=$T/out CONFIG='' config_fns 'Remove-OsCopies $env:DEST'
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    [ -f "$T/out/succubi-os/fresh-install.sh" ] && [ -f "$T/out/nixos/fresh-install.sh" ]
}

@test "NixOS's own ISO: the installer is one command, fetched by Nix, and nothing is read off NIXCFG to start it" {
    [ "$(grep -c 'Write-Host "  *\$RunInstaller"' "$repo/prepare-usb.ps1")" -eq 3 ]
    grep -q "^\$RunInstaller = \"sudo nix --extra-experimental-features 'nix-command flakes' run github:hellenast/succubi-os#fresh-install\"$" "$repo/prepare-usb.ps1"
    ! grep -n 'succubi-os/fresh-install.sh\|raw.githubusercontent' "$repo/prepare-usb.ps1"
}

# --- NIXCFG's filesystem, which the script makes itself ---

# make_fat SECTORS: the script's own MakeFat32 (its C#, as PowerShell
# compiles it) on $T/src, into $T/img: a partition of SECTORS sectors,
# grown to its full size for the tools that check it.
make_fat() {
    FILE=$repo/prepare-usb.ps1 SRC=$T/src OUT=$T/img SECTORS=$1 run pwsh -NoProfile -Command '
        $ErrorActionPreference = "Stop"
        $ast = [Management.Automation.Language.Parser]::ParseFile($env:FILE, [ref]$null, [ref]$null)
        $code = $ast.Find({ param($n) $n -is [Management.Automation.Language.StringConstantExpressionAst] -and $n.Value -match "class NixcfgDisk" }, $true).Value
        Add-Type -TypeDefinition $code
        try { [NixcfgDisk]::MakeFat32($env:SRC, [long]$env:SECTORS, 3446784, "NIXCFG", $env:OUT) } catch { Write-Host "failed: $($_.Exception.GetBaseException().Message)"; exit 1 }
    '
    if [[ $status -eq 0 ]]; then truncate -s $(($1 * 512)) "$T/img"; fi
}

# A tree with what a filesystem can get wrong: names long and short, with
# spaces, dots, capitals and letters outside ASCII, the longest name there
# is, folders in folders, an empty file and an empty folder, a file over
# many clusters, and more files in a folder than one cluster lists.
tree() {
    mkdir -p "$T/src/succubi-os/modules/home" "$T/src/personal-secrets" "$T/src/an empty folder" "$T/src/many"
    echo '{ }' >"$T/src/succubi-os/flake.nix"
    echo 'echo installing' >"$T/src/succubi-os/fresh-install.sh"
    echo 'a module' >"$T/src/succubi-os/modules/home/A Module With Capitals.nix"
    echo 'hidden' >"$T/src/succubi-os/.gitattributes"
    echo 'accents' >"$T/src/succubi-os/coração — notes.txt"
    : >"$T/src/personal-secrets/env"
    head -c 3000001 /dev/urandom >"$T/src/succubi-os/big.bin"
    echo 'the longest' >"$T/src/$(printf 'n%.0s' {1..255})"
    for i in {1..300}; do echo "$i" >"$T/src/many/file number $i, with a name long enough.txt"; done
}

# What the image holds, copied out to $T/out. In UTF-8: mtools writes
# names in the locale's letters, and has "_" for the rest.
copy_out() {
    mkdir "$T/out"
    LC_ALL=C.UTF-8 MTOOLS_SKIP_CHECK=1 mcopy -s -n -i "$T/img" ::/ "$T/out/"
}

@test "NIXCFG's filesystem: one fsck finds nothing wrong with, holding the same files, labelled NIXCFG" {
    tree
    make_fat $((2543 * 2048))
    [ "$status" -eq 0 ]
    run fsck.vfat -n "$T/img"
    [ "$status" -eq 0 ]
    copy_out
    diff -r "$T/src" "$T/out"
    [[ $(MTOOLS_SKIP_CHECK=1 mlabel -s -i "$T/img" ::) == *"NIXCFG"* ]]
}

@test "NIXCFG's filesystem: the smallest and the largest stick's, each with its cluster size" {
    tree
    # 256 MiB, 12.9 GiB (a 16 GB stick's) and 31 GiB.
    for mib in 256 13256 31744; do
        make_fat $((mib * 2048))
        [ "$status" -eq 0 ]
        run fsck.vfat -n "$T/img"
        [ "$status" -eq 0 ]
        copy_out
        diff -r "$T/src" "$T/out"
        rm -r "$T/out" "$T/img"
    done
}

@test "NIXCFG's filesystem: a file's time is kept, to the two seconds FAT counts in" {
    tree
    touch -d '2026-05-17 13:14:16' "$T/src/succubi-os/flake.nix"
    make_fat $((256 * 2048))
    [[ $(MTOOLS_SKIP_CHECK=1 mdir -i "$T/img" ::/succubi-os) == *"2026-05-17  13:14"*"flake.nix"* ]]
}

@test "NIXCFG's filesystem: a symlink isn't followed, and isn't there" {
    tree
    ln -s /nix/store/x "$T/src/succubi-os/result"
    ln -s "$T/src/many" "$T/src/succubi-os/a-link-to-a-folder"
    make_fat $((256 * 2048))
    [ "$status" -eq 0 ]
    copy_out
    [ ! -e "$T/out/succubi-os/result" ] && [ ! -e "$T/out/succubi-os/a-link-to-a-folder" ]
    [ -f "$T/out/succubi-os/flake.nix" ]
}

@test "NIXCFG's filesystem: what doesn't fit, or a partition too small for FAT32, is said, not written" {
    tree
    make_fat $((16 * 2048))
    [ "$status" -eq 1 ]
    [[ $output == "failed: No FAT32 of 16 MiB." ]]
    head -c $((70 << 20)) /dev/zero >"$T/src/too-much"
    make_fat $((64 * 2048))
    [ "$status" -eq 1 ]
    [[ $output == "failed: NIXCFG is too small for what goes on it: "*" MiB." ]]
}

@test "the stick: Windows formats nothing, and the partition table comes last, after the reading back" {
    # On a stick with the ISO, Windows lists no volume for NIXCFG, and on
    # some keeps its partition offline: neither formats.
    ! grep -v '^ *\(#\|//\)' "$repo/prepare-usb.ps1" | grep -n -E 'Get-Volume|Format-Volume|format\.com|diskpart'
    body=$(grep -n '\[NixcfgDisk\]::WriteBody(' "$repo/prepare-usb.ps1" | cut -d: -f1)
    read_iso=$(grep -n 'HashDisk(\$Disk, 512, \$isoCount)' "$repo/prepare-usb.ps1" | cut -d: -f1)
    read_nixcfg=$(grep -n 'HashDisk(\$Disk, \$startSector \* 512, \$nixcfgBytes)' "$repo/prepare-usb.ps1" | cut -d: -f1)
    first=$(grep -n '\[NixcfgDisk\]::WriteFirstSector(' "$repo/prepare-usb.ps1" | cut -d: -f1)
    [ "$body" -lt "$read_iso" ] && [ "$read_iso" -lt "$read_nixcfg" ] && [ "$read_nixcfg" -lt "$first" ]
    # And the folder NIXCFG's files are gathered in, age key included, goes however it ends.
    sed -n '/^function Die/,/^}/p' "$repo/prepare-usb.ps1" | grep -q 'Remove-Stage'
}

# --- -ConfigOnly: NIXCFG through its drive letter ---

# nixcfg WHAT: the script's own functions for finding NIXCFG, with
# stand-ins for Windows' storage commands, then WHAT (PowerShell). The
# stick: its ISO's boot partition (1) and NIXCFG's (2), neither with a
# letter. Windows gives a letter from the LETTER_AT-th time it's asked (0:
# never), and a partition that's offline shows no label.
nixcfg() {
    FILE=$repo/prepare-usb.ps1 WHAT=$1 run pwsh -NoProfile -Command '
        $ErrorActionPreference = "Stop"
        Set-StrictMode -Version 2
        $ast = [Management.Automation.Language.Parser]::ParseFile($env:FILE, [ref]$null, [ref]$null)
        foreach ($name in "Get-Letter", "Get-Label", "Get-NixcfgRoot") {
            $fn = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }.GetNewClosure(), $true)
            . ([scriptblock]::Create($fn.Extent.Text))
        }
        $Disk = 3
        $script:parts = @(
            [pscustomobject]@{ PartitionNumber = 1; Offset = 137216; MbrType = 0xEF; DriveLetter = [char]0; Label = ""; IsOffline = $false },
            [pscustomobject]@{ PartitionNumber = 2; Offset = 1628438528; MbrType = 0x0C; DriveLetter = [char]0; Label = ""; IsOffline = $false })
        $script:asked = 0
        $script:log = @()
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
        $result = . ([scriptblock]::Create($env:WHAT))
        Write-Host "returned [$result]"
        $script:log | ForEach-Object { Write-Host $_ }
    '
}

@test "-ConfigOnly: NIXCFG is found by its label, through a letter, with no volume listed by Windows" {
    LETTER_AT=1 nixcfg '$script:parts[1].Label = "NIXCFG"; Get-NixcfgRoot'
    [ "$status" -eq 0 ]
    # The ISO's boot partition is left without a letter.
    [ "$output" = 'returned [F:\]
letter for 2' ]
}

@test "-ConfigOnly: a partition Windows has offline is brought online, with a letter already or not" {
    LETTER_AT=1 nixcfg '$script:parts[1].IsOffline = $true; $script:parts[1].Label = "NIXCFG"; Get-NixcfgRoot'
    [ "$output" = 'returned [F:\]
partition 2 offline: False
letter for 2' ]
    LETTER_AT=1 nixcfg '$script:parts[1].IsOffline = $true; $script:parts[1].DriveLetter = [char]"D"; $script:parts[1].Label = "NIXCFG"; Get-NixcfgRoot'
    [ "$output" = 'returned [D:\]
partition 2 offline: False' ]
}

@test "-ConfigOnly: a stick without NIXCFG, or one Windows gives no letter, has none" {
    LETTER_AT=1 nixcfg '$script:parts[1].Label = "DATA"; Get-NixcfgRoot'
    [ "$status" -eq 0 ]
    [ "${lines[0]}" = "returned []" ]
    LETTER_AT=0 nixcfg '$script:parts[1].Label = "NIXCFG"; Get-NixcfgRoot'
    [ "$status" -eq 0 ]
    [ "$output" = "returned []" ]
}

# --- the live ISO, from the repo's releases -------------------------------

# live_iso: the script's own Get-LiveIso, writing to $T/out, with a folder
# ($T/release) for GitHub: what it would download is copied from there.
live_iso() {
    FILE=$repo/prepare-usb.ps1 RELEASE=$T/release OUT=$T/out run pwsh -NoProfile -Command '
        $ErrorActionPreference = "Stop"
        $ast = [Management.Automation.Language.Parser]::ParseFile($env:FILE, [ref]$null, [ref]$null)
        $function = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Get-LiveIso" }, $true)
        Invoke-Expression $function.Extent.Text
        function Step([string]$Message) { Write-Host "==> $Message" }
        function Die([string]$Message) { Write-Host "!! $Message"; exit 1 }
        function Fetch-Text([string]$Url) { Get-Content -Raw (Join-Path $env:RELEASE (Split-Path -Leaf $Url)) }
        function Fetch-File([string]$Url, [string]$Path) { Copy-Item (Join-Path $env:RELEASE (Split-Path -Leaf $Url)) $Path }
        $ReleaseUrl = "https://example.org/live-iso"
        $path = Get-LiveIso $env:OUT
        if ($path) { Write-Host "got: $path" } else { Write-Host "none" }
    '
}

release() {
    local name=succubios-live-x86_64-linux.iso
    mkdir -p "$T/release"
    head -c 5000 /dev/urandom >"$T/whole.iso"
    split -b 2000 -d -a 2 "$T/whole.iso" "$T/release/$name.part"
    (
        cd "$T/release"
        echo "# commit 0123456789abcdef0123456789abcdef01234567"
        echo "$(sha256sum <"$T/whole.iso" | cut -d' ' -f1)  $name"
        sha256sum "$name".part*
    ) >"$T/release/$name.sha256"
}

@test "the live ISO: downloaded in parts, each checked, and joined" {
    release
    live_iso
    [ "$status" -eq 0 ]
    [[ $output == *"Joining the 3 parts"* ]]
    [[ $output == *"got: $T/out/succubios-live-x86_64-linux.iso"* ]]
    cmp "$T/whole.iso" "$T/out/succubios-live-x86_64-linux.iso"
    [ -z "$(find "$T/out" -name '*.part*')" ]

    live_iso
    [[ $output == *"already downloaded"* ]]
}

@test "the live ISO: a part that isn't what the list says stops it" {
    release
    echo damaged >"$T/release/succubios-live-x86_64-linux.iso.part01"
    live_iso
    [ "$status" -eq 1 ]
    [[ $output == *"part01 doesn't match its SHA-256"* ]]
    [ ! -e "$T/out/succubios-live-x86_64-linux.iso" ]
}

@test "the live ISO: with nothing published there's none, and NixOS's own is next" {
    mkdir "$T/release"
    live_iso
    [ "$status" -eq 0 ]
    [[ $output == *none* ]]
}

# --- -IsoOnly: the ISO alone, for a tool that takes a file ------------------

# iso_only ROOM: the script's own Save-LiveIso into $T/out, wanting ROOM
# bytes free there, with the same stand-ins for GitHub as live_iso.
iso_only() {
    FILE=$repo/prepare-usb.ps1 RELEASE=$T/release OUT=$T/out ROOM=$1 run pwsh -NoProfile -Command '
        $ErrorActionPreference = "Stop"
        $ast = [Management.Automation.Language.Parser]::ParseFile($env:FILE, [ref]$null, [ref]$null)
        foreach ($name in "Get-LiveIso", "Save-LiveIso") {
            $function = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }.GetNewClosure(), $true)
            Invoke-Expression $function.Extent.Text
        }
        function Step([string]$Message) { Write-Host "==> $Message" }
        function Die([string]$Message) { Write-Host "!! $Message"; exit 1 }
        function Fetch-Text([string]$Url) { Get-Content -Raw (Join-Path $env:RELEASE (Split-Path -Leaf $Url)) }
        function Fetch-File([string]$Url, [string]$Path) { Copy-Item (Join-Path $env:RELEASE (Split-Path -Leaf $Url)) $Path }
        $ReleaseUrl = "https://example.org/v0.0.1"
        Save-LiveIso $env:OUT ([long]$env:ROOM)
    '
}

@test "-IsoOnly: the parts become one checked ISO in the folder, with nothing to join by hand" {
    release
    iso_only 1000
    [ "$status" -eq 0 ]
    [[ $output == *"Done: $T/out/succubios-live-x86_64-linux.iso"* ]]
    [[ $output == *"Ventoy: copy that file to the Ventoy stick."* ]]
    cmp "$T/whole.iso" "$T/out/succubios-live-x86_64-linux.iso"
    [ -z "$(find "$T/out" -name '*.part*')" ]
}

@test "-IsoOnly: too little room is said before anything is downloaded" {
    release
    iso_only 9000000000000000
    [ "$status" -eq 1 ]
    [[ $output == *"GB free, and the download needs"* ]]
    [ -z "$(ls -A "$T/out")" ]
}

@test "-IsoOnly: with nothing published there, it says so instead of ending quietly" {
    mkdir "$T/release"
    iso_only 1000
    [ "$status" -eq 1 ]
    [[ $output == *"Nothing to download at https://example.org/v0.0.1"* ]]
}

@test "the release's double-click file runs the script's -IsoOnly, in its own folder" {
    local cmd=$GET_ISO_CMD
    grep -qF -- "-IsoOnly \$env:SUCCUBIOS_DIR" "$cmd"
    grep -qF -- "-Release \$env:SUCCUBIOS_TAG" "$cmd"
    grep -qF 'set "SUCCUBIOS_TAG=@TAG@"' "$cmd"
    grep -qF 'set "SUCCUBIOS_REF=@REF@"' "$cmd"
    # cmd.exe wants CRLF line ends, and the options it passes exist.
    [ "$(grep -c $'\r$' "$cmd")" -eq "$(wc -l <"$cmd")" ]
    # Kept in git with them, not converted on the way out: a conversion
    # (eol=crlf) or anything else that makes GitHub's archive of a commit
    # differ from the commit gives the same commit two hashes, and the
    # lock the installer writes for a new machine names one of them
    # (.gitattributes, installer/config-lock.nix).
    grep -qxF '*.cmd -text' "$GITATTRIBUTES"
    ! grep -v '^ *#' "$GITATTRIBUTES" | grep -nE 'eol=crlf|export-ignore|export-subst|ident|filter=|working-tree-encoding'
    grep -qF '[string]$IsoOnly' "$repo/prepare-usb.ps1"
    grep -qF '[string]$Release' "$repo/prepare-usb.ps1"
}
