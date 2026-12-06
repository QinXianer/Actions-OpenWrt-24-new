. /usr/share/openclash/log.sh
. /lib/functions.sh

LOG_TIP "Start Add Custom Firewall Rules..."

# Steam SDR / CS2 匹配中继 UDP 放行：不进 clash，直接直连
# 规则插到 OpenClash 的 mangle 链最前，让游戏 UDP 探测绕过 tproxy
nft insert rule inet fw4 openclash_mangle index 0 meta l4proto udp th dport 27000-27100 counter return comment "CS2-SDR-UDP-direct"
nft insert rule inet fw4 openclash_mangle_output index 0 meta l4proto udp th dport 27000-27100 counter return comment "CS2-SDR-UDP-direct-out"

exit 0
