#!/bin/bash
#
# https://github.com/P3TERX/Actions-OpenWrt
# File name: diy-part2.sh
# Description: OpenWrt DIY script part 2 (After Update feeds)
# v5 (2026-12-05 最终版)：
#   - [0] golang 1.23 -> 1.26 替换（mosdns v5 需 go>=1.24.9）
#   - [0.1] 清除 feeds 自带 mosdns/v2ray-geodata（改用 package/ 下 sbwml v5 版）
#   - [2] MosDNS 菜单 order 30→50（v5 clone 路径，直接绝对路径，吸取 find . 命中 build_dir 教训）
#   - [2.1] mwan3 内置 NO_IPV6=1 补丁（根治启用 mwan3 后 IPv6 被 2061/2062 规则黑洞的 bug）
#   - 保留 v4：内核碎片兜底、毛坯预置（LAN/WiFi/系统）、80 端口直连、默认停用 mwan3
#

echo "=============================================================="
echo " DIY part 2: x86 毛坯预置 v5（最终版）"
echo "=============================================================="

# 修复（#18 教训）：workflow 在调用本脚本前已 cd 进 openwrt，
# 直接 cd openwrt 会失败（openwrt 里没有 openwrt）。
# 兼容两种上下文：仓库根（本地手工跑）就进入，已在 openwrt 内则原地不动。
if [ -d openwrt ]; then cd openwrt; fi

# ===== [0] golang 替换：feeds 1.23.x -> sbwml 26.x（Go 1.26）=====
# mosdns v5 的 go.mod 要求 go>=1.24.9；所有 Go 包（sing-box/xray/mosdns/dockerd）随后用新 golang 编译
# /tmp/golang26 仓库结构 = feeds packages/lang/golang 目录结构（含 golang/ 子包目录）
if [ -d /tmp/golang26/golang ]; then
  rm -rf feeds/packages/lang/golang
  cp -r /tmp/golang26 feeds/packages/lang/golang
  echo "[0] golang 已替换为 26.x: $(grep -m1 'GO_VERSION_MAJOR_MINOR:=' feeds/packages/lang/golang/golang/Makefile | tr -d ' ')"
else
  echo "::error::/tmp/golang26/golang 不存在（diy-part1 未跑或失败）"
  exit 1
fi

# ===== [0.1] 清除 feeds 自带 mosdns / v2ray-geodata（与 package/ 下 sbwml 版同名冲突）=====
rm -rf feeds/packages/net/mosdns feeds/packages/net/v2ray-geodata
rm -rf package/feeds/packages/mosdns package/feeds/packages/v2ray-geodata
rm -rf package/feeds/packages/v2ray-geoip package/feeds/packages/v2ray-geosite
find package/feeds -maxdepth 2 -type l \( -name mosdns -o -name v2ray-geodata -o -name v2ray-geoip -o -name v2ray-geosite \) -delete 2>/dev/null
echo "[0.1] feeds mosdns/v2ray-geodata 已清除，改用 package/mosdns + package/v2ray-geodata（sbwml v5）"

# ===== [1] 内核碎片兜底（官方源已含，幂等保留）=====
FRAG="target/linux/x86/config-6.6"
grep -q '^CONFIG_MITIGATION_TSA=y' "$FRAG" || sed -i '/^CONFIG_MITIGATION_ITS=y/a CONFIG_MITIGATION_TSA=y' "$FRAG"
grep -q '^CONFIG_MITIGATION_VMSCAPE=y' "$FRAG" || sed -i '/^CONFIG_MITIGATION_TSA=y/a CONFIG_MITIGATION_VMSCAPE=y' "$FRAG"

# ===== [2] 服务菜单排序: PassWall2(0) -> OpenClash(10) -> MosDNS(50) =====
OT=$(find feeds package -name "openclash.lua" -path "*controller*" 2>/dev/null | head -1)
[ -n "$OT" ] && sed -i 's/_("OpenClash"), 50)/_("OpenClash"), 10)/' "$OT" && echo "[2] openclash menu order 50->10 ($OT)"
# mosdns：v5 clone 的固定路径（不再裸 find .，避免命中 build_dir 副本）
MO="package/mosdns/luci-app-mosdns/root/usr/share/luci/menu.d/luci-app-mosdns.json"
if [ -f "$MO" ]; then
  # 只改顶层 admin/services/mosdns 的 order（文件里还有子页面的 order:30，不能用 g 全局替换）
  sed -i '0,/"order": 30/s//"order": 50/' "$MO"
  grep -m1 '"order": 50' "$MO" >/dev/null && echo "[2] mosdns menu order 30->50 ($MO)" || { echo "::error::mosdns order 修改失败"; exit 1; }
else
  echo "::error::mosdns menu json 缺失: $MO"
  exit 1
fi

# ===== [2.1] mwan3 IPv6 补丁：NO_IPV6 恒为 1（强制 mwan3 只管 IPv4 主备切换）=====
# 根因：mwan3 的 NO_IPV6 来自 `command -v ip6tables` 退出码，固件必有 ip6tables →
#       v6 必被接管打标 → wan6/wanb6 未启用时全部 v6 流量被 2061/2062 规则黑洞。
# 具体分析见《双WAN问题归档/双WAN-IPv6断网问题全记录.md》
MW="feeds/packages/net/mwan3/files/lib/mwan3/common.sh"
if [ -f "$MW" ]; then
  sed -i 's/^NO_IPV6=.*/NO_IPV6=1/' "$MW"
  # 保险：注释写进包里，防止将来 diff 时看不懂
  sed -i '/^NO_IPV6=1/i # Patched: force v4-only (ip6tables presence must not enable v6 takeover)' "$MW"
  grep '^NO_IPV6=1' "$MW" >/dev/null && echo "[2.1] mwan3 NO_IPV6=1 补丁已内置 ($MW)" || { echo "::error::mwan3 补丁失败"; exit 1; }
else
  echo "::error::mwan3 common.sh 缺失: $MW"
  exit 1
fi


# ===== [2.2] iwlwifi LAR patch：解决 AX210 5GHz AP 模式不可用 =====
# 根因：iwlmvm 驱动声明 self-managed 监管域，固件落在 country 00，
#       所有 5GHz 信道带 no IR，AP 无法 beacon
# 方案：patch iwl_mvm_is_lar_supported() 返回 false，让内核 regulatory.db 生效
# 来源：linux-wifi-hotspot #527（4.5k stars，已实测验证）
IWL_MVM="$(find feeds package -path '*iwlmvm*' -name 'iwl-mvm.c' 2>/dev/null | head -1)"
if [ -n "$IWL_MVM" ] && [ -f "$IWL_MVM" ]; then
  sed -i '/static bool iwl_mvm_is_lar_supported/,/^}/s/return true;/return false;/' "$IWL_MVM"
  grep -q 'return false;' "$IWL_MVM" && echo "[2.2] iwlwifi LAR patch 已应用 ($IWL_MVM)" || { echo "::error::iwlwifi LAR patch 失败"; exit 1; }
else
  echo "::warning::[2.2] iwl-mvm.c 未找到（可能未编 iwlwifi），跳过 LAR patch"
fi

# ===== [3] defconfig =====
make defconfig 2>&1 | tail -3

# ===== [4] 处理 .config 中 mosdns 相关符号解析校验 =====
# v5 clone 后符号名不变（mosdns/luci-app-mosdns/v2ray-geoip/v2ray-geosite/geo2txt），defconfig 自动解析
if grep -q 'CONFIG_PACKAGE_mosdns=y' .config; then
  echo "[4] CONFIG_PACKAGE_mosdns=y 保持"
fi
if grep -q 'CONFIG_PACKAGE_luci-app-mosdns=y' .config; then
  echo "[4] CONFIG_PACKAGE_luci-app-mosdns=y 保持"
fi

# ===== [5] files/ 毛坯预置（编译期写入，烧机即生效）=====
mkdir -p files/etc/config files/etc/init.d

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

cat > files/etc/init.d/99firstboot <<'INITEOF'
#!/bin/sh /etc/rc.common
# 首启设 root 密码（只执行一次）
START=99
boot() {
	[ -f /etc/.rootpw_set ] || { echo 'root:password' | chpasswd; touch /etc/.rootpw_set; }
}
INITEOF
chmod +x files/etc/init.d/99firstboot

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



# modprobe.d: iwlwifi LAR 禁用 + 国家码（AX210 5GHz AP 必需）
mkdir -p files/etc/modprobe.d
cat > files/etc/modprobe.d/iwlmvm-lar-disable.conf <<'MOD1EOF'
options iwlmvm lar_disable=1
MOD1EOF
cat > files/etc/modprobe.d/cfg80211-regdom.conf <<'MOD2EOF'
options cfg80211 ieee80211_regdom=CN
MOD2EOF

echo "[5] files/ 预置完成（毛坯）："
find files -type f | sort
echo "=============================================================="
echo " DIY part 2 完成（v5 最终版：golang26 + mosdns v5 + mwan3 v6 补丁 + order 修正）"
echo "=============================================================="

# ===== [6] 预置大文件：OpenClash 内核 / GEO 数据 / v2ray 数据 / MosDNS 广告库 =====
# 说明：不含任何节点与订阅凭据；任一文件下载失败都不阻塞编译（只告警）。
# 位置：粘贴到 diy-part2.sh 末尾（必须在 cd openwrt 之后执行，本脚本上下文已满足）

# 6.0 修复经 GitHub 网页上传丢失的可执行位
chmod +x files/etc/openclash/custom/*.sh 2>/dev/null || true
chmod +x files/etc/uci-defaults/* 2>/dev/null || true

mkdir -p files/etc/openclash/core files/usr/share/v2ray files/etc/mosdns/rule/adlist

dl() { # dl <url> <out>
  wget -q --timeout=90 --tries=2 -O "$2" "$1" && [ -s "$2" ] \
    && echo "[6] OK $2 ($(du -h "$2" | cut -f1))" \
    || { rm -f "$2"; echo "::warning::[6] 下载失败: $1"; }
}

# 6.1 OpenClash Meta 内核（linux-amd64-v3，与 .config 中 core_version 一致）
if [ ! -s files/etc/openclash/core/clash_meta ]; then
  if wget -q --timeout=180 --tries=2 -O /tmp/meta.tar.gz \
       "https://github.com/vernesong/OpenClash/raw/core/master/meta/clash-linux-amd64-v3.tar.gz" \
     && tar -xzf /tmp/meta.tar.gz -C /tmp 2>/dev/null; then
    mv -f /tmp/clash files/etc/openclash/core/clash_meta 2>/dev/null \
      && chmod +x files/etc/openclash/core/clash_meta \
      && echo "[6] OK clash_meta ($(du -h files/etc/openclash/core/clash_meta | cut -f1))" \
      || echo "::warning::[6] clash_meta 解包失败"
  else
    echo "::warning::[6] clash_meta 下载失败，首启需在 OpenClash 面板手动下载内核"
  fi
fi

# 6.2 OpenClash GEO 数据（与 openclash 配置里的自定义 URL 一致）
dl "https://testingcf.jsdelivr.net/gh/Loyalsoldier/v2ray-rules-dat@release/geoip.dat"      files/etc/openclash/GeoIP.dat
dl "https://testingcf.jsdelivr.net/gh/Loyalsoldier/v2ray-rules-dat@release/geosite.dat"     files/etc/openclash/GeoSite.dat
dl "https://testingcf.jsdelivr.net/gh/alecthw/mmdb_china_ip_list@release/lite/Country.mmdb" files/etc/openclash/Country.mmdb
dl "https://testingcf.jsdelivr.net/gh/xishang0128/geoip@release/GeoLite2-ASN.mmdb"          files/etc/openclash/ASN.mmdb

# 6.3 v2ray 数据（MosDNS v2dat_dump / PassWall2 geoview 依赖）
dl "https://testingcf.jsdelivr.net/gh/Loyalsoldier/v2ray-rules-dat@release/geoip.dat"  files/usr/share/v2ray/geoip.dat
dl "https://testingcf.jsdelivr.net/gh/Loyalsoldier/v2ray-rules-dat@release/geosite.dat" files/usr/share/v2ray/geosite.dat

# 6.4 MosDNS 广告规则（与 mosdns 配置 ad_source 一致；缺失时首启脚本会自动摘掉对应条目）
dl "https://raw.githubusercontent.com/privacy-protection-tools/anti-AD/master/anti-ad-domains.txt" files/etc/mosdns/rule/adlist/anti-ad-domains.txt
dl "https://raw.githubusercontent.com/neodevpro/neodevhost/master/domain"                          files/etc/mosdns/rule/adlist/domain
dl "https://raw.githubusercontent.com/Cats-Team/AdRules/main/mosdns_adrules.txt"                   files/etc/mosdns/rule/adlist/mosdns_adrules.txt

echo "[6] 预置文件清单："
find files/etc/openclash files/usr/share/v2ray files/etc/mosdns/rule/adlist -type f -exec du -h {} + 2>/dev/null | sort || true
