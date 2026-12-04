#!/bin/bash
#
# Copyright (c) 2019-2020 P3TERX <https://p3terx.com>
#
# File name: diy-part2.sh
# Description: OpenWrt DIY script part 2 (After Update Feeds)
#
# 本脚本在 `git reset --hard / git clean -fdx` 之后、feeds install 之后执行，
# 所有自定义包克隆与文件固化都必须放这里才不会被打扫掉。
#

set -o pipefail
# 注意：本脚本由 workflow 以 `cd openwrt && ../diy-part2.sh` 方式执行，
# 当前工作目录已经是 openwrt 源码根目录，下面所有相对路径都基于它。

echo "ℹ️ Default LAN IP: $DEFAULT_LAN / Input LAN IP: $LAN_IP"
CONFIG_LAN_FILE="package/base-files/files/bin/config_generate"
if [ -n "$LAN_IP" ] && [ -f "$CONFIG_LAN_FILE" ]; then
  sed -i "s|$DEFAULT_LAN|$LAN_IP|g" "$CONFIG_LAN_FILE"
  if grep -q "$LAN_IP" "$CONFIG_LAN_FILE"; then
    echo "✅ LAN IP 已设为 $LAN_IP"
  else
    echo "❌ LAN IP 替换失败！"
  fi
fi

# ============================================================
# 1) 去广告：LuCI 版 AdGuard Home 面板（24.10 feed 里没有）
# ============================================================
mkdir -p package/new
ADG_DIR="package/new/luci-app-adguardhome"
rm -rf "$ADG_DIR"
cloned=0
for repo in "https://github.com/immortalwrt/luci|master|applications/luci-app-adguardhome" \
            "https://github.com/rufengsuixing/luci-app-adguardhome|master|." ; do
  url="${repo%%|*}"; rest="${repo#*|}"; br="${rest%%|*}"; sub="${rest#*|}"
  echo "➡️ 尝试克隆 $url ($br)"
  rm -rf /tmp/adg-src
  if git clone --depth 1 -b "$br" "$url" /tmp/adg-src 2>/dev/null; then
    if [ -d "/tmp/adg-src/$sub" ]; then
      cp -a "/tmp/adg-src/$sub" "$ADG_DIR"
      [ -f "$ADG_DIR/Makefile" ] && { echo "✅ luci-app-adguardhome 已就位（$url）"; cloned=1; break; }
    fi
  fi
done
rm -rf /tmp/adg-src
[ "$cloned" = "0" ] && echo "⚠️ luci-app-adguardhome 拉取失败，AdGuard 仍可用自带 :3000 面板"

# ============================================================
# 2) 翻墙：把 mihomo 内核 + geo 数据打进固件，免首次联网下载
# ============================================================
# 注意：绝对不能放进 /etc/openclash/ —— luci-app-openclash 自己也装
# Country.mmdb / GeoSite.dat，base-files 占同名路径会触发 check_data_file_clashes，
# 整个 package/install 就崩（这就是上次编译失败的原因）。
# 正确做法：先放到 /usr/share/openclash-preload/，首次启动再由脚本拷进 /etc/openclash。
OC_FILES="package/base-files/files/usr/share/openclash-preload"
mkdir -p "$OC_FILES/core"

try_dl() { # url outfile
  for i in 1 2 3; do
    if curl -fsSL --retry 2 --connect-timeout 20 -o "$2" "$1"; then return 0; fi
    sleep 5
  done
  echo "⚠️ 下载失败: $1"
  return 1
}

MIHOMO_TAG=$(curl -fsSL --connect-timeout 20 https://api.github.com/repos/MetaCubeX/mihomo/releases/latest \
  | grep -oP '"tag_name":\s*"\K[^"]+' | head -n1)
echo "ℹ️ mihomo latest tag: ${MIHOMO_TAG:-未知}"

if [ -n "$MIHOMO_TAG" ]; then
  if try_dl "https://github.com/MetaCubeX/mihomo/releases/download/${MIHOMO_TAG}/mihomo-linux-arm64-${MIHOMO_TAG}.gz" /tmp/mihomo.gz; then
    gunzip -f /tmp/mihomo.gz
    mv /tmp/mihomo "$OC_FILES/core/clash_meta"
    chmod 0755 "$OC_FILES/core/clash_meta"
    echo "✅ mihomo 内核已打包: $(ls -la "$OC_FILES/core/clash_meta")"
  fi
fi

for f in country.mmdb geoip.metadb geosite.dat geoip.dat; do
  try_dl "https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/$f" "$OC_FILES/$f" || true
done
[ -s "$OC_FILES/geosite.dat" ] && cp -f "$OC_FILES/geosite.dat" "$OC_FILES/GeoSite.dat"
[ -s "$OC_FILES/geoip.dat" ]   && cp -f "$OC_FILES/geoip.dat"   "$OC_FILES/GeoIP.dat"
[ -s "$OC_FILES/country.mmdb" ] && cp -f "$OC_FILES/country.mmdb" "$OC_FILES/Country.mmdb"
ls -la "$OC_FILES" "$OC_FILES/core"

# ============================================================
# 3) 网络加速 + 端口转发：首次启动固化的内核参数与服务
# ============================================================
UCI_DIR="package/base-files/files/etc/uci-defaults"
mkdir -p "$UCI_DIR"

cat > "$UCI_DIR/98-speed-tuning" <<'INNER'
#!/bin/sh
# 网络加速：BBR 拥塞控制 + fq 队列 + 软件流量分载 + fullcone NAT
modprobe tcp_bbr 2>/dev/null
sysctl -w net.core.default_qdisc=fq >/dev/null 2>&1
sysctl -w net.ipv4.tcp_congestion_control=bbr >/dev/null 2>&1
cat > /etc/sysctl.d/99-bbr.conf <<'EOS'
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
net.ipv4.tcp_fastopen=3
net.core.rmem_max=7500000
net.core.wmem_max=7500000
EOS

# 软件流量分载（MT7981 单核场景最省 CPU 的加速手段）
uci set firewall.@defaults[0].flow_offloading='1'
uci set firewall.@defaults[0].flow_offloading_hw='1'
# fullcone NAT：端口转发/P2P/游戏联机更顺（内核没带该模块时该选项无效）
uci set firewall.@defaults[0].fullcone='1'
uci set firewall.@defaults[0].fullcone6='1' 2>/dev/null
uci commit firewall

# DNS/缓存（沿用旧配置文件里已验证的组合）
[ -f /etc/sysctl.d/50-local.conf ] && sed -i '/net.core.rmem_max/d' /etc/sysctl.d/50-local.conf
uci set nlbwmon.@nlbwmon[0].netlink_buffer_size=7500000 2>/dev/null
uci commit nlbwmon 2>/dev/null
uci set dhcp.@dnsmasq[0].cachesize=0 2>/dev/null
uci commit dhcp 2>/dev/null

/etc/init.d/sysctl restart 2>/dev/null
exit 0
INNER

cat > "$UCI_DIR/97-openclash-core" <<'INNER'
#!/bin/sh
# OpenClash 首次启动：把预置的内核/地理库铺到 /etc/openclash，并修权限
mkdir -p /etc/openclash/core /etc/openclash/config /etc/openclash/rule_provider /etc/openclash/proxy_provider
P=/usr/share/openclash-preload
if [ -d "$P" ]; then
  [ -f "$P/core/clash_meta" ] && cp -f "$P/core/clash_meta" /etc/openclash/core/clash_meta
  for f in Country.mmdb GeoSite.dat GeoIP.dat geosite.dat geoip.dat country.mmdb; do
    [ -f "$P/$f" ] && cp -f "$P/$f" /etc/openclash/$f
  done
fi
chmod 0755 /etc/openclash/core/clash_meta 2>/dev/null
chmod 0755 /etc/openclash 2>/dev/null
exit 0
INNER

chmod +x "$UCI_DIR/98-speed-tuning" "$UCI_DIR/97-openclash-core"

# 端口转发提醒：旁路由模式下端口转发需要在主路由做（写进登录提示横幅）
mkdir -p package/base-files/files/etc/profile.d
cat > package/base-files/files/etc/profile.d/99-router-hints.sh <<'INNER'
echo "提示：本机若为旁路由（网关指向主公网 IP），端口转发/UPnP 需在主路由 192.168.1.1 上配置。"
INNER

echo "✅ 定制包与启动脚本已就位"
echo "✅ diy-part2.sh execution completed"

# === 保险：彻底禁用会编译失败的 NFS 服务端 ===
if [ -x ./scripts/config ]; then
  ./scripts/config --disable PACKAGE_nfs-kernel-server 2>/dev/null || true
  ./scripts/config --disable PACKAGE_nfs-kernel-server-utils 2>/dev/null || true
  ./scripts/config --disable PACKAGE_nfs-utils 2>/dev/null || true
  ./scripts/config --disable PACKAGE_nfs-utils-libs 2>/dev/null || true
  ./scripts/config --disable PACKAGE_kmod-fs-nfsd 2>/dev/null || true
  ./scripts/config --disable NFS_KERNEL_SERVER_V4 2>/dev/null || true
  ./scripts/config --disable PACKAGE_luci-app-nfs 2>/dev/null || true
  ./scripts/config --disable PACKAGE_luci-i18n-nfs-zh-cn 2>/dev/null || true
  echo "✅ NFS 服务端相关已强制禁用"
fi
