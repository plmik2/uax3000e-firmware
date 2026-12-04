#!/bin/bash
#
# Copyright (c) 2019-2020 P3TERX <https://p3terx.com>
#
# This is free software, licensed under the MIT License.
# See /LICENSE for more information.
#
# https://github.com/P3TERX/Actions-OpenWrt
# File name: diy-part1.sh
# Description: OpenWrt DIY script part 1 (Before Update Feeds)
#
# 注意：workflow 在 diy-part1 之后会执行 `git reset --hard HEAD && git clean -fdx`，
# 所以这里往 package/ 里 clone 的东西、以及对 feeds.conf.default 的改动都会被清掉！
# 所有自定义克隆/文件固化都必须放在 diy-part2.sh（git 修复之后）里做。
#

echo "ℹ️ diy-part1: 本脚本不做改动（会被后续 git clean -fdx 清掉），定制逻辑见 diy-part2.sh"
echo "✅ diy-part1.sh execution completed"
