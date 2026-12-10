# Tracer OpenWrt 旁路网关发布库

本仓库仅用于发布 **Tracer 软路由版**（`linux/amd64`、`linux/arm64`）以及配套的 **OpenWrt 一键部署脚本**、**旁路网关初始化脚本** 与 **Hyper-V 虚拟机建机脚本**。

---

## 一、 物理软路由 / 已有 OpenWrt 一键安装 Tracer

在 OpenWrt（22.03+，`fw4` / `nftables`）终端执行：

```sh
# 直连 GitHub 安装最新版
curl -fsSL https://raw.githubusercontent.com/YiRan58/Tracer-OpenWrt/main/scripts/openwrt-install.sh | sh

# 国内加速镜像（推荐）
curl -fsSL https://ghfast.top/https://raw.githubusercontent.com/YiRan58/Tracer-OpenWrt/main/scripts/openwrt-install.sh | GH_PROXY=https://ghfast.top/ sh
```

安装完成后访问：`http://<软路由IP>:12700` 输入卡密激活即可使用。

---

## 二、 OpenWrt 旁路网关一键初始化

刚刷好的 OpenWrt 虚拟机或旁路路由器，可执行以下命令一键配置旁路网关（默认软路由 IP `192.168.1.2`，主路由 `192.168.1.1`）：

```sh
curl -fsSL https://ghfast.top/https://raw.githubusercontent.com/YiRan58/Tracer-OpenWrt/main/scripts/init-gateway.sh | sh
```

如需自定义网段（例如主路由为 `192.168.0.1`、软路由设为 `192.168.0.2`）：

```sh
curl -fsSL https://ghfast.top/https://raw.githubusercontent.com/YiRan58/Tracer-OpenWrt/main/scripts/init-gateway.sh | LAN_IP=192.168.0.2 GW_IP=192.168.0.1 sh
```

---

## 三、 Windows Hyper-V 全自动一键部署（自动下镜像 + 建机 + 旁路网关 + Tracer）

使用管理员 PowerShell 直接运行下面一条命令（内置多镜像自动切换与进度条，**连 OpenWrt 镜像都会自动下载解压，无需手动准备文件**）：

```powershell
$ErrorActionPreference = "Continue"; Set-ExecutionPolicy Bypass -Scope Process -Force; $u = "https://raw.githubusercontent.com/YiRan58/Tracer-OpenWrt/main/scripts/deploy-openwrt.ps1"; foreach ($p in @("https://ghfast.top/","https://gh-proxy.com/","https://ghproxy.net/","")) { curl.exe -fsSL --connect-timeout 6 "${p}${u}" -o "$env:TEMP\d.ps1" 2>&1 | Out-Null; if ($LASTEXITCODE -eq 0) { Get-Content "$env:TEMP\d.ps1" -Raw -Encoding UTF8 | iex; break } }
```

### 离线 / 自备镜像和安装程序部署方法
如果不想走在线下载，只需提前准备好 `openwrt.vhdx` 和 `tracer-linux-amd64`（以及本仓库的 `deploy-openwrt.ps1`）：
1. 把 OpenWrt 镜像放至 `D:\VM\openwrt.vhdx`（若无 D 盘则放 `C:\VM\openwrt.vhdx`）；
2. 把 `tracer-linux-amd64` 放到**同一目录**（`D:\VM\tracer-linux-amd64`）或当前 PowerShell 所在目录；
3. 管理员 PowerShell 直接执行本地脚本（全自动建机、配旁路网关并离线推入 Tracer）：
```powershell
Set-ExecutionPolicy Bypass -Scope Process -Force; .\deploy-openwrt.ps1
```

脚本会自动完成：
1. 自动下载并解压 OpenWrt 24.10.4 `vhdx` 镜像（至 `D:\VM\openwrt.vhdx` 或 `C:\VM\openwrt.vhdx`）；
2. 自动识别物理有线网卡，创建 `Bridge` 交换机并关闭 `SoftwareRsc` / `RSC` / `LSO`（彻底解决宿主机降速问题）；
3. 创建 4 核 vCPU、1GB 固定内存的 Hyper-V 第二代虚拟机并启动；
4. 自动通过 COM1 串口写入旁路网关配置（静态 IP、主路由网关、关闭 DHCP 与流加速）；
5. 自动通过 SSH 一键拉取并启动 Tracer。

最后你只需要手动将本机网卡的默认网关与 DNS 改为软路由 IP（如 `192.168.1.2`），打开 `http://192.168.1.2:12700` 激活卡密即可。

> **注意**：部分游戏反作弊驱动与宿主机开启 Hyper-V 冲突。如需在玩游戏的同一台机器之外部署，建议将 OpenWrt 跑在独立旁路设备或局域网其他主机上。

---

## 四、 一键更新已安装的 Tracer（保留配置与授权）

在 Windows PowerShell 执行下面一条命令，即可自动下载最新版 Tracer 推送到现有 OpenWrt 并重启服务（自动保留 `/etc/tracer/` 下的卡密授权与配置，支持多镜像自动切换）：

```powershell
$ErrorActionPreference = "Continue"; Set-ExecutionPolicy Bypass -Scope Process -Force; $u = "https://raw.githubusercontent.com/YiRan58/Tracer-OpenWrt/main/scripts/update-tracer.ps1"; foreach ($p in @("https://ghfast.top/","https://gh-proxy.com/","https://ghproxy.net/","")) { curl.exe -fsSL --connect-timeout 6 "${p}${u}" -o "$env:TEMP\u.ps1" 2>&1 | Out-Null; if ($LASTEXITCODE -eq 0) { Get-Content "$env:TEMP\u.ps1" -Raw -Encoding UTF8 | iex; break } }
```

---

## 五、 常用运维命令

```sh
# 启停/重启 Tracer
/etc/init.d/tracer start
/etc/init.d/tracer stop
/etc/init.d/tracer restart

# 查看监听端口（1200=SOCKS5, 1201=透明代理, 12700=Web UI）
netstat -tlnp | grep tracer

# 查看透明代理命中计数与游戏服务器 IP 集合
nft list table inet tracer

# 查看运行日志
cat /tmp/tracer.log
```
