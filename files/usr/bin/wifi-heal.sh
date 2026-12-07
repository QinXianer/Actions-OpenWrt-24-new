#!/bin/sh
# WiFi 自愈：radio0 掉线则拉起
# 覆盖两类故障：①开机 netifd 抢跑找不到 PHY（setup failed, retry=0）②运行中意外掉线
# 尊重用户主动禁用：radio0.disabled=1 时不做任何事
[ "$(uci -q get wireless.radio0.disabled)" = "1" ] && exit 0
if ! ubus call network.wireless status 2>/dev/null | grep -q '"up": true'; then
	wifi up >/dev/null 2>&1
	logger -t wifi-heal "radio0 was down, issued wifi up"
fi
exit 0
