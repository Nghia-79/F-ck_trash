$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

Add-Type -AssemblyName Microsoft.VisualBasic

$scriptRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$uiHelper   = Join-Path $scriptRoot "console_ui.ps1"
if (Test-Path -LiteralPath $uiHelper) { . $uiHelper; Set-ConsoleFontSize -SizeY 22 }
$baseDir    = Split-Path -Parent $scriptRoot
$reportDir  = Join-Path $baseDir "reports"
if (-not (Test-Path $reportDir)) { New-Item -ItemType Directory -Path $reportDir -Force | Out-Null }

$userProf  = $env:USERPROFILE
$machine   = $env:COMPUTERNAME
$logFile   = Join-Path $reportDir ("{0}_clean_log_{1}.txt" -f $machine, (Get-Date -Format "yyyyMMdd_HHmmss"))

function Write-Log($msg) {
    $line = "[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $msg
    Add-Content -LiteralPath $logFile -Value $line -Encoding UTF8
    Write-Host $line -ForegroundColor Gray
}

function Get-DriveFreeGB($letter) {
    try {
        $d = [System.IO.DriveInfo]::new($letter)
        if ($d.IsReady) { return [math]::Round($d.AvailableFreeSpace / 1GB, 2) }
    } catch { }
    return $null
}

function Get-CFreeGB { return (Get-DriveFreeGB 'C') }
function Get-DFreeGB { return (Get-DriveFreeGB 'D') }

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p  = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Confirm-Action($prompt) {
    $ans = Read-Host "$prompt (nhập Y để đồng ý, phím khác để hủy)"
    return ($ans -eq 'Y' -or $ans -eq 'y')
}

function Clear-FolderContents($path, $label) {
    if (-not (Test-Path -LiteralPath $path)) {
        Write-Host "  [Bỏ qua] Không tồn tại: $path" -ForegroundColor DarkGray
        return
    }
    Write-Log "Đang dọn $label ($path)..."
    $before = Get-CFreeGB
    Get-ChildItem -LiteralPath $path -Force -ErrorAction SilentlyContinue | ForEach-Object {
        Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
    }
    $after = Get-CFreeGB
    $diff  = [math]::Round($after - $before, 2)
    Write-Host ("  -> Xong $label! Ổ C trống: $after GB (+$diff GB)") -ForegroundColor Green
    Write-Log "Hoàn tất $label | Ổ C: $before GB -> $after GB (+$diff GB)"
}

function Clean-TempFiles {
    Write-Host ""
    Write-Host "=== [1] DỌN FILE TẠM (USER TEMP + WINDOWS TEMP + CRASHDUMPS) ===" -ForegroundColor Cyan
    if (-not (Confirm-Action "Xác nhận dọn file tạm? (An toàn 100%, không mất dữ liệu)")) { return }
    Clear-FolderContents "$userProf\AppData\Local\Temp" "User Temp"
    Clear-FolderContents "C:\Windows\Temp" "Windows Temp"
    Clear-FolderContents "$userProf\AppData\Local\CrashDumps" "CrashDumps"
}

function Clean-BrowserCache {
    Write-Host ""
    Write-Host "=== [2] DỌN CACHE TRÌNH DUYỆT (GIỮ NGUYÊN MẬT KHẨU & ĐĂNG NHẬP) ===" -ForegroundColor Cyan
    Write-Host "Lưu ý: Nên đóng Chrome / Edge / Cốc Cốc trước khi chạy để dọn sạch nhất." -ForegroundColor Yellow
    if (-not (Confirm-Action "Xác nhận chỉ dọn Cache ảnh/web của Chrome, Edge, Cốc Cốc?")) { return }

    $browserRoots = @(
        @{ Name = "Chrome"; Path = "$userProf\AppData\Local\Google\Chrome\User Data" },
        @{ Name = "Edge";   Path = "$userProf\AppData\Local\Microsoft\Edge\User Data" },
        @{ Name = "Cốc Cốc"; Path = "$userProf\AppData\Local\CocCoc\Browser\User Data" }
    )
    $cacheSubDirs = @("Cache\Cache_Data", "Code Cache", "GPUCache", "Service Worker\CacheStorage", "ShaderCache")

    $before = Get-CFreeGB
    foreach ($br in $browserRoots) {
        if (-not (Test-Path -LiteralPath $br.Path)) { continue }
        $profiles = Get-ChildItem -LiteralPath $br.Path -Directory | Where-Object { $_.Name -eq "Default" -or $_.Name -like "Profile *" }
        foreach ($prof in $profiles) {
            foreach ($sub in $cacheSubDirs) {
                $target = Join-Path $prof.FullName $sub
                if (Test-Path -LiteralPath $target) {
                    Get-ChildItem -LiteralPath $target -Force -ErrorAction SilentlyContinue | ForEach-Object {
                        Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
                    }
                }
            }
            # Also clean extension caches inside Storage\ext\*\...\(Cache\Cache_Data|Code Cache|GPUCache|ShaderCache|Service Worker\CacheStorage)
            $extRoot = Join-Path $prof.FullName "Storage\ext"
            if (Test-Path -LiteralPath $extRoot) {
                Get-ChildItem -LiteralPath $extRoot -Directory -Recurse -Force -ErrorAction SilentlyContinue | Where-Object {
                    $_.Name -in @('Cache_Data', 'Code Cache', 'GPUCache', 'ShaderCache', 'CacheStorage')
                } | ForEach-Object {
                    Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue | ForEach-Object {
                        Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue
                    }
                }
            }
            Write-Log "Đã dọn cache $($br.Name) - $($prof.Name)"
        }
    }
    $after = Get-CFreeGB
    $diff  = [math]::Round($after - $before, 2)
    Write-Host "  -> Xong dọn Cache trình duyệt! Ổ C trống: $after GB (+$diff GB)" -ForegroundColor Green
}

function Clean-RecycleBin {
    Write-Host ""
    Write-Host "=== [3] DỌN THÙNG RÁC (RECYCLE BIN - TẤT CẢ Ổ ĐĨA) ===" -ForegroundColor Cyan
    Write-Host "Cảnh báo: File trong Thùng rác sẽ bị xóa vĩnh viễn!" -ForegroundColor Yellow
    if (-not (Confirm-Action "Khách đã kiểm tra kỹ Thùng rác và đồng ý dọn sạch?")) { return }
    $beforeC = Get-CFreeGB
    $beforeD = Get-DFreeGB
    Clear-RecycleBin -Force -ErrorAction SilentlyContinue
    $afterC = Get-CFreeGB
    $afterD = Get-DFreeGB
    $diffC  = [math]::Round($afterC - $beforeC, 2)
    Write-Host "  -> Đã dọn Thùng rác! Ổ C trống: $afterC GB (+$diffC GB)" -ForegroundColor Green
    if ($null -ne $afterD) {
        $diffD = [math]::Round($afterD - $beforeD, 2)
        Write-Host "     Ổ D trống: $afterD GB (+$diffD GB)" -ForegroundColor Green
    }
    Write-Log "Dọn Recycle Bin | Ổ C: $beforeC -> $afterC GB (+$diffC GB) | Ổ D: $beforeD -> $afterD GB"
}

function Clean-WindowsSystem {
    Write-Host ""
    Write-Host "=== [4] DỌN WINDOWS UPDATE / DISK CLEANUP / WINSXS ===" -ForegroundColor Cyan
    Write-Host "  a) Mở công cụ Disk Cleanup chính chủ của Windows (cleanmgr)"
    Write-Host "  b) Chạy DISM StartComponentCleanup (nén gọn C:\Windows\WinSxS - cần Admin)"
    $sub = Read-Host "Chọn a hoặc b (phím khác để quay lại)"
    if ($sub -eq 'a' -or $sub -eq 'A') {
        Write-Log "Mở cleanmgr /d C"
        Start-Process cleanmgr.exe -ArgumentList "/d C"
    } elseif ($sub -eq 'b' -or $sub -eq 'B') {
        if (-not (Test-IsAdmin)) {
            Write-Host "  [Cần quyền Admin] Hãy chuột phải 2_Clean_Tool.bat -> Run as administrator!" -ForegroundColor Red
            return
        }
        if (-not (Confirm-Action "Chạy DISM StartComponentCleanup? (Có thể mất 2-5 phút)")) { return }
        $before = Get-CFreeGB
        Write-Log "Bắt đầu DISM /Online /Cleanup-Image /StartComponentCleanup"
        dism.exe /Online /Cleanup-Image /StartComponentCleanup
        $after = Get-CFreeGB
        $diff  = [math]::Round($after - $before, 2)
        Write-Host "  -> Xong DISM! Ổ C trống: $after GB (+$diff GB)" -ForegroundColor Green
        Write-Log "Xong DISM | Ổ C: $before GB -> $after GB (+$diff GB)"
    }
}

function Clean-DevCaches {
    Write-Host ""
    Write-Host "=== [5] DỌN CACHE DEV / ĐỒ HỌA (NPM / PIP / ADOBE / GRADLE) ===" -ForegroundColor Cyan
    Write-Host "  a) Dọn npm-cache ($userProf\AppData\Local\npm-cache)"
    Write-Host "  b) Dọn pip cache ($userProf\AppData\Local\pip)"
    Write-Host "  c) Dọn Adobe Media Cache (chỉ Media Cache, Media Cache Files, Peak Files — giữ nguyên .mogrt/LUTs)"
    Write-Host "  d) Dọn Gradle caches ($userProf\.gradle\caches)"
    $sub = Read-Host "Chọn a/b/c/d (phím khác để quay lại)"
    switch ($sub.ToLower()) {
        'a' { if (Confirm-Action "Xóa npm-cache?") { Clear-FolderContents "$userProf\AppData\Local\npm-cache" "npm-cache" } }
        'b' { if (Confirm-Action "Xóa pip cache?") { Clear-FolderContents "$userProf\AppData\Local\pip" "pip cache" } }
        'c' {
            if (Confirm-Action "Chỉ xóa Media Cache, Media Cache Files & Peak Files trong Adobe\Common?") {
                Clear-FolderContents "$userProf\AppData\Roaming\Adobe\Common\Media Cache" "Adobe Media Cache"
                Clear-FolderContents "$userProf\AppData\Roaming\Adobe\Common\Media Cache Files" "Adobe Media Cache Files"
                Clear-FolderContents "$userProf\AppData\Roaming\Adobe\Common\Peak Files" "Adobe Peak Files"
            }
        }
        'd' { if (Confirm-Action "Xóa Gradle caches?") { Clear-FolderContents "$userProf\.gradle\caches" "Gradle Caches" } }
    }
}

function Toggle-Hibernate {
    Write-Host ""
    Write-Host "=== [6] TẮT / BẬT HIBERNATE (FILE C:\hiberfil.sys) ===" -ForegroundColor Cyan
    if (-not (Test-IsAdmin)) {
        Write-Host "  [Cần quyền Admin] Hãy chuột phải 2_Clean_Tool.bat -> Run as administrator!" -ForegroundColor Red
        return
    }
    Write-Host "  a) Tắt Hibernate (giải phóng ngay file hiberfil.sys 3-8 GB)"
    Write-Host "  b) Bật lại Hibernate"
    $sub = Read-Host "Chọn a hoặc b"
    if ($sub -eq 'a' -or $sub -eq 'A') {
        if (Confirm-Action "Tắt Hibernate?") {
            $before = Get-CFreeGB
            powercfg.exe -h off
            Start-Sleep -Seconds 1
            $after = Get-CFreeGB
            Write-Host "  -> Đã tắt Hibernate! Ổ C trống: $after GB (+$([math]::Round($after-$before,2)) GB)" -ForegroundColor Green
            Write-Log "Tắt Hibernate | Ổ C: $before GB -> $after GB"
        }
    } elseif ($sub -eq 'b' -or $sub -eq 'B') {
        powercfg.exe -h on
        Write-Host "  -> Đã bật lại Hibernate." -ForegroundColor Green
        Write-Log "Bật lại Hibernate"
    }
}

function Move-DevToDriveD {
    Write-Host ""
    Write-Host "=== [7] TIỆN ÍCH DỜI THƯ MỤC NẶNG SANG Ổ D:\ ===" -ForegroundColor Cyan
    if (-not (Test-Path "D:\")) {
        Write-Host "  [Không tìm thấy ổ D:\] Máy này chỉ có 1 ổ đĩa." -ForegroundColor Yellow
        return
    }
    Write-Host "  a) Chuyển cấu hình npm-cache sang D:\npm-cache (dùng lệnh npm config)"
    Write-Host "  b) Dời máy ảo Android AVD (.android\avd) sang D:\AndroidAVD + đặt biến ANDROID_AVD_HOME"
    $sub = Read-Host "Chọn a hoặc b (phím khác để quay lại)"
    if ($sub -eq 'a' -or $sub -eq 'A') {
        if (Confirm-Action "Chuyển npm cache sang D:\npm-cache và xóa cache cũ ở C:?") {
            New-Item -ItemType Directory -Path "D:\npm-cache" -Force | Out-Null
            npm config set cache "D:\npm-cache"
            Clear-FolderContents "$userProf\AppData\Local\npm-cache" "npm-cache cũ trên C:"
            Write-Log "Đã chuyển npm cache sang D:\npm-cache"
        }
    } elseif ($sub -eq 'b' -or $sub -eq 'B') {
        $srcAvd = "$userProf\.android\avd"
        if (-not (Test-Path -LiteralPath $srcAvd)) {
            Write-Host "  Không tìm thấy $srcAvd" -ForegroundColor Yellow
            return
        }
        $srcItem = Get-Item -LiteralPath $srcAvd -Force
        if ($srcItem.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            Write-Host "  [Đã dời sẵn] $srcAvd hiện đang là liên kết (junction/symlink) — bỏ qua để tránh vòng lặp." -ForegroundColor Yellow
            return
        }
        Write-Host "Lưu ý: Hãy đóng Android Studio & tắt máy ảo trước khi dời!" -ForegroundColor Yellow
        $dstAvd = "D:\AndroidAVD"
        if (Test-Path -LiteralPath $dstAvd) {
            $dstFiles = @(Get-ChildItem -LiteralPath $dstAvd -File -Recurse -Force -ErrorAction SilentlyContinue)
            $dstGB = [math]::Round((($dstFiles | Measure-Object Length -Sum).Sum) / 1GB, 2)
            Write-Host "  [CẢNH BÁO] Thư mục đích $dstAvd ĐÃ TỒN TẠI ($($dstFiles.Count) file, ~$dstGB GB)!" -ForegroundColor Red
            Write-Host "  [1] Tạo thư mục mới có tên khác (tránh ghi đè dữ liệu cũ)" -ForegroundColor Green
            Write-Host "  [2] Gộp / ghi đè file trùng vào $dstAvd (chỉ chọn nếu chắc chắn là cùng bộ AVD)" -ForegroundColor Yellow
            Write-Host "  [0] Hủy thao tác" -ForegroundColor Gray
            $dupChoice = Read-Host "Chọn (0/1/2)"
            if ($dupChoice -eq '1') {
                $i = 2
                while (Test-Path -LiteralPath "D:\AndroidAVD_$i") { $i++ }
                $dstAvd = "D:\AndroidAVD_$i"
                Write-Host "  -> Sẽ dùng thư mục đích mới: $dstAvd" -ForegroundColor Cyan
            } elseif ($dupChoice -ne '2') {
                Write-Host "  Đã hủy thao tác." -ForegroundColor Gray
                return
            }
        }
        if (Confirm-Action "Copy $srcAvd sang $dstAvd và đặt biến môi trường ANDROID_AVD_HOME?") {
            New-Item -ItemType Directory -Path $dstAvd -Force | Out-Null
            Write-Host "  Đang copy AVD sang $dstAvd (có thể mất 1-3 phút)..." -ForegroundColor Cyan
            robocopy "$srcAvd" "$dstAvd" /E /COPY:DAT /R:1 /W:1 | Out-Null
            if ($LASTEXITCODE -le 7) {
                [Environment]::SetEnvironmentVariable("ANDROID_AVD_HOME", $dstAvd, "User")
                Write-Host "  -> Đã copy xong & đặt ANDROID_AVD_HOME=$dstAvd!" -ForegroundColor Green
                Write-Log "Đã copy Android AVD sang $dstAvd và đặt ANDROID_AVD_HOME"
                Write-Host "  Hãy mở Android Studio thử chạy lại máy ảo. Nếu chạy ok mới xóa bản cũ ở $srcAvd!" -ForegroundColor Yellow
            } else {
                Write-Host "  [Lỗi] Robocopy trả mã lỗi $LASTEXITCODE. Chưa xóa bản cũ." -ForegroundColor Red
            }
        }
    }
}

function Remove-CustomTarget {
    Write-Host ""
    Write-Host "=== [8] XÓA FILE LỚN / THƯ MỤC RÁC TRÊN Ổ C (USER) HOẶC Ổ D:\ ===" -ForegroundColor Cyan
    Write-Host "Dán đường dẫn từ nút Copy trong báo cáo HTML:" -ForegroundColor Yellow
    $target = Read-Host "Đường dẫn"
    if ([string]::IsNullOrWhiteSpace($target)) { return }
    $target = $target.Trim('"').Trim()
    try {
        $full = [System.IO.Path]::GetFullPath($target)
    } catch {
        Write-Host "  Đường dẫn không hợp lệ." -ForegroundColor Red
        return
    }
    $norm = $full.TrimEnd('\')
    $upper = $full.ToUpperInvariant()

    # Safety guardrails
    $blockedExact = @(
        "C:", "D:", "C:\Windows", "C:\Program Files", "C:\Program Files (x86)", "C:\ProgramData",
        "C:\Users", $userProf, "$userProf\AppData", "$userProf\AppData\Local", "$userProf\AppData\Roaming"
    )
    $inAllowedC = $full.StartsWith($userProf + "\", [StringComparison]::OrdinalIgnoreCase)
    $inAllowedD = $full.StartsWith("D:\", [StringComparison]::OrdinalIgnoreCase)
    $isSys      = ($upper.Contains('\$RECYCLE.BIN') -or
                   $upper.Contains('\SYSTEM VOLUME INFORMATION') -or
                   $upper.Contains('\APPDATA\LOCAL\PROGRAMS\') -or
                   $upper.Contains('\WINDOWSAPPS\') -or
                   $upper.Contains('\FLUTTER\BIN\CACHE'))

    if (($blockedExact -contains $norm) -or $isSys -or (-not ($inAllowedC -or $inAllowedD))) {
        Write-Host "  [CHẶN AN TOÀN] Không cho phép xóa thư mục hệ thống, file cài app/SDK hoặc gốc ổ đĩa: $full" -ForegroundColor Red
        return
    }
    if (-not (Test-Path -LiteralPath $full)) {
        Write-Host "  Không tìm thấy: $full" -ForegroundColor Yellow
        return
    }

    $isDir = (Get-Item -LiteralPath $full -Force).PSIsContainer
    $drvLetter = $full.Substring(0, 1).ToUpper()
    Write-Host "  Mục tiêu: $full ($(if($isDir){'Thư mục'}else{'File'}))" -ForegroundColor White
    Write-Host "  [R] Đẩy vào Thùng rác (Recycle Bin - AN TOÀN, khôi phục được)" -ForegroundColor Green
    Write-Host "  [X] Xóa vĩnh viễn ngay (không khôi phục được)" -ForegroundColor Red
    $mode = Read-Host "Chọn R hoặc X (phím khác để hủy)"

    $before = Get-DriveFreeGB $drvLetter
    if ($mode -eq 'R' -or $mode -eq 'r') {
        try {
            if ($isDir) {
                [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($full, 'OnlyErrorDialogs', 'SendToRecycleBin')
            } else {
                [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($full, 'OnlyErrorDialogs', 'SendToRecycleBin')
            }
            if (Test-Path -LiteralPath $full) {
                Write-Host "  [THẤT BẠI] Không thể chuyển vào Thùng rác (vẫn còn tồn tại): $full" -ForegroundColor Red
                if (-not (Test-IsAdmin)) {
                    Write-Host "     Gợi ý: Chuột phải 2_Clean_Tool.bat -> Run as administrator rồi thử lại." -ForegroundColor Yellow
                }
                Write-Log "THẤT BẠI chuyển vào Recycle Bin: $full"
            } else {
                Write-Host "  -> Đã đẩy vào Thùng rác (an toàn)!" -ForegroundColor Green
                Write-Host "     (Lưu ý: dung lượng chỉ trống thêm sau khi dọn Thùng rác [3]; báo cáo HTML là ảnh chụp lúc quét nên chỉ đổi khi quét lại.)" -ForegroundColor DarkGray
                Write-Log "Chuyển vào Recycle Bin: $full"
            }
        } catch {
            Write-Host "  [THẤT BẠI] Không thể chuyển vào Thùng rác: $($_.Exception.Message)" -ForegroundColor Red
            if (-not (Test-IsAdmin)) {
                Write-Host "     Gợi ý: Thử chuột phải 2_Clean_Tool.bat -> Run as administrator, hoặc chọn [X] để xóa trực tiếp." -ForegroundColor Yellow
            } else {
                Write-Host "     Gợi ý: File có thể đang bị khóa hoặc có thuộc tính đặc biệt — thử chọn [X] để xóa trực tiếp." -ForegroundColor Yellow
            }
            Write-Log "THẤT BẠI chuyển vào Recycle Bin ($full): $($_.Exception.Message)"
        }
    } elseif ($mode -eq 'X' -or $mode -eq 'x') {
        $confirmText = Read-Host "Nhập chính xác từ 'XOA' để xóa vĩnh viễn"
        if ($confirmText -ceq "XOA") {
            Write-Log "Thử xóa vĩnh viễn thủ công: $full"
            $delErr = $null
            try {
                Remove-Item -LiteralPath $full -Recurse -Force -ErrorAction Stop
            } catch {
                $delErr = $_.Exception.Message
            }
            $after = Get-DriveFreeGB $drvLetter
            if (Test-Path -LiteralPath $full) {
                Write-Host "  [THẤT BẠI] Chưa xóa được: $full" -ForegroundColor Red
                if ($delErr) { Write-Host "     Lý do: $delErr" -ForegroundColor Red }
                if (-not (Test-IsAdmin)) {
                    Write-Host "     Gợi ý: Chuột phải 2_Clean_Tool.bat -> Run as administrator rồi thử lại." -ForegroundColor Yellow
                } else {
                    Write-Host "     Gợi ý: File/thư mục có thể đang bị ứng dụng khác giữ khóa hoặc có thuộc tính hệ thống (ReadOnly/System)." -ForegroundColor Yellow
                }
                Write-Log ("THẤT BẠI xóa vĩnh viễn {0} | Ổ {1}: {2} GB -> {3} GB | Lỗi: {4}" -f $full, $drvLetter, $before, $after, $delErr)
            } else {
                Write-Host ("  -> Đã xóa xong! Ổ {0} trống: {1} GB (+{2} GB)" -f $drvLetter, $after, [math]::Round($after - $before, 2)) -ForegroundColor Green
                Write-Log ("Đã xóa vĩnh viễn {0} | Ổ {1}: {2} GB -> {3} GB" -f $full, $drvLetter, $before, $after)
            }
        } else {
            Write-Host "  Đã hủy thao tác." -ForegroundColor Gray
        }
    } else {
        Write-Host "  Đã hủy thao tác." -ForegroundColor Gray
    }
}

# --- Main Loop ---
$initD = Get-DFreeGB
Write-Log ("Khởi động Clean Tool v2.1 | Admin: {0} | Ổ C: {1} GB | Ổ D: {2} GB" -f (Test-IsAdmin), (Get-CFreeGB), $initD)

while ($true) {
    $cFree = Get-CFreeGB
    $dFree = Get-DFreeGB
    $dText = if ($null -ne $dFree) { " | Ổ D trống: $dFree GB" } else { "" }
    $adminTag = if (Test-IsAdmin) { "ADMIN" } else { "USER (thường)" }
    Write-Host ""
    Write-Host "==================================================================" -ForegroundColor Cyan
    Write-Host ("  Ổ C trống: {0} GB{1}  |  Quyền: {2}" -f $cFree, $dText, $adminTag) -ForegroundColor White
    Write-Host "==================================================================" -ForegroundColor Cyan
    Write-Host "  [1] Dọn File Tạm (User Temp + Windows Temp + CrashDumps)"
    Write-Host "  [2] Dọn Cache Trình Duyệt (Chrome / Edge / Cốc Cốc - giữ mật khẩu)"
    Write-Host "  [3] Dọn sạch Thùng rác (Recycle Bin - tất cả ổ đĩa)"
    Write-Host "  [4] Dọn Windows Update / Disk Cleanup / WinSxS"
    Write-Host "  [5] Dọn Cache Dev / Đồ họa (npm, pip, Adobe, Gradle)"
    Write-Host "  [6] Tắt / Bật Hibernate (hiberfil.sys - cần Admin)"
    Write-Host "  [7] Dời thư mục nặng sang ổ D:\ (npm-cache / Android AVD)"
    Write-Host "  [8] Xóa file lớn / thư mục rác (C:\Users hoặc D:\ - có Thùng rác)"
    Write-Host "  [0] Thoát (sau đó chạy 3_Bao_Cao_Sau_Don.bat để xuất kết quả)"
    Write-Host "------------------------------------------------------------------"
    $choice = Read-Host "Chọn mục (0-8)"

    switch ($choice) {
        '1' { Clean-TempFiles }
        '2' { Clean-BrowserCache }
        '3' { Clean-RecycleBin }
        '4' { Clean-WindowsSystem }
        '5' { Clean-DevCaches }
        '6' { Toggle-Hibernate }
        '7' { Move-DevToDriveD }
        '8' { Remove-CustomTarget }
        '0' {
            Write-Log ("Thoát Clean Tool v2.1 | Ổ C cuối: {0} GB | Ổ D cuối: {1} GB" -f (Get-CFreeGB), (Get-DFreeGB))
            Write-Host "Log đã lưu tại: $logFile" -ForegroundColor Yellow
            break
        }
        default { Write-Host "Lựa chọn không hợp lệ." -ForegroundColor Yellow }
    }
    if ($choice -eq '0') { break }
}
