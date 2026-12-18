#!/bin/sh
# OpenWrt 单臂旁路网关一键初始化脚本
# 用法:
#   默认配置 (192.168.1.2 -> 192.168.1.1): sh init-gateway.sh
#   自定义网段: LAN_IP=192.168.0.2 GW_IP=192.168.0.1 sh init-gateway.sh

set -eu

LAN_IP="${LAN_IP:-192.168.1.2}"
GW_IP="${GW_IP:-192.168.1.1}"
NETMASK="${NETMASK:-255.255.255.0}"
DNS_SERVERS="${DNS_SERVERS:-223.5.5.5 1.1.1.1}"

# 1. 配置旁路网关静态 IP、主路由网关与 DNS
uci set network.lan.proto='static'
uci set network.lan.ipaddr="$LAN_IP"
uci set network.lan.netmask="$NETMASK"
uci set network.lan.gateway="$GW_IP"
uci delete network.lan.dns >/dev/null 2>&1 || true
for d in $DNS_SERVERS; do
	uci add_list network.lan.dns="$d"
done
uci commit network

# 2. 关闭 DHCP 与 IPv6 RA/DHCPv6 服务避免与主路由冲突
uci set dhcp.lan.ignore='1'
uci set dhcp.lan.ra='disabled' >/dev/null 2>&1 || true
uci set dhcp.lan.dhcpv6='disabled' >/dev/null 2>&1 || true
uci set dhcp.lan.ndp='disabled' >/dev/null 2>&1 || true
uci set dhcp.@dnsmasq[0].rebind_protection='0' >/dev/null 2>&1 || true
uci commit dhcp
/etc/init.d/odhcpd stop >/dev/null 2>&1 || true
/etc/init.d/odhcpd disable >/dev/null 2>&1 || true

# 3. 调整旁路网关防火墙（防丢包、禁用流加速以免影响透明代理）
uci set firewall.@defaults[0].synflood_protect='0'
uci set firewall.@defaults[0].flow_offloading='0' >/dev/null 2>&1 || true
uci set firewall.@defaults[0].flow_offloading_hw='0' >/dev/null 2>&1 || true
uci set firewall.@zone[0].input='ACCEPT'
uci set firewall.@zone[0].output='ACCEPT'
uci set firewall.@zone[0].forward='ACCEPT'
uci set firewall.@zone[0].masq='1'
uci commit firewall

# 4. 重启生效
/etc/init.d/network restart
/etc/init.d/dnsmasq restart
/etc/init.d/firewall restart

printf '=== OpenWrt 旁路网关基础配置完成！管理地址: http://%s (主路由: %s) ===\n' "$LAN_IP" "$GW_IP"
