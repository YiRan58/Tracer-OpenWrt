<#
.SYNOPSIS
    一键更新已部署 OpenWrt 上的 Tracer 到最新版本（保留授权与所有配置）
.EXAMPLE
    Set-ExecutionPolicy Bypass -Scope Process -Force; irm https://ghfast.top/https://raw.githubusercontent.com/YiRan58/Tracer-OpenWrt/main/scripts/update-tracer.ps1 | iex
#>

$ProgressPreference = 'SilentlyContinue'

# ================= 配置参数区 =================
$TargetLanIP  = ""                      # 留空自动尝试读取本机当前网关（若当前网关就是 OpenWrt）；也可直接填如 "192.168.1.2"
$Arch         = "amd64"                 # 软路由架构: "amd64" (x86_64/Hyper-V) 或 "arm64"
$GhProxies    = @("https://ghfast.top/", "https://gh-proxy.com/", "https://ghproxy.net/", "")
$script:PreferredProxy = $null
$InstallShUrl = "https://raw.githubusercontent.com/YiRan58/Tracer-OpenWrt/main/scripts/openwrt-install.sh"
$TracerBinUrl = "https://github.com/YiRan58/Tracer-OpenWrt/releases/latest/download/tracer-linux-$Arch"
# ==============================================

function Download-WithProgress {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][string]$OutFile,
        [string]$Label = "下载中"
    )
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $req = [System.Net.HttpWebRequest]::Create($Url)
    $req.Method = "GET"
    $req.Timeout = 8000
    $req.ReadWriteTimeout = 15000
    $req.UserAgent = "Tracer-OpenWrt-Updater/1.0"
    $resp = $req.GetResponse()
    try {
        $total = $resp.ContentLength
        $inStream = $resp.GetResponseStream()
        $outStream = [System.IO.File]::Create($OutFile)
        try {
            $buf = New-Object byte[] 65536
            $downloaded = [long]0
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $lastTick = [long]-250
            $lastBytes = [long]0
            $speedText = "0 KB/s"
            while (($read = $inStream.Read($buf, 0, $buf.Length)) -gt 0) {
                $outStream.Write($buf, 0, $read)
                $downloaded += $read
                $ms = $sw.ElapsedMilliseconds
                if ($ms - $lastTick -ge 250) {
                    $dt = ($ms - $lastTick) / 1000.0
                    if ($dt -gt 0) {
                        $bps = ($downloaded - $lastBytes) / $dt
                        $speedText = if ($bps -ge 1048576) { "{0:N2} MB/s" -f ($bps / 1048576.0) } else { "{0:N0} KB/s" -f ($bps / 1024.0) }
                    }
                    $lastTick = $ms
                    $lastBytes = $downloaded
                    $dlMB = $downloaded / 1048576.0
                    if ($total -gt 0) {
                        $totMB = $total / 1048576.0
                        $pct = [Math]::Min(100, ($downloaded * 100.0) / $total)
                        $fill = [int][Math]::Floor($pct / 5)
                        $bar = ("#" * $fill) + ("-" * (20 - $fill))
                        Write-Host ("`r{0}: [{1}] {2,5:N1}% ({3:N2}/{4:N2} MB) | {5}   " -f $Label, $bar, $pct, $dlMB, $totMB, $speedText) -NoNewline -ForegroundColor Cyan
                    } else {
                        Write-Host ("`r{0}: 已下载 {1:N2} MB | {2}   " -f $Label, $dlMB, $speedText) -NoNewline -ForegroundColor Cyan
                    }
                }
            }
            $elapsedSec = [Math]::Max(0.01, $sw.Elapsed.TotalSeconds)
            $avgBps = $downloaded / $elapsedSec
            $avgText = if ($avgBps -ge 1048576) { "{0:N2} MB/s" -f ($avgBps / 1048576.0) } else { "{0:N0} KB/s" -f ($avgBps / 1024.0) }
            $dlMB = $downloaded / 1048576.0
            if ($total -gt 0) {
                $totMB = $total / 1048576.0
                Write-Host ("`r{0}: [####################] 100.0% ({1:N2}/{2:N2} MB) | 均速 {3}   " -f $Label, $dlMB, $totMB, $avgText) -ForegroundColor Green
            } else {
                Write-Host ("`r{0}: 完成 ({1:N2} MB) | 均速 {2}   " -f $Label, $dlMB, $avgText) -ForegroundColor Green
            }
        } finally {
            $outStream.Dispose()
        }
    } finally {
        $resp.Dispose()
    }
}

function Download-WithFallback {
    param(
        [Parameter(Mandatory = $true)][string]$RawUrl,
        [Parameter(Mandatory = $true)][string]$OutFile,
        [string]$Label = "下载中"
    )
    $candidates = @()
    if ($null -ne $script:PreferredProxy) { $candidates += $script:PreferredProxy }
    foreach ($p in $GhProxies) { if ($candidates -notcontains $p) { $candidates += $p } }
    $lastErr = $null
    foreach ($proxy in $candidates) {
        $url = "${proxy}${RawUrl}"
        $tag = if ($proxy) { $proxy.TrimEnd('/') } else { "GitHub直连" }
        try {
            Download-WithProgress -Url $url -OutFile $OutFile -Label "$Label ($tag)"
            $script:PreferredProxy = $proxy
            return
        } catch {
            $lastErr = $_
            Write-Host "`n[$tag] 下载失败，自动切换下一个源..." -ForegroundColor Yellow
            Remove-Item $OutFile -Force -ErrorAction SilentlyContinue
        }
    }
    throw "所有下载源均失败: $lastErr"
}

function Find-LocalFile {
    param(
        [Parameter(Mandatory = $true)][string[]]$FileNames
    )
    $searchDirs = @((Get-Location).Path)
    if ($PSScriptRoot -and ($searchDirs -notcontains $PSScriptRoot)) {
        $searchDirs += $PSScriptRoot
    }
    foreach ($dir in $searchDirs) {
        foreach ($name in $FileNames) {
            $candidate = Join-Path $dir $name
            if ((Test-Path -LiteralPath $candidate -PathType Leaf) -and ((Get-Item -LiteralPath $candidate).Length -gt 0)) {
                return $candidate
            }
        }
    }
    return $null
}

if (-not $TargetLanIP) {
    $DefaultRoute = Get-NetRoute -DestinationPrefix "0.0.0.0/0" -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Sort-Object RouteMetric | Select-Object -First 1
    if ($DefaultRoute -and $DefaultRoute.NextHop -and $DefaultRoute.NextHop -ne "0.0.0.0") {
        $guess = $DefaultRoute.NextHop
        $ans = Read-Host "请输入 OpenWrt IP 地址 (直接回车使用当前网关 $guess)"
        $TargetLanIP = if ([string]::IsNullOrWhiteSpace($ans)) { $guess } else { $ans.Trim() }
    } else {
        $TargetLanIP = (Read-Host "请输入 OpenWrt IP 地址 (例如 192.168.1.2)").Trim()
    }
}

if (-not $TargetLanIP) {
    Write-Error "未指定 OpenWrt IP 地址！"
    return
}

Write-Host "准备更新 OpenWrt ($TargetLanIP) 上的 Tracer ($Arch)..." -ForegroundColor Cyan
$localBin = Join-Path $env:TEMP "tracer-linux-$Arch"
$localSh  = Join-Path $env:TEMP "openwrt-install.sh"

$foundBin = Find-LocalFile -FileNames @("tracer-linux-$Arch", "tracer")
if ($foundBin) {
    Write-Host "使用本地 Tracer 程序: $foundBin" -ForegroundColor Green
    Copy-Item -LiteralPath $foundBin -Destination $localBin -Force
} else {
    Download-WithFallback -RawUrl $TracerBinUrl -OutFile $localBin -Label "Tracer程序"
}

$foundSh = Find-LocalFile -FileNames @("openwrt-install.sh")
if ($foundSh) {
    Write-Host "使用本地安装脚本: $foundSh" -ForegroundColor Green
    Copy-Item -LiteralPath $foundSh -Destination $localSh -Force
} else {
    Download-WithFallback -RawUrl $InstallShUrl -OutFile $localSh -Label "安装脚本"
}
[System.IO.File]::WriteAllText($localSh, ([System.IO.File]::ReadAllText($localSh) -replace "`r`n", "`n"), [System.Text.UTF8Encoding]::new($false))

Write-Host "正在推送安装包到 $TargetLanIP 并重启服务..." -ForegroundColor Cyan
$sshOpts = "-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
cmd /c "type `"$localBin`" | ssh $sshOpts root@$TargetLanIP `"cat > /tmp/tracer-linux-$Arch`""
if ($LASTEXITCODE -ne 0) { Write-Error "推送二进制失败"; return }
cmd /c "type `"$localSh`" | ssh $sshOpts root@$TargetLanIP `"cat > /tmp/openwrt-install.sh`""
if ($LASTEXITCODE -ne 0) { Write-Error "推送安装脚本失败"; return }
Remove-Item $localBin, $localSh -Force -ErrorAction SilentlyContinue

ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "root@$TargetLanIP" "sh /tmp/openwrt-install.sh /tmp/tracer-linux-$Arch && rm -f /tmp/openwrt-install.sh /tmp/tracer-linux-$Arch"

if ($LASTEXITCODE -eq 0) {
    Write-Host "`nTracer 已更新到最新版本！请刷新浏览器页面: http://${TargetLanIP}:12700" -ForegroundColor Green
} else {
    Write-Warning "更新返回错误码 $LASTEXITCODE，请检查 SSH 连通性或密码。"
}

# 若宿主机存在 Hyper-V Bridge 虚拟网卡且开启了 IPv6，自动关闭 ms_tcpip6 避免 IPv6 DNS/网关抢占旁路
$bridgeV6 = Get-NetAdapterBinding -Name "vEthernet (Bridge)" -ComponentID "ms_tcpip6" -ErrorAction SilentlyContinue
if ($bridgeV6 -and $bridgeV6.Enabled) {
    $isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($isAdmin) {
        Disable-NetAdapterBinding -Name "vEthernet (Bridge)" -ComponentID "ms_tcpip6" -ErrorAction SilentlyContinue
        Write-Host "已自动禁用 vEthernet (Bridge) 的 IPv6，避免主路由 IPv6 DNS/网关抢占旁路。" -ForegroundColor Green
    } else {
        Write-Warning "检测到 vEthernet (Bridge) 开启了 IPv6，可能导致旁路卡顿；请以管理员身份运行本脚本或手动在网卡属性中取消勾选 IPv6。"
    }
}
