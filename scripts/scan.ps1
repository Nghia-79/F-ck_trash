$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$uiHelper   = Join-Path $scriptRoot "console_ui.ps1"
if (Test-Path -LiteralPath $uiHelper) { . $uiHelper; Set-ConsoleFontSize -SizeY 22 }
$baseDir    = Split-Path -Parent $scriptRoot
$reportDir  = Join-Path $baseDir "reports"
if (-not (Test-Path $reportDir)) { New-Item -ItemType Directory -Path $reportDir -Force | Out-Null }

$machine   = $env:COMPUTERNAME
$userName  = $env:USERNAME
$userProf  = $env:USERPROFILE
$now       = Get-Date
$nowUtc    = $now.ToUniversalTime()
$stamp     = $now.ToString("yyyyMMdd_HHmmss")
$displayDt = $now.ToString("dd/MM/yyyy HH:mm")

$LARGE_FILE_MIN_MB = 100
$STALE_DAYS        = 180
$STALE_MIN_MB      = 100
$JUNK_MIN_MB       = 50

Write-Host "[1/5] Đang đọc thông tin hệ thống & các ổ đĩa..." -ForegroundColor Cyan

# --- 1. Drive info ---
$drives = @()
foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
    if ($d.IsReady -and $d.DriveType -eq 'Fixed') {
        $tot  = [math]::Round($d.TotalSize / 1GB, 2)
        $free = [math]::Round($d.AvailableFreeSpace / 1GB, 2)
        $used = [math]::Round(($d.TotalSize - $d.AvailableFreeSpace) / 1GB, 2)
        $pct  = if ($d.TotalSize -gt 0) { [math]::Round((($d.TotalSize - $d.AvailableFreeSpace) / $d.TotalSize) * 100, 1) } else { 0 }
        $drives += [PSCustomObject]@{
            Name    = $d.Name
            Label   = $d.VolumeLabel
            TotalGB = $tot
            UsedGB  = $used
            FreeGB  = $free
            PctUsed = $pct
        }
    }
}

$hasD = $null -ne ($drives | Where-Object { $_.Name -eq "D:\" })
$osInfo = Get-CimInstance Win32_OperatingSystem
$osName = if ($osInfo) { $osInfo.Caption } else { [Environment]::OSVersion.VersionString }
$ramGB  = if ($osInfo) { [math]::Round($osInfo.TotalVisibleMemorySize / 1MB, 1) } else { 0 }

# --- 2. Running processes & Startup apps ---
Write-Host "[2/5] Đang kiểm tra chương trình đang chạy & khởi động cùng Windows..." -ForegroundColor Cyan
$runningProcs = @()
$procNamesSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$ignoreProcNames = @('svchost','system','idle','registry','smss','csrss','wininit','services','lsass','winlogon','dwm','fontdrvhost','conhost','explorer','runtimebroker','searchhost','sihost','taskhostw','ctfmon','powershell','cmd','pwsh','audiodg','spoolsv','dllhost','wmiprvse','msmpeng','securityhealthsystray')

Get-Process | ForEach-Object {
    $pn = $_.ProcessName
    if (-not [string]::IsNullOrWhiteSpace($pn)) {
        $memMB = [math]::Round($_.WorkingSet64 / 1MB, 1)
        if ($memMB -ge 20 -and (-not $ignoreProcNames.Contains($pn.ToLower()))) {
            $null = $procNamesSet.Add($pn)
            $runningProcs += [PSCustomObject]@{
                Name  = $pn
                MemMB = $memMB
            }
        }
    }
}
$topProcs = $runningProcs | Group-Object Name | ForEach-Object {
    [PSCustomObject]@{
        Name  = $_.Name
        Count = $_.Count
        MemMB = [math]::Round(($_.Group | Measure-Object MemMB -Sum).Sum, 1)
    }
} | Sort-Object MemMB -Descending | Select-Object -First 20

$startupItems = @()
$startupRegPaths = @(
    @{ Path = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"; Scope = "User" },
    @{ Path = "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run"; Scope = "System" }
)
foreach ($sp in $startupRegPaths) {
    if (Test-Path $sp.Path) {
        $props = Get-ItemProperty $sp.Path
        $props.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS(Path|ParentPath|ChildName|Drive|Provider)$' } | ForEach-Object {
            $startupItems += [PSCustomObject]@{
                Name    = $_.Name
                Scope   = $sp.Scope
                Command = [string]$_.Value
            }
        }
    }
}
$startupFolder = [Environment]::GetFolderPath('Startup')
if (Test-Path $startupFolder) {
    Get-ChildItem -LiteralPath $startupFolder -File | ForEach-Object {
        $startupItems += [PSCustomObject]@{
            Name    = $_.BaseName
            Scope   = "StartupFolder"
            Command = $_.FullName
        }
    }
}

# --- 3. Fast C# Multi-threaded Disk Scanner v2.0 ---
$scanTargets = @("C:\")
if ($hasD) { $scanTargets += "D:\" }
Write-Host ("[3/5] Đang quét đa luồng ổ {0} (thường mất 20 - 60 giây)..." -f ($scanTargets -join " & ")) -ForegroundColor Cyan

$scannerCode = @"
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

public class DiskFileHit {
    public string FullPath;
    public long SizeBytes;
    public DateTime LastWriteUtc;
}

public class DiskDirHit {
    public string FullPath;
    public long SizeBytes;
    public long RecentBytes24h;
    public int FileCount;
    public DateTime NewestWriteUtc;
    public string Kind;
}

public class UsbDiskScannerV2 {
    public ConcurrentDictionary<string, long> DirSizes = new ConcurrentDictionary<string, long>(StringComparer.OrdinalIgnoreCase);
    public ConcurrentDictionary<string, DateTime> DirNewest = new ConcurrentDictionary<string, DateTime>(StringComparer.OrdinalIgnoreCase);
    public ConcurrentDictionary<string, long> DirRecent24h = new ConcurrentDictionary<string, long>(StringComparer.OrdinalIgnoreCase);
    public ConcurrentBag<DiskFileHit> LargeFiles = new ConcurrentBag<DiskFileHit>();
    public ConcurrentBag<DiskDirHit> JunkDirs = new ConcurrentBag<DiskDirHit>();
    public ConcurrentBag<DiskDirHit> StaleDirs = new ConcurrentBag<DiskDirHit>();

    public long TotalScannedBytes = 0;
    public int DeniedDirs = 0;

    private HashSet<string> trackParents;
    private HashSet<string> junkNames;
    private HashSet<string> devJunkNames;
    private long largeMinBytes;
    private long junkMinBytes;
    private long staleMinBytes;
    private DateTime recentCutoffUtc;
    private DateTime staleCutoffUtc;

    public UsbDiskScannerV2(string[] parents, long largeMinBytes, long junkMinBytes, long staleMinBytes, int staleDays) {
        trackParents = new HashSet<string>(parents, StringComparer.OrdinalIgnoreCase);
        this.largeMinBytes = largeMinBytes;
        this.junkMinBytes = junkMinBytes;
        this.staleMinBytes = staleMinBytes;
        this.recentCutoffUtc = DateTime.UtcNow.AddHours(-24);
        this.staleCutoffUtc = DateTime.UtcNow.AddDays(-staleDays);

        junkNames = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
            "Cache", "Cache_Data", "Code Cache", "GPUCache", "ShaderCache", "GrShaderCache",
            "CrashDumps", "CrashReports", "WER", "Logs", "log", "Temp", "tmp",
            "Service Worker", "Media Cache", "Media Cache Files", "Peak Files",
            "OptGuideOnDeviceModel", "Download", "SoftwareDistribution"
        };
        devJunkNames = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
            "node_modules", "__pycache__", ".venv", "venv", "obj", "target", ".gradle", ".pytest_cache"
        };
    }

    private bool IsSystemPath(string path) {
        string p = path.ToUpperInvariant();
        if (p.StartsWith(@"C:\WINDOWS")) return true;
        if (p.StartsWith(@"C:\PROGRAM FILES")) return true;
        if (p.StartsWith(@"C:\PROGRAMDATA")) return true;
        if (p.Contains(@"\APPDATA\LOCAL\PROGRAMS\")) return true;
        if (p.Contains(@"\WINDOWSAPPS\")) return true;
        if (p.Contains(@"\$RECYCLE.BIN")) return true;
        if (p.Contains(@"\SYSTEM VOLUME INFORMATION")) return true;
        return false;
    }

    private bool IsProtectedAppOrSdkPath(string path) {
        string p = path.ToUpperInvariant();
        if (p.Contains(@"\APPDATA\LOCAL\PROGRAMS\")) return true;
        if (p.Contains(@"\RESOURCES\APP\NODE_MODULES")) return true;
        if (p.Contains(@"\RESOURCES\APP.ASAR")) return true;
        if (p.Contains(@"\FLUTTER\BIN\CACHE")) return true;
        if (p.Contains(@"\WINDOWSAPPS\")) return true;
        return false;
    }

    private bool IsStaleScanEligible(string path, int depth) {
        if (depth < 1 || depth > 4) return false;
        string p = path.ToUpperInvariant();
        if (p.StartsWith(@"D:\")) {
            if (p.Contains(@"\$RECYCLE.BIN") || p.Contains(@"\SYSTEM VOLUME INFORMATION")) return false;
            return true;
        }
        if (p.StartsWith(@"C:\USERS\")) {
            if (p.Contains(@"\APPDATA\")) return false;
            return true;
        }
        return false;
    }

    public struct NodeStats {
        public long Size;
        public long Recent24h;
        public int Files;
        public DateTime NewestUtc;
    }

    public long ScanTree(string rootPath, int initialDepth) {
        var stats = ScanRecursive(rootPath, initialDepth, true);
        string key = rootPath.TrimEnd('\\');
        DirSizes[key] = stats.Size;
        DirNewest[key] = stats.NewestUtc;
        DirRecent24h[key] = stats.Recent24h;
        return stats.Size;
    }

    private NodeStats ScanRecursive(string path, int depth, bool allowParallel) {
        NodeStats total = new NodeStats { Size = 0, Recent24h = 0, Files = 0, NewestUtc = DateTime.MinValue };
        bool sysPath = IsSystemPath(path);
        DirectoryInfo di;
        try {
            di = new DirectoryInfo(path);
            foreach (var fi in di.EnumerateFiles()) {
                try {
                    long len = fi.Length;
                    DateTime lw = fi.LastWriteTimeUtc;
                    total.Size += len;
                    total.Files++;
                    if (lw > total.NewestUtc) total.NewestUtc = lw;
                    if (lw >= recentCutoffUtc) total.Recent24h += len;
                    Interlocked.Add(ref TotalScannedBytes, len);
                    if (len >= largeMinBytes) {
                        LargeFiles.Add(new DiskFileHit { FullPath = fi.FullName, SizeBytes = len, LastWriteUtc = lw });
                    }
                } catch { }
            }

            var subs = new List<DirectoryInfo>();
            foreach (var sub in di.EnumerateDirectories()) {
                try {
                    if ((sub.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                    subs.Add(sub);
                } catch { Interlocked.Increment(ref DeniedDirs); }
            }

            bool trackHere = trackParents.Contains(path.TrimEnd('\\'));
            if (allowParallel && subs.Count > 1) {
                Parallel.ForEach(subs, new ParallelOptions { MaxDegreeOfParallelism = 8 }, sub => {
                    var cs = ScanRecursive(sub.FullName, depth + 1, false);
                    Interlocked.Add(ref total.Size, cs.Size);
                    Interlocked.Add(ref total.Recent24h, cs.Recent24h);
                    Interlocked.Add(ref total.Files, cs.Files);
                    lock (this) {
                        if (cs.NewestUtc > total.NewestUtc) total.NewestUtc = cs.NewestUtc;
                    }
                    if (trackHere) {
                        DirSizes[sub.FullName] = cs.Size;
                        DirNewest[sub.FullName] = cs.NewestUtc;
                        DirRecent24h[sub.FullName] = cs.Recent24h;
                    }
                });
            } else {
                foreach (var sub in subs) {
                    var cs = ScanRecursive(sub.FullName, depth + 1, false);
                    total.Size += cs.Size;
                    total.Recent24h += cs.Recent24h;
                    total.Files += cs.Files;
                    if (cs.NewestUtc > total.NewestUtc) total.NewestUtc = cs.NewestUtc;
                    if (trackHere) {
                        DirSizes[sub.FullName] = cs.Size;
                        DirNewest[sub.FullName] = cs.NewestUtc;
                        DirRecent24h[sub.FullName] = cs.Recent24h;
                    }
                }
            }

            string folderName = di.Name;
            if (!string.IsNullOrEmpty(folderName) && total.Size >= junkMinBytes && !IsProtectedAppOrSdkPath(path)) {
                if (junkNames.Contains(folderName) && !(path.ToUpperInvariant().StartsWith(@"C:\WINDOWS\") && !path.ToUpperInvariant().Contains("SOFTWAREDISTRIBUTION") && !folderName.Equals("Temp", StringComparison.OrdinalIgnoreCase))) {
                    JunkDirs.Add(new DiskDirHit {
                        FullPath = path,
                        SizeBytes = total.Size,
                        RecentBytes24h = total.Recent24h,
                        FileCount = total.Files,
                        NewestWriteUtc = total.NewestUtc,
                        Kind = "CACHE_TEMP"
                    });
                } else if (devJunkNames.Contains(folderName) && !sysPath) {
                    JunkDirs.Add(new DiskDirHit {
                        FullPath = path,
                        SizeBytes = total.Size,
                        RecentBytes24h = total.Recent24h,
                        FileCount = total.Files,
                        NewestWriteUtc = total.NewestUtc,
                        Kind = "DEV_BUILD"
                    });
                }
            }

            if (IsStaleScanEligible(path, depth) && total.Size >= staleMinBytes && total.NewestUtc != DateTime.MinValue && total.NewestUtc <= staleCutoffUtc) {
                StaleDirs.Add(new DiskDirHit {
                    FullPath = path,
                    SizeBytes = total.Size,
                    RecentBytes24h = total.Recent24h,
                    FileCount = total.Files,
                    NewestWriteUtc = total.NewestUtc,
                    Kind = "STALE"
                });
            }
        } catch {
            Interlocked.Increment(ref DeniedDirs);
        }
        return total;
    }

    public static long SingleDirSize(string path) {
        if (!Directory.Exists(path)) return 0;
        long size = 0;
        try {
            var di = new DirectoryInfo(path);
            if ((di.Attributes & FileAttributes.ReparsePoint) != 0) return 0;
            foreach (var fi in di.EnumerateFiles()) { try { size += fi.Length; } catch { } }
            foreach (var sub in di.EnumerateDirectories()) {
                try {
                    if ((sub.Attributes & FileAttributes.ReparsePoint) != 0) continue;
                    size += SingleDirSize(sub.FullName);
                } catch { }
            }
        } catch { }
        return size;
    }
}
"@

if (-not ("UsbDiskScannerV2" -as [type])) {
    Add-Type -TypeDefinition $scannerCode
}

$trackParents = @(
    "C:",
    "C:\Users",
    $userProf,
    "$userProf\AppData",
    "$userProf\AppData\Local",
    "$userProf\AppData\Local\Programs",
    "$userProf\AppData\Local\Google",
    "$userProf\AppData\Local\Google\Chrome\User Data",
    "$userProf\AppData\Local\Microsoft\Edge\User Data",
    "$userProf\AppData\Local\CocCoc\Browser\User Data",
    "$userProf\AppData\Local\Packages",
    "$userProf\AppData\Roaming",
    "$userProf\AppData\LocalLow",
    "C:\Program Files",
    "C:\Program Files (x86)",
    "C:\ProgramData",
    "C:\Windows",
    "D:"
)

$scanner = [UsbDiskScannerV2]::new(
    [string[]]$trackParents,
    [long]($LARGE_FILE_MIN_MB * 1MB),
    [long]($JUNK_MIN_MB * 1MB),
    [long]($STALE_MIN_MB * 1MB),
    [int]$STALE_DAYS
)

$rootFolderC = @()
$rootFolderD = @()
$rootFilesC  = @()
$rootFilesD  = @()

foreach ($drv in $scanTargets) {
    $drvLabel = $drv.TrimEnd('\')
    Write-Host ("   === Quét ổ {0} ===" -f $drv) -ForegroundColor Cyan
    $rootDirs = Get-ChildItem -LiteralPath $drv -Force -Directory | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) }
    $collected = @()
    foreach ($rd in $rootDirs) {
        Write-Host ("   -> Quét {0}..." -f $rd.FullName) -ForegroundColor DarkGray
        $sz = $scanner.ScanTree($rd.FullName, 1)
        $gb = [math]::Round($sz / 1GB, 2)
        if ($gb -ge 0.05) {
            $collected += [PSCustomObject]@{ Path = $rd.FullName; GB = $gb; Bytes = $sz }
        }
    }
    $collected = @($collected | Sort-Object Bytes -Descending)
    $rfiles = @()
    Get-ChildItem -LiteralPath $drv -Force -File | Sort-Object Length -Descending | ForEach-Object {
        $gb = [math]::Round($_.Length / 1GB, 2)
        if ($_.Length -ge ($LARGE_FILE_MIN_MB * 1MB)) {
            $scanner.LargeFiles.Add([DiskFileHit]@{
                FullPath     = $_.FullName
                SizeBytes    = $_.Length
                LastWriteUtc = $_.LastWriteTimeUtc
            })
        }
        if ($gb -ge 0.05) {
            $rfiles += [PSCustomObject]@{ Path = $_.FullName; GB = $gb; Bytes = $_.Length }
        }
    }
    if ($drvLabel -eq "C:") {
        $rootFolderC = $collected
        $rootFilesC  = $rfiles
    } elseif ($drvLabel -eq "D:") {
        $rootFolderD = $collected
        $rootFilesD  = $rfiles
    }
}

function Get-TopChildren($parentPath, $topN, $minGB) {
    $prefix = $parentPath.TrimEnd('\') + '\'
    $minBytes = [long]($minGB * 1GB)
    $res = @()
    $scanner.DirSizes.GetEnumerator() | Where-Object {
        $_.Key.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) -and
        ($_.Key.Substring($prefix.Length).IndexOf('\') -eq -1) -and
        ($_.Value -ge $minBytes)
    } | Sort-Object Value -Descending | Select-Object -First $topN | ForEach-Object {
        $res += [PSCustomObject]@{ Path = $_.Key; GB = [math]::Round($_.Value / 1GB, 2); Bytes = $_.Value }
    }
    return $res
}

# --- 4. Classify Large Files, Active Junk & Stale Folders ---
Write-Host "[4/5] Đang phân loại file lớn, thư mục bỏ lâu & rác tự sinh..." -ForegroundColor Cyan

$privateRoots = @(
    "$userProf\Pictures",
    "$userProf\Videos",
    "$userProf\Documents",
    "$userProf\Desktop",
    "$userProf\Music"
)
function Mask-PrivatePath($fullPath) {
    foreach ($pr in $privateRoots) {
        if ($fullPath.StartsWith($pr + "\", [StringComparison]::OrdinalIgnoreCase)) {
            $ext = [System.IO.Path]::GetExtension($fullPath)
            return "$pr\[Private_File_Hidden$ext]"
        }
    }
    return $fullPath
}

function Classify-LargeFile($fullPath, $ageDays) {
    $p = $fullPath.ToUpperInvariant()
    $ext = [System.IO.Path]::GetExtension($fullPath).ToLowerInvariant()
    $name = [System.IO.Path]::GetFileName($fullPath).ToLowerInvariant()

    if ($name -in @('pagefile.sys','hiberfil.sys','swapfile.sys') -or
        $p.StartsWith('C:\WINDOWS\') -or
        $p.StartsWith('C:\PROGRAM FILES\') -or
        $p.StartsWith('C:\PROGRAM FILES (X86)\') -or
        $p.Contains('\APPDATA\LOCAL\PROGRAMS\') -or
        $p.Contains('\WINDOWSAPPS\') -or
        $p.Contains('\FLUTTER\BIN\CACHE\') -or
        $p.Contains('\SYSTEM VOLUME INFORMATION\')) {
        return @{ Risk = 'RED'; Cat = 'Hệ thống / File cài đặt app'; Advice = 'KHÔNG xóa tay' }
    }
    if ($p.Contains('\$RECYCLE.BIN\')) {
        return @{ Risk = 'GREEN'; Cat = 'Thùng rác'; Advice = 'Kiểm tra và dọn Recycle Bin' }
    }
    if ($ext -in @('.log','.tmp','.dmp','.bak','.old') -or
        $p.Contains('\APPDATA\LOCAL\TEMP\') -or
        $p.Contains('\CRASHDUMPS\') -or
        $p.Contains('\OPTGUIDEONDEVICEMODEL\') -or
        $p.Contains('\CODE CACHE\') -or
        $p.Contains('\GPUCACHE\') -or
        $p.Contains('\CACHE_DATA\')) {
        return @{ Risk = 'GREEN'; Cat = 'Rác tự sinh / Cache'; Advice = 'Xóa an toàn (ứng dụng tự tạo lại)' }
    }
    if ($ext -in @('.exe','.msi') -and $p.Contains('\DOWNLOADS\') -and $ageDays -ge 60) {
        return @{ Risk = 'GREEN'; Cat = 'Bộ cài cũ (Downloads)'; Advice = 'Xóa được nếu đã cài xong' }
    }
    if ($ext -in @('.mp4','.mkv','.avi','.mov','.wmv','.flv','.webm')) {
        return @{ Risk = 'YELLOW'; Cat = 'Video'; Advice = 'Kiểm tra & lưu trữ / xóa nếu không cần' }
    }
    if ($ext -in @('.zip','.rar','.7z','.tar','.gz','.bz2')) {
        return @{ Risk = 'YELLOW'; Cat = 'File nén'; Advice = 'Kiểm tra xem đã giải nén / dùng xong chưa' }
    }
    if ($ext -in @('.iso','.img','.vhdx','.vhd','.vmdk','.ova')) {
        return @{ Risk = 'YELLOW'; Cat = 'File ảnh đĩa / Máy ảo'; Advice = 'Nặng - xóa nếu không dùng máy ảo/bộ cài' }
    }
    if ($ext -in @('.exe','.msi','.dmg')) {
        return @{ Risk = 'YELLOW'; Cat = 'Bộ cài phần mềm'; Advice = 'Xóa nếu đã cài xong phần mềm' }
    }
    return @{ Risk = 'YELLOW'; Cat = 'File dữ liệu lớn'; Advice = 'Kiểm tra trước khi xóa (ưu tiên bỏ vào Thùng rác)' }
}

# Deduplicate large files by FullPath
$seenPaths = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$largeFilesList = @()
foreach ($hit in $scanner.LargeFiles) {
    if (-not $seenPaths.Add($hit.FullPath)) { continue }
    $ageDays = [int][math]::Max(0, ($nowUtc - $hit.LastWriteUtc).TotalDays)
    $cls = Classify-LargeFile $hit.FullPath $ageDays
    $driveLetter = if ($hit.FullPath.Length -ge 2) { $hit.FullPath.Substring(0, 2).ToUpper() } else { "?" }
    $largeFilesList += [PSCustomObject]@{
        Path       = $hit.FullPath
        MaskedPath = (Mask-PrivatePath $hit.FullPath)
        Drive      = $driveLetter
        MB         = [math]::Round($hit.SizeBytes / 1MB, 1)
        GB         = [math]::Round($hit.SizeBytes / 1GB, 2)
        Bytes      = $hit.SizeBytes
        Modified   = $hit.LastWriteUtc.ToLocalTime().ToString("dd/MM/yyyy")
        AgeDays    = $ageDays
        Ext        = [System.IO.Path]::GetExtension($hit.FullPath).ToLowerInvariant()
        Risk       = $cls.Risk
        Category   = $cls.Cat
        Advice     = $cls.Advice
    }
}
$largeFilesList = $largeFilesList | Sort-Object Bytes -Descending | Select-Object -First 200

# Match junk folders against running processes
function Match-RunningProcess($folderPath) {
    $matched = @()
    foreach ($pn in $procNamesSet) {
        if ($pn.Length -ge 4 -and $folderPath.IndexOf($pn, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
            $matched += $pn
        }
    }
    if ($matched.Count -gt 0) { return ($matched | Select-Object -Unique -First 3) -join ", " }
    return ""
}

# Deduplicate parent/child junk folders (keep the more specific leaf, e.g. Cache\Cache_Data over Cache)
$rawJunkSorted = @($scanner.JunkDirs | Sort-Object @{Expression={$_.FullPath.Length};Descending=$true}, @{Expression={$_.SizeBytes};Descending=$true})
$keptJunkPaths = New-Object 'System.Collections.Generic.List[string]'
$dedupJunk = New-Object 'System.Collections.Generic.List[object]'
foreach ($cand in $rawJunkSorted) {
    $cNorm = $cand.FullPath.TrimEnd('\')
    $hasKeptChild = $false
    foreach ($kp in $keptJunkPaths) {
        if ($kp.StartsWith($cNorm + '\', [StringComparison]::OrdinalIgnoreCase)) {
            $hasKeptChild = $true
            break
        }
    }
    if ($hasKeptChild) { continue }
    $keptJunkPaths.Add($cNorm)
    $dedupJunk.Add($cand)
}

$junkDirsList = @()
foreach ($jd in ($dedupJunk | Sort-Object SizeBytes -Descending)) {
    $ageDays = if ($jd.NewestWriteUtc -ne [DateTime]::MinValue) { [int][math]::Max(0, ($nowUtc - $jd.NewestWriteUtc).TotalDays) } else { 0 }
    $mb = [math]::Round($jd.SizeBytes / 1MB, 1)
    $recentMB = [math]::Round($jd.RecentBytes24h / 1MB, 1)
    $procMatch = Match-RunningProcess $jd.FullPath
    $kindLabel = if ($jd.Kind -eq "DEV_BUILD") { "Build/Dev (có thể tải lại)" } else { "Cache / Log / Temp" }
    $junkDirsList += [PSCustomObject]@{
        Path      = $jd.FullPath
        Drive     = $jd.FullPath.Substring(0, 2).ToUpper()
        MB        = $mb
        GB        = [math]::Round($jd.SizeBytes / 1GB, 2)
        RecentMB  = $recentMB
        Files     = $jd.FileCount
        AgeDays   = $ageDays
        Kind      = $jd.Kind
        KindLabel = $kindLabel
        ProcMatch = $procMatch
        IsActive  = ($recentMB -ge 1 -or $procMatch -ne "")
    }
}
$junkDirsList = $junkDirsList | Sort-Object @{Expression={$_.RecentMB};Descending=$true}, @{Expression={$_.MB};Descending=$true} | Select-Object -First 80

# Filter stale folders: keep highest-level stale folders (skip child if parent is already listed)
$rawStale = $scanner.StaleDirs | Sort-Object @{Expression={$_.FullPath.Length};Ascending=$true}, @{Expression={$_.SizeBytes};Descending=$true}
$staleDirsList = @()
$keptStalePrefixes = @()
foreach ($sd in $rawStale) {
    $isChild = $false
    foreach ($kp in $keptStalePrefixes) {
        if ($sd.FullPath.StartsWith($kp + "\", [StringComparison]::OrdinalIgnoreCase)) { $isChild = $true; break }
    }
    if ($isChild) { continue }
    $keptStalePrefixes += $sd.FullPath
    $ageDays = [int][math]::Max(0, ($nowUtc - $sd.NewestWriteUtc).TotalDays)
    $staleDirsList += [PSCustomObject]@{
        Path     = $sd.FullPath
        Drive    = $sd.FullPath.Substring(0, 2).ToUpper()
        GB       = [math]::Round($sd.SizeBytes / 1GB, 2)
        MB       = [math]::Round($sd.SizeBytes / 1MB, 1)
        Files    = $sd.FileCount
        LastMod  = $sd.NewestWriteUtc.ToLocalTime().ToString("dd/MM/yyyy")
        AgeDays  = $ageDays
    }
}
$staleDirsList = $staleDirsList | Sort-Object MB -Descending | Select-Object -First 50

# Known hidden space-hog checks (Vietnam & Dev PC patterns)
$knownChecks = @(
    @{ Name = "Thư mục .git nằm nhầm ở User Home"; Path = "$userProf\.git"; Type = "dir"; Risk = "GREEN"; Advice = "Kiểm tra xem có phải lỡ tay git init không (thường là rác)" },
    @{ Name = "Windows.old (Bản Windows cũ)"; Path = "C:\Windows.old"; Type = "dir"; Risk = "GREEN"; Advice = "Xóa an toàn bằng Disk Cleanup nếu không cần hạ cấp Win" },
    @{ Name = "WinREAgent (Rác sau Windows Update)"; Path = "C:\`$WinREAgent"; Type = "dir"; Risk = "GREEN"; Advice = "File tạm/backup sau update, có thể dọn bằng Disk Cleanup" },
    @{ Name = "Windows Update Download Cache"; Path = "C:\Windows\SoftwareDistribution\Download"; Type = "dir"; Risk = "GREEN"; Advice = "Cache tải bản cập nhật Windows, xóa an toàn" },
    @{ Name = "Thư mục Temp của User"; Path = "$userProf\AppData\Local\Temp"; Type = "dir"; Risk = "GREEN"; Advice = "File tạm của ứng dụng, xóa an toàn" },
    @{ Name = "Thư mục Temp hệ thống Windows"; Path = "C:\Windows\Temp"; Type = "dir"; Risk = "GREEN"; Advice = "File tạm hệ thống, xóa an toàn" },
    @{ Name = "Model AI ngầm của Chrome (Gemini Nano)"; Path = "$userProf\AppData\Local\Google\Chrome\User Data\OptGuideOnDeviceModel"; Type = "dir"; Risk = "GREEN"; Advice = "Model AI Chrome tự tải ngầm (~4 GB), không dùng có thể xóa" },
    @{ Name = "Claude Desktop VM Bundle"; Path = "$userProf\AppData\Local\Claude-3p"; Type = "dir"; Risk = "GREEN"; Advice = "Máy ảo của Claude Desktop, nếu không dùng có thể xóa" },
    @{ Name = "File ngủ đông Hibernate (hiberfil.sys)"; Path = "C:\hiberfil.sys"; Type = "file"; Risk = "YELLOW"; Advice = "Nếu không dùng Hibernate có thể tắt bằng mục [6] (powercfg -h off)" },
    @{ Name = "Dữ liệu & Cache Zalo (ZaloData)"; Path = "$userProf\AppData\Roaming\ZaloData"; Type = "dir"; Risk = "YELLOW"; Advice = "Ảnh/file chat Zalo - KHÔNG xóa mù, nên dời sang ổ D trong Cài đặt Zalo" },
    @{ Name = "Cache & Project CapCut"; Path = "$userProf\AppData\Local\CapCut"; Type = "dir"; Risk = "YELLOW"; Advice = "Bộ cài & cache render CapCut - dọn cache trong app hoặc dời sang ổ D" },
    @{ Name = "Cache Adobe (Media Cache / Peak Files)"; Path = "$userProf\AppData\Roaming\Adobe\Common\Media Cache Files"; Type = "dir"; Risk = "GREEN"; Advice = "Cache render Premiere/AE/Photoshop, xóa an toàn bằng mục [5c]" },
    @{ Name = "Máy ảo Android Emulator (.android)"; Path = "$userProf\.android"; Type = "dir"; Risk = "YELLOW"; Advice = "Máy ảo AVD rất nặng - nên dời sang ổ D hoặc xóa AVD cũ" },
    @{ Name = "Docker Desktop WSL Data"; Path = "$userProf\AppData\Local\Docker\wsl"; Type = "dir"; Risk = "YELLOW"; Advice = "Ổ cứng ảo Docker (.vhdx) - chạy docker system prune hoặc dời sang ổ D" },
    @{ Name = "Cache npm (Node.js)"; Path = "$userProf\AppData\Local\npm-cache"; Type = "dir"; Risk = "YELLOW"; Advice = "Cache gói npm - xóa an toàn hoặc dời sang ổ D" },
    @{ Name = "Cache pip (Python)"; Path = "$userProf\AppData\Local\pip"; Type = "dir"; Risk = "YELLOW"; Advice = "Cache gói Python - xóa an toàn" },
    @{ Name = "Cache Gradle (Java/Android)"; Path = "$userProf\.gradle\caches"; Type = "dir"; Risk = "YELLOW"; Advice = "Cache build Gradle - xóa được, lần build sau sẽ tải lại" },
    @{ Name = "Thư mục Downloads"; Path = "$userProf\Downloads"; Type = "dir"; Risk = "YELLOW"; Advice = "Chứa bộ cài .exe/.zip/.iso cũ - nên lọc và dời sang ổ D" },
    @{ Name = "Dữ liệu Chrome (User Data)"; Path = "$userProf\AppData\Local\Google\Chrome\User Data"; Type = "dir"; Risk = "YELLOW"; Advice = "Chỉ dọn Cache bằng mục [2], KHÔNG xóa cả thư mục User Data" },
    @{ Name = "Dữ liệu Cốc Cốc (User Data)"; Path = "$userProf\AppData\Local\CocCoc\Browser\User Data"; Type = "dir"; Risk = "YELLOW"; Advice = "Chỉ dọn Cache bằng mục [2]" },
    @{ Name = "Cache Discord"; Path = "$userProf\AppData\Roaming\discord\Cache"; Type = "dir"; Risk = "GREEN"; Advice = "Cache ảnh/video Discord, xóa an toàn" },
    @{ Name = "Cache Telegram Desktop"; Path = "$userProf\AppData\Roaming\Telegram Desktop\tdata\user_data"; Type = "dir"; Risk = "GREEN"; Advice = "Cache media Telegram (lưu trên cloud), xóa an toàn" }
)

$findings = @()
foreach ($chk in $knownChecks) {
    $bytes = 0
    if ($chk.Type -eq "file") {
        if ([System.IO.File]::Exists($chk.Path)) { $bytes = ([System.IO.FileInfo]::new($chk.Path)).Length }
    } else {
        if ($scanner.DirSizes.ContainsKey($chk.Path)) { $bytes = $scanner.DirSizes[$chk.Path] }
        elseif (Test-Path -LiteralPath $chk.Path) { $bytes = [UsbDiskScannerV2]::SingleDirSize($chk.Path) }
    }
    $gb = [math]::Round($bytes / 1GB, 2)
    if ($gb -ge 0.2) {
        $findings += [PSCustomObject]@{
            Name   = $chk.Name
            Path   = $chk.Path
            GB     = $gb
            Bytes  = $bytes
            Risk   = $chk.Risk
            Advice = $chk.Advice
        }
    }
}
$findings = $findings | Sort-Object Bytes -Descending

# --- 4b. Strict "Nên xóa an toàn ngay" list (NO system impact, NO user data) ---
$userDataBlockedPrefixes = @(
    "$userProf\Documents\",
    "$userProf\Pictures\",
    "$userProf\Videos\",
    "$userProf\Music\",
    "$userProf\Desktop\",
    "$userProf\Downloads\",
    "$userProf\OneDrive\",
    "$userProf\AppData\Roaming\ZaloData\",
    "$userProf\AppData\Local\CapCut\"
)
function Test-IsUserDataPath($path) {
    foreach ($up in $userDataBlockedPrefixes) {
        if ($path.StartsWith($up, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

$safeSeen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$safeToDeleteList = New-Object 'System.Collections.Generic.List[object]'
function Add-SafeItem($itemType, $category, $path, $bytes, $reason, $actionHint, $canCopy) {
    if ($bytes -lt (20 * 1MB)) { return }
    $norm = $path.TrimEnd('\')
    if (-not $safeSeen.Add($norm)) { return }
    # Skip if parent is already added (avoid double-counting)
    foreach ($existing in $script:safeToDeleteList) {
        $ep = $existing.Path.TrimEnd('\')
        if ($norm.StartsWith($ep + '\', [StringComparison]::OrdinalIgnoreCase)) { return }
    }
    $script:safeToDeleteList.Add([PSCustomObject]@{
        Type       = $itemType
        Category   = $category
        Path       = $path
        Drive      = if ($path.Length -ge 2) { $path.Substring(0, 2).ToUpper() } else { "?" }
        Bytes      = $bytes
        MB         = [math]::Round($bytes / 1MB, 1)
        GB         = [math]::Round($bytes / 1GB, 2)
        Reason     = $reason
        ActionHint = $actionHint
        CanCopy    = $canCopy
    })
}

# 1) Well-known safe temp/update/app caches
$safeKnownTargets = @(
    @{ Path = "$userProf\AppData\Local\Temp"; Cat = "File tạm (Temp)"; Reason = "File tạm của các ứng dụng — xóa không mất dữ liệu hay cài đặt."; Hint = "Dùng mục [1]"; CanCopy = $false },
    @{ Path = "C:\Windows\Temp"; Cat = "File tạm Windows"; Reason = "File tạm hệ thống Windows — xóa an toàn (file đang dùng sẽ tự bỏ qua)."; Hint = "Dùng mục [1]"; CanCopy = $false },
    @{ Path = "$userProf\AppData\Local\CrashDumps"; Cat = "Báo cáo lỗi (Dump)"; Reason = "File ghi lại lỗi cũ của ứng dụng — không cần cho hoạt động máy."; Hint = "Dùng mục [1]"; CanCopy = $false },
    @{ Path = "C:\Windows\SoftwareDistribution\Download"; Cat = "Cache cập nhật Win"; Reason = "Bộ cài cập nhật Windows đã tải — xóa không ảnh hưởng bản Win hiện tại."; Hint = "Disk Cleanup [4]"; CanCopy = $false },
    @{ Path = "C:\Windows.old"; Cat = "Bản Windows cũ"; Reason = "Bản sao Windows cũ sau nâng cấp — xóa an toàn nếu không định hạ cấp."; Hint = "Disk Cleanup [4]"; CanCopy = $false },
    @{ Path = "C:\`$WinREAgent"; Cat = "Rác Windows Update"; Reason = "Thư mục tạm/sao lưu sau cập nhật Windows — xóa an toàn bằng Disk Cleanup."; Hint = "Disk Cleanup [4]"; CanCopy = $false },
    @{ Path = "$userProf\AppData\Roaming\Adobe\Common\Media Cache Files"; Cat = "Cache render Adobe"; Reason = "Cache xem trước của Premiere/AE (giữ nguyên .mogrt/LUTs) — app tự tạo lại khi cần."; Hint = "Dùng mục [5c]"; CanCopy = $true },
    @{ Path = "$userProf\AppData\Roaming\Adobe\Common\Media Cache"; Cat = "Cache render Adobe"; Reason = "Cache chỉ mục media của Premiere/AE — xóa an toàn."; Hint = "Dùng mục [5c]"; CanCopy = $true },
    @{ Path = "$userProf\AppData\Roaming\Adobe\Common\Peak Files"; Cat = "Cache sóng âm Adobe"; Reason = "File sóng âm tạm của Premiere/Audition — app tự tạo lại khi mở dự án."; Hint = "Dùng mục [5c]"; CanCopy = $true },
    @{ Path = "$userProf\AppData\Roaming\discord\Cache"; Cat = "Cache Discord"; Reason = "Ảnh/video tạm của Discord — không mất tin nhắn hay tài khoản."; Hint = "Copy → mục [8]"; CanCopy = $true },
    @{ Path = "$userProf\AppData\Roaming\Telegram Desktop\tdata\user_data"; Cat = "Cache Telegram"; Reason = "Media tạm Telegram (dữ liệu gốc vẫn lưu trên cloud)."; Hint = "Copy → mục [8]"; CanCopy = $true },
    @{ Path = "$userProf\AppData\Local\Google\Chrome\User Data\OptGuideOnDeviceModel"; Cat = "Model AI ngầm Chrome"; Reason = "Model AI Chrome tự tải ngầm (~4 GB) — không dùng AI tích hợp thì xóa thoải mái."; Hint = "Copy → mục [8]"; CanCopy = $true }
)
foreach ($sk in $safeKnownTargets) {
    $b = 0
    if ($scanner.DirSizes.ContainsKey($sk.Path)) { $b = $scanner.DirSizes[$sk.Path] }
    elseif (Test-Path -LiteralPath $sk.Path) { $b = [UsbDiskScannerV2]::SingleDirSize($sk.Path) }
    Add-SafeItem "Thư mục" $sk.Cat $sk.Path $b $sk.Reason $sk.Hint $sk.CanCopy
}

# 2) Regenerable browser/app cache directories discovered automatically (NO DEV build caches, NO user data)
$strictCacheLeafNames = @('Cache_Data','Code Cache','GPUCache','ShaderCache','GrShaderCache','CrashReports','WER','Media Cache','Media Cache Files','Peak Files')
foreach ($jd in ($junkDirsList | Where-Object { $_.Kind -eq 'CACHE_TEMP' })) {
    $leaf = [System.IO.Path]::GetFileName($jd.Path.TrimEnd('\'))
    if ($strictCacheLeafNames -notcontains $leaf) { continue }
    $up = $jd.Path.ToUpperInvariant()
    if ($up.StartsWith('C:\WINDOWS\') -or $up.StartsWith('C:\PROGRAM FILES') -or $up.StartsWith('C:\PROGRAMDATA') -or $up.Contains('\$RECYCLE.BIN') -or $up.Contains('\SYSTEM VOLUME INFORMATION')) { continue }
    if (Test-IsUserDataPath $jd.Path) { continue }
    $isBrowserCache = ($up.Contains('\CHROME\USER DATA\') -or $up.Contains('\EDGE\USER DATA\') -or $up.Contains('\COCCOC\BROWSER\USER DATA\'))
    $hint = if ($isBrowserCache) { "Dùng mục [2]" } else { "Copy → mục [8]" }
    $reason = if ($isBrowserCache) { "Cache web tạm của trình duyệt — giữ nguyên mật khẩu, lịch sử & đăng nhập." } else { "Cache/báo cáo lỗi tự sinh — xóa không ảnh hưởng chức năng hay dữ liệu người dùng." }
    Add-SafeItem "Thư mục" "Cache ứng dụng" $jd.Path ([long]($jd.MB * 1MB)) $reason $hint (-not $isBrowserCache)
}

# 3) Safe standalone large files (.tmp, .dmp, .old outside system & user data)
foreach ($lf in ($largeFilesList | Where-Object { $_.Risk -eq 'GREEN' })) {
    $up = $lf.Path.ToUpperInvariant()
    if ($up.Contains('\$RECYCLE.BIN\') -or $up.Contains('\DOWNLOADS\')) { continue }
    if (Test-IsUserDataPath $lf.Path) { continue }
    if ($lf.Ext -in @('.tmp','.dmp','.old') -or $up.Contains('\APPDATA\LOCAL\TEMP\') -or $up.Contains('\CRASHDUMPS\')) {
        Add-SafeItem "File" "File tạm / Dump" $lf.Path $lf.Bytes "File tạm hoặc báo cáo lỗi — xóa không ảnh hưởng phần mềm hay dữ liệu cá nhân." "Copy → mục [8]" $true
    }
}

$safeToDeleteList = $safeToDeleteList | Sort-Object Bytes -Descending
$safeDeleteTotalGB = [math]::Round((($safeToDeleteList | Measure-Object Bytes -Sum).Sum) / 1GB, 2)

$topUser      = Get-TopChildren $userProf 15 0.15
$topAppLocal  = Get-TopChildren "$userProf\AppData\Local" 18 0.15
$topAppRoam   = Get-TopChildren "$userProf\AppData\Roaming" 12 0.15
$topProgFiles = Get-TopChildren "C:\Program Files" 10 0.2
$topWindows   = Get-TopChildren "C:\Windows" 10 0.2

# --- 5. Write AI-ready text report & Baseline JSON & HTML Report ---
Write-Host "[5/5] Đang xuất báo cáo HTML v2.0 & file gửi AI..." -ForegroundColor Cyan

$utf8Bom = New-Object System.Text.UTF8Encoding($true)
$aiReportPath = Join-Path $reportDir ("{0}_{1}_ai.txt" -f $machine, $stamp)
$sb = New-Object System.Text.StringBuilder
$null = $sb.AppendLine("=== BÁO CÁO QUÉT Ổ CỨNG v2.0 (GỬI AI PHÂN TÍCH) ===")
$null = $sb.AppendLine("Máy: $machine | User: $userName | OS: $osName | RAM: $ramGB GB | Lúc: $displayDt")
$null = $sb.AppendLine("Đã quét: $($scanTargets -join ', ') | Ngưỡng file lớn: >= $LARGE_FILE_MIN_MB MB | Thư mục bỏ lâu: >= $STALE_DAYS ngày")
$null = $sb.AppendLine("Chế độ bảo mật: Đã ẩn tên file cá nhân trong Desktop/Documents/Pictures/Videos/Music")
$null = $sb.AppendLine("")
$null = $sb.AppendLine("--- 0. NÊN XÓA AN TOÀN NGAY (~$safeDeleteTotalGB GB | KHÔNG ẢNH HƯỞNG MÁY, KHÔNG PHẢI DATA USER) ---")
foreach ($sd in $safeToDeleteList) {
    $null = $sb.AppendLine(("[{0,-7}] {1,7:N1} MB | {2,-20} | {3} | {4}" -f $sd.Type, $sd.MB, $sd.Category, $sd.ActionHint, $sd.Path))
}
$null = $sb.AppendLine("")
$null = $sb.AppendLine("--- 1. TỔNG QUAN CÁC Ổ ĐĨA ---")
foreach ($dr in $drives) {
    $null = $sb.AppendLine(("{0} ({1})  Tổng: {2,6:N2} GB | Đã dùng: {3,6:N2} GB ({4,5:N1}%) | Trống: {5,6:N2} GB" -f $dr.Name, $dr.Label, $dr.TotalGB, $dr.UsedGB, $dr.PctUsed, $dr.FreeGB))
}

$null = $sb.AppendLine("")
$null = $sb.AppendLine("--- 2. ĐIỂM NÓNG ĂN DUNG LƯỢNG PHÁT HIỆN TỰ ĐỘNG ---")
foreach ($f in $findings) {
    $null = $sb.AppendLine(("[{0,-6}] {1,6:N2} GB | {2} | {3}" -f $f.Risk, $f.GB, $f.Name, $f.Path))
}

function Append-Section($title, $list) {
    if ($list -and $list.Count -gt 0) {
        $null = $sb.AppendLine("")
        $null = $sb.AppendLine("--- $title ---")
        foreach ($x in $list) {
            $null = $sb.AppendLine(("{0,7:N2} GB  {1}" -f $x.GB, $x.Path))
        }
    }
}

Append-Section "3. THƯ MỤC GỐC TRÊN C:\" $rootFolderC
Append-Section "4. THƯ MỤC GỐC TRÊN D:\" $rootFolderD
Append-Section "5. TOP TRONG USER PROFILE ($userProf)" $topUser
Append-Section "6. TOP TRONG AppData\Local" $topAppLocal
Append-Section "7. TOP TRONG AppData\Roaming" $topAppRoam

$null = $sb.AppendLine("")
$null = $sb.AppendLine("--- 8. TOP 40 FILE LỚN NHẤT C & D (>= $LARGE_FILE_MIN_MB MB) ---")
foreach ($lf in ($largeFilesList | Select-Object -First 40)) {
    $null = $sb.AppendLine(("[{0,-6}] {1,7:N2} GB | {2,4}d | {3,-22} | {4}" -f $lf.Risk, $lf.GB, $lf.AgeDays, $lf.Category, $lf.MaskedPath))
}

$null = $sb.AppendLine("")
$null = $sb.AppendLine("--- 9. THƯ MỤC TỰ SINH RÁC / CACHE / DEV (>= $JUNK_MIN_MB MB) ---")
foreach ($jd in ($junkDirsList | Select-Object -First 30)) {
    $actTag = if ($jd.RecentMB -ge 1) { "24h:+$($jd.RecentMB)MB" } else { "Cũ:$($jd.AgeDays)d" }
    $null = $sb.AppendLine(("{0,7:N1} MB | {1,-14} | {2,-12} | {3}" -f $jd.MB, $actTag, $jd.ProcMatch, $jd.Path))
}

$null = $sb.AppendLine("")
$null = $sb.AppendLine("--- 10. THƯ MỤC BỎ LÂU KHÔNG DÙNG (>= $STALE_DAYS ngày, >= $STALE_MIN_MB MB) ---")
foreach ($sd in ($staleDirsList | Select-Object -First 30)) {
    $null = $sb.AppendLine(("{0,7:N2} GB | {1,4} ngày | {2}" -f $sd.GB, $sd.AgeDays, $sd.Path))
}

$null = $sb.AppendLine("")
$null = $sb.AppendLine("--- 11. CHƯƠNG TRÌNH ĐANG CHẠY (> 20 MB RAM) ---")
foreach ($pr in $topProcs) {
    $null = $sb.AppendLine(("  {0,-28} {1,6:N1} MB ({2} proc)" -f $pr.Name, $pr.MemMB, $pr.Count))
}

$null = $sb.AppendLine("")
$null = $sb.AppendLine(("Tổng dung lượng quét được: {0:N2} GB | Thư mục bỏ qua (hệ thống/không quyền): {1}" -f ($scanner.TotalScannedBytes / 1GB), $scanner.DeniedDirs))
[System.IO.File]::WriteAllText($aiReportPath, $sb.ToString(), $utf8Bom)

# Baseline JSON (supports both C and D)
$cDrive = $drives | Where-Object { $_.Name -eq "C:\" } | Select-Object -First 1
$dDrive = $drives | Where-Object { $_.Name -eq "D:\" } | Select-Object -First 1
$stateObj = [PSCustomObject]@{
    Version      = "2.0"
    Machine      = $machine
    User         = $userName
    OS           = $osName
    RamGB        = $ramGB
    ScannedAt    = $displayDt
    Timestamp    = $stamp
    Drives       = $drives
    C_TotalGB    = if ($cDrive) { $cDrive.TotalGB } else { 0 }
    C_UsedGB     = if ($cDrive) { $cDrive.UsedGB } else { 0 }
    C_FreeGB     = if ($cDrive) { $cDrive.FreeGB } else { 0 }
    C_PctUsed    = if ($cDrive) { $cDrive.PctUsed } else { 0 }
    D_TotalGB    = if ($dDrive) { $dDrive.TotalGB } else { 0 }
    D_UsedGB     = if ($dDrive) { $dDrive.UsedGB } else { 0 }
    D_FreeGB     = if ($dDrive) { $dDrive.FreeGB } else { 0 }
    D_PctUsed    = if ($dDrive) { $dDrive.PctUsed } else { 0 }
    StartupCount = $startupItems.Count
    Findings     = ($findings | Select-Object Name, Path, GB, Risk)
}
$statePath = Join-Path $reportDir ("{0}_latest_baseline.json" -f $machine)
[System.IO.File]::WriteAllText($statePath, ($stateObj | ConvertTo-Json -Depth 5), $utf8Bom)

# --- HTML helpers ---
function Esc-Html($s) {
    if ($null -eq $s) { return "" }
    return [System.Net.WebUtility]::HtmlEncode([string]$s)
}

$driveCardsHtml = ""
foreach ($dr in $drives) {
    $barColor = if ($dr.PctUsed -ge 85) { "#ef4444" } elseif ($dr.PctUsed -ge 70) { "#f59e0b" } else { "#10b981" }
    $statusBadge = if ($dr.PctUsed -ge 85) { "<span class='badge red'>Cần dọn gấp</span>" } elseif ($dr.PctUsed -ge 70) { "<span class='badge yellow'>Hơi đầy</span>" } else { "<span class='badge green'>Thoáng</span>" }
    $driveCardsHtml += @"
    <div class="card">
      <div class="drive-header">
        <div><strong>Ổ đĩa $(Esc-Html $dr.Name)</strong> <span class="muted">$(Esc-Html $dr.Label)</span></div>
        $statusBadge
      </div>
      <div class="progress-wrap"><div class="progress-bar" style="width:$($dr.PctUsed)%;background:$barColor"></div></div>
      <div class="drive-stats">
        <span>Đã dùng: <strong>$($dr.UsedGB) GB</strong> ($($dr.PctUsed)%)</span>
        <span>Còn trống: <strong style="color:$barColor">$($dr.FreeGB) GB</strong> / $($dr.TotalGB) GB</span>
      </div>
    </div>
"@
}

$safeRowsHtml = ""
foreach ($sf in $safeToDeleteList) {
    $sizeStr = if ($sf.GB -ge 1) { "$($sf.GB) GB" } else { "$($sf.MB) MB" }
    $jsPath  = ($sf.Path -replace '\\','\\' -replace "'","\'")
    $actHtml = if ($sf.CanCopy) {
        "<button class=`"btn-copy`" onclick=`"copyPath('$jsPath', this)`">Copy</button><div class='muted' style='font-size:10.5px;margin-top:3px'>$(Esc-Html $sf.ActionHint)</div>"
    } else {
        "<span class='badge green'>$(Esc-Html $sf.ActionHint)</span>"
    }
    $safeRowsHtml += @"
      <tr>
        <td><span class="badge green">$(Esc-Html $sf.Type)</span><div class="muted" style="font-size:11px;margin-top:3px">$(Esc-Html $sf.Category)</div></td>
        <td><div class="path">$(Esc-Html $sf.Path)</div><div class="muted" style="font-size:11.5px">$(Esc-Html $sf.Reason)</div></td>
        <td class="num"><strong style="color:#34d399">$sizeStr</strong></td>
        <td class="num">$actHtml</td>
      </tr>
"@
}
if (-not $safeRowsHtml) {
    $safeRowsHtml = "<tr><td colspan='4' class='muted'>Máy khá sạch — không phát hiện file/thư mục rác an toàn nào (&ge; 20 MB).</td></tr>"
}

$findingsRowsHtml = ""
$potentialGreenGB = 0.0
$potentialYellowGB = 0.0
foreach ($f in $findings) {
    $cls = if ($f.Risk -eq "GREEN") { "green"; $potentialGreenGB += $f.GB } else { "yellow"; $potentialYellowGB += $f.GB }
    $lbl = if ($f.Risk -eq "GREEN") { "Xóa an toàn" } else { "Cần duyệt" }
    $findingsRowsHtml += @"
      <tr>
        <td><span class="badge $cls">$lbl</span></td>
        <td><strong>$(Esc-Html $f.Name)</strong><div class="path">$(Esc-Html $f.Path)</div></td>
        <td class="num"><strong>$($f.GB) GB</strong></td>
        <td class="muted">$(Esc-Html $f.Advice)</td>
      </tr>
"@
}
if (-not $findingsRowsHtml) {
    $findingsRowsHtml = "<tr><td colspan='4' class='muted'>Không phát hiện điểm nóng bất thường nào (&ge; 200 MB).</td></tr>"
}

$largeFilesRowsHtml = ""
$greenFileGB = 0.0
$yellowFileGB = 0.0
foreach ($lf in $largeFilesList) {
    $cls = if ($lf.Risk -eq "GREEN") { "green"; $greenFileGB += $lf.GB } elseif ($lf.Risk -eq "YELLOW") { "yellow"; $yellowFileGB += $lf.GB } else { "red" }
    $lbl = if ($lf.Risk -eq "GREEN") { "An toàn" } elseif ($lf.Risk -eq "YELLOW") { "Cần duyệt" } else { "Hệ thống" }
    $sizeStr = if ($lf.GB -ge 1) { "$($lf.GB) GB" } else { "$($lf.MB) MB" }
    $escPath = Esc-Html $lf.Path
    $jsPath  = ($lf.Path -replace '\\','\\' -replace "'","\'")
    $actionCell = if ($lf.Risk -eq "RED") {
        "<span class='badge red' title='File hệ thống - không cho phép copy để xóa'>Đã khóa</span>"
    } else {
        "<button class=`"btn-copy`" onclick=`"copyPath('$jsPath', this)`">Copy</button>"
    }
    $largeFilesRowsHtml += @"
      <tr class="lf-row" data-drive="$($lf.Drive)" data-risk="$($lf.Risk)" data-age="$($lf.AgeDays)" data-search="$(Esc-Html ($lf.Path.ToLower() + ' ' + $lf.Category.ToLower()))">
        <td><span class="badge $cls">$lbl</span></td>
        <td><strong>$(Esc-Html $lf.Drive)</strong></td>
        <td><div class="path">$escPath</div><div class="muted" style="font-size:11.5px">$(Esc-Html $lf.Category) &bull; $(Esc-Html $lf.Advice)</div></td>
        <td class="num"><strong>$sizeStr</strong></td>
        <td class="num muted">$($lf.Modified)<div style="font-size:11px">$($lf.AgeDays) ngày</div></td>
        <td class="num">$actionCell</td>
      </tr>
"@
}
if (-not $largeFilesRowsHtml) {
    $largeFilesRowsHtml = "<tr><td colspan='6' class='muted'>Không tìm thấy file nào &ge; $LARGE_FILE_MIN_MB MB.</td></tr>"
}

$junkRowsHtml = ""
foreach ($jd in ($junkDirsList | Select-Object -First 40)) {
    $sizeStr = if ($jd.GB -ge 1) { "$($jd.GB) GB" } else { "$($jd.MB) MB" }
    $actBadge = if ($jd.RecentMB -ge 1) { "<span class='badge yellow'>Đang sinh (+$($jd.RecentMB) MB/24h)</span>" } elseif ($jd.ProcMatch -ne "") { "<span class='badge yellow'>App đang chạy</span>" } else { "<span class='badge green'>Ít thay đổi ($($jd.AgeDays) ngày)</span>" }
    $procTxt = if ($jd.ProcMatch -ne "") { " &bull; App: <strong>$(Esc-Html $jd.ProcMatch)</strong>" } else { "" }
    $jsPath  = ($jd.Path -replace '\\','\\' -replace "'","\'")
    $uPath = $jd.Path.ToUpperInvariant()
    $isLockedJunk = ($uPath.StartsWith('C:\WINDOWS\') -or $uPath.StartsWith('C:\PROGRAM FILES') -or $uPath.StartsWith('C:\PROGRAMDATA') -or $uPath.Contains('\APPDATA\LOCAL\PROGRAMS\') -or $uPath.Contains('\WINDOWSAPPS\') -or $uPath.Contains('\FLUTTER\BIN\CACHE') -or $uPath.Contains('\$RECYCLE.BIN') -or $uPath.Contains('\SYSTEM VOLUME INFORMATION'))
    $junkActionCell = if ($isLockedJunk) {
        "<span class='badge red' title='Thư mục hệ thống - không cho phép copy để xóa'>Đã khóa</span>"
    } else {
        "<button class=`"btn-copy`" onclick=`"copyPath('$jsPath', this)`">Copy</button>"
    }
    $junkRowsHtml += @"
      <tr>
        <td>$actBadge</td>
        <td><div class="path">$(Esc-Html $jd.Path)</div><div class="muted" style="font-size:11.5px">$(Esc-Html $jd.KindLabel) &bull; $($jd.Files) file$procTxt</div></td>
        <td class="num"><strong>$sizeStr</strong></td>
        <td class="num">$junkActionCell</td>
      </tr>
"@
}
if (-not $junkRowsHtml) {
    $junkRowsHtml = "<tr><td colspan='4' class='muted'>Không phát hiện thư mục cache/temp/dev nào &ge; $JUNK_MIN_MB MB.</td></tr>"
}

$staleRowsHtml = ""
foreach ($sd in ($staleDirsList | Select-Object -First 35)) {
    $sizeStr = if ($sd.GB -ge 1) { "$($sd.GB) GB" } else { "$($sd.MB) MB" }
    $jsPath  = ($sd.Path -replace '\\','\\' -replace "'","\'")
    $staleRowsHtml += @"
      <tr>
        <td><strong>$(Esc-Html $sd.Drive)</strong></td>
        <td><div class="path">$(Esc-Html $sd.Path)</div><div class="muted" style="font-size:11.5px">$($sd.Files) file &bull; Sửa cuối: $($sd.LastMod)</div></td>
        <td class="num"><span class="badge yellow">$($sd.AgeDays) ngày</span></td>
        <td class="num"><strong>$sizeStr</strong></td>
        <td class="num"><button class="btn-copy" onclick="copyPath('$jsPath', this)">Copy</button></td>
      </tr>
"@
}
if (-not $staleRowsHtml) {
    $staleRowsHtml = "<tr><td colspan='5' class='muted'>Không tìm thấy thư mục nào bỏ lâu &ge; $STALE_DAYS ngày và &ge; $STALE_MIN_MB MB.</td></tr>"
}

function Build-RootBars($list) {
    $arr = @($list | Where-Object { $null -ne $_ })
    if ($arr.Count -eq 0) { return "<div class='muted'>Không có dữ liệu</div>" }
    $max = [double]$arr[0].GB
    if ($max -le 0) { $max = 1 }
    $out = ""
    foreach ($rf in ($arr | Select-Object -First 8)) {
        $w = [math]::Min(100, [math]::Round(([double]$rf.GB / $max) * 100, 1))
        $out += "<div class='bar-row'><div class='bar-label'>$(Esc-Html $rf.Path)</div><div class='bar-track'><div class='bar-fill' style='width:$w%'></div></div><div class='bar-val'>$($rf.GB) GB</div></div>"
    }
    return $out
}

$rootBarsC = Build-RootBars $rootFolderC
$rootBarsD = Build-RootBars $rootFolderD

$startupListHtml = ""
foreach ($st in ($startupItems | Select-Object -First 15)) {
    $startupListHtml += "<span class='pill'>$(Esc-Html $st.Name)</span> "
}
if (-not $startupListHtml) { $startupListHtml = "<span class='muted'>Không có</span>" }

$procListHtml = ""
foreach ($pr in ($topProcs | Select-Object -First 15)) {
    $procListHtml += "<span class='pill'>$(Esc-Html $pr.Name) <span class='muted'>($($pr.MemMB) MB)</span></span> "
}

$html = @"
<!DOCTYPE html>
<html lang="vi">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>Báo cáo chẩn đoán ổ cứng v2.0 - $(Esc-Html $machine)</title>
<style>
  :root { --bg:#0f172a; --card:#1e293b; --border:#334155; --text:#f1f5f9; --muted:#94a3b8; --accent:#38bdf8; }
  * { box-sizing:border-box; }
  body { margin:0; font-family:'Segoe UI',system-ui,sans-serif; background:var(--bg); color:var(--text); padding:24px 16px; line-height:1.5; }
  .wrap { max-width:1180px; margin:0 auto; }
  .hero { display:flex; flex-wrap:wrap; justify-content:space-between; align-items:center; gap:14px; margin-bottom:20px; padding-bottom:14px; border-bottom:1px solid var(--border); }
  h1 { margin:0; font-size:24px; color:#fff; }
  .sub { color:var(--muted); font-size:13px; margin-top:4px; }
  .kpi-row { display:grid; grid-template-columns:repeat(auto-fit,minmax(190px,1fr)); gap:12px; margin-bottom:18px; }
  .card { background:var(--card); border:1px solid var(--border); border-radius:12px; padding:16px 18px; margin-bottom:16px; }
  .kpi-val { font-size:24px; font-weight:700; margin-top:4px; }
  .grid-2 { display:grid; grid-template-columns:repeat(auto-fit,minmax(320px,1fr)); gap:16px; }
  .drive-header, .drive-stats { display:flex; justify-content:space-between; align-items:center; font-size:14px; }
  .progress-wrap { height:12px; background:#0f172a; border-radius:999px; overflow:hidden; margin:10px 0; }
  .progress-bar { height:100%; border-radius:999px; }
  h2 { margin:0 0 12px; font-size:16px; color:var(--accent); }
  table { width:100%; border-collapse:collapse; font-size:13px; }
  th, td { text-align:left; padding:9px 8px; border-bottom:1px solid var(--border); vertical-align:top; }
  th { color:var(--muted); font-weight:600; font-size:11.5px; text-transform:uppercase; }
  .num { text-align:right; white-space:nowrap; }
  .path { font-family:Consolas,monospace; font-size:12px; color:#e2e8f0; word-break:break-all; }
  .muted { color:var(--muted); }
  .badge { display:inline-block; padding:2px 8px; border-radius:999px; font-size:11px; font-weight:600; white-space:nowrap; }
  .badge.green { background:rgba(16,185,129,.16); color:#34d399; border:1px solid rgba(16,185,129,.35); }
  .badge.yellow { background:rgba(245,158,11,.16); color:#fbbf24; border:1px solid rgba(245,158,11,.35); }
  .badge.red { background:rgba(239,68,68,.16); color:#f87171; border:1px solid rgba(239,68,68,.35); }
  .bar-row { display:grid; grid-template-columns:190px 1fr 75px; gap:10px; align-items:center; margin-bottom:8px; font-size:13px; }
  .bar-label { font-family:Consolas,monospace; overflow:hidden; text-overflow:ellipsis; white-space:nowrap; }
  .bar-track { height:10px; background:#0f172a; border-radius:6px; overflow:hidden; }
  .bar-fill { height:100%; background:linear-gradient(90deg,#38bdf8,#818cf8); border-radius:6px; }
  .bar-val { text-align:right; font-weight:600; }
  .pill { display:inline-block; background:#0f172a; border:1px solid var(--border); padding:4px 10px; border-radius:8px; font-size:12px; margin:3px 4px 3px 0; }
  .toolbar { display:flex; flex-wrap:wrap; gap:8px; align-items:center; margin-bottom:12px; }
  .toolbar input { flex:1; min-width:200px; background:#0f172a; border:1px solid var(--border); color:#fff; padding:7px 10px; border-radius:8px; font-size:13px; }
  .flt-btn { background:#0f172a; color:var(--muted); border:1px solid var(--border); padding:6px 11px; border-radius:8px; cursor:pointer; font-size:12px; font-weight:600; }
  .flt-btn.active { background:#0284c7; color:#fff; border-color:#38bdf8; }
  .btn-copy { background:#0f172a; color:#38bdf8; border:1px solid #334155; padding:3px 8px; border-radius:6px; cursor:pointer; font-size:11px; }
  .btn-copy:hover { background:#334155; color:#fff; }
  .scroll-box { max-height:520px; overflow-y:auto; }
  .footer { text-align:center; color:var(--muted); font-size:12px; margin-top:20px; }
</style>
</head>
<body>
<div class="wrap">
  <div class="hero">
    <div>
      <h1>Báo cáo chẩn đoán ổ cứng C &amp; D (v2.0)</h1>
      <div class="sub">Máy: <strong>$(Esc-Html $machine)</strong> &bull; User: <strong>$(Esc-Html $userName)</strong> &bull; $(Esc-Html $osName) &bull; RAM: $ramGB GB &bull; Quét lúc: $displayDt</div>
    </div>
    <span class="badge green">Chế độ chỉ đọc - An toàn 100%</span>
  </div>

  <div class="kpi-row">
    <div class="card" style="margin:0;border-color:rgba(16,185,129,.5)">
      <div class="muted">Nên xóa an toàn ngay</div>
      <div class="kpi-val" style="color:#34d399">~$safeDeleteTotalGB GB</div>
      <div class="sub">$($safeToDeleteList.Count) mục &bull; Không phải data user</div>
    </div>
    <div class="card" style="margin:0">
      <div class="muted">Ổ C còn trống</div>
      <div class="kpi-val" style="color:$(if ($cDrive -and $cDrive.PctUsed -ge 85){'#f87171'}else{'#38bdf8'})">$(if($cDrive){$cDrive.FreeGB}else{0}) GB</div>
      <div class="sub">Trên $(if($cDrive){$cDrive.TotalGB}else{0}) GB</div>
    </div>
    <div class="card" style="margin:0">
      <div class="muted">Ổ D còn trống</div>
      <div class="kpi-val" style="color:$(if ($dDrive -and $dDrive.PctUsed -ge 85){'#f87171'}else{'#38bdf8'})">$(if($dDrive){"$($dDrive.FreeGB) GB"}else{"Không có"})</div>
      <div class="sub">$(if($dDrive){"Trên $($dDrive.TotalGB) GB"}else{"Máy chỉ có 1 ổ đĩa"})</div>
    </div>
    <div class="card" style="margin:0">
      <div class="muted">File lớn (&ge; $LARGE_FILE_MIN_MB MB)</div>
      <div class="kpi-val">$($largeFilesList.Count)</div>
      <div class="sub">Xanh: ~$([math]::Round($greenFileGB,1)) GB | Vàng: ~$([math]::Round($yellowFileGB,1)) GB</div>
    </div>
    <div class="card" style="margin:0">
      <div class="muted">Thư mục bỏ lâu (&ge; $STALE_DAYS ngày)</div>
      <div class="kpi-val" style="color:#fbbf24">$($staleDirsList.Count)</div>
      <div class="sub">Lọc ngưỡng &ge; $STALE_MIN_MB MB</div>
    </div>
  </div>

  <div class="grid-2">$driveCardsHtml</div>

  <div class="card" style="border:1px solid rgba(16,185,129,.55);background:linear-gradient(180deg,rgba(16,185,129,.08),var(--card))">
    <h2 style="color:#34d399">1. Nên xóa an toàn ngay (~$safeDeleteTotalGB GB)</h2>
    <div class="sub" style="margin-bottom:10px">Chỉ gồm file tạm, báo cáo lỗi, cache ứng dụng &amp; rác cập nhật Windows: <strong>không ảnh hưởng chức năng máy</strong>, <strong>không mất đăng nhập/trải nghiệm</strong> và <strong>không chứa dữ liệu cá nhân</strong>.</div>
    <div class="scroll-box">
      <table>
        <thead><tr><th>Loại</th><th>Đường dẫn &amp; Lý do an toàn</th><th class="num">Dung lượng</th><th class="num">Thao tác gợi ý</th></tr></thead>
        <tbody>$safeRowsHtml</tbody>
      </table>
    </div>
  </div>

  <div class="card">
    <h2>2. Lọc file lớn trên ổ C &amp; D (&ge; $LARGE_FILE_MIN_MB MB)</h2>
    <div class="toolbar">
      <input type="text" id="lfSearch" placeholder="Tìm theo tên file, đuôi file (.mp4, .zip, .iso, .log...) hoặc đường dẫn..." oninput="filterLarge()">
      <button class="flt-btn active" data-grp="drive" data-val="ALL" onclick="setFlt(this)">Tất cả ổ</button>
      <button class="flt-btn" data-grp="drive" data-val="C:" onclick="setFlt(this)">Ổ C:</button>
      <button class="flt-btn" data-grp="drive" data-val="D:" onclick="setFlt(this)">Ổ D:</button>
      <button class="flt-btn active" data-grp="risk" data-val="ALL" onclick="setFlt(this)">Mọi mức</button>
      <button class="flt-btn" data-grp="risk" data-val="GREEN" onclick="setFlt(this)">Xanh</button>
      <button class="flt-btn" data-grp="risk" data-val="YELLOW" onclick="setFlt(this)">Vàng</button>
      <button class="flt-btn" data-grp="risk" data-val="RED" onclick="setFlt(this)">Đỏ</button>
      <button class="flt-btn" id="btnOld" onclick="toggleOld(this)">&gt; 180 ngày</button>
    </div>
    <div class="sub" style="margin-bottom:8px">Hiển thị: <strong id="lfCount">$($largeFilesList.Count)</strong> file &bull; Bấm <strong>Copy</strong> để dán vào mục <code>[8]</code> của <code>2_Clean_Tool.bat</code>.</div>
    <div class="scroll-box">
      <table>
        <thead><tr><th>Mức</th><th>Ổ</th><th>Đường dẫn &amp; Phân loại</th><th class="num">Kích thước</th><th class="num">Sửa cuối</th><th class="num">Tiện ích</th></tr></thead>
        <tbody id="lfBody">$largeFilesRowsHtml</tbody>
      </table>
    </div>
  </div>

  <div class="card">
    <h2>3. Thư mục tự sinh rác / Cache / Build Dev (&ge; $JUNK_MIN_MB MB)</h2>
    <div class="scroll-box">
      <table>
        <thead><tr><th>Trạng thái</th><th>Đường dẫn &amp; Ứng dụng liên quan</th><th class="num">Dung lượng</th><th class="num">Copy</th></tr></thead>
        <tbody>$junkRowsHtml</tbody>
      </table>
    </div>
  </div>

  <div class="card">
    <h2>4. Thư mục bỏ lâu không sử dụng (&ge; $STALE_DAYS ngày, &ge; $STALE_MIN_MB MB)</h2>
    <div class="scroll-box">
      <table>
        <thead><tr><th>Ổ</th><th>Đường dẫn &amp; Thông tin</th><th class="num">Tuổi</th><th class="num">Dung lượng</th><th class="num">Copy</th></tr></thead>
        <tbody>$staleRowsHtml</tbody>
      </table>
    </div>
  </div>

  <div class="card">
    <h2>5. Điểm nóng phổ biến phát hiện tự động</h2>
    <table>
      <thead><tr><th>Mức độ</th><th>Hạng mục &amp; Đường dẫn</th><th class="num">Dung lượng</th><th>Gợi ý xử lý</th></tr></thead>
      <tbody>$findingsRowsHtml</tbody>
    </table>
  </div>

  <div class="grid-2">
    <div class="card">
      <h2>6. Phân bổ thư mục gốc trên C:\</h2>
      $rootBarsC
    </div>
    <div class="card">
      <h2>7. Phân bổ thư mục gốc trên D:\</h2>
      $rootBarsD
    </div>
  </div>

  <div class="grid-2">
    <div class="card">
      <h2>8. Chương trình đang chạy (&gt; 20 MB RAM)</h2>
      <div>$procListHtml</div>
    </div>
    <div class="card">
      <h2>9. Ứng dụng khởi động cùng Windows ($($startupItems.Count))</h2>
      <div>$startupListHtml</div>
    </div>
  </div>

  <div class="footer">Công cụ Dọn Rác Cuối Năm v2.0 &bull; File gửi AI phân tích: $(Esc-Html (Split-Path -Leaf $aiReportPath))</div>
</div>
<script>
  let fDrive = 'ALL', fRisk = 'ALL', onlyOld = false;
  function setFlt(btn) {
    const grp = btn.dataset.grp;
    document.querySelectorAll('.flt-btn[data-grp="' + grp + '"]').forEach(b => b.classList.remove('active'));
    btn.classList.add('active');
    if (grp === 'drive') fDrive = btn.dataset.val;
    if (grp === 'risk') fRisk = btn.dataset.val;
    filterLarge();
  }
  function toggleOld(btn) {
    onlyOld = !onlyOld;
    btn.classList.toggle('active', onlyOld);
    filterLarge();
  }
  function filterLarge() {
    const q = (document.getElementById('lfSearch').value || '').toLowerCase().trim();
    const rows = document.querySelectorAll('.lf-row');
    let shown = 0;
    rows.forEach(r => {
      const okD = (fDrive === 'ALL' || r.dataset.drive === fDrive);
      const okR = (fRisk === 'ALL' || r.dataset.risk === fRisk);
      const okA = (!onlyOld || parseInt(r.dataset.age || '0', 10) >= 180);
      const okQ = (!q || (r.dataset.search || '').includes(q));
      const vis = okD && okR && okA && okQ;
      r.style.display = vis ? '' : 'none';
      if (vis) shown++;
    });
    document.getElementById('lfCount').textContent = shown;
  }
  function copyPath(txt, btn) {
    const done = () => {
      const old = btn.textContent;
      btn.textContent = 'Đã copy';
      setTimeout(() => btn.textContent = old, 1200);
    };
    const fallback = () => {
      try {
        const ta = document.createElement('textarea');
        ta.value = txt;
        ta.style.position = 'fixed';
        ta.style.opacity = '0';
        document.body.appendChild(ta);
        ta.focus();
        ta.select();
        const ok = document.execCommand('copy');
        document.body.removeChild(ta);
        if (ok) { done(); return; }
      } catch (e) { }
      prompt('Copy đường dẫn này:', txt);
    };
    if (navigator.clipboard && window.isSecureContext) {
      navigator.clipboard.writeText(txt).then(done).catch(fallback);
    } else {
      fallback();
    }
  }
</script>
</body>
</html>
"@

$htmlReportPath = Join-Path $reportDir ("{0}_{1}_report.html" -f $machine, $stamp)
[System.IO.File]::WriteAllText($htmlReportPath, $html, $utf8Bom)

Write-Host ""
Write-Host "================ HOÀN TẤT QUÉT v2.0 ================" -ForegroundColor Green
Write-Host "1. Báo cáo cho khách (HTML): $htmlReportPath" -ForegroundColor Yellow
Write-Host "2. File gửi AI phân tích   : $aiReportPath" -ForegroundColor Yellow
Write-Host "3. Mốc so sánh trước/sau   : $statePath" -ForegroundColor DarkGray
Write-Host ("   -> Nên xóa an toàn: ~{0} GB ({1} mục) | File lớn: {2} | Cache/Dev: {3} | Bỏ lâu: {4}" -f $safeDeleteTotalGB, $safeToDeleteList.Count, $largeFilesList.Count, $junkDirsList.Count, $staleDirsList.Count) -ForegroundColor Cyan
Write-Host "====================================================" -ForegroundColor Green

if ($env:DONRAC_NO_OPEN -ne "1") {
    Start-Process $htmlReportPath
}
