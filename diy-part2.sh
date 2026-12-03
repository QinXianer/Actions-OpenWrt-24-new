#!/bin/bash
#
# https://github.com/P3TERX/Actions-OpenWrt
# File name: diy-part2.sh
# Description: OpenWrt DIY script part 2 (After Update feeds)
#
# Copyright (c) 2019-2024 P3TERX <https://p3terx.com>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#

echo "=============================================================="
echo " DIY part 2: x86 AIO 配置补全"
echo "=============================================================="

cd openwrt

# [关键修复] 内核 6.6.97 引入 MITIGATION_TSA、其后版本引入 MITIGATION_VMSCAPE
# （均为 x86 专属符号）。fork (ATTNT/immortalwrt-mt798x-6.6) 升到 6.6.133 时
# 漏掉了上游 openwrt PR #19354 及后续的配套碎片修改，导致 x86 编译在
# syncconfig 阶段被交互提示依次卡死。
echo "[1] 补 target/linux/x86/config-6.6 缺失的 MITIGATION_TSA / VMSCAPE..."
FRAG="target/linux/x86/config-6.6"
grep -q '^CONFIG_MITIGATION_TSA=y' "$FRAG" \
  || sed -i '/^CONFIG_MITIGATION_ITS=y/a CONFIG_MITIGATION_TSA=y' "$FRAG"
grep -q '^CONFIG_MITIGATION_VMSCAPE=y' "$FRAG" \
  || sed -i '/^CONFIG_MITIGATION_TSA=y/a CONFIG_MITIGATION_VMSCAPE=y' "$FRAG"
grep -n 'CONFIG_MITIGATION' "$FRAG" || true

# make defconfig 补全所有默认包和内核配置
echo "[2] 运行 make defconfig 补全配置..."
make defconfig 2>&1 | tail -5
echo "[2] defconfig 完成"

# ===== 直接写配置文件（烧机后配置就在那，不依赖首次启动执行） =====
echo "[3] 直接写配置文件..."
mkdir -p target/linux/x86/files/etc/config

# network: LAN=eth0(192.168.2.1), WAN=eth1
cat > target/linux/x86/files/etc/config/network << 'netEOF'
config interface 'loopback'
	option device 'lo'
	option proto 'static'
	option ipaddr '127.0.0.1'
	option netmask '255.0.0.0'
config globals 'globals'
	option packet_steering '1'
	option ula_prefix 'fd00::/64'
config interface 'lan'
	option device 'br-lan'
	option proto 'static'
	option ipaddr '192.168.2.1'
	option netmask '255.255.255.0'
	option ip6assign '60'
config device 'br-lan'
	option name 'br-lan'
	option type 'bridge'
	list ports 'eth0'
config interface 'wan'
	option device 'eth1'
	option proto 'dhcp'
config interface 'wan6'
	option device 'eth1'
	option proto 'dhcpv6'
netEOF

# wireless: 预置 WiFi（SSID/密码已配好，网络里直接可见）
cat > target/linux/x86/files/etc/config/wireless << 'wifiEOF'
config wifi-device 'radio0'
	option type 'mac80211'
	option band '2g'
	option channel 'auto'
	option htmode 'HE20'
	option disabled '0'
config wifi-device 'radio1'
	option type 'mac80211'
	option band '5g'
	option channel 'auto'
	option htmode 'HE80'
	option disabled '0'
config wifi-iface 'default_radio0'
	option device 'radio0'
	option network 'lan'
	option mode 'ap'
	option ssid 'Ciallo～(∠・ω< )⌒★'
	option encryption 'sae-mixed'
	option key '20000806'
config wifi-iface 'default_radio1'
	option device 'radio1'
	option network 'lan'
	option mode 'ap'
	option ssid 'Ciallo～(∠・ω< )⌒★'
	option encryption 'sae-mixed'
	option key '20000806'
wifiEOF

# system: hostname + timezone
cat > target/linux/x86/files/etc/config/system << 'sysEOF'
config system 'system'
	option hostname 'openwrt'
	option timezone 'Asia/Shanghai'
	option zonedb 'CST-8'
sysEOF

# root 密码：init 脚本首次启动设一次（比 uci-defaults 可靠）
mkdir -p target/linux/x86/files/etc/init.d
cat > target/linux/x86/files/etc/init.d/99setrootpw << 'pwEOF'
#!/bin/sh /etc/rc.common
START=99
boot() {
	[ -f /etc/.rootpw_set ] && return 0
	echo 'root:password' | chpasswd
	touch /etc/.rootpw_set
}
pwEOF
chmod +x target/linux/x86/files/etc/init.d/99setrootpw

echo "[3] 配置文件已写入"
echo "=============================================================="
echo " DIY part 2 完成"
echo "=============================================================="
