#!/bin/sh
# Tracer OpenWrt 一键安装部署脚本（兼容 BusyBox ash / bash）
#
# 一键安装（GitHub Releases 最新版）:
#   curl -fsSL https://raw.githubusercontent.com/YiRan58/Tracer-OpenWrt/main/scripts/openwrt-install.sh | sh
#
# 国内加速（可选 GH_PROXY）:
#   curl -fsSL https://ghfast.top/https://raw.githubusercontent.com/YiRan58/Tracer-OpenWrt/main/scripts/openwrt-install.sh | GH_PROXY=https://ghfast.top/ sh
#
# 其他用法:
#   指定版本:     VERSION=v3.2.1 sh openwrt-install.sh
#   本地文件安装: sh openwrt-install.sh /tmp/tracer-linux-amd64
#   自定义地址:   TRACER_URL="https://.../tracer-linux-amd64" sh openwrt-install.sh

set -eu

GH_REPO="${GH_REPO:-YiRan58/Tracer-OpenWrt}"
VERSION="${VERSION:-latest}"
GH_PROXY="${GH_PROXY:-}"

INSTALL_BIN="/usr/bin/tracer"
WORK_DIR="/etc/tracer"
INIT_SCRIPT="/etc/init.d/tracer"
LOG_FILE="/tmp/tracer.log"
SRC_BIN="${1:-}"

log() {
	printf '[tracer-install] %s\n' "$*"
}

fail() {
	printf '[tracer-install] ERROR: %s\n' "$*" >&2
	exit 1
}

download_file() {
	url="$1"
	dest="$2"
	if command -v curl >/dev/null 2>&1; then
		curl -fL --retry 3 --connect-timeout 10 "$url" -o "$dest" || return 1
	elif command -v wget >/dev/null 2>&1; then
		wget -O "$dest" "$url" || return 1
	else
		fail "系统缺少 curl 或 wget，无法下载"
	fi
}

[ "$(id -u)" -eq 0 ] || fail "请使用 root 权限运行本脚本"
command -v nft >/dev/null 2>&1 || fail "未检测到 nftables (nft)，请确认 OpenWrt 版本 >= 22.03 (fw4)"

ARCH_RAW="$(uname -m)"
case "$ARCH_RAW" in
	x86_64|amd64)
		ARCH="amd64"
		;;
	aarch64|arm64)
		ARCH="arm64"
		;;
	*)
		fail "暂不支持的 CPU 架构: $ARCH_RAW（仅支持 x86_64 / aarch64）"
		;;
esac
log "检测到系统架构: $ARCH_RAW ($ARCH)"

TMP_BIN="/tmp/tracer.install.$$"
cleanup() {
	rm -f "$TMP_BIN"
}
trap cleanup EXIT INT TERM

if [ -n "$SRC_BIN" ]; then
	[ -f "$SRC_BIN" ] || fail "指定的二进制文件不存在: $SRC_BIN"
	cp "$SRC_BIN" "$TMP_BIN"
elif [ -n "${TRACER_URL:-}" ]; then
	log "正在从自定义地址下载: $TRACER_URL"
	download_file "$TRACER_URL" "$TMP_BIN" || fail "下载失败: $TRACER_URL"
elif [ -f "./tracer-linux-${ARCH}" ]; then
	log "使用当前目录二进制: ./tracer-linux-${ARCH}"
	cp "./tracer-linux-${ARCH}" "$TMP_BIN"
elif [ -f "./tracer" ]; then
	log "使用当前目录二进制: ./tracer"
	cp "./tracer" "$TMP_BIN"
else
	if [ "$VERSION" = "latest" ]; then
		RAW_URL="https://github.com/${GH_REPO}/releases/latest/download/tracer-linux-${ARCH}"
	else
		RAW_URL="https://github.com/${GH_REPO}/releases/download/${VERSION}/tracer-linux-${ARCH}"
	fi
	DL_URL="${GH_PROXY}${RAW_URL}"
	log "正在从 GitHub Releases 下载 (${VERSION}): $DL_URL"
	download_file "$DL_URL" "$TMP_BIN" || fail "下载失败，请检查网络或确认 GitHub Release 中已上传 tracer-linux-${ARCH}"
fi

[ -s "$TMP_BIN" ] || fail "安装包为空文件"
chmod +x "$TMP_BIN"

log "停止旧版本 Tracer 服务（如有）..."
if [ -x "$INIT_SCRIPT" ]; then
	"$INIT_SCRIPT" stop >/dev/null 2>&1 || true
fi
killall -TERM tracer >/dev/null 2>&1 || true
sleep 1
killall -9 tracer >/dev/null 2>&1 || true

log "安装二进制到 $INSTALL_BIN ..."
mv "$TMP_BIN" "$INSTALL_BIN"
chmod +x "$INSTALL_BIN"

mkdir -p "$WORK_DIR"

log "写入开机自启服务 $INIT_SCRIPT ..."
cat << 'EOF' > "$INIT_SCRIPT"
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
chmod +x "$INIT_SCRIPT"

"$INIT_SCRIPT" enable
"$INIT_SCRIPT" start
sleep 2

if ps w | grep -v grep | grep -q "$INSTALL_BIN"; then
	log "Tracer 启动成功！"
else
	log "启动似乎未就绪，最近日志："
	tail -n 20 "$LOG_FILE" 2>/dev/null || true
	fail "Tracer 进程未在运行，请检查 $LOG_FILE"
fi

LAN_IP="$(uci -q get network.lan.ipaddr 2>/dev/null || ip -4 addr show br-lan 2>/dev/null | sed -n 's/.*inet \([0-9.]*\)\/.*/\1/p' | head -n 1 || echo '<软路由IP>')"
LAN_IP="${LAN_IP%%/*}"
[ -n "$LAN_IP" ] || LAN_IP="<软路由IP>"

printf '\n=========================================================\n'
printf '  Tracer OpenWrt 部署完成\n'
printf '  Web 管理界面: http://%s:12700\n' "$LAN_IP"
printf '  SOCKS5 代理:  %s:1200\n' "$LAN_IP"
printf '  配置目录:     %s\n' "$WORK_DIR"
printf '  运行日志:     %s\n' "$LOG_FILE"
printf '  服务管理:     /etc/init.d/tracer {start|stop|restart}\n'
printf '=========================================================\n'
