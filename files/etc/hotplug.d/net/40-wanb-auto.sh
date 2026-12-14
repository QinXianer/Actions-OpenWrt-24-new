#!/bin/sh
# 备份 WAN 自动识别：4G 上网棒 / 手机 USB 共享网络
# 任意 USB 网卡插入 → 自动配为 network.wanb（dhcp, metric 20）
# mwan3 主备策略自动切换（主 WAN 断 → 切备份，恢复后回切）
# 白名单排除：板载双口(eth0/eth1) + 逻辑口 + 虚拟口，其余物理口一律当备份 WAN
case "$ACTION" in
add)
	case "$INTERFACE" in
		eth0|eth1|br-lan|docker0|lo|dummy0|pppoe-wan|ztr*|phy*) exit 0 ;;
	esac
	uci -q delete network.wanb 2>/dev/null
	uci set network.wanb=interface
	uci set network.wanb.device="$INTERFACE"
	uci set network.wanb.proto='dhcp'
	uci set network.wanb.metric='20'
	uci commit network
	ifup wanb
	logger -t wanb-auto "备份 WAN 已接入: $INTERFACE（dhcp, metric 20）"
	;;
remove)
	# 拔出时保留接口定义（下次插入自动接管）；mwan3 自动把 wanb 标 offline
	logger -t wanb-auto "备份 WAN 拔出: $INTERFACE"
	;;
esac
