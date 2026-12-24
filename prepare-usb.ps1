<#
.SYNOPSIS
Makes the install stick from Windows, as prepare-usb.sh does from Linux
(docs/installing.md), or the two discs for installing in a virtual machine.

.DESCRIPTION
The stick gets:
  partitions 1-2  NixOS's own minimal installer ISO, downloaded from nixos.org
                  (the release the flake follows) and checked against its
                  SHA-256. Windows can't build the repo's own ISO, so there's
                  no `fresh-install` command on it: the script says what to
                  type instead. -Iso writes another one (say, the repo's ISO
                  built on a Linux machine).
  partition 3     FAT32 "NIXCFG" (at most 31 GiB, Windows' FAT32 limit): this
                  repo with the age key next to flake.nix, and an empty
                  personal-secrets folder for someone's own tokens (its
                  README.txt).

-VM DIR writes no stick: it puts the installer ISO and nixcfg.iso, a disc with
what NIXCFG would hold, in DIR, to attach to a VM (Hyper-V, VirtualBox,
VMware) as two CD/DVD drives.

-Folder DIR writes no stick either: it puts the installer ISO, and NIXCFG's
succubi-os and personal-secrets as plain folders, in DIR, to put on sticks by
other means (Rufus or balenaEtcher for the ISO, a stick labelled NIXCFG for
the folders).

Run it from this repo's folder (a git clone or the downloaded zip), in
PowerShell; it asks for administrator rights when it needs them:
  powershell -ExecutionPolicy Bypass -File prepare-usb.ps1
  powershell -ExecutionPolicy Bypass -File prepare-usb.ps1 -VM C:\succubi-os-vm
  powershell -ExecutionPolicy Bypass -File prepare-usb.ps1 -Folder C:\succubi-os-install

.PARAMETER Disk
The stick's disk number (Get-Disk). Default: asks among USB drives.
.PARAMETER VM
The folder for the two ISOs for a virtual machine, instead of a stick.
.PARAMETER Folder
The folder for the ISO and NIXCFG's files, instead of a stick.
.PARAMETER Iso
An ISO file to write instead of downloading NixOS's.
.PARAMETER AgeKey
The age key (key.txt) to put on it. Default: asks; Enter goes without.
.PARAMETER NoKey
Leave the age key off, without asking.
.PARAMETER ConfigOnly
Only refresh NIXCFG (repo and key) on a stick made before; with -Folder, only
the succubi-os folder; with -VM, only nixcfg.iso.
#>
[CmdletBinding()]
param(
    [int]$Disk = -1,
    [string]$VM = '',
    [string]$Folder = '',
    [string]$Iso = '',
    [string]$AgeKey = '',
    [switch]$NoKey,
    [switch]$ConfigOnly,
    # Set by the script itself when it starts again with administrator rights.
    [switch]$Elevated
)

# ASCII only in this file: Windows PowerShell reads a script without a BOM
# in the system's code page.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue' # Invoke-WebRequest crawls with it
Set-StrictMode -Version 2

$Repo = $PSScriptRoot
# Where NixOS's own ISO fetches fresh-install.sh from, for the short way to
# start the install the end of this script shows. A fork changes this.
$ScriptUrl = 'https://raw.githubusercontent.com/hellenast/succubi-os/main/fresh-install.sh'
$script:Elevated = [bool]$Elevated
$MinConfigMiB = 256
$MaxConfigMiB = 31 * 1024 # Windows formats FAT32 up to 32 GB

function Die([string]$Message) {
    Write-Host "!! $Message" -ForegroundColor Red
    if ($script:Elevated) { Read-Host 'Press Enter to close' | Out-Null }
    exit 1
}
# An error no Die foresaw (a cmdlet failing: errors stop the script) is
# shown the same way. Without this the elevated window closed with the
# script and took the message with it, leaving a stick that looks done.
trap {
    Die "Unexpected error at line $($_.InvocationInfo.ScriptLineNumber): $($_.Exception.Message) Nothing after it ran: a stick this was writing isn't finished, so don't install from it."
}
function Warn([string]$Message) { Write-Host "!! $Message" -ForegroundColor Yellow }
function Step([string]$Message) { Write-Host "==> $Message" -ForegroundColor Cyan }

if (-not (Test-Path (Join-Path $Repo 'flake.nix'))) { Die "$Repo doesn't look like the repo (no flake.nix)." }
if ($VM -and $Folder) { Die '-VM and -Folder are two different things: pick one.' }
if (($VM -or $Folder) -and $Disk -ge 0) { Die '-VM and -Folder write no stick: leave out -Disk.' }

# Files given relative to the folder the script was started in, made
# absolute now: the elevated copy below starts in another folder
# (System32), where they'd point at nothing.
foreach ($name in 'Iso', 'AgeKey') {
    $value = Get-Variable -Name $name -ValueOnly
    if (-not $value) { continue }
    if (-not (Test-Path -LiteralPath $value -PathType Leaf)) { Die "-${name}: no file at $value." }
    $full = (Resolve-Path -LiteralPath $value).Path
    Set-Variable -Name $name -Value $full
    $PSBoundParameters[$name] = $full
}

# --- Administrator rights (writing a whole disk takes them) ---

$identity = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
$isAdmin = $identity.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $VM -and -not $Folder -and -not $isAdmin) {
    # Again, elevated, in a window of its own, with the same arguments.
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Elevated')
    foreach ($entry in $PSBoundParameters.GetEnumerator()) {
        if ($entry.Value -is [switch]) {
            if ($entry.Value) { $arguments += "-$($entry.Key)" }
        } else {
            $arguments += "-$($entry.Key)", "`"$($entry.Value)`""
        }
    }
    try {
        Start-Process powershell.exe -Verb RunAs -ArgumentList $arguments | Out-Null
    } catch {
        Die 'Writing the stick takes administrator rights, and they were refused.'
    }
    exit 0
}

# --- Raw disk access and the ISO disc, which PowerShell has no cmdlets for ---

Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using Microsoft.Win32.SafeHandles;

public static class NixcfgDisk {
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool WriteFile(SafeFileHandle handle, IntPtr buffer, uint count, out uint done, IntPtr overlapped);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool ReadFile(SafeFileHandle handle, IntPtr buffer, uint count, out uint done, IntPtr overlapped);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool SetFilePointerEx(SafeFileHandle handle, long distance, out long position, uint method);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool FlushFileBuffers(SafeFileHandle handle);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool DeviceIoControl(SafeFileHandle handle, uint code, IntPtr input, uint inputSize, IntPtr output, uint outputSize, out uint returned, IntPtr overlapped);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr VirtualAlloc(IntPtr address, UIntPtr size, uint type, uint protect);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool VirtualFree(IntPtr address, UIntPtr size, uint type);

    const uint GenericRead = 0x80000000, GenericWrite = 0x40000000, ShareReadWrite = 3, OpenExisting = 3;
    // Unbuffered: what's read back comes from the stick, not from what
    // Windows still holds in memory from writing it.
    const uint NoBuffering = 0x20000000, WriteThrough = 0x80000000;
    const uint IoctlDiskUpdateProperties = 0x70140;
    const int Chunk = 4 << 20;

    static SafeFileHandle Open(int disk, bool write) {
        SafeFileHandle handle = CreateFile(@"\\.\PhysicalDrive" + disk, GenericRead | (write ? GenericWrite : 0),
            ShareReadWrite, IntPtr.Zero, OpenExisting, NoBuffering | WriteThrough, IntPtr.Zero);
        if (handle.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error(), "Opening disk " + disk);
        return handle;
    }

    static void Seek(SafeFileHandle handle, long offset) {
        long position;
        if (!SetFilePointerEx(handle, offset, out position, 0)) throw new Win32Exception(Marshal.GetLastWin32Error());
    }

    // Unbuffered I/O wants sector-aligned memory: VirtualAlloc's is page-aligned.
    static IntPtr Alloc() {
        IntPtr buffer = VirtualAlloc(IntPtr.Zero, (UIntPtr)Chunk, 0x3000, 0x04);
        if (buffer == IntPtr.Zero) throw new OutOfMemoryException();
        return buffer;
    }

    static void WriteAt(SafeFileHandle handle, IntPtr buffer, byte[] data, int count, long offset) {
        // Whole sectors only, the last one zero-padded.
        int padded = (count + 511) / 512 * 512;
        Marshal.Copy(data, 0, buffer, count);
        for (int i = count; i < padded; i++) Marshal.WriteByte(buffer, i, 0);
        Seek(handle, offset);
        uint done;
        if (!WriteFile(handle, buffer, (uint)padded, out done, IntPtr.Zero) || done != padded)
            throw new Win32Exception(Marshal.GetLastWin32Error(), "Writing at byte " + offset);
    }

    // The image from its second sector on, then clearMiB of zeros at
    // clearAt (a stale filesystem where NIXCFG goes), and only then the
    // first sector, given with NIXCFG already in its partition table: until
    // that last write the stick has no partitions for Windows to mount.
    public static void WriteImage(int disk, string image, byte[] firstSector, long clearAt) {
        IntPtr buffer = Alloc();
        try {
            using (SafeFileHandle handle = Open(disk, true))
            using (FileStream input = new FileStream(image, FileMode.Open, FileAccess.Read, FileShare.Read, Chunk)) {
                long total = input.Length, written = 512;
                byte[] data = new byte[Chunk];
                input.Position = 512;
                DateTime shown = DateTime.MinValue;
                while (true) {
                    int count = 0, n;
                    while (count < Chunk && (n = input.Read(data, count, Chunk - count)) > 0) count += n;
                    if (count == 0) break;
                    WriteAt(handle, buffer, data, count, written);
                    written += count;
                    if ((DateTime.Now - shown).TotalMilliseconds > 500 || written == total) {
                        Console.Write("\r    {0} / {1} MiB", written >> 20, total >> 20);
                        shown = DateTime.Now;
                    }
                }
                Console.WriteLine();
                byte[] zeros = new byte[1 << 20];
                WriteAt(handle, buffer, zeros, zeros.Length, clearAt);
                WriteAt(handle, buffer, firstSector, 512, 0);
                FlushFileBuffers(handle);
                uint returned;
                DeviceIoControl(handle, IoctlDiskUpdateProperties, IntPtr.Zero, 0, IntPtr.Zero, 0, out returned, IntPtr.Zero);
            }
        } finally {
            VirtualFree(buffer, UIntPtr.Zero, 0x8000);
        }
    }

    // SHA-256 of count bytes from offset, on the disk or in a file.
    public static string HashDisk(int disk, long offset, long count) {
        IntPtr buffer = Alloc();
        try {
            using (SafeFileHandle handle = Open(disk, false))
            using (SHA256 sha = SHA256.Create()) {
                Seek(handle, offset);
                byte[] data = new byte[Chunk];
                while (count > 0) {
                    int want = (int)Math.Min(Chunk, count);
                    uint done;
                    if (!ReadFile(handle, buffer, (uint)want, out done, IntPtr.Zero) || done != want)
                        throw new Win32Exception(Marshal.GetLastWin32Error(), "Reading the stick back");
                    Marshal.Copy(buffer, data, 0, want);
                    sha.TransformBlock(data, 0, want, null, 0);
                    count -= want;
                }
                sha.TransformFinalBlock(new byte[0], 0, 0);
                return BitConverter.ToString(sha.Hash);
            }
        } finally {
            VirtualFree(buffer, UIntPtr.Zero, 0x8000);
        }
    }

    public static string HashFile(string path, long offset, long count) {
        using (FileStream input = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, Chunk))
        using (SHA256 sha = SHA256.Create()) {
            input.Position = offset;
            byte[] data = new byte[Chunk];
            while (count > 0) {
                int n = input.Read(data, 0, (int)Math.Min(Chunk, count));
                if (n <= 0) throw new EndOfStreamException();
                sha.TransformBlock(data, 0, n, null, 0);
                count -= n;
            }
            sha.TransformFinalBlock(new byte[0], 0, 0);
            return BitConverter.ToString(sha.Hash);
        }
    }

    // An IMAPI2 image stream (the disc) into a file.
    public static void SaveStream(object stream, string path) {
        System.Runtime.InteropServices.ComTypes.IStream source = (System.Runtime.InteropServices.ComTypes.IStream)stream;
        byte[] data = new byte[Chunk];
        IntPtr read = Marshal.AllocHGlobal(4);
        try {
            using (FileStream output = File.Create(path)) {
                while (true) {
                    source.Read(data, Chunk, read);
                    int n = Marshal.ReadInt32(read);
                    if (n <= 0) break;
                    output.Write(data, 0, n);
                }
            }
        } finally {
            Marshal.FreeHGlobal(read);
        }
    }
}
'@

# --- The ISO ---

# Get-Iso DIR: the latest minimal ISO of the NixOS release the flake follows,
# into DIR, checked against its published SHA-256. One already there with the
# right checksum is reused; older ones are removed.
function Get-Iso([string]$Dir) {
    $channel = 'nixos-unstable'
    $flake = Get-Content -Raw (Join-Path $Repo 'flake.nix')
    if ($flake -match 'nixpkgs\.url\s*=\s*"github:nixos/nixpkgs/(nixos-[0-9a-z.]+)"') { $channel = $Matches[1] }
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'aarch64' } else { 'x86_64' }
    $base = "https://channels.nixos.org/$channel/latest-nixos-minimal-$arch-linux.iso"
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    try {
        $sums = (Invoke-WebRequest -UseBasicParsing "$base.sha256").Content
        if ($sums -is [byte[]]) { $sums = [Text.Encoding]::ASCII.GetString($sums) }
    } catch {
        Die "Couldn't reach $base.sha256 (offline?): $($_.Exception.Message)"
    }
    $sha, $name = -split $sums.Trim()
    if ($sha -notmatch '^[0-9a-f]{64}$' -or $name -notlike '*.iso') { Die "Unexpected checksum file at $base.sha256: $sums" }
    New-Item -ItemType Directory -Force -Path $Dir | Out-Null
    $path = Join-Path $Dir $name
    if ((Test-Path $path) -and (Get-FileHash -Algorithm SHA256 $path).Hash -eq $sha) {
        Step "$name already downloaded"
        return $path
    }
    Step "Downloading $name (~1.5 GB) from $channel"
    $part = "$path.part"
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($curl) {
        & $curl.Source -fL --retry 3 --progress-bar -o $part $base
        if ($LASTEXITCODE -ne 0) { Die 'The download failed; run this again to retry.' }
    } else {
        Start-BitsTransfer -Source $base -Destination $part
    }
    Step 'Checking its checksum'
    if ((Get-FileHash -Algorithm SHA256 $part).Hash -ne $sha) {
        Remove-Item $part
        Die "The download doesn't match its SHA-256; run this again to download it once more."
    }
    Move-Item -Force $part $path
    Get-ChildItem $Dir -Filter 'nixos-minimal-*.iso' | Where-Object { $_.FullName -ne $path } | Remove-Item
    return $path
}

# --- What NIXCFG holds ---

function Get-AgeKey {
    if ($NoKey) { return $null }
    $path = $AgeKey
    if (-not $path) {
        Write-Host ''
        Write-Host 'The age key (key.txt) decrypts secrets/secrets.yaml; without it, the install leaves'
        Write-Host 'out the secrets and the VPN until it is put back (docs/installing.md).'
        $path = (Read-Host 'Path to the age key, or Enter to go without it').Trim('"', ' ')
        if (-not $path) { return $null }
    }
    if (-not (Test-Path -PathType Leaf $path)) { Die "No file at $path." }
    if (-not (Select-String -Quiet -Pattern '^AGE-SECRET-KEY-(PQ-)?1' -Path $path)) { Die "$path holds no age private key (AGE-SECRET-KEY-1...)." }
    return (Resolve-Path $path).Path
}

# Fill-Config DEST SECRETS: the repo in DEST\succubi-os, with the age key,
# and a personal-secrets folder: SECRETS, kept as it is, or created.
function Fill-Config([string]$Dest, [string]$Secrets, $Key) {
    $copy = Join-Path $Dest 'succubi-os'
    # A stick or a folder made while the copy was still called nixos has it
    # under that name. Left there, fresh-install.sh would find two copies
    # and ask which: it takes the new name, or goes when a copy under the
    # new one is there too. Only a copy of the repo, and never the repo this
    # runs from.
    $old = Join-Path $Dest 'nixos'
    $sep = [IO.Path]::DirectorySeparatorChar
    $isRepo = [IO.Path]::GetFullPath($old).TrimEnd($sep) -eq [IO.Path]::GetFullPath($Repo).TrimEnd($sep)
    if (-not $isRepo -and (Test-Path -PathType Leaf (Join-Path $old 'fresh-install.sh')) -and (Test-Path -PathType Leaf (Join-Path $old 'flake.nix'))) {
        if (Test-Path $copy) { Remove-Item -Recurse -Force $old } else { Rename-Item $old 'succubi-os' }
        Write-Host '    nixos, the copy''s folder under its old name, is succubi-os now.'
    }
    # FAT keeps no symlinks: no `result` links. /MIR: a refresh leaves no
    # stale files. /A-:SH: .git and the like visible, for the disc's sake.
    $null = & robocopy $Repo $copy /MIR /COPY:DT /DCOPY:T /A-:SH /FFT /R:1 /W:1 /NFL /NDL /NJH /NJS /NP `
        /XD (Join-Path $Repo 'result') /XF result 'result-*'
    if ($LASTEXITCODE -ge 8) { Die "Copying the repo to $copy failed (robocopy exit $LASTEXITCODE)." }

    # Git for Windows checks files out with CRLF line endings by default,
    # and bash can't run a script that has them: back to LF, for every text
    # file (one without NUL bytes) but those in .git.
    $script = [IO.File]::ReadAllBytes((Join-Path $copy 'fresh-install.sh'))
    if ([Text.Encoding]::ASCII.GetString($script).Contains("`r`n")) {
        Step 'Converting line endings back to LF (the clone has CRLF ones)'
        Get-ChildItem -Recurse -File -Force $copy | Where-Object { $_.FullName -notlike "*\.git\*" } | ForEach-Object {
            $bytes = [IO.File]::ReadAllBytes($_.FullName)
            if ([Array]::IndexOf($bytes, [byte]0) -ge 0) { return }
            $text = [Text.Encoding]::GetEncoding(28591).GetString($bytes) # byte-for-byte
            if ($text.Contains("`r`n")) {
                [IO.File]::WriteAllBytes($_.FullName, [Text.Encoding]::GetEncoding(28591).GetBytes($text.Replace("`r`n", "`n")))
            }
        }
    }

    if ($Key) {
        Copy-Item -Force $Key (Join-Path $copy 'key.txt')
        Write-Host '    Age key copied (succubi-os\key.txt): keep it safe, anyone holding it can read the secrets.'
    }

    # Where the tokens of whoever the machine is for get collected before
    # the old system goes (its README.txt). What's already in them is kept.
    New-Item -ItemType Directory -Force -Path $Secrets | Out-Null
    Copy-Item -Force (Join-Path $Repo 'installer\personal-secrets-README.txt') (Join-Path $Secrets 'README.txt')
    $filled = @()
    foreach ($name in 'env', 'npmrc') {
        $file = Join-Path $Secrets $name
        if ((Test-Path $file) -and (Get-Item $file).Length -gt 0) { $filled += $name }
        else { [IO.File]::WriteAllBytes($file, [byte[]]@()) }
    }
    if ($filled) { Write-Host "    personal-secrets holds: $($filled -join ', ') (in plain text)." }
    $target = Join-Path $Dest 'personal-secrets'
    if ($Secrets -ne $target) {
        $null = & robocopy $Secrets $target /MIR /NFL /NDL /NJH /NJS /NP
    }
    $size = (Get-ChildItem -Recurse -File -Force $copy | Measure-Object -Sum Length).Sum
    Write-Host ('    {0:N1} MiB of config.' -f ($size / 1MB))
}

# Out-Dir DIR: DIR, made and absolute, as long as it's outside the repo
# (which gets copied into it, and would then hold its own copy).
function Out-Dir([string]$Dir) {
    # Relative to where it's run from, unless it's absolute already.
    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Dir)
    $sep = [IO.Path]::DirectorySeparatorChar
    $repoFull = [IO.Path]::GetFullPath($Repo).TrimEnd($sep) + $sep
    if (($full.TrimEnd($sep) + $sep).StartsWith($repoFull, [StringComparison]::OrdinalIgnoreCase)) {
        Die "$full is inside the repo, which gets copied into it: pick a folder outside $Repo."
    }
    New-Item -ItemType Directory -Force -Path $full | Out-Null
    return $full
}

# Iso-Into DIR: the installer ISO in DIR (downloaded or given), or with
# -ConfigOnly the one already there. Returns its name.
function Iso-Into([string]$Dir) {
    if ($ConfigOnly) {
        return Get-ChildItem $Dir -Filter '*.iso' | Where-Object { $_.Name -ne 'nixcfg.iso' } | Select-Object -First 1 -ExpandProperty Name
    }
    if ($Iso) {
        $name = Split-Path -Leaf $Iso
        if ((Split-Path -Parent (Resolve-Path $Iso).Path) -ne $Dir) {
            Step "Copying $name to $Dir"
            Copy-Item $Iso (Join-Path $Dir $name)
        }
        return $name
    }
    return Split-Path -Leaf (Get-Iso $Dir)
}

# --- Files in a folder, to put on sticks by other means ---

if ($Folder) {
    $Folder = Out-Dir $Folder
    $isoName = Iso-Into $Folder
    $key = Get-AgeKey
    Step 'Copying the repo'
    Fill-Config $Folder (Join-Path $Folder 'personal-secrets') $key

    Write-Host ''
    Get-ChildItem $Folder | Format-Table Name, @{ n = 'MiB'; e = { if ($_.PSIsContainer) { '' } else { [int]($_.Length / 1MB) } } } -AutoSize | Out-Host
    Write-Host 'Done. To install from it:'
    Write-Host "  1. Write $isoName to a stick, with any tool that writes ISOs:"
    Write-Host '     Rufus (in DD mode) or balenaEtcher.'
    Write-Host '  2. Copy succubi-os and personal-secrets to the top of a second stick, FAT32 or exFAT,'
    Write-Host '     labelled NIXCFG (Format... in Explorer, Volume label).'
    if ($key) { Write-Host '     succubi-os\key.txt is the age key: keep it safe.' }
    Write-Host '  3. Boot the first stick (UEFI) with both plugged in, then run:'
    if ($isoName -like 'succubios-installer*') {
        Write-Host '       sudo fresh-install'
    } else {
        Write-Host '       sudo mount -o ro /dev/disk/by-label/NIXCFG /mnt && sudo bash /mnt/succubi-os/fresh-install.sh'
    }
    Write-Host "After changing the repo: prepare-usb.ps1 -Folder $Folder -ConfigOnly"
    exit 0
}

# --- A virtual machine: two ISOs, no stick ---

if ($VM) {
    $VM = Out-Dir $VM
    $isoName = Iso-Into $VM
    $key = Get-AgeKey

    Step 'Making nixcfg.iso'
    $stage = Join-Path ([IO.Path]::GetTempPath()) ('nixcfg-' + [Guid]::NewGuid())
    try {
        Fill-Config $stage (Join-Path $VM 'personal-secrets') $key
        # UDF keeps long names, case and deep folders; Linux mounts it as is.
        $image = New-Object -ComObject IMAPI2FS.MsftFileSystemImage
        $image.ChooseImageDefaultsForMediaType(13) # DVD+RW DL: room for 8 GB
        $image.FileSystemsToCreate = 4             # UDF
        $image.VolumeName = 'NIXCFG'               # what fresh-install looks for
        $image.Root.AddTree($stage, $false)
        $out = Join-Path $VM 'nixcfg.iso'
        [NixcfgDisk]::SaveStream($image.CreateResultImage().ImageStream, $out)
    } finally {
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $stage
    }

    Write-Host ''
    Get-ChildItem $VM -Filter '*.iso' | Format-Table Name, @{ n = 'MiB'; e = { [int]($_.Length / 1MB) } } -AutoSize | Out-Host
    Write-Host 'Done. Make a VM with UEFI firmware (Hyper-V: generation 2, Secure Boot off;'
    Write-Host 'VirtualBox: Enable EFI), 8 GB of RAM or more and a disk of 64 GB or more, with'
    Write-Host "two CD/DVD drives: $isoName first, nixcfg.iso second. Boot it, then run:"
    if ($isoName -like 'succubios-installer*') {
        Write-Host '  sudo fresh-install'
    } else {
        Write-Host '  sudo mount -o ro /dev/disk/by-label/NIXCFG /mnt && sudo bash /mnt/succubi-os/fresh-install.sh'
    }
    Write-Host "After changing the repo: prepare-usb.ps1 -VM $VM -ConfigOnly"
    Write-Host 'nixcfg.iso holds the age key: delete it once the VM is installed.'
    exit 0
}

# --- The stick ---

if ($Disk -lt 0) {
    $sticks = @(Get-Disk | Where-Object { $_.BusType -eq 'USB' -and -not $_.IsBoot -and -not $_.IsSystem } | Sort-Object Number)
    if ($sticks.Count -eq 0) { Die 'No USB stick found.' }
    foreach ($s in $sticks) { Write-Host ('  {0}) {1}  {2:N1} GB' -f $s.Number, $s.FriendlyName, ($s.Size / 1GB)) }
    if ($sticks.Count -eq 1) {
        $Disk = $sticks[0].Number
    } else {
        $answer = Read-Host 'Which one (the number)?'
        if (-not ($sticks | Where-Object { "$($_.Number)" -eq $answer })) { Die 'No such stick.' }
        $Disk = [int]$answer
    }
}
$stick = Get-Disk -Number $Disk -ErrorAction SilentlyContinue
if (-not $stick) { Die "No disk $Disk." }
if ($stick.IsBoot -or $stick.IsSystem) { Die "Disk $Disk holds the running Windows; refusing." }
if ($stick.LogicalSectorSize -ne 512) { Die "Disk $Disk has $($stick.LogicalSectorSize)-byte sectors; the ISO's partition table assumes 512." }
$desc = '{0}, {1:N1} GB' -f $stick.FriendlyName, ($stick.Size / 1GB)

# NIXCFG is reached by its drive letter, not as one of Windows' volumes
# (Get-Volume, Format-Volume): on a stick that holds the ISO, Windows has
# the partition and gives it a letter, but lists no volume for it. The
# ISO's partition table comes with a second one of another kind (GPT),
# and "No MSFT_Volume objects found" is all those commands say then.

# Get-Letter PARTITION: its drive letter, given one if it has none. Nothing
# when Windows won't give it one. A partition Windows has offline is
# brought online first: some Windows leave the stick's that way once its
# partition table is rewritten, and an offline one takes a letter but no
# writing ("Invalid media or Track 0 bad" is format's word for it) and
# shows no label.
function Get-Letter($Part) {
    for ($pass = 0; $pass -lt 2; $pass++) {
        $now = Get-Partition -DiskNumber $Disk -PartitionNumber $Part.PartitionNumber -ErrorAction SilentlyContinue
        if ($now -and $now.IsOffline) {
            try { $now | Set-Partition -IsOffline $false -ErrorAction Stop | Out-Null } catch { }
            $now = Get-Partition -DiskNumber $Disk -PartitionNumber $Part.PartitionNumber -ErrorAction SilentlyContinue
        }
        if ($now -and $now.DriveLetter -and $now.DriveLetter -ne [char]0) { return [string]$now.DriveLetter }
        if ($pass -eq 0) { try { $Part | Add-PartitionAccessPath -AssignDriveLetter -ErrorAction Stop | Out-Null } catch { } }
    }
}

# Get-Label LETTER: the label of the filesystem there, or nothing.
function Get-Label([string]$Letter) {
    try { return (New-Object IO.DriveInfo $Letter).VolumeLabel } catch { return '' }
}

# NIXCFG's top folder (E:\), or nothing on a stick without one. The stick's
# partitions are each given a letter to look, but for the ISO's own boot
# partition, which Windows has no business in.
function Get-NixcfgRoot {
    foreach ($part in @(Get-Partition -DiskNumber $Disk -ErrorAction SilentlyContinue | Sort-Object Offset -Descending)) {
        if ($part.MbrType -eq 0xEF) { continue }
        $letter = Get-Letter $part
        if ($letter -and (Get-Label $letter) -eq 'NIXCFG') { return "${letter}:\" }
    }
}

# Format-Nixcfg PARTITION: FAT32, labelled NIXCFG, with format.com, which
# takes a drive letter. Nothing when done, or why it couldn't. Windows
# lists a new partition a moment before it can be given a letter or
# formatted, so each is tried again for a while.
function Format-Nixcfg($Part) {
    $last = 'Windows gave the new partition no drive letter.'
    for ($try = 0; $try -lt 40; $try++) {
        if ($try) {
            Start-Sleep -Milliseconds 500
            Update-HostStorageCache -ErrorAction SilentlyContinue
        }
        $letter = Get-Letter $Part
        if (-not $letter) { continue }
        # No question asked: /Y, and nothing to read an answer from.
        $said = '' | & format.com "${letter}:" /FS:FAT32 /V:NIXCFG /Q /Y 2>&1 | Out-String
        if ($LASTEXITCODE -eq 0 -and (Get-Label $letter) -eq 'NIXCFG') { return }
        $last = "format ${letter}: failed: " + (($said -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 2) -join ' ')
    }
    return $last
}

# What Windows makes of the stick, for whoever looks into a stick it
# wouldn't format. Each line on its own: one failing leaves the others.
function Show-StickState {
    Write-Host '    What Windows shows of the stick (what a bug report needs):'
    $shows = @(
        { $os = Get-CimInstance Win32_OperatingSystem; "Windows $($os.Version), PowerShell $($PSVersionTable.PSVersion)" },
        { $off = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\mountmgr').PSObject.Properties['NoAutoMount']; "Automatic mounting turned off (NoAutoMount): $([bool]($off -and $off.Value -eq 1))" },
        { Get-Disk -Number $Disk | Format-List Number, FriendlyName, BusType, PartitionStyle, IsOffline, IsReadOnly, Size },
        { Get-Partition -DiskNumber $Disk | Format-Table PartitionNumber, Offset, Size, MbrType, IsHidden, IsOffline, IsActive, DriveLetter -AutoSize },
        { Get-CimInstance Win32_LogicalDisk | Format-Table DeviceID, DriveType, VolumeName, FileSystem, Size -AutoSize }
    )
    foreach ($show in $shows) {
        try { & $show | Out-String -Width 200 | ForEach-Object { $_.Trim("`r", "`n") } | Where-Object { $_ } | Out-Host } catch { Write-Host "    ($($_.Exception.Message))" }
    }
}

if ($ConfigOnly) {
    $root = Get-NixcfgRoot
    if (-not $root) { Die "Disk $Disk ($desc) has no NIXCFG partition; make the stick without -ConfigOnly first." }
    $key = Get-AgeKey
    Step "Refreshing NIXCFG ($root) on disk $Disk ($desc)"
    Fill-Config $root (Join-Path $root 'personal-secrets') $key
    Write-Host 'Done.'
    if ($script:Elevated) { Read-Host 'Press Enter to close' | Out-Null }
    exit 0
}

if ($Iso) {
    $isoPath = (Resolve-Path $Iso).Path
} else {
    # Downloads are kept for the next stick.
    $isoPath = Get-Iso (Join-Path $env:LOCALAPPDATA 'nixos-installer')
}
$isoBytes = (Get-Item $isoPath).Length
$firstSector = New-Object byte[] 512
$stream = [IO.File]::OpenRead($isoPath)
try { [void]$stream.Read($firstSector, 0, 512) } finally { $stream.Close() }
if ($firstSector[510] -ne 0x55 -or $firstSector[511] -ne 0xAA) { Die "$isoPath has no partition table: it isn't a hybrid ISO that boots from a stick." }

# NIXCFG starts at the first MiB boundary after the ISO.
$startSector = [long]([Math]::Ceiling($isoBytes / 1MB)) * 2048
$configMiB = [Math]::Min([long][Math]::Floor(($stick.Size / 512 - $startSector) / 2048), $MaxConfigMiB)
if ($configMiB -lt $MinConfigMiB) { Die "Disk $Disk ($desc) is too small: the ISO takes $([int]($isoBytes / 1MB)) MiB and NIXCFG needs at least $MinConfigMiB MiB more." }

# Its entry, in the first empty slot of the ISO's partition table (the ISO
# uses two of the four): FAT32 with LBA, addressed by LBA only.
$slot = -1
for ($i = 0; $i -lt 4; $i++) {
    $entry = $firstSector[(446 + 16 * $i)..(446 + 16 * $i + 15)]
    if (-not ($entry | Where-Object { $_ -ne 0 })) { $slot = $i; break }
}
if ($slot -lt 0) { Die "$isoPath's partition table has no free slot for NIXCFG." }
$offset = 446 + 16 * $slot
[byte[]]$entry = @(0x00, 0xFE, 0xFF, 0xFF, 0x0C, 0xFE, 0xFF, 0xFF) + [BitConverter]::GetBytes([uint32]$startSector) + [BitConverter]::GetBytes([uint32]($configMiB * 2048))
[Array]::Copy($entry, 0, $firstSector, $offset, 16)

$key = Get-AgeKey
Write-Host ''
Get-Partition -DiskNumber $Disk -ErrorAction SilentlyContinue | Format-Table PartitionNumber, DriveLetter, @{ n = 'Size'; e = { '{0:N1} GB' -f ($_.Size / 1GB) } } -AutoSize | Out-Host
Write-Host ("Will write {0} ({1} MiB), then NIXCFG with the repo{2} ({3:N1} GiB)." -f (Split-Path -Leaf $isoPath), [int]($isoBytes / 1MB), $(if ($key) { ' and the age key' } else { '' }), ($configMiB / 1024))
$answer = Read-Host "EVERYTHING ON DISK $Disk ($desc) WILL BE ERASED. Type YES"
if ($answer -cne 'YES') { Die 'Aborted; nothing written.' }

# Whether the stick holds the ISO as the file has it: all but the first
# sector, whose partition table lists NIXCFG too.
function Test-Iso {
    $count = [long][Math]::Floor($isoBytes / 512) * 512 - 512
    return [NixcfgDisk]::HashDisk($Disk, 512, $count) -eq [NixcfgDisk]::HashFile($isoPath, 512, $count)
}

Step 'Clearing the stick'
# Its partitions go first, so Windows has nothing mounted on it to guard.
try { Clear-Disk -Number $Disk -RemoveData -RemoveOEM -Confirm:$false } catch {
    # A stick that's blank already (or holds an ISO Windows doesn't read) is "not initialized".
    if ($_.Exception.Message -notmatch 'not.*initialized|RAW') { Die "Couldn't clear disk ${Disk}: $($_.Exception.Message)" }
}

Step 'Writing the ISO'
try {
    [NixcfgDisk]::WriteImage($Disk, $isoPath, $firstSector, $startSector * 512)
} catch {
    Die "Writing the stick failed: $($_.Exception.GetBaseException().Message)"
}

Step 'Formatting NIXCFG'
Update-Disk -Number $Disk -ErrorAction SilentlyContinue
$part = $null
for ($try = 0; $try -lt 20 -and -not $part; $try++) {
    Start-Sleep -Milliseconds 500
    Update-HostStorageCache -ErrorAction SilentlyContinue
    $part = Get-Partition -DiskNumber $Disk -ErrorAction SilentlyContinue | Where-Object { $_.Offset -eq $startSector * 512 }
}
if (-not $part) { Die "Windows doesn't show the new partition. Unplug the stick, plug it back in, and format its last partition as FAT32 named NIXCFG, then run this with -ConfigOnly." }
$why = Format-Nixcfg $part
if ($why) {
    # The ISO is the part that boots: said whether it's good before giving
    # up, so the stick is of use, with the repo on another one.
    Warn "Couldn't format NIXCFG: $why"
    Show-StickState
    Step 'Reading the ISO back from the stick'
    $good = $false
    try { $good = Test-Iso } catch { Warn "Reading the stick failed: $($_.Exception.GetBaseException().Message)" }
    if (-not $good) { Die "And the stick doesn't hold the ISO as written: it's likely failing (or not the size it claims). Try another stick." }
    Die "The ISO on the stick is good and boots, but the stick has no NIXCFG: the repo goes on a second stick instead (docs/installing.md, 'Files in a folder instead', from step 2; -Folder writes its files)."
}

Step 'Copying the repo'
$root = Get-NixcfgRoot
if (-not $root) { Die "NIXCFG got no drive letter; give it one in Disk Management, then run this with -ConfigOnly." }
Fill-Config $root (Join-Path $root 'personal-secrets') $key

Step 'Reading the ISO back from the stick (all but the partition table, which now lists NIXCFG too)'
if (-not (Test-Iso)) {
    Die "The stick doesn't hold what was written to it: it's likely failing (or not the size it claims). Try another stick."
}
Write-Host '    Written correctly.'

Write-Host ''
if ((Split-Path -Leaf $isoPath) -like 'succubios-installer*') {
    Write-Host 'Done. Boot the machine from the stick (UEFI), then run:'
    Write-Host '  sudo fresh-install'
} else {
    # NixOS's own ISO has no fresh-install command. The short way: fetch
    # the script, which searches the sticks and finds NIXCFG by itself.
    Write-Host 'Done. Boot the machine from the stick (UEFI). Online (a network cable, or nmtui'
    Write-Host 'for Wi-Fi), fetch the installer script and run it; it finds this stick by itself:'
    Write-Host '  sudo loadkeys br-abnt2    (first, only on an ABNT2 keyboard: the console starts in US)'
    Write-Host "  curl -LO $ScriptUrl"
    Write-Host '  sudo bash fresh-install.sh'
    # Offline: the ISO holds the stick's whole disk while running, so NIXCFG
    # only mounts through a loop device over that disk, at the partition's
    # offset.
    Write-Host 'Or offline, from the stick itself:'
    Write-Host '  sudo bash -c ''p=$(blkid -L NIXCFG); n=${p##*/}; d=$(basename $(readlink -f /sys/class/block/$n/..)); mount -o ro,loop,offset=$((512 * $(cat /sys/class/block/$n/start))) /dev/$d /mnt'''
    Write-Host '  sudo bash /mnt/succubi-os/fresh-install.sh'
}
Write-Host '(docs/installing.md has the rest.) Eject the stick before unplugging it.'
if ($script:Elevated) { Read-Host 'Press Enter to close' | Out-Null }
