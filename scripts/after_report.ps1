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
$now       = Get-Date
$stamp     = $now.ToString("yyyyMMdd_HHmmss")
$displayDt = $now.ToString("dd/MM/yyyy HH:mm")

$baselinePath = Join-Path $reportDir ("{0}_latest_baseline.json" -f $machine)
if (-not (Test-Path -LiteralPath $baselinePath)) {
    Write-Host "[Lỗi] Không tìm thấy mốc ban đầu ($baselinePath)." -ForegroundColor Red
    Write-Host "Hãy chạy 1_Scan_May.bat trước khi dọn để lưu mốc so sánh!" -ForegroundColor Yellow
    exit 1
}

$base = Get-Content -LiteralPath $baselinePath -Raw -Encoding UTF8 | ConvertFrom-Json

function Get-DriveSnapshot($letter) {
    try {
        $di = [System.IO.DriveInfo]::new($letter)
        if ($di.IsReady) {
            $tot  = [math]::Round($di.TotalSize / 1GB, 2)
            $free = [math]::Round($di.AvailableFreeSpace / 1GB, 2)
            $used = [math]::Round(($di.TotalSize - $di.AvailableFreeSpace) / 1GB, 2)
            $pct  = if ($di.TotalSize -gt 0) { [math]::Round((($di.TotalSize - $di.AvailableFreeSpace) / $di.TotalSize) * 100, 1) } else { 0 }
            return [PSCustomObject]@{ Total = $tot; Free = $free; Used = $used; Pct = $pct }
        }
    } catch { }
    return $null
}

$cNow = Get-DriveSnapshot 'C'
$dNow = Get-DriveSnapshot 'D'

$cBeforeFree = [double]$base.C_FreeGB
$cBeforeUsed = [double]$base.C_UsedGB
$cBeforePct  = [double]$base.C_PctUsed
$cGain       = if ($cNow) { [math]::Round($cNow.Free - $cBeforeFree, 2) } else { 0 }

$hasD = ($null -ne $dNow) -and ($null -ne $base.D_TotalGB) -and ([double]$base.D_TotalGB -gt 0)
$dBeforeFree = if ($hasD) { [double]$base.D_FreeGB } else { 0 }
$dBeforeUsed = if ($hasD) { [double]$base.D_UsedGB } else { 0 }
$dBeforePct  = if ($hasD) { [double]$base.D_PctUsed } else { 0 }
$dGain       = if ($hasD) { [math]::Round($dNow.Free - $dBeforeFree, 2) } else { 0 }

$totalGain = [math]::Round($cGain + $dGain, 2)

# Find latest clean log for this machine created AFTER the current baseline scan
$baselineTime = $null
if ($base.Timestamp) {
    try {
        $baselineTime = [datetime]::ParseExact([string]$base.Timestamp, "yyyyMMdd_HHmmss", [System.Globalization.CultureInfo]::InvariantCulture)
    } catch { }
}
$latestLog = Get-ChildItem -LiteralPath $reportDir -Filter ("{0}_clean_log_*.txt" -f $machine) |
    Where-Object { -not $baselineTime -or $_.LastWriteTime -ge $baselineTime } |
    Sort-Object LastWriteTime -Descending |
    Select-Object -First 1
$logLinesHtml = ""
if ($latestLog) {
    $lines = Get-Content -LiteralPath $latestLog.FullName -Encoding UTF8 | Select-Object -Last 30
    foreach ($ln in $lines) {
        $logLinesHtml += "<li>$([System.Net.WebUtility]::HtmlEncode($ln))</li>`n"
    }
}
if (-not $logLinesHtml) {
    $logLinesHtml = "<li class='muted'>Thực hiện dọn thủ công / không có file log từ 2_Clean_Tool.</li>"
}

function Esc-Html($s) {
    if ($null -eq $s) { return "" }
    return [System.Net.WebUtility]::HtmlEncode([string]$s)
}

function Pct-Color($pct) {
    if ($pct -ge 85) { return "#ef4444" }
    elseif ($pct -ge 70) { return "#f59e0b" }
    return "#10b981"
}

function Format-Gain($val) {
    if ($val -ge 0) { return "+$val GB" }
    return "$val GB"
}

$dSectionHtml = ""
if ($hasD) {
    $dBeforeColor = Pct-Color $dBeforePct
    $dAfterColor  = Pct-Color $dNow.Pct
    $dSectionHtml = @"
  <div class="card">
    <h2>Ổ đĩa D:\ (Giải phóng: <strong style="color:#34d399">$(Format-Gain $dGain)</strong>)</h2>
    <div class="grid-2" style="margin-bottom:0">
      <div>
        <div class="sub">TRƯỚC KHI DỌN ($(Esc-Html $base.ScannedAt))</div>
        <div class="big" style="color:$dBeforeColor">Trống $dBeforeFree GB</div>
        <div class="bar-bg"><div class="bar-fg" style="width:$dBeforePct%;background:$dBeforeColor"></div></div>
        <div class="sub">Đã dùng: <strong>$dBeforeUsed GB</strong> / $($dNow.Total) GB ($dBeforePct%)</div>
      </div>
      <div>
        <div class="sub">SAU KHI DỌN ($displayDt)</div>
        <div class="big" style="color:$dAfterColor">Trống $($dNow.Free) GB</div>
        <div class="bar-bg"><div class="bar-fg" style="width:$($dNow.Pct)%;background:$dAfterColor"></div></div>
        <div class="sub">Đã dùng: <strong>$($dNow.Used) GB</strong> / $($dNow.Total) GB ($($dNow.Pct)%)</div>
      </div>
    </div>
  </div>
"@
}

$cBeforeColor = Pct-Color $cBeforePct
$cAfterColor  = if ($cNow) { Pct-Color $cNow.Pct } else { "#10b981" }

$html = @"
<!DOCTYPE html>
<html lang="vi">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>Kết quả dọn rác C &amp; D - $(Esc-Html $machine)</title>
<style>
  :root { --bg:#0f172a; --card:#1e293b; --border:#334155; --text:#f1f5f9; --muted:#94a3b8; }
  * { box-sizing:border-box; }
  body { margin:0; font-family:'Segoe UI',system-ui,sans-serif; background:var(--bg); color:var(--text); padding:28px 18px; line-height:1.5; }
  .wrap { max-width:900px; margin:0 auto; }
  .banner { background:linear-gradient(135deg,#064e3b,#0f172a); border:1px solid #10b981; border-radius:16px; padding:26px; text-align:center; margin-bottom:20px; }
  .banner h1 { margin:0; font-size:22px; color:#a7f3d0; }
  .gain { font-size:48px; font-weight:800; color:#34d399; margin:8px 0 4px; }
  .sub { color:var(--muted); font-size:13.5px; }
  .grid-2 { display:grid; grid-template-columns:repeat(auto-fit,minmax(280px,1fr)); gap:16px; margin-bottom:18px; }
  .card { background:var(--card); border:1px solid var(--border); border-radius:12px; padding:18px; margin-bottom:16px; }
  .card h2 { margin:0 0 12px; font-size:15.5px; color:#38bdf8; }
  .big { font-size:26px; font-weight:700; margin:4px 0; }
  .bar-bg { height:14px; background:#0f172a; border-radius:999px; overflow:hidden; margin:10px 0; }
  .bar-fg { height:100%; border-radius:999px; }
  ul { margin:0; padding-left:18px; font-size:13.5px; }
  li { margin-bottom:6px; }
  .muted { color:var(--muted); }
  .tips li { color:#cbd5e1; }
  .footer { text-align:center; color:var(--muted); font-size:12px; margin-top:16px; }
</style>
</head>
<body>
<div class="wrap">
  <div class="banner">
    <h1>PHIẾU KẾT QUẢ DỌN DẸP Ổ CỨNG CUỐI NĂM (v2.0)</h1>
    <div class="gain">$(Format-Gain $totalGain)</div>
    <div class="sub">Tổng dung lượng đã giải phóng (Ổ C: $(Format-Gain $cGain)$(if($hasD){" | Ổ D: $(Format-Gain $dGain)"}))</div>
    <div class="sub" style="margin-top:4px">Máy: <strong>$(Esc-Html $machine)</strong> ($(Esc-Html $userName)) &bull; Hoàn tất lúc: $displayDt</div>
  </div>

  <div class="card">
    <h2>Ổ đĩa C:\ (Giải phóng: <strong style="color:#34d399">$(Format-Gain $cGain)</strong>)</h2>
    <div class="grid-2" style="margin-bottom:0">
      <div>
        <div class="sub">TRƯỚC KHI DỌN ($(Esc-Html $base.ScannedAt))</div>
        <div class="big" style="color:$cBeforeColor">Trống $cBeforeFree GB</div>
        <div class="bar-bg"><div class="bar-fg" style="width:$cBeforePct%;background:$cBeforeColor"></div></div>
        <div class="sub">Đã dùng: <strong>$cBeforeUsed GB</strong> / $(if($cNow){$cNow.Total}else{0}) GB ($cBeforePct%)</div>
      </div>
      <div>
        <div class="sub">SAU KHI DỌN ($displayDt)</div>
        <div class="big" style="color:$cAfterColor">Trống $(if($cNow){$cNow.Free}else{0}) GB</div>
        <div class="bar-bg"><div class="bar-fg" style="width:$(if($cNow){$cNow.Pct}else{0})%;background:$cAfterColor"></div></div>
        <div class="sub">Đã dùng: <strong>$(if($cNow){$cNow.Used}else{0}) GB</strong> / $(if($cNow){$cNow.Total}else{0}) GB ($(if($cNow){$cNow.Pct}else{0})%)</div>
      </div>
    </div>
  </div>

  $dSectionHtml

  <div class="card">
    <h2>Nhật ký thao tác đã thực hiện</h2>
    <ul>$logLinesHtml</ul>
  </div>

  <div class="card">
    <h2>Mẹo nhỏ để ổ C &amp; D không bị đầy lại</h2>
    <ul class="tips">
      <li>Trong <strong>Zalo PC</strong>: Cài đặt &rarr; Quản lý dữ liệu &rarr; dời thư mục lưu file sang ổ D:\.</li>
      <li>Khi tải file nặng (video, file cài đặt, file nén): lưu thẳng vào ổ D:\ thay vì để trong Downloads/Desktop.</li>
      <li>Thỉnh thoảng dọn Cache trình duyệt (Chrome/Edge) và kiểm tra Thùng rác sau khi xóa file lớn.</li>
      <li>Khi dùng Git, luôn vào đúng thư mục dự án rồi mới chạy <code>git init</code> (tránh chạy nhầm ở thư mục User).</li>
    </ul>
  </div>

  <div class="footer">Công cụ Dọn Rác Cuối Năm v2.0 &bull; Minh bạch - Không xóa dữ liệu cá nhân</div>
</div>
</body>
</html>
"@

$outPath = Join-Path $reportDir ("{0}_{1}_ket_qua.html" -f $machine, $stamp)
$utf8Bom = New-Object System.Text.UTF8Encoding($true)
[System.IO.File]::WriteAllText($outPath, $html, $utf8Bom)

Write-Host ""
Write-Host "================ KẾT QUẢ TRƯỚC / SAU v2.0 ================" -ForegroundColor Green
Write-Host ("  Ổ C : {0} GB -> {1} GB ({2})" -f $cBeforeFree, $(if($cNow){$cNow.Free}else{0}), (Format-Gain $cGain)) -ForegroundColor Cyan
if ($hasD) {
    Write-Host ("  Ổ D : {0} GB -> {1} GB ({2})" -f $dBeforeFree, $dNow.Free, (Format-Gain $dGain)) -ForegroundColor Cyan
}
Write-Host ("  TỔNG: {0}" -f (Format-Gain $totalGain)) -ForegroundColor Green
Write-Host ("  Phiếu: {0}" -f $outPath) -ForegroundColor White
Write-Host "==========================================================" -ForegroundColor Green

if ($env:DONRAC_NO_OPEN -ne "1") {
    Start-Process $outPath
}
