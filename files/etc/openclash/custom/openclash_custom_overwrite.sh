#!/bin/sh
. /usr/share/openclash/ruby.sh
. /usr/share/openclash/log.sh
. /lib/functions.sh

LOG_TIP "Start Running Custom Overwrite Scripts..."
LOGTIME=$(echo $(date "+%Y-%m-%d %H:%M:%S"))
LOG_FILE="/tmp/openclash.log"
CONFIG_FILE="$1"

# === DNS 覆写：所有上游统一指向 MosDNS 127.0.0.1:5335 ===

# default-nameserver
ruby_edit "$CONFIG_FILE" "['dns']['default-nameserver']" "['127.0.0.1:5335']"

# fallback
ruby_edit "$CONFIG_FILE" "['dns']['fallback']" "['127.0.0.1:5335']"

# proxy-server-nameserver
ruby_edit "$CONFIG_FILE" "['dns']['proxy-server-nameserver']" "['127.0.0.1:5335']"

# nameserver-policy: geosite:cn -> MosDNS
ruby_edit "$CONFIG_FILE" "['dns']['nameserver-policy']" "{'geosite:cn'=>'127.0.0.1:5335'}"

LOG_TIP "Custom Overwrite Scripts Done."
