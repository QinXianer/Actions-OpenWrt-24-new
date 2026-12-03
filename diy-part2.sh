#!/bin/bash
#
# https://github.com/P3TERX/Actions-OpenWrt
# File name: diy-part2.sh
# Description: OpenWrt DIY script part 2 (After Update feeds)
# v2 (2026-12-04): 配置写入改为源码树根 files/（上一版误写 target/linux/x86/files 全部未生效）
#

echo "=============================================================="
echo " DIY part 2: x86 AIO 预置配置 v2"
echo "=============================================================="

cd openwrt

# [1] 内核碎片兜底（官方源已含，幂等保留）
FRAG="target/linux/x86/config-6.6"
grep -q '^CONFIG_MITIGATION_TSA=y' "$FRAG" || sed -i '/^CONFIG_MITIGATION_ITS=y/a CONFIG_MITIGATION_TSA=y' "$FRAG"
grep -q '^CONFIG_MITIGATION_VMSCAPE=y' "$FRAG" || sed -i '/^CONFIG_MITIGATION_TSA=y/a CONFIG_MITIGATION_VMSCAPE=y' "$FRAG"

# [2] defconfig
make defconfig 2>&1 | tail -3

# [3] 服务菜单排序: PassWall2(0) -> OpenClash(10) -> MosDNS(50)
OT=$(find package -name "openclash.lua" -path "*controller*" 2>/dev/null | head -1)
[ -n "$OT" ] && sed -i 's/alias("admin", "services", "openclash", "client"), _("OpenClash"), 50)/alias("admin", "services", "openclash", "client"), _("OpenClash"), 10)/' "$OT" && echo "[3] openclash menu order -> 10"
MO=$(find package/feeds -name "luci-app-mosdns.json" 2>/dev/null | head -1)
[ -n "$MO" ] && sed -i '0,/"order": *30/s//"order": 50/' "$MO" && echo "[3] mosdns menu order -> 50"

# ===== [4] files/ 预置（烧机即生效，不依赖 uci-defaults）=====
mkdir -p files/etc/config files/etc/init.d files/etc/mosdns/rule

# ---- network: LAN 192.168.2.1 / WAN PPPoE / wanb=USB棒 DHCP eth2 ----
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
	option proto 'pppoe'
	option username '02345265153'
	option password '200806'
	option ipv6 'auto'
	option norelease '1'

config interface 'wan6'
	option device 'eth1'
	option proto 'dhcpv6'

config interface 'wanb'
	option device 'eth2'
	option proto 'dhcp'
	option metric '40'

config interface 'wanb6'
	option device 'eth2'
	option proto 'dhcpv6'
	option metric '40'
NETEOF

# ---- wireless: MT7922 单射频 5G HE80 信道36 ----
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
echo "# placeholder 双 radio 已删除（MT7922 单射频，双写无效，见实测）" > files/etc/config/wireless_check_done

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

# ---- mwan3: 检查目标改国内 IP + wan 主 wanb 备 ----
cat > files/etc/config/mwan3 <<'MWANEOF'
config globals 'globals'
	option enabled '1'
	option mmx_mask '0x3f00'

config interface 'wan'
	option enabled '1'
	list track_ip '223.5.5.5'
	list track_ip '223.6.6.6'
	list track_ip '119.29.29.29'
	option family 'ipv4'
	option reliability '2'
	option count '1'
	option timeout '2'
	option interval '10'
	option down '3'
	option up '3'

config interface 'wan6'
	option enabled '0'

config interface 'wanb'
	option enabled '1'
	list track_ip '223.5.5.5'
	list track_ip '223.6.6.6'
	list track_ip '119.29.29.29'
	option family 'ipv4'
	option reliability '1'
	option count '1'
	option timeout '2'
	option interval '10'
	option down '3'
	option up '3'

config interface 'wanb6'
	option enabled '0'

config member 'wan_m1_w3'
	option interface 'wan'
	option metric '1'
	option weight '3'

config member 'wanb_m2_w3'
	option interface 'wanb'
	option metric '2'
	option weight '3'

config policy 'wan_wanb'
	list member 'wan_m1_w3'
	list member 'wanb_m2_w3'

config rule 'default'
	option dest_ip '0.0.0.0/0'
	option use_policy 'wan_wanb'
MWANEOF

# ---- dhcp: dnsmasq 上游指向 mosdns 5335 ----
cat > files/etc/config/dhcp <<'DHCPEOF'
config dnsmasq
	option domainneeded '1'
	option boguspriv '1'
	option filterwin2k '0'
	option localise_queries '1'
	option rebind_protection '1'
	option rebind_localhost '1'
	option local '/lan/'
	option domain 'lan'
	option expandhosts '1'
	option min_cache_ttl '3600'
	option use_stale_cache '3600'
	option cachesize '8000'
	option nonegcache '1'
	option authoritative '1'
	option readethers '1'
	option leasefile '/tmp/dhcp.leases'
	option nonwildcard '1'
	option localservice '1'
	option dns_redirect '0'
	option ednspacket_max '1232'
	option filter_aaaa '0'
	option filter_a '0'
	option localuse '1'
	option noresolv '1'
	option resolvfile '/tmp/resolv.conf.d/resolv.conf.auto'
	list server '127.0.0.1#5335'

config dhcp 'lan'
	option interface 'lan'
	option start '100'
	option limit '150'
	option leasetime '12h'
	option dhcpv4 'server'
	option dhcpv6 'disabled'
	option ra 'server'
	option ra_slaac '1'
	option max_preferred_lifetime '2700'
	option max_valid_lifetime '5400'

config dhcp 'wan'
	option interface 'wan'
	option ignore '1'

config dhcp 'wanb'
	option interface 'wanb'
	option ignore '1'

config odhcpd 'odhcpd'
	option maindhcp '0'
	option leasefile '/tmp/hosts/odhcpd'
	option leasetrigger '/usr/sbin/odhcpd-update'
	option loglevel '4'
	option piofolder '/tmp/odhcpd-piofolder'
DHCPEOF

# ---- dockerd: 国内镜像源 ----
cat > files/etc/config/dockerd <<'DOCKEOF'
config globals 'globals'
	option data_root '/opt/docker/'
	option log_level 'warn'
	option iptables '1'
	option auto_start '1'
	list registry_mirrors 'https://docker.1ms.run'
	list registry_mirrors 'https://docker.m.daocloud.io'
	list registry_mirrors 'https://dockerproxy.net'
	list registry_mirrors 'https://docker.1panel.live'

config proxies 'proxies'

config dockerman 'dockerman'
	option socket_path '/var/run/docker.sock'
	option status_path '/tmp/.docker_action_status'
	option debug 'false'
	option debug_path '/tmp/.docker_debug'
	option remote_endpoint '0'
	list ac_allowed_interface 'br-lan'
DOCKEOF

# ---- mosdns: 指向 custom.yaml（官方 v5 格式，实测零泄露） ----
cat > files/etc/config/mosdns <<'MOSUCIEOF'
config mosdns 'config'
	option enabled '1'
	option configfile '/etc/mosdns/custom.yaml'
	option listen_port '5335'
	option listen_address '0.0.0.0'
	option redirect '0'
	option stats_collector '0'
	option log_level 'error'
MOSUCIEOF

cat > files/etc/mosdns/custom.yaml <<'MOSYEOF'
log:
  level: warn
api:
  http: "127.0.0.1:9091"
plugins:
  - tag: cache
    type: cache
    args:
      size: 8192
      lazy_cache_ttl: 86400
  - tag: geosite_cn
    type: domain_set
    args:
      files: ["/var/mosdns/geosite_cn.txt"]
  - tag: geosite_no_cn
    type: domain_set
    args:
      files: ["/var/mosdns/geosite_geolocation-!cn.txt"]
  - tag: adlist
    type: domain_set
    args:
      files: ["/etc/mosdns/rule/adlist.txt"]
  - tag: hosts
    type: hosts
    args:
      files: ["/etc/mosdns/rule/hosts.txt"]
  - tag: forward_local
    type: forward
    args:
      concurrent: 2
      upstreams:
        - addr: "https://dns.alidns.com/dns-query"
          bootstrap: "223.5.5.5"
        - addr: "https://doh.pub/dns-query"
          bootstrap: "119.29.29.29"
  - tag: forward_remote
    type: forward
    args:
      concurrent: 2
      upstreams:
        - addr: "https://dns.alidns.com/dns-query"
          bootstrap: "223.5.5.5"
        - addr: "https://doh.pub/dns-query"
          bootstrap: "119.29.29.29"
  - tag: main
    type: sequence
    args:
      - matches: qname $adlist
        exec: "black_hole 0.0.0.0 ::"
      - matches: has_resp
        exec: accept
      - exec: $hosts
      - matches: has_resp
        exec: accept
      - exec: $cache
      - matches: has_resp
        exec: accept
      - matches: qname $geosite_cn
        exec: $forward_local
      - matches: has_resp
        exec: accept
      - matches: qname $geosite_no_cn
        exec: $forward_local
      - matches: has_resp
        exec: accept
      - exec: $forward_local
  - tag: udp_server
    type: udp_server
    args:
      entry: main
      listen: "0.0.0.0:5335"
  - tag: tcp_server
    type: tcp_server
    args:
      entry: main
      listen: "0.0.0.0:5335"
MOSYEOF

printf '# MosDNS Rules\n' > files/etc/mosdns/rule/hosts.txt
printf '# MosDNS Rules\n' > files/etc/mosdns/rule/blocklist.txt

# 广告域名列表 anti-AD（build 时下载，失败则空表不破坏启动）
curl -sL -m 120 -o files/etc/mosdns/rule/adlist.txt https://anti-ad.net/domains.txt || printf '# adlist empty\n' > files/etc/mosdns/rule/adlist.txt
sed -i -E '/^#|^$|[^a-zA-Z0-9.*_-]/d' files/etc/mosdns/rule/adlist.txt 2>/dev/null || true
echo "[4] adlist lines: $(wc -l < files/etc/mosdns/rule/adlist.txt)"

# ---- root 密码 + mosdns 延迟重启（等 PPPoE 就绪拉 geo 数据）----
cat > files/etc/init.d/99firstboot <<'INITEOF'
#!/bin/sh /etc/rc.common
# 首启：设 root 密码；延迟重启 mosdns 等待网络就绪
START=99
boot() {
	[ -f /etc/.rootpw_set ] || { echo 'root:password' | chpasswd; touch /etc/.rootpw_set; }
	( sleep 40; /etc/init.d/mosdns restart >/dev/null 2>&1 ) &
}
INITEOF
chmod +x files/etc/init.d/99firstboot

rm -f files/etc/config/wireless_check_done

echo "[4] files/ 预置完成："
find files -type f | sort
echo "=============================================================="
echo " DIY part 2 完成"
echo "=============================================================="
