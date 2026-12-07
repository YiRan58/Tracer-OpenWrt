#requires -RunAsAdministrator
# ================= 配置参数区 =================
$VMName      = "OpenWrt"
$SwitchName  = "Bridge"
$VHDXPath    = "D:\VM\openwrt.vhdx"   # 修改为你实际的 vhdx 路径
$MemoryBytes = 1024MB                  # 1GB 内存
$CPUCount    = 4                       # 分配 vCPU 核数（建议 >= 2）
# ==============================================

if (-not (Test-Path $VHDXPath)) {
    Write-Error "未找到 VHDX 镜像文件: $VHDXPath，请修改 `$VHDXPath 后重试。"
    exit 1
}

# 1. 优先选择处于 Up 状态的物理有线网卡，避免误选无线网卡导致桥接丢包/降速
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
    exit 1
}
Write-Host "检测到物理网卡: $($NetAdapter.Name) ($($NetAdapter.InterfaceDescription))" -ForegroundColor Green

# 2. 创建外部虚拟交换机 (Bridge) 并关闭 SoftwareRsc
if (-not (Get-VMSwitch -Name $SwitchName -ErrorAction SilentlyContinue)) {
    Write-Host "正在创建外部虚拟交换机 [$SwitchName]..." -ForegroundColor Cyan
    New-VMSwitch -Name $SwitchName -NetAdapterName $NetAdapter.Name -AllowManagementOS $true | Out-Null
    Start-Sleep -Seconds 3
} else {
    Write-Host "虚拟交换机 [$SwitchName] 已存在，跳过创建。" -ForegroundColor Yellow
}

# 关闭 RSC / LSO 硬件卸载，防止宿主机与虚拟机互转 TCP 校验异常/暴跌到几 Mbps
Write-Host "正在优化虚拟交换机网络卸载参数 (禁用 RSC / LSO)..." -ForegroundColor Cyan
Set-VMSwitch -Name $SwitchName -EnableSoftwareRsc $false -ErrorAction SilentlyContinue
Disable-NetAdapterRsc -Name "*" -ErrorAction SilentlyContinue
Disable-NetAdapterLso -Name "*" -ErrorAction SilentlyContinue

# 3. 检查同名旧虚拟机
if (Get-VM -Name $VMName -ErrorAction SilentlyContinue) {
    Write-Warning "检测到已存在虚拟机 [$VMName]，脚本终止以避免覆盖。"
    exit 1
}

# 4. 创建第二代虚拟机并挂载现有 VHDX
Write-Host "正在创建虚拟机 [$VMName]..." -ForegroundColor Cyan
New-VM -Name $VMName -MemoryStartupBytes $MemoryBytes -VHDPath $VHDXPath -Generation 2 -SwitchName $SwitchName | Out-Null

# 5. 配置多核 CPU、禁用动态内存、关闭安全启动、设置宿主机开机自启
Set-VMProcessor -VMName $VMName -Count $CPUCount
Set-VMMemory -VMName $VMName -DynamicMemoryEnabled $false
Set-VMFirmware -VMName $VMName -EnableSecureBoot Off
Set-VM -Name $VMName -AutomaticStartAction Start -AutomaticStartDelay 10

# 6. 启动虚拟机
Write-Host "正在启动 [$VMName]..." -ForegroundColor Green
Start-VM -Name $VMName
Write-Host "部署完成！请在 Hyper-V 管理器中连接 [$VMName]，等待约 15 秒跑码结束后按回车进入终端。" -ForegroundColor Green
