<#
.SYNOPSIS
Makes the install stick from Windows, as prepare-usb.sh does from Linux
(docs/installing.md), or the two discs for installing in a virtual machine.

.DESCRIPTION
The stick gets:
  partitions 1-2  the live ISO: the desktop itself to look around in,
                  with a window that installs it, in minutes and without
                  internet. Windows can't build it, so it's downloaded from
                  the releases on GitHub, in parts (about 6 GB in all),
                  each checked against its SHA-256. When none is published,
                  or with -Minimal, NixOS's own minimal installer ISO instead
                  (text only; it downloads what it installs, and the script
                  says what to type). -Iso writes another one.
  partition 3     FAT32 "NIXCFG" (at most 31 GiB, Windows' FAT32 limit): what's
                  yours. With -Config, a config repo (the machines' own
                  settings: ~/.succubi-os on a machine that runs SuccubiOS)
                  with its age key next to flake.nix, which the installer
                  finds and installs from. Without, the stick installs a
                  new machine, which gets a config of its own. And an empty
                  personal-secrets folder for someone's own tokens (its
                  README.txt). The OS itself isn't here: it comes with the
                  ISO.

-VM DIR writes no stick: it puts the installer ISO and nixcfg.iso, a disc with
what NIXCFG would hold, in DIR, to attach to a VM (Hyper-V, VirtualBox,
VMware) as two CD/DVD drives.

-Folder DIR writes no stick either: it puts the installer ISO, and NIXCFG's
succubi-os and personal-secrets as plain folders, in DIR, to put on sticks by
other means (Rufus or balenaEtcher for the ISO, a stick labelled NIXCFG for
the folders).

-IsoOnly DIR writes no stick and takes nothing else: it downloads the live ISO into
DIR, checked and in one piece, for a tool that takes an ISO file (Ventoy,
Rufus, a virtual machine). It's what the Get-SuccubiOS-ISO.cmd attached to
each release runs (installer/get-iso.cmd), so that nobody has to join the
release's parts by hand. -Release picks which release, by its tag.

Run it from SuccubiOS's folder (a git clone or the downloaded zip), in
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
.PARAMETER IsoOnly
The folder to download the live ISO into, and nothing else.
.PARAMETER Release
The tag of the release to download the live ISO from. Default: the one named
after this version of the OS (v and the VERSION file next to this script),
which the workflow keeps up to date.
.PARAMETER Iso
An ISO file to write instead of downloading NixOS's.
.PARAMETER Config
The folder of the config repo to put on it. Default: none, for a new machine
with a new config.
.PARAMETER AgeKey
The config's age key (key.txt) to put on it. Default: asks; Enter goes without.
.PARAMETER Minimal
NixOS's own small text-only ISO instead of the live one.
.PARAMETER NoKey
Leave the age key off, without asking.
.PARAMETER ConfigOnly
Only refresh NIXCFG (config and key) on a stick made before; with -Folder,
only the succubi-os folder; with -VM, only nixcfg.iso.
#>
[CmdletBinding()]
param(
    [int]$Disk = -1,
    [string]$VM = '',
    [string]$Folder = '',
    [string]$IsoOnly = '',
    [string]$Release = '',
    [string]$Iso = '',
    [string]$Config = '',
    [string]$AgeKey = '',
    [switch]$NoKey,
    [switch]$ConfigOnly,
    [switch]$Minimal,
    # Set by the script itself when it starts again with administrator rights.
    [switch]$Elevated
)

# ASCII only in this file: Windows PowerShell reads a script without a BOM
# in the system's code page.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue' # Invoke-WebRequest crawls with it
Set-StrictMode -Version 2

# The OS: where the script is. Not what goes on NIXCFG.
$Repo = $PSScriptRoot
# How an installer that doesn't have it (NixOS's own ISO) gets the
# installer, as the end of this script shows. A fork changes this.
$RunInstaller = "sudo nix --extra-experimental-features 'nix-command flakes' run github:hellenast/succubi-os#fresh-install"
# Where the live ISO is published, in parts (.github/workflows/release-iso.yml):
# the release named after this version of the OS (VERSION, next to this
# script), which the workflow replaces each time it builds the ISO. -Release
# names another one, and is how the script is told which when it's run by
# itself, with no VERSION next to it (Get-SuccubiOS-ISO.cmd does).
$VersionFile = Join-Path $Repo 'VERSION'
if (-not $Release -and (Test-Path -LiteralPath $VersionFile)) { $Release = 'v' + (Get-Content -LiteralPath $VersionFile -TotalCount 1).Trim() }
$ReleaseUrl = 'https://github.com/hellenast/succubi-os/releases/download/' + $Release
$script:Elevated = [bool]$Elevated
$MinConfigMiB = 256
$MaxConfigMiB = 31 * 1024 # FAT32 as Windows makes it stops at 32 GB

function Die([string]$Message) {
    Write-Host "!! $Message" -ForegroundColor Red
    Remove-Stage
    if ($script:Elevated) { Read-Host 'Press Enter to close' | Out-Null }
    exit 1
}
# An error no Die foresaw (a cmdlet failing: errors stop the script) is
# shown the same way. Without this the elevated window closed with the
# script and took the message with it, leaving a stick that looks done.
trap {
    Die "Unexpected error at line $($_.InvocationInfo.ScriptLineNumber): $($_.Exception.Message) Nothing after it ran: a stick this was writing isn't finished, so don't install from it."
}
# What goes on NIXCFG is gathered in a folder of its own first, age key
# included: gone again however the script ends.
$script:Stage = $null
function Remove-Stage {
    if ($script:Stage -and (Test-Path -LiteralPath $script:Stage)) { Remove-Item -Recurse -Force -LiteralPath $script:Stage -ErrorAction SilentlyContinue }
    $script:Stage = $null
}
function Warn([string]$Message) { Write-Host "!! $Message" -ForegroundColor Yellow }
function Step([string]$Message) { Write-Host "==> $Message" -ForegroundColor Cyan }

# Test-Config DIR: DIR is a config repo: a flake with SuccubiOS as an input
# and machines in hosts (fresh-install.sh looks for the same). Not the OS
# itself, which has the installer in it.
function Test-Config([string]$Dir) {
    $flake = Join-Path $Dir 'flake.nix'
    if (-not (Test-Path -PathType Leaf $flake) -or -not (Test-Path -PathType Container (Join-Path $Dir 'hosts'))) { return $false }
    if (Test-Path -PathType Leaf (Join-Path $Dir 'fresh-install.sh')) { return $false }
    return [bool](Select-String -Quiet -SimpleMatch -Pattern 'succubi-os' -Path $flake)
}
# Test-OsCopy DIR: DIR is a copy of the OS, as sticks held one when the
# machines lived inside it.
function Test-OsCopy([string]$Dir) {
    return (Test-Path -PathType Leaf (Join-Path $Dir 'flake.nix')) -and (Test-Path -PathType Leaf (Join-Path $Dir 'fresh-install.sh'))
}

# -IsoOnly is the one thing done without the OS's folder: the script by
# itself, as the release's Get-SuccubiOS-ISO.cmd downloads it.
if (-not $IsoOnly -and -not (Test-Path (Join-Path $Repo 'flake.nix'))) { Die "$Repo doesn't look like SuccubiOS (no flake.nix)." }
if ($IsoOnly -and ($VM -or $Folder -or $Disk -ge 0 -or $Iso -or $Minimal -or $ConfigOnly -or $Config)) { Die '-IsoOnly only downloads the live ISO: leave the other options out.' }
if ($IsoOnly -and -not $Release) { Die "Which release to download isn't known: there's no VERSION file next to this script. Name it with -Release, e.g. -Release v0.0.1." }
if ($ConfigOnly -and -not $Config) { Die 'Nothing to refresh: -ConfigOnly copies a config repo again, and none was given (-Config DIR).' }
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
# The same for the config repo, a folder.
if ($Config) {
    if (-not (Test-Path -LiteralPath $Config -PathType Container)) { Die "-Config: no folder at $Config." }
    $Config = (Resolve-Path -LiteralPath $Config).Path
    $PSBoundParameters['Config'] = $Config
    if (-not (Test-Config $Config)) { Die "$Config isn't a config repo (a flake.nix with succubi-os as an input, next to hosts)." }
}

# --- Administrator rights (writing a whole disk takes them) ---

$identity = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
$isAdmin = $identity.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $VM -and -not $Folder -and -not $IsoOnly -and -not $isAdmin) {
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
using System.Collections.Generic;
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

    // The image from its second sector on, then NIXCFG's filesystem
    // (MakeFat32's file) at nixcfgAt. The first sector is left as Windows
    // cleared it: the stick has no partitions yet, so nothing of Windows'
    // is mounted on it, in the way of the writing or adding to it.
    public static void WriteBody(int disk, string image, string nixcfg, long nixcfgAt) {
        IntPtr buffer = Alloc();
        try {
            using (SafeFileHandle handle = Open(disk, true)) {
                Copy(handle, buffer, image, 512, 512, true);
                Copy(handle, buffer, nixcfg, 0, nixcfgAt, false);
                FlushFileBuffers(handle);
            }
        } finally {
            VirtualFree(buffer, UIntPtr.Zero, 0x8000);
        }
    }

    static void Copy(SafeFileHandle handle, IntPtr buffer, string file, long from, long to, bool show) {
        using (FileStream input = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.Read, Chunk)) {
            long total = input.Length, read = from;
            byte[] data = new byte[Chunk];
            input.Position = from;
            DateTime shown = DateTime.MinValue;
            while (true) {
                int count = 0, n;
                while (count < Chunk && (n = input.Read(data, count, Chunk - count)) > 0) count += n;
                if (count == 0) break;
                WriteAt(handle, buffer, data, count, to);
                to += count;
                read += count;
                if (show && ((DateTime.Now - shown).TotalMilliseconds > 500 || read == total)) {
                    Console.Write("\r    {0} / {1} MiB", read >> 20, total >> 20);
                    shown = DateTime.Now;
                }
            }
            if (show) Console.WriteLine();
        }
    }

    // The first sector, last: its partition table is what shows Windows
    // the stick's partitions, NIXCFG among them.
    public static void WriteFirstSector(int disk, byte[] firstSector) {
        IntPtr buffer = Alloc();
        try {
            using (SafeFileHandle handle = Open(disk, true)) {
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
    // --- NIXCFG's filesystem, made here and written like the ISO ---
    //
    // Windows isn't asked to format NIXCFG: on a stick that holds the ISO
    // it lists no volume for the partition (the ISO's partition table
    // comes with a second one, a GPT), and some Windows keep the partition
    // offline, where even format.com can't write. So the filesystem is
    // built in a file, FAT32 with long names, and goes on with the rest.

    class Node {
        public string Name, Source;
        public bool IsDir;
        public long Size, Clusters;
        public uint First;
        public DateTime Time;
        public List<Node> Children = new List<Node>();
    }

    static void Put16(byte[] to, int at, int value) { to[at] = (byte)value; to[at + 1] = (byte)(value >> 8); }
    static void Put32(byte[] to, int at, long value) { Put16(to, at, (int)(value & 0xFFFF)); Put16(to, at + 2, (int)((value >> 16) & 0xFFFF)); }

    static Node Scan(string path, string name) {
        Node node = new Node();
        node.Name = name;
        node.Source = path;
        node.IsDir = Directory.Exists(path);
        node.Time = node.IsDir ? Directory.GetLastWriteTime(path) : File.GetLastWriteTime(path);
        if (name.Length > 255) throw new IOException("A name over 255 characters: " + path);
        if (!node.IsDir) {
            node.Size = new FileInfo(path).Length;
            if (node.Size >= 0xFFFFFFFFL) throw new IOException("Too big for FAT32 (4 GiB): " + path);
            return node;
        }
        string[] entries = Directory.GetFileSystemEntries(path);
        Array.Sort(entries, StringComparer.Ordinal);
        foreach (string entry in entries) {
            // No links on FAT, and none followed.
            if ((File.GetAttributes(entry) & FileAttributes.ReparsePoint) != 0) continue;
            node.Children.Add(Scan(entry, Path.GetFileName(entry)));
        }
        return node;
    }

    // How many 32-byte entries a name takes: its long-name ones, and one.
    static int Entries(string name) { return (name.Length + 12) / 13 + 1; }

    static void Measure(Node node, bool root, int clusterBytes) {
        if (!node.IsDir) { node.Clusters = (node.Size + clusterBytes - 1) / clusterBytes; return; }
        long entries = root ? 1 : 2; // the label, or . and ..
        foreach (Node child in node.Children) { entries += Entries(child.Name); Measure(child, false, clusterBytes); }
        node.Clusters = Math.Max(1, (entries * 32 + clusterBytes - 1) / clusterBytes);
    }

    // Clusters in the order Write goes: a folder, then each thing in it.
    static void Place(Node node, ref long next) {
        node.First = node.Clusters > 0 ? (uint)next : 0;
        next += node.Clusters;
        foreach (Node child in node.Children) Place(child, ref next);
    }

    static void Chain(Node node, byte[] fat) {
        for (long i = 0; i < node.Clusters; i++)
            Put32(fat, (int)(node.First + i) * 4, i == node.Clusters - 1 ? 0x0FFFFFFF : node.First + i + 1);
        foreach (Node child in node.Children) Chain(child, fat);
    }

    static byte[] Entry(byte[] name, int attributes, uint first, long size, DateTime time) {
        byte[] entry = new byte[32];
        Array.Copy(name, entry, 11);
        entry[11] = (byte)attributes;
        int date = ((Math.Min(Math.Max(time.Year, 1980), 2107) - 1980) << 9) | (time.Month << 5) | time.Day;
        int clock = (time.Hour << 11) | (time.Minute << 5) | (time.Second / 2);
        Put16(entry, 14, clock); Put16(entry, 16, date); Put16(entry, 18, date);
        Put16(entry, 20, (int)(first >> 16));
        Put16(entry, 22, clock); Put16(entry, 24, date);
        Put16(entry, 26, (int)(first & 0xFFFF));
        Put32(entry, 28, size);
        return entry;
    }

    static byte[] Name11(string text) {
        byte[] name = new byte[11];
        for (int i = 0; i < 11; i++) name[i] = i < text.Length ? (byte)text[i] : (byte)' ';
        return name;
    }

    static byte[] Folder(Node node, Node parent, string label, int clusterBytes) {
        MemoryStream data = new MemoryStream();
        if (parent == null) {
            data.Write(Entry(Name11(label), 0x08, 0, 0, DateTime.Now), 0, 32);
        } else {
            data.Write(Entry(Name11("."), 0x10, node.First, 0, node.Time), 0, 32);
            // The top folder is cluster 0 to the ones in it.
            data.Write(Entry(Name11(".."), 0x10, parent.Source == null ? 0 : parent.First, 0, parent.Time), 0, 32);
        }
        int[] at = { 1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30 };
        int number = 0;
        foreach (Node child in node.Children) {
            // The short name nothing reads: the long one goes with every
            // entry, and keeps the name's case.
            byte[] name = Name11("N" + (++number).ToString("D7"));
            int sum = 0;
            for (int i = 0; i < 11; i++) sum = (((sum & 1) << 7) + (sum >> 1) + name[i]) & 0xFF;
            int pieces = (child.Name.Length + 12) / 13;
            for (int piece = pieces; piece >= 1; piece--) {
                byte[] entry = new byte[32];
                entry[0] = (byte)(piece | (piece == pieces ? 0x40 : 0));
                entry[11] = 0x0F;
                entry[13] = (byte)sum;
                for (int i = 0; i < 13; i++) {
                    int index = (piece - 1) * 13 + i;
                    Put16(entry, at[i], index < child.Name.Length ? child.Name[index] : index == child.Name.Length ? 0 : 0xFFFF);
                }
                data.Write(entry, 0, 32);
            }
            data.Write(Entry(name, child.IsDir ? 0x10 : 0x20, child.First, child.IsDir ? 0 : child.Size, child.Time), 0, 32);
        }
        byte[] all = new byte[node.Clusters * clusterBytes];
        Array.Copy(data.ToArray(), all, (int)data.Length);
        return all;
    }

    static void Write(Node node, Node parent, string label, int clusterBytes, Stream output) {
        if (node.IsDir) {
            byte[] folder = Folder(node, parent, label, clusterBytes);
            output.Write(folder, 0, folder.Length);
            foreach (Node child in node.Children) Write(child, node, label, clusterBytes, output);
            return;
        }
        long left = node.Size;
        byte[] data = new byte[1 << 20];
        using (FileStream input = new FileStream(node.Source, FileMode.Open, FileAccess.Read, FileShare.Read)) {
            int n;
            while (left > 0 && (n = input.Read(data, 0, (int)Math.Min(data.Length, left))) > 0) { output.Write(data, 0, n); left -= n; }
        }
        if (left > 0) throw new IOException("Got shorter while it was read: " + node.Source);
        long pad = node.Clusters * clusterBytes - node.Size;
        if (pad > 0) output.Write(new byte[pad], 0, (int)pad);
    }

    // What folder holds, as the start of a FAT32 filesystem of `sectors`
    // sectors that begins `hidden` sectors into its disk: everything up to
    // the last cluster in use, in the file `image`. The rest of the
    // partition is free space, and can hold anything.
    public static void MakeFat32(string folder, long sectors, long hidden, string label, string image) {
        long bytes = sectors * 512;
        // The cluster sizes Windows picks.
        int perCluster = bytes <= 260L << 20 ? 1 : bytes <= 8L << 30 ? 8 : bytes <= 16L << 30 ? 16 : 32;
        int clusterBytes = perCluster * 512;
        const int reserved = 32;
        long perFat = 128 * perCluster + 1; // sectors a FAT sector accounts for, both FATs counted
        long fatSectors = (sectors - reserved + perFat - 1) / perFat;
        long clusters = (sectors - reserved - 2 * fatSectors) / perCluster;
        if (clusters < 65525 || clusters > 0x0FFFFFF0) throw new IOException("No FAT32 of " + (bytes >> 20) + " MiB.");

        Node top = Scan(folder, "");
        Measure(top, true, clusterBytes);
        long next = 2;
        Place(top, ref next);
        // To the folders in it, the top one is cluster 0: told apart by Source.
        top.Source = null;
        if (next - 2 > clusters) throw new IOException("NIXCFG is too small for what goes on it: " + (((next - 2) * clusterBytes) >> 20) + " MiB.");

        byte[] fat = new byte[fatSectors * 512];
        Put32(fat, 0, 0x0FFFFFF8);
        Put32(fat, 4, 0x0FFFFFFF);
        Chain(top, fat);

        byte[] boot = new byte[512];
        boot[0] = 0xEB; boot[1] = 0x58; boot[2] = 0x90;
        Array.Copy(System.Text.Encoding.ASCII.GetBytes("MSWIN4.1"), 0, boot, 3, 8);
        Put16(boot, 11, 512);
        boot[13] = (byte)perCluster;
        Put16(boot, 14, reserved);
        boot[16] = 2;
        boot[21] = 0xF8;
        Put16(boot, 24, 63); Put16(boot, 26, 255);
        Put32(boot, 28, hidden);
        Put32(boot, 32, sectors);
        Put32(boot, 36, fatSectors);
        Put32(boot, 44, 2);  // the top folder's cluster
        Put16(boot, 48, 1);  // where the free-space sector is
        Put16(boot, 50, 6);  // and the spare boot sector
        boot[64] = 0x80;
        boot[66] = 0x29;
        Put32(boot, 67, DateTime.Now.Ticks & 0xFFFFFFFFL);
        Array.Copy(Name11(label), 0, boot, 71, 11);
        Array.Copy(System.Text.Encoding.ASCII.GetBytes("FAT32   "), 0, boot, 82, 8);
        boot[510] = 0x55; boot[511] = 0xAA;

        byte[] info = new byte[512];
        Put32(info, 0, 0x41615252);
        Put32(info, 484, 0x61417272);
        Put32(info, 488, clusters - (next - 2));
        Put32(info, 492, next);
        info[510] = 0x55; info[511] = 0xAA;

        byte[] start = new byte[reserved * 512];
        foreach (int copy in new int[] { 0, 6 }) {
            Array.Copy(boot, 0, start, copy * 512, 512);
            Array.Copy(info, 0, start, (copy + 1) * 512, 512);
            start[(copy + 2) * 512 + 510] = 0x55; start[(copy + 2) * 512 + 511] = 0xAA;
        }
        using (FileStream output = File.Create(image)) {
            output.Write(start, 0, start.Length);
            output.Write(fat, 0, fat.Length);
            output.Write(fat, 0, fat.Length);
            Write(top, null, label, clusterBytes, output);
        }
    }
}
'@

# --- The ISO ---

# Fetch-Text URL: what's at URL, as text. Fetch-File URL PATH: the same,
# into a file.
function Fetch-Text([string]$Url) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $text = (Invoke-WebRequest -UseBasicParsing $Url).Content
    if ($text -is [byte[]]) { $text = [Text.Encoding]::ASCII.GetString($text) }
    return $text
}
function Fetch-File([string]$Url, [string]$Path) {
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($curl) {
        & $curl.Source -fL --retry 3 --progress-bar -o $Path $Url
        if ($LASTEXITCODE -ne 0) { Die 'The download failed; run this again to carry on.' }
    } else {
        Start-BitsTransfer -Source $Url -Destination $Path
    }
}

# Get-LiveIso DIR: the live ISO (the desktop itself, with a window that
# installs it), from the OS's releases on GitHub, into DIR. A release's
# files can't be larger than 2 GiB, so it's there in parts, with a list of
# them and their SHA-256 (the ISO's own first): each part is checked, then
# the whole. One already there with the right checksum is reused, and so
# are the parts a run that stopped left. Returns nothing when there's no
# list to download (offline, or nothing published yet).
function Get-LiveIso([string]$Dir) {
    if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { return $null }
    $name = 'succubios-live-x86_64-linux.iso'
    try { $list = Fetch-Text "$ReleaseUrl/$name.sha256" } catch { return $null }
    $sha = ''
    $parts = @()
    foreach ($line in ($list -split "`n")) {
        $fields = -split $line.Trim()
        if (@($fields).Count -ne 2 -or $fields[0] -notmatch '^[0-9a-f]{64}$') { continue }
        if ($fields[1] -eq $name) { $sha = $fields[0] }
        elseif ($fields[1] -like "$name.part*") { $parts += [pscustomobject]@{ Sha = $fields[0]; Name = $fields[1] } }
    }
    if (-not $sha -or $parts.Count -eq 0) { Die "Unexpected list of parts at $ReleaseUrl/$name.sha256." }
    New-Item -ItemType Directory -Force -Path $Dir | Out-Null
    $path = Join-Path $Dir $name
    if ((Test-Path $path) -and (Get-FileHash -Algorithm SHA256 $path).Hash -eq $sha) {
        Step "$name already downloaded"
        return $path
    }
    foreach ($part in $parts) {
        $file = Join-Path $Dir $part.Name
        if ((Test-Path $file) -and (Get-FileHash -Algorithm SHA256 $file).Hash -eq $part.Sha) { continue }
        Step "Downloading $($part.Name) (of $($parts.Count) parts, up to 1.9 GB each)"
        Fetch-File "$ReleaseUrl/$($part.Name)" "$file.tmp"
        if ((Get-FileHash -Algorithm SHA256 "$file.tmp").Hash -ne $part.Sha) {
            Remove-Item "$file.tmp"
            Die "$($part.Name) doesn't match its SHA-256; run this again to download it once more."
        }
        Move-Item -Force "$file.tmp" $file
    }
    Step "Joining the $($parts.Count) parts"
    $joined = [IO.File]::Create("$path.part")
    try {
        foreach ($part in $parts) {
            $in = [IO.File]::OpenRead((Join-Path $Dir $part.Name))
            try { $in.CopyTo($joined, 4MB) } finally { $in.Dispose() }
        }
    } finally {
        $joined.Dispose()
    }
    if ((Get-FileHash -Algorithm SHA256 "$path.part").Hash -ne $sha) {
        Remove-Item "$path.part"
        Die "The joined ISO doesn't match its SHA-256; run this again."
    }
    Move-Item -Force "$path.part" $path
    foreach ($part in $parts) { Remove-Item (Join-Path $Dir $part.Name) }
    return $path
}

# Save-LiveIso DIR [ROOM]: -IsoOnly. The live ISO in DIR, whole and
# checked, and what to do with it. ROOM is the free space it wants there
# first: the parts and the ISO they're joined into are both on the disk
# for a moment, about 11 GB, and running out half way would leave someone
# with a download to start over.
function Save-LiveIso([string]$Dir, [long]$Room = 12GB) {
    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Dir)
    New-Item -ItemType Directory -Force -Path $full | Out-Null
    $free = ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($full))).AvailableFreeSpace
    $name = 'succubios-live-x86_64-linux.iso'
    if (-not (Test-Path (Join-Path $full $name)) -and $free -lt $Room) {
        Die "$full has $([int]($free / 1GB)) GB free, and the download needs $([int]($Room / 1GB)) GB while it's being put together (the ISO itself is under 6 GB). Make room, or move this file to a folder on another disk and run it there."
    }
    Step "The live ISO, from $ReleaseUrl, into $full"
    $path = Get-LiveIso $full
    if (-not $path) { Die "Nothing to download at ${ReleaseUrl}: no internet connection, or no ISO published there." }
    Write-Host ''
    Write-Host "Done: $path"
    Write-Host 'It was checked against its SHA-256: this is the whole ISO.'
    Write-Host '  Ventoy: copy that file to the Ventoy stick.'
    Write-Host '  A stick of its own: write it with Rufus (in DD mode) or balenaEtcher.'
    Write-Host 'Installing erases the whole disk you pick; looking around first touches nothing.'
}

if ($IsoOnly) {
    Save-LiveIso $IsoOnly
    exit 0
}

# Get-InstallerIso DIR: the ISO the stick boots, into DIR: the live one,
# or NixOS's own when that's asked for (-Minimal) or there's none to get.
function Get-InstallerIso([string]$Dir) {
    if (-not $Minimal) {
        $live = Get-LiveIso $Dir
        if ($live) { return $live }
        Step "No live ISO to download from $ReleaseUrl (offline, or none published yet): NixOS's own it is, text only"
    }
    return Get-Iso $Dir
}

# Get-Iso DIR: the latest minimal ISO of the NixOS release the flake follows,
# into DIR, checked against its published SHA-256. One already there with the
# right checksum is reused; older ones are removed.
function Get-Iso([string]$Dir) {
    $channel = 'nixos-unstable'
    $flake = Get-Content -Raw (Join-Path $Repo 'flake.nix')
    if ($flake -match 'nixpkgs\.url\s*=\s*"github:nixos/nixpkgs/(nixos-[0-9a-z.]+)"') { $channel = $Matches[1] }
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'aarch64' } else { 'x86_64' }
    $base = "https://channels.nixos.org/$channel/latest-nixos-minimal-$arch-linux.iso"
    try {
        $sums = Fetch-Text "$base.sha256"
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
    Fetch-File $base $part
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
    # A key is for a config's secrets: no config, no key.
    if ($NoKey -or -not $Config) { return $null }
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

# Remove-OsCopies DEST [-OnStick]: a stick made while the machines lived
# inside the OS holds a copy of the OS, in succubi-os (or nixos, its name
# before that). The ISO brings the OS now, and the installer would only say
# it found a copy it doesn't use: off the stick it goes. In a folder it
# could as well be someone's own clone: it stays, and when it's where the
# config's copy goes, it's theirs to move.
function Remove-OsCopies([string]$Dest, [switch]$OnStick) {
    foreach ($name in 'nixos', 'succubi-os') {
        $old = Join-Path $Dest $name
        if (-not (Test-OsCopy $old)) { continue }
        if ($OnStick) {
            Remove-Item -Recurse -Force -LiteralPath $old
            Write-Host "    $name held a copy of the OS, from when the machines lived inside it: removed (the ISO brings the OS)."
        } elseif ($name -eq 'succubi-os' -and $Config) {
            Die "$old, where the config's copy goes, is a copy of the OS: move it away, or pick another folder."
        }
    }
}

# Fill-Config DEST SECRETS KEY [-OnStick]: the config repo in
# DEST\succubi-os, with the age key, and a personal-secrets folder:
# SECRETS, kept as it is, or created. Without a config repo, only the
# folder. -OnStick: DEST is the stick's NIXCFG, where nothing else lives.
function Fill-Config([string]$Dest, [string]$Secrets, $Key, [switch]$OnStick) {
    $copy = Join-Path $Dest 'succubi-os'
    Remove-OsCopies $Dest -OnStick:$OnStick
    if ($Config) {
        # FAT keeps no symlinks: no `result` links. /MIR: a refresh leaves
        # no stale files. /A-:SH: .git and the like visible, for the disc's
        # sake.
        $null = & robocopy $Config $copy /MIR /COPY:DT /DCOPY:T /A-:SH /FFT /R:1 /W:1 /NFL /NDL /NJH /NJS /NP `
            /XD (Join-Path $Config 'result') /XF result 'result-*'
        if ($LASTEXITCODE -ge 8) { Die "Copying the config to $copy failed (robocopy exit $LASTEXITCODE)." }

        # Git for Windows checks files out with CRLF line endings by
        # default, which Linux reads as part of the text: back to LF, for
        # every text file (one without NUL bytes) but those in .git.
        $flake = [IO.File]::ReadAllBytes((Join-Path $copy 'flake.nix'))
        if ([Text.Encoding]::ASCII.GetString($flake).Contains("`r`n")) {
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
    } elseif (Test-Config $copy) {
        Write-Host '    No config repo to copy: the one already in succubi-os stays as it is.'
    } else {
        Write-Host '    No config repo: this installs a new machine, with a new config of its own (-Config DIR puts one along).'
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
    if ($Config) {
        $size = (Get-ChildItem -Recurse -File -Force $copy | Measure-Object -Sum Length).Sum
        Write-Host ('    {0:N1} MiB of config, from {1}.' -f ($size / 1MB), $Config)
    }
}

# Out-Dir DIR: DIR, made and absolute, as long as it's outside the OS and
# the config repo (which gets copied into it, and would then hold its own
# copy), and the config's copy wouldn't land on the config repo itself.
function Out-Dir([string]$Dir) {
    # Relative to where it's run from, unless it's absolute already.
    $full = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Dir)
    $sep = [IO.Path]::DirectorySeparatorChar
    foreach ($one in @($Repo, $Config) | Where-Object { $_ }) {
        $oneFull = [IO.Path]::GetFullPath($one).TrimEnd($sep) + $sep
        if (($full.TrimEnd($sep) + $sep).StartsWith($oneFull, [StringComparison]::OrdinalIgnoreCase)) {
            Die "$full is inside ${one}: pick a folder outside it."
        }
    }
    if ($Config -and ((Join-Path $full 'succubi-os').TrimEnd($sep) + $sep).Equals([IO.Path]::GetFullPath($Config).TrimEnd($sep) + $sep, [StringComparison]::OrdinalIgnoreCase)) {
        Die "$(Join-Path $full 'succubi-os'), where the config's copy goes, is the config repo itself: pick another folder."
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
    return Split-Path -Leaf (Get-InstallerIso $Dir)
}

# --- Files in a folder, to put on sticks by other means ---

if ($Folder) {
    $Folder = Out-Dir $Folder
    $isoName = Iso-Into $Folder
    $key = Get-AgeKey
    Step 'What NIXCFG holds'
    Fill-Config $Folder (Join-Path $Folder 'personal-secrets') $key
    $folders = if (Test-Path (Join-Path $Folder 'succubi-os')) { 'succubi-os and personal-secrets' } else { 'personal-secrets' }

    Write-Host ''
    Get-ChildItem $Folder | Format-Table Name, @{ n = 'MiB'; e = { if ($_.PSIsContainer) { '' } else { [int]($_.Length / 1MB) } } } -AutoSize | Out-Host
    Write-Host 'Done. To install from it:'
    Write-Host "  1. Write $isoName to a stick, with any tool that writes ISOs:"
    Write-Host '     Rufus (in DD mode) or balenaEtcher.'
    Write-Host "  2. Copy $folders to the top of a second stick, FAT32 or exFAT,"
    Write-Host '     labelled NIXCFG (Format... in Explorer, Volume label).'
    if ($key) { Write-Host '     succubi-os\key.txt is the age key: keep it safe.' }
    Write-Host '  3. Boot the first stick (UEFI) with both plugged in, then:'
    if ($isoName -like 'succubios-live*') {
        Write-Host '       The desktop starts, with a window to install it from (also in the'
        Write-Host '       launcher: Install SuccubiOS).'
    } elseif ($isoName -like 'succubios-installer*') {
        Write-Host '       sudo fresh-install'
    } else {
        Write-Host "       $RunInstaller"
    }
    if ($Config) { Write-Host "After changing the config: prepare-usb.ps1 -Folder $Folder -Config $Config -ConfigOnly" }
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
        $image.VolumeName = 'NIXCFG'               # what the installer looks for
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
    Write-Host "two CD/DVD drives: $isoName first, nixcfg.iso second. Boot it, then:"
    if ($isoName -like 'succubios-live*') {
        Write-Host '  The desktop starts, with a window to install it from (also in the launcher:'
        Write-Host '  Install SuccubiOS).'
    } elseif ($isoName -like 'succubios-installer*') {
        Write-Host '  sudo fresh-install'
    } else {
        Write-Host "  $RunInstaller"
    }
    if ($Config) { Write-Host "After changing the config: prepare-usb.ps1 -VM $VM -Config $Config -ConfigOnly" }
    if ($key) { Write-Host 'nixcfg.iso holds the age key: delete it once the VM is installed.' }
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

# For -ConfigOnly, NIXCFG is reached by its drive letter, not as one of
# Windows' volumes (Get-Volume): on a stick that holds the ISO, Windows has
# the partition and gives it a letter, but lists no volume for it. The
# ISO's partition table comes with a second one of another kind (GPT),
# and "No MSFT_Volume objects found" is all those commands say then.

# Get-Letter PARTITION: its drive letter, given one if it has none. Nothing
# when Windows won't give it one. A partition Windows has offline is
# brought online first: some Windows leave the stick's that way, and an
# offline one takes a letter but shows no label, and no files.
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

if ($ConfigOnly) {
    $root = Get-NixcfgRoot
    if (-not $root) { Die "Windows shows no NIXCFG on disk $Disk ($desc): the stick has none, or this Windows won't open it. Without -ConfigOnly the whole stick is written again, NIXCFG with it (what its personal-secrets holds isn't kept)." }
    $key = Get-AgeKey
    Step "Refreshing NIXCFG ($root) on disk $Disk ($desc)"
    Fill-Config $root (Join-Path $root 'personal-secrets') $key -OnStick
    Write-Host 'Done.'
    if ($script:Elevated) { Read-Host 'Press Enter to close' | Out-Null }
    exit 0
}

if ($Iso) {
    $isoPath = (Resolve-Path $Iso).Path
} else {
    # Downloads are kept for the next stick.
    $isoPath = Get-InstallerIso (Join-Path $env:LOCALAPPDATA 'nixos-installer')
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
$holds = if ($Config) { "the config ($Config)" + $(if ($key) { ' and its age key' } else { '' }) } else { 'no config (a new machine gets a new one)' }
Write-Host ("Will write {0} ({1} MiB), then NIXCFG with {2} ({3:N1} GiB)." -f (Split-Path -Leaf $isoPath), [int]($isoBytes / 1MB), $holds, ($configMiB / 1024))
$answer = Read-Host "EVERYTHING ON DISK $Disk ($desc) WILL BE ERASED. Type YES"
if ($answer -cne 'YES') { Die 'Aborted; nothing written.' }

# NIXCFG's filesystem is made here, in a file, and written to the stick
# like the ISO (MakeFat32 says why Windows isn't asked to format it). All
# of it before the stick is touched: what fails here leaves it as it was.
Step 'Gathering what NIXCFG holds'
$script:Stage = Join-Path ([IO.Path]::GetTempPath()) ('nixcfg-' + [Guid]::NewGuid().ToString('N'))
$files = Join-Path $script:Stage 'files'
$nixcfg = Join-Path $script:Stage 'nixcfg.img'
New-Item -ItemType Directory -Force -Path $files | Out-Null
Fill-Config $files (Join-Path $files 'personal-secrets') $key
try {
    [NixcfgDisk]::MakeFat32($files, $configMiB * 2048, $startSector, 'NIXCFG', $nixcfg)
} catch {
    Die "Making NIXCFG's filesystem failed: $($_.Exception.GetBaseException().Message)"
}
$nixcfgBytes = (Get-Item $nixcfg).Length

Step 'Clearing the stick'
# Its partitions go first, so Windows has nothing mounted on it to guard.
try { Clear-Disk -Number $Disk -RemoveData -RemoveOEM -Confirm:$false } catch {
    # A stick that's blank already (or holds an ISO Windows doesn't read) is "not initialized".
    if ($_.Exception.Message -notmatch 'not.*initialized|RAW') { Die "Couldn't clear disk ${Disk}: $($_.Exception.Message)" }
}

Step 'Writing the ISO, and NIXCFG after it'
try {
    [NixcfgDisk]::WriteBody($Disk, $isoPath, $nixcfg, $startSector * 512)
} catch {
    Die "Writing the stick failed: $($_.Exception.GetBaseException().Message)"
}

# Read back while the stick still has no partition table: Windows mounts
# nothing of it, and so adds nothing to what's compared.
Step 'Reading the stick back'
$failing = "The stick doesn't hold what was written to it: it's likely failing (or not the size it claims). Try another stick."
try {
    $isoCount = [long][Math]::Floor($isoBytes / 512) * 512 - 512
    if ([NixcfgDisk]::HashDisk($Disk, 512, $isoCount) -ne [NixcfgDisk]::HashFile($isoPath, 512, $isoCount)) { Die $failing }
    if ([NixcfgDisk]::HashDisk($Disk, $startSector * 512, $nixcfgBytes) -ne [NixcfgDisk]::HashFile($nixcfg, 0, $nixcfgBytes)) { Die $failing }
    # And then the partition table, the stick's first sector.
    [NixcfgDisk]::WriteFirstSector($Disk, $firstSector)
    $sha = [Security.Cryptography.SHA256]::Create()
    if ([NixcfgDisk]::HashDisk($Disk, 0, 512) -ne [BitConverter]::ToString($sha.ComputeHash($firstSector))) { Die $failing }
} catch {
    Die "Reading the stick back failed: $($_.Exception.GetBaseException().Message)"
}
Remove-Stage
Write-Host '    Written correctly.'

Write-Host ''
if ((Split-Path -Leaf $isoPath) -like 'succubios-live*') {
    Write-Host 'Done. Boot the machine from the stick (UEFI): the desktop starts, with a window'
    Write-Host 'to install it from (also in the launcher: Install SuccubiOS). Nothing on the'
    Write-Host 'machine is touched before that window''s last button.'
} elseif ((Split-Path -Leaf $isoPath) -like 'succubios-installer*') {
    Write-Host 'Done. Boot the machine from the stick (UEFI), then run:'
    Write-Host '  sudo fresh-install'
} else {
    # NixOS's own ISO has no fresh-install command: Nix fetches it, and
    # it searches the sticks and finds NIXCFG by itself.
    Write-Host 'Done. Boot the machine from the stick (UEFI). Online (a network cable, or nmtui'
    Write-Host 'for Wi-Fi), run the installer; Nix fetches it, and it finds this stick by itself:'
    Write-Host '  sudo loadkeys br-abnt2    (first, only on an ABNT2 keyboard: the console starts in US)'
    Write-Host "  $RunInstaller"
}
Write-Host '(docs/installing.md has the rest.) Eject the stick before unplugging it.'
if ($script:Elevated) { Read-Host 'Press Enter to close' | Out-Null }
