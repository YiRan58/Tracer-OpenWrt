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

## 三、 Windows Hyper-V 一键部署 OpenWrt 虚拟机

使用管理员 PowerShell 运行 [scripts/hyperv-openwrt.ps1](scripts/hyperv-openwrt.ps1)（需提前准备 OpenWrt `vhdx` 镜像）：
- 自动优先选择**物理有线网卡**创建外部交换机 `Bridge`；
- 自动关闭 `SoftwareRsc`、`RSC` 与 `LSO` 硬件卸载，解决宿主机与虚拟机互传降速问题；
- 默认分配 4 核 vCPU、1GB 固定内存并关闭安全启动。

> **注意**：部分游戏反作弊驱动与宿主机开启 Hyper-V 冲突。如需在玩游戏的同一台机器之外部署，建议将 OpenWrt 跑在独立旁路设备或局域网其他主机上。

---

## 四、 常用运维命令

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
