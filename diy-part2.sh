#!/bin/bash
#
# https://github.com/P3TERX/Actions-OpenWrt
# File name: diy-part2.sh
# Description: OpenWrt DIY script part 2 (After Update feeds)
# v4 (2026-12-05): 正式版——修菜单排序 find 路径、预置 80 端口直连（消除自签证书告警）、
#                   移除无效 wan6 占位、默认停用 mwan3（其 wan6 探测目标不可达会断 IPv6）
# v3 (2026-12-04): 毛坯策略——只预置基础项（IP/密码/WiFi/网口/菜单排序），
#                   个性化配置（PPPoE 账号需用户填写、mwan3、dockerd、mosdns 等）烧机后设置并做备份恢复
# 上一版错误: v1 写 target/linux/x86/files/ 全部无效; v2 塞了整机运行配置（用户否决，回退为毛坯）
#

echo "=============================================================="
echo " DIY part 2: x86 毛坯预置 v3"
echo "=============================================================="

cd openwrt

# [1] 内核碎片兜底（官方源已含，幂等保留）
FRAG="target/linux/x86/config-6.6"
grep -q '^CONFIG_MITIGATION_TSA=y' "$FRAG" || sed -i '/^CONFIG_MITIGATION_ITS=y/a CONFIG_MITIGATION_TSA=y' "$FRAG"
grep -q '^CONFIG_MITIGATION_VMSCAPE=y' "$FRAG" || sed -i '/^CONFIG_MITIGATION_TSA=y/a CONFIG_MITIGATION_VMSCAPE=y' "$FRAG"

# [2] defconfig
make defconfig 2>&1 | tail -3

# [3] 服务菜单排序（此项只能编译解决，面板改动不持久）: PassWall2(0) -> OpenClash(10) -> MosDNS(50)
OT=$(find . -name "openclash.lua" -path "*controller*" 2>/dev/null | head -1)
[ -n "$OT" ] && sed -i 's/_("OpenClash"), 50)/_("OpenClash"), 10)/' "$OT" && echo "[3] openclash menu order 50->10"
MO=$(find . -path "*luci-app-mosdns.json" 2>/dev/null | head -1)
LN=$(grep -n '"order": 30' "$MO" 2>/dev/null | head -1 | cut -d: -f1)
[ -n "$LN" ] && [ -n "$MO" ] && sed -i "${LN}s/\"order\": 30/\"order\": 50/" "$MO" && echo "[3] mosdns menu order 30->50 (line $LN)"

# ===== [4] files/ 毛坯预置（编译期写入，烧机即生效）=====
mkdir -p files/etc/config files/etc/init.d

# ---- network: LAN=eth0 192.168.2.1 / WAN=eth1（PPPoE 账号不预置，占位 dhcp 烧机后用户改拨号）----
# v4: 删除 wan6 占位（eth1 上的 dhcpv6 无效，且会干扰 wan_6 的 IPv6 路由生成）
cat > files/etc/config/network <<'NETEOF'
config interface 'loopback'
	option device 'lo'
	option proto 'static'
	option ipaddr '127.0.0.1'
	option netmask '255.0.0.0'

config globals 'globals'
	option packet_steering '1'
	option ula_prefix 'fd8d:6a19:4ed7::/48'

config device
	option name 'br-lan'
	option type 'bridge'
	list ports 'eth0'

config interface 'lan'
	option device 'br-lan'
	option proto 'static'
	option ipaddr '192.168.2.1'
	option netmask '255.255.255.0'
	option ip6assign '60'

config interface 'wan'
	option device 'eth1'
	option proto 'dhcp'
NETEOF

# ---- wireless: MT7922 单射频 5G HE80 信道36（仅 radio0，双 radio 写法无效已实测）----
cat > files/etc/config/wireless <<'WIFIEOF'
config wifi-device 'radio0'
	option type 'mac80211'
	option path 'pci0000:00/0000:00:01.3/0000:02:00.0'
	option band '5g'
	option channel '36'
	option htmode 'HE80'
	option country 'CN'
	option disabled '0'

config wifi-iface 'default_radio0'
	option device 'radio0'
	option network 'lan'
	option mode 'ap'
	option ssid 'Ciallo～(∠・ω< )⌒★'
	option encryption 'sae-mixed'
	option key '20000806'
WIFIEOF

# ---- system ----
cat > files/etc/config/system <<'SYSEOF'
config system
	option hostname 'openwrt'
	option timezone 'CST-8'
	option ttylogin '0'
	option log_size '128'
	option urandom_seed '0'
	option zonename 'Asia/Shanghai'

config timeserver 'ntp'
	option enabled '1'
	option enable_server '0'
	list server 'ntp.tencent.com'
	list server 'ntp1.aliyun.com'
	list server 'ntp.ntsc.ac.cn'
	list server 'cn.ntp.org.cn'

config imm_init
	option lang '1'
	option packet_steering '1'
	option system_chn '1'
	option opkg_mirror 'https://mirrors.vsean.net/openwrt'
SYSEOF

# ---- root 密码（首启 init 设一次）----
cat > files/etc/init.d/99firstboot <<'INITEOF'
#!/bin/sh /etc/rc.common
# 首启设 root 密码（只执行一次）
START=99
boot() {
	[ -f /etc/.rootpw_set ] || { echo 'root:password' | chpasswd; touch /etc/.rootpw_set; }
}
INITEOF
chmod +x files/etc/init.d/99firstboot

# ---- [5] 80 端口直连：去掉 nginx 的 80->443 强制跳转（自签证书会导致整页"你的连接不是专用连接"）----
mkdir -p files/etc/uci-defaults
cat > files/etc/uci-defaults/99web-http <<'WEBEOF'
#!/bin/sh
uci -q delete nginx._redirect2ssl
uci -q add_list nginx._lan.listen='80'
uci -q add_list nginx._lan.listen='[::]:80'
uci -q commit nginx
[ -x /etc/init.d/nginx ] && /etc/init.d/nginx restart >/dev/null 2>&1
exit 0
WEBEOF
chmod +x files/etc/uci-defaults/99web-http

# ---- [6] 默认停用 mwan3（其默认 wan6 探测目标不可达，会让全部 IPv6 变 unreachable）----
cat > files/etc/uci-defaults/99mwan3-off <<'MWEOF'
#!/bin/sh
/etc/init.d/mwan3 disable >/dev/null 2>&1
/etc/init.d/mwan3 stop >/dev/null 2>&1
exit 0
MWEOF
chmod +x files/etc/uci-defaults/99mwan3-off

echo "[4] files/ 预置完成（毛坯）："
find files -type f | sort
echo "=============================================================="
echo " DIY part 2 完成"
echo " 后续个性化（PPPoE 拨号 / mwan3 / dockerd 源 / mosdns / 备份）烧机后面板完成"
echo "=============================================================="
