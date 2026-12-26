#!/bin/sh
# Quan-0505/YAOF fork: default LuCI theme = vantage (guard against missing theme assets)
if [ -s /www/luci-static/vantage/vantage.css ]; then
	uci -q get luci.themes >/dev/null || uci set luci.themes=internal
	uci set luci.themes.Vantage='/luci-static/vantage'
	uci set luci.main.mediaurlbase='/luci-static/vantage'
	uci commit luci
fi
exit 0
