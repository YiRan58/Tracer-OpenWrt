<#
.SYNOPSIS
    Windows Hyper-V 一键部署 OpenWrt 旁路网关并自动安装 Tracer
.EXAMPLE
    Set-ExecutionPolicy Bypass -Scope Process -Force; irm https://ghfast.top/https://raw.githubusercontent.com/YiRan58/Tracer-OpenWrt/main/scripts/deploy-openwrt.ps1 | iex
#>

$ProgressPreference = 'SilentlyContinue'
$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Error "请使用【管理员身份】打开 PowerShell 再运行本脚本！"
    return
}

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
    $req.UserAgent = "Tracer-OpenWrt-Installer/1.0"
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
                        if ($bps -ge 1048576) {
                            $speedText = ("{0:N2} MB/s" -f ($bps / 1048576.0))
                        } else {
                            $speedText = ("{0:N0} KB/s" -f ($bps / 1024.0))
                        }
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

# ================= 配置参数区 =================
$VMName       = "OpenWrt"
$SwitchName   = "Bridge"
$VHDXPath     = ""                      # 留空默认放到 D:\VM\openwrt.vhdx（无D盘则 C:\VM\openwrt.vhdx），不存在时自动从 GitHub 下载
$LocalTracerBin = ""                    # 可选：指定本地 tracer-linux-amd64 路径；留空时自动检测当前目录或 VHDX 同目录
$MemoryBytes  = 1024MB                  # 1GB 内存
$CPUCount     = 4                       # 分配 vCPU 核数（建议 >= 2）

# 留空则自动识别当前主路由网段（主路由 .1，OpenWrt 设为 .2）
$MainGateway  = ""                      # 例如 "192.168.1.1"
$TargetLanIP  = ""                      # 例如 "192.168.1.2"
$DnsServers   = "223.5.5.5 1.1.1.1"

# Tracer 与镜像下载源（支持多镜像自动切换，"" 表示直连 GitHub）
$GhProxies    = @("https://ghfast.top/", "https://gh-proxy.com/", "https://ghproxy.net/", "")
$script:PreferredProxy = $null
$InstallShUrl = "https://raw.githubusercontent.com/YiRan58/Tracer-OpenWrt/main/scripts/openwrt-install.sh"
$TracerBinUrl = "https://github.com/YiRan58/Tracer-OpenWrt/releases/latest/download/tracer-linux-amd64"
$VhdxZipUrl   = "https://github.com/YiRan58/Tracer-OpenWrt/releases/latest/download/openwrt-x86-64.vhdx.zip"

function Download-WithFallback {
    param(
        [Parameter(Mandatory = $true)][string]$RawUrl,
        [Parameter(Mandatory = $true)][string]$OutFile,
        [string]$Label = "下载中"
    )
    $candidates = @()
    if ($null -ne $script:PreferredProxy) {
        $candidates += $script:PreferredProxy
    }
    foreach ($p in $GhProxies) {
        if ($candidates -notcontains $p) { $candidates += $p }
    }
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
# ==============================================

# ================= 阶段 0：事前预检（不动任何网络配置） =================
$ErrorActionPreference = "Stop"
Write-Host "正在执行环境预检..." -ForegroundColor Cyan

$vmms = Get-Service -Name "vmms" -ErrorAction SilentlyContinue
if (-not $vmms) {
    Write-Error "未检测到 Hyper-V 虚拟机管理服务 (vmms)，请先在「启用或关闭 Windows 功能」中开启 Hyper-V 并重启电脑！"
    return
}
if ($vmms.Status -ne 'Running') {
    Write-Host "正在启动 Hyper-V 服务 (vmms)..." -ForegroundColor Yellow
    Start-Service -Name "vmms"
    Start-Sleep -Seconds 2
}

if (Get-VM -Name $VMName -ErrorAction SilentlyContinue) {
    Write-Warning "检测到已存在虚拟机 [$VMName]，脚本终止以避免覆盖。"
    return
}

if (-not $VHDXPath) {
    $drive = if (Test-Path "D:\") { "D:" } else { "C:" }
    $VHDXPath = "$drive\VM\openwrt.vhdx"
}

$DefaultRoute = Get-NetRoute -DestinationPrefix "0.0.0.0/0" -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Sort-Object RouteMetric | Select-Object -First 1

if (-not $MainGateway -and $DefaultRoute) {
    $MainGateway = $DefaultRoute.NextHop
}
if (-not $MainGateway -or $MainGateway -eq "0.0.0.0") {
    $MainGateway = "192.168.1.1"
}
if (-not $TargetLanIP) {
    $parts = $MainGateway.Split('.')
    if ($parts.Length -eq 4) {
        $prefix = "$($parts[0]).$($parts[1]).$($parts[2])"
        $pinger = New-Object System.Net.NetworkInformation.Ping
        for ($hostOctet = 2; $hostOctet -le 250; $hostOctet++) {
            $candidate = "$prefix.$hostOctet"
            if ($candidate -eq $MainGateway) { continue }
            $inUse = $false
            try {
                if ($pinger.Send($candidate, 300).Status -eq 'Success') { $inUse = $true }
            } catch {}
            if (-not $inUse) {
                $TargetLanIP = $candidate
                break
            }
            Write-Host "局域网 IP $candidate 已被占用，自动顺延检测下一个..." -ForegroundColor Yellow
        }
        $pinger.Dispose()
    }
    if (-not $TargetLanIP) {
        $TargetLanIP = "192.168.1.2"
    }
}

$NetAdapter = Get-NetAdapter | Where-Object {
    $_.Status -eq 'Up' -and $_.Virtual -eq $false -and $_.PhysicalMediaType -match '802\.3|Ethernet'
} | Select-Object -First 1

if (-not $NetAdapter) {
    $NetAdapter = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.Virtual -eq $false } | Select-Object -First 1
    if ($NetAdapter) {
        Write-Warning "未检测到有线网卡，将回退使用: $($NetAdapter.Name)。如为无线网卡，旁路转发性能可能受限。"
    }
}
if (-not $NetAdapter) {
    Write-Error "未找到可用的物理网卡，请检查网络连接！"
    return
}

$existingSwitch = Get-VMSwitch -Name $SwitchName -ErrorAction SilentlyContinue
if (-not $existingSwitch) {
    $vmsBinding = Get-NetAdapterBinding -Name $NetAdapter.Name -ComponentID "vms_pp" -ErrorAction SilentlyContinue
    if (-not $vmsBinding) {
        Write-Error "物理网卡 [$($NetAdapter.Name)] 缺少 Hyper-V 可扩展虚拟交换机绑定组件 (vms_pp)，系统可能为精简版或该网卡不支持桥接，已安全中止（未修改网络）。"
        return
    }
    if ($NetAdapter.InterfaceDescription -match 'RNDIS|USB|Mobile|Cellular|Bluetooth') {
        Write-Warning "检测到当前网卡 [$($NetAdapter.Name) / $($NetAdapter.InterfaceDescription)] 疑似 USB/移动共享网卡，部分设备创建外部交换机可能失败；若失败脚本会自动回滚恢复网络。"
    }
}

Write-Host "预检通过！网卡: $($NetAdapter.Name) | 主路由: $MainGateway | OpenWrt 目标 IP: $TargetLanIP" -ForegroundColor Green

# 提前准备所有安装文件（全部在动网络之前下载完成）
if (-not (Test-Path $VHDXPath)) {
    $vmDir = Split-Path -Parent $VHDXPath
    New-Item -ItemType Directory -Force -Path $vmDir | Out-Null
    $zipFile = Join-Path $env:TEMP "openwrt-x86-64.vhdx.zip"
    Write-Host "本地未找到镜像 ($VHDXPath)，正在下载 OpenWrt 镜像..." -ForegroundColor Cyan
    Download-WithFallback -RawUrl $VhdxZipUrl -OutFile $zipFile -Label "OpenWrt镜像"
    Write-Host "正在解压镜像到 $vmDir ..." -ForegroundColor Cyan
    $extractTmp = Join-Path $env:TEMP "openwrt_vhdx_extract"
    if (Test-Path $extractTmp) { Remove-Item $extractTmp -Recurse -Force }
    Expand-Archive -Path $zipFile -DestinationPath $extractTmp -Force
    $vhdxFound = Get-ChildItem -Path $extractTmp -Filter *.vhdx -Recurse | Select-Object -First 1
    if (-not $vhdxFound) {
        Write-Error "压缩包内未找到 .vhdx 文件！"
        return
    }
    Move-Item $vhdxFound.FullName $VHDXPath -Force
    Remove-Item $zipFile, $extractTmp -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host "OpenWrt 镜像已就绪: $VHDXPath" -ForegroundColor Green
}

$localBin = Join-Path $env:TEMP "tracer-linux-amd64"
$localSh  = Join-Path $env:TEMP "openwrt-install.sh"
$vmDir    = Split-Path -Parent $VHDXPath

$binCandidates = @($LocalTracerBin, (Join-Path (Get-Location) "tracer-linux-amd64"), (Join-Path $vmDir "tracer-linux-amd64")) | Where-Object { $_ -and (Test-Path $_) }
$foundBin = $binCandidates | Select-Object -First 1
if ($foundBin) {
    Write-Host "检测到本地自备 Tracer 安装包: $foundBin" -ForegroundColor Green
    Copy-Item $foundBin $localBin -Force
} else {
    Write-Host "正在宿主机提前下载 Tracer 安装包..." -ForegroundColor Cyan
    Download-WithFallback -RawUrl $TracerBinUrl -OutFile $localBin -Label "Tracer程序"
}

$shCandidates = @((Join-Path (Get-Location) "openwrt-install.sh"), (Join-Path $vmDir "openwrt-install.sh")) | Where-Object { $_ -and (Test-Path $_) }
$foundSh = $shCandidates | Select-Object -First 1
if ($foundSh) {
    Write-Host "检测到本地安装脚本: $foundSh" -ForegroundColor Green
    Copy-Item $foundSh $localSh -Force
} else {
    try {
        Download-WithFallback -RawUrl $InstallShUrl -OutFile $localSh -Label "安装脚本"
    } catch {
        Write-Warning "在线获取安装脚本失败，使用内置离线安装逻辑..."
        $fallbackSh = @'
#!/bin/sh
set -eu
mkdir -p /etc/tracer
/etc/init.d/tracer stop >/dev/null 2>&1 || true
killall -TERM tracer >/dev/null 2>&1 || true
sleep 1
killall -9 tracer >/dev/null 2>&1 || true
mv "$1" /usr/bin/tracer
chmod +x /usr/bin/tracer
cat << 'EOF' > /etc/init.d/tracer
#!/bin/sh /etc/rc.common
START=95
STOP=10
USE_PROCD=1
start_service() {
	mkdir -p /etc/tracer
	procd_open_instance
	procd_set_param command /bin/sh -c "cd /etc/tracer && exec /usr/bin/tracer </dev/null >/tmp/tracer.log 2>&1"
	procd_set_param respawn ${respawn_threshold:-3600} ${respawn_timeout:-5} ${respawn_retry:-5}
	procd_set_param term_timeout 10
	procd_close_instance
}
EOF
chmod +x /etc/init.d/tracer
/etc/init.d/tracer enable
/etc/init.d/tracer start
'@
        [System.IO.File]::WriteAllText($localSh, ($fallbackSh -replace "`r`n", "`n"), [System.Text.UTF8Encoding]::new($false))
    }
}
[System.IO.File]::WriteAllText($localSh, ([System.IO.File]::ReadAllText($localSh) -replace "`r`n", "`n"), [System.Text.UTF8Encoding]::new($false))

# ================= 阶段 1：事务执行与自动回滚 =================
$script:RollbackSwitch = $false
$script:RollbackVM     = $false

function Invoke-DeployRollback {
    Write-Warning "检测到部署异常，正在自动回滚并恢复宿主机网络..."
    $ErrorActionPreference = "Continue"
    if ($script:RollbackVM) {
        Stop-VM -Name $VMName -TurnOff -Force -ErrorAction SilentlyContinue
        Remove-VM -Name $VMName -Force -ErrorAction SilentlyContinue
    }
    if ($script:RollbackSwitch) {
        Remove-VMSwitch -Name $SwitchName -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 2
        if ($NetAdapter) {
            Disable-NetAdapter -Name $NetAdapter.Name -Confirm:$false -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 1
            Enable-NetAdapter -Name $NetAdapter.Name -Confirm:$false -ErrorAction SilentlyContinue
            pnputil /scan-devices 2>&1 | Out-Null
            Enable-NetAdapterBinding -Name $NetAdapter.Name -ComponentID "ms_tcpip" -ErrorAction SilentlyContinue
            Disable-NetAdapterBinding -Name $NetAdapter.Name -ComponentID "vms_pp" -ErrorAction SilentlyContinue
        }
    }
    Remove-Item $localBin, $localSh -Force -ErrorAction SilentlyContinue
    Write-Host "回滚完成！宿主机网络与虚拟机状态已尝试还原。" -ForegroundColor Yellow
}

try {

# 2. 创建外部虚拟交换机 (Bridge) 并关闭 RSC/LSO 卸载
if (-not $existingSwitch) {
    Write-Host "正在创建外部虚拟交换机 [$SwitchName]..." -ForegroundColor Cyan
    $script:RollbackSwitch = $true
    New-VMSwitch -Name $SwitchName -NetAdapterName $NetAdapter.Name -AllowManagementOS $true | Out-Null
    Start-Sleep -Seconds 3
} else {
    Write-Host "虚拟交换机 [$SwitchName] 已存在，跳过创建。" -ForegroundColor Yellow
}

Write-Host "正在优化网络卸载参数 (禁用 SoftwareRsc / RSC / LSO)..." -ForegroundColor Cyan
Set-VMSwitch -Name $SwitchName -EnableSoftwareRsc $false -ErrorAction SilentlyContinue
Disable-NetAdapterRsc -Name "*" -ErrorAction SilentlyContinue
Disable-NetAdapterLso -Name "*" -ErrorAction SilentlyContinue
Write-Host "正在禁用虚拟交换机网卡 IPv6 (避免主路由 IPv6 DNS/网关抢占旁路)..." -ForegroundColor Cyan
Disable-NetAdapterBinding -Name "vEthernet ($SwitchName)" -ComponentID "ms_tcpip6" -ErrorAction SilentlyContinue

# 4. 创建第二代虚拟机并绑定 COM1 串口管道用于自动注入网络配置
Write-Host "正在创建虚拟机 [$VMName]..." -ForegroundColor Cyan
$script:RollbackVM = $true
New-VM -Name $VMName -MemoryStartupBytes $MemoryBytes -VHDPath $VHDXPath -Generation 2 -SwitchName $SwitchName | Out-Null
Set-VMProcessor -VMName $VMName -Count $CPUCount
Set-VMMemory -VMName $VMName -DynamicMemoryEnabled $false
Set-VMFirmware -VMName $VMName -EnableSecureBoot Off
Set-VM -Name $VMName -AutomaticStartAction Start -AutomaticStartDelay 10 -AutomaticStopAction ShutDown -CheckpointType Disabled

# 分配不与宿主机及现有虚拟机冲突的静态 MAC（02:15:5D:... 本地管理单播地址，避开 Hyper-V 动态 MAC 池 00:15:5D 撞车）
$usedMacs = @{}
Get-NetAdapter -ErrorAction SilentlyContinue | ForEach-Object {
    if ($_.MacAddress) { $usedMacs[($_.MacAddress -replace '[-:]', '').ToUpper()] = $true }
}
Get-VMNetworkAdapter -All -ErrorAction SilentlyContinue | ForEach-Object {
    if ($_.MacAddress) { $usedMacs[($_.MacAddress -replace '[-:]', '').ToUpper()] = $true }
}
$staticMac = $null
for ($try = 0; $try -lt 32; $try++) {
    $b1 = Get-Random -Minimum 0 -Maximum 256
    $b2 = Get-Random -Minimum 0 -Maximum 256
    $b3 = Get-Random -Minimum 0 -Maximum 256
    $cand = ("02155D{0:X2}{1:X2}{2:X2}" -f $b1, $b2, $b3)
    if (-not $usedMacs.ContainsKey($cand)) {
        $staticMac = $cand
        break
    }
}
if ($staticMac) {
    Set-VMNetworkAdapter -VMName $VMName -StaticMacAddress $staticMac
    Write-Host "已分配防冲突静态 MAC: $staticMac" -ForegroundColor Cyan
}

$PipeName = "$VMName-com1"
Set-VMComPort -VMName $VMName -Number 1 -Path "\\.\pipe\$PipeName"

# 5. 启动虚拟机并等待系统跑码就绪
Write-Host "正在启动 [$VMName]，等待系统初始化 (约 18 秒)..." -ForegroundColor Green
Start-VM -Name $VMName
Start-Sleep -Seconds 18

# 6. 通过 Hyper-V COM1 串口自动注入旁路网关网络配置（避免刚启动与主路由 192.168.1.1 冲突）
$InitCmd = @"

cat << 'EOF' > /tmp/init_gateway.sh
#!/bin/sh
uci set network.lan.proto='static'
uci set network.lan.ipaddr='$TargetLanIP'
uci set network.lan.netmask='255.255.255.0'
uci set network.lan.gateway='$MainGateway'
uci delete network.lan.dns >/dev/null 2>&1 || true
for d in $DnsServers; do uci add_list network.lan.dns="`$d"; done
uci commit network
uci set dhcp.lan.ignore='1'
uci set dhcp.lan.ra='disabled' >/dev/null 2>&1 || true
uci set dhcp.lan.dhcpv6='disabled' >/dev/null 2>&1 || true
uci set dhcp.lan.ndp='disabled' >/dev/null 2>&1 || true
uci set dhcp.@dnsmasq[0].rebind_protection='0' >/dev/null 2>&1 || true
uci commit dhcp
/etc/init.d/odhcpd stop >/dev/null 2>&1 || true
/etc/init.d/odhcpd disable >/dev/null 2>&1 || true
uci set firewall.@defaults[0].synflood_protect='0'
uci set firewall.@defaults[0].flow_offloading='0' >/dev/null 2>&1 || true
uci set firewall.@defaults[0].flow_offloading_hw='0' >/dev/null 2>&1 || true
uci set firewall.@zone[0].input='ACCEPT'
uci set firewall.@zone[0].output='ACCEPT'
uci set firewall.@zone[0].forward='ACCEPT'
uci set firewall.@zone[0].masq='1'
uci commit firewall
/etc/init.d/network restart
/etc/init.d/dnsmasq restart
/etc/init.d/firewall restart
EOF
sh /tmp/init_gateway.sh && rm -f /tmp/init_gateway.sh
"@ -replace "`r`n", "`n"

$ComInjected = $false
try {
    Write-Host "正在通过 COM1 串口自动配置 OpenWrt 旁路网关 ($TargetLanIP)..." -ForegroundColor Cyan
    $pipe = New-Object System.IO.Pipes.NamedPipeClientStream(".", $PipeName, [System.IO.Pipes.PipeDirection]::InOut)
    $pipe.Connect(5000)
    $writer = New-Object System.IO.StreamWriter($pipe, [System.Text.Encoding]::ASCII)
    $writer.AutoFlush = $true
    $writer.Write("`n`n")
    Start-Sleep -Milliseconds 800
    foreach ($line in ($InitCmd -split "`n")) {
        $writer.Write($line + "`n")
        Start-Sleep -Milliseconds 60
    }
    Start-Sleep -Seconds 2
    $writer.Dispose()
    $pipe.Dispose()
    $ComInjected = $true
} catch {
    Write-Warning "COM1 串口自动注入未就绪: $_"
}

# 7. 等待目标 IP 的 SSH 22 端口就绪
Write-Host "等待 OpenWrt (${TargetLanIP}:22) 网络就绪..." -ForegroundColor Cyan
$Ready = $false
for ($i = 0; $i -lt 20; $i++) {
    try {
        $tcp = New-Object System.Net.Sockets.TcpClient
        $ar = $tcp.BeginConnect($TargetLanIP, 22, $null, $null)
        if ($ar.AsyncWaitHandle.WaitOne(1000) -and $tcp.Connected) {
            $tcp.Close()
            $Ready = $true
            break
        }
        $tcp.Close()
    } catch {}
    Start-Sleep -Seconds 1
}

if (-not $Ready) {
    Write-Warning "未能自动连接到 ${TargetLanIP}:22。如果该 OpenWrt 镜像未开启串口控制台，请打开 Hyper-V 虚拟机连接窗口，回车后执行："
    Write-Host "curl -fsSL https://gh-proxy.com/https://raw.githubusercontent.com/YiRan58/Tracer-OpenWrt/main/scripts/init-gateway.sh | LAN_IP=$TargetLanIP GW_IP=$MainGateway sh" -ForegroundColor Yellow
    Read-Host "在控制台配置完网络后，按回车继续自动安装 Tracer"
}

# 8. 使用预检阶段准备好的安装包与安装脚本推送至 OpenWrt 执行
$installOk = $false
if (Get-Command ssh -ErrorAction SilentlyContinue) {
    Write-Host "正在通过 SSH 推送安装文件至 $TargetLanIP ..." -ForegroundColor Cyan
    $sshOpts = "-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
    cmd /c "type `"$localBin`" | ssh $sshOpts root@$TargetLanIP `"cat > /tmp/tracer-linux-amd64`""
    if ($LASTEXITCODE -ne 0) { Write-Error "推送二进制失败"; Remove-Item $localBin, $localSh -Force -ErrorAction SilentlyContinue; return }
    cmd /c "type `"$localSh`" | ssh $sshOpts root@$TargetLanIP `"cat > /tmp/openwrt-install.sh`""
    if ($LASTEXITCODE -ne 0) { Write-Error "推送安装脚本失败"; Remove-Item $localBin, $localSh -Force -ErrorAction SilentlyContinue; return }
    Remove-Item $localBin, $localSh -Force -ErrorAction SilentlyContinue
    ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "root@$TargetLanIP" "sh /tmp/openwrt-install.sh /tmp/tracer-linux-amd64 && rm -f /tmp/openwrt-install.sh /tmp/tracer-linux-amd64"
    $installOk = ($LASTEXITCODE -eq 0)
} else {
    Write-Warning "宿主机未安装 ssh 客户端，自动切换为「临时内网 HTTP + COM1 串口」零依赖安装..."
    $prefix = ($TargetLanIP.Split('.')[0..2] -join '.') + "."
    $hostIP = (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -like "$prefix*" } | Select-Object -First 1).IPAddress
    if (-not $hostIP) {
        $hostIP = (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.IPAddress -notmatch '^127\.|^169\.254\.' } | Select-Object -First 1).IPAddress
    }

    $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Any, 0)
    $listener.Start()
    $httpPort = $listener.LocalEndpoint.Port
    $fwRuleName = "TracerTempHTTP_$httpPort"
    New-NetFirewallRule -DisplayName $fwRuleName -Direction Inbound -Protocol TCP -LocalPort $httpPort -Action Allow -ErrorAction SilentlyContinue | Out-Null

    try {
        $remoteLines = @(
            "",
            "wget -qO /tmp/tracer-linux-amd64 http://${hostIP}:${httpPort}/tracer-linux-amd64",
            "wget -qO /tmp/openwrt-install.sh http://${hostIP}:${httpPort}/openwrt-install.sh",
            "sh /tmp/openwrt-install.sh /tmp/tracer-linux-amd64 && rm -f /tmp/openwrt-install.sh /tmp/tracer-linux-amd64"
        )
        $pipe = New-Object System.IO.Pipes.NamedPipeClientStream(".", $PipeName, [System.IO.Pipes.PipeDirection]::InOut)
        $pipe.Connect(5000)
        $writer = New-Object System.IO.StreamWriter($pipe, [System.Text.Encoding]::ASCII)
        $writer.AutoFlush = $true
        foreach ($line in $remoteLines) {
            # 分段写入防止 OpenWrt 虚拟串口 16550A FIFO 溢出丢字符
            for ($pos = 0; $pos -lt $line.Length; $pos += 24) {
                $len = [Math]::Min(24, $line.Length - $pos)
                $writer.Write($line.Substring($pos, $len))
                Start-Sleep -Milliseconds 30
            }
            $writer.Write("`n")
            Start-Sleep -Milliseconds 150
        }
        $writer.Dispose()
        $pipe.Dispose()

        $served = 0
        $swHttp = [System.Diagnostics.Stopwatch]::StartNew()
        while ($served -lt 2 -and $swHttp.Elapsed.TotalSeconds -lt 45) {
            if (-not $listener.Pending()) { Start-Sleep -Milliseconds 100; continue }
            $cli = $listener.AcceptTcpClient()
            try {
                $st = $cli.GetStream()
                $sr = New-Object System.IO.StreamReader($st)
                $reqLine = $sr.ReadLine()
                while ($sr.ReadLine()) {}
                $isSh = ($reqLine -match '/openwrt-install\.sh')
                $fileToSend = if ($isSh) { $localSh } else { $localBin }
                $bytes = [System.IO.File]::ReadAllBytes($fileToSend)
                $hdr = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Length: $($bytes.Length)`r`nConnection: close`r`n`r`n")
                $st.Write($hdr, 0, $hdr.Length)
                $st.Write($bytes, 0, $bytes.Length)
                $st.Flush()
                $served++
                Write-Host ("已通过内网 HTTP 推送: {0} ({1:N2} MB)" -f $(if ($isSh) { "openwrt-install.sh" } else { "tracer-linux-amd64" }), ($bytes.Length / 1048576.0)) -ForegroundColor Cyan
            } finally {
                $cli.Close()
            }
        }
    } finally {
        $listener.Stop()
        Remove-NetFirewallRule -DisplayName $fwRuleName -ErrorAction SilentlyContinue
        Remove-Item $localBin, $localSh -Force -ErrorAction SilentlyContinue
    }

    Write-Host "等待 Tracer Web UI (${TargetLanIP}:12700) 启动..." -ForegroundColor Cyan
    for ($i = 0; $i -lt 20; $i++) {
        try {
            $t = New-Object System.Net.Sockets.TcpClient
            $ar = $t.BeginConnect($TargetLanIP, 12700, $null, $null)
            if ($ar.AsyncWaitHandle.WaitOne(1000) -and $t.Connected) {
                $t.Close()
                $installOk = $true
                break
            }
            $t.Close()
        } catch {}
        Start-Sleep -Seconds 1
    }
}

if ($installOk) {
    Write-Host "`n=========================================================" -ForegroundColor Green
    Write-Host "  Hyper-V OpenWrt + Tracer 一键部署完成！" -ForegroundColor Green
    Write-Host "  1. 请手动将本机网卡默认网关与 DNS 改为: $TargetLanIP" -ForegroundColor Yellow
    Write-Host "  2. 浏览器打开管理界面激活卡密: http://${TargetLanIP}:12700" -ForegroundColor Cyan
    Write-Host "  3. SOCKS5 代理地址: ${TargetLanIP}:1200" -ForegroundColor Cyan
    Write-Host "=========================================================" -ForegroundColor Green
} else {
    Write-Warning "自动安装 Tracer 未确认就绪，请检查虚拟机网络或稍后手动访问 http://${TargetLanIP}:12700 确认。"
}

} catch {
    Write-Host "部署出错: $_" -ForegroundColor Red
    Invoke-DeployRollback
} finally {
    $ErrorActionPreference = "Continue"
}
