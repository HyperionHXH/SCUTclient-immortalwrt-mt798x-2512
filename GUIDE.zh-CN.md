# ImmortalWrt MT798x 25.12 编译指南

## 当前状态

2026-07-05 在 WSL 检查过：

- `cmcc_rax3000m` 通过 `make defconfig`。
- `06_validate_target_config.sh` 确认指定 profile 仍然被选中。
- `03_validate_packages.sh` 确认请求的 33 个包都已启用。
- `cmcc_rax3000m` 的直接 `make -j1 V=s` 编译完成。
- `BUILD_PROFILE=cmcc_rax3000m JOBS=2 DOWNLOAD_JOBS=8 bash build_all.sh` 编译完成，并把产物收集到 `/home/miunah/my_project/mt798x_build_2512/artifacts/cmcc_rax3000m`。
- 上述源码产物不视为实机验收。现有官方 NAND 布局和实验镜像的验证区别见 [README](README.md#github-actions-编译)。

## 源码

- 源码仓库：`immortalwrt/immortalwrt`
- 源码分支：`openwrt-25.12`
- 编译目标：`mediatek/filogic`

已验证的 23.05 固件使用 `padavanonly/immortalwrt-mt798x-6.6` 私有 MTK Wi-Fi 路线。这个仓库目前没有 `openwrt-25.12` 分支，所以 25.12 项目使用官方 ImmortalWrt `mediatek/filogic` profile。

## 插件

编辑 `package.conf`，每行写一个包名。默认内置，`=m` 为可选 APK，`=n` 为禁用。不写 `CONFIG_PACKAGE_` 前缀。

25.12 相比 23.05 的包名差异：

- WireGuard 的 LuCI 支持是 `luci-proto-wireguard`。
- Socat 直接选择 `socat`。
- PassWall 及其核心（Xray、Sing-box、Hysteria、Geoview、ChinaDNS-NG）内置；Nikki、OpenClash 和 Mihomo 已移除，避免占用 FUR-602 有限的闪存和内存。

## 设备 Profile

编辑 `profiles.conf`。

格式：

```text
profile|artifact-dir|description
```

`profile` 必须匹配官方源码 `target/linux/mediatek/image/filogic.mk` 里的 `define Device/<profile>`。

每次只编译一个已确认分区布局的 profile。

## GitHub Actions

现在以 GitHub Actions 手动编译为主，本地 WSL 只用于排错和复现。

RAX3000M 官方 SPI-NAND 布局使用 `RAX3000M 25.12 官方 NAND 兼容构建`，无需选择 profile，产物在 Actions 的 Artifacts。其他源码构建使用 `MT798x 25.12 源码实验构建`，填写单一 `build_target`，产物为预发行版本。没有确认机型和布局前，不刷入镜像。

确保仓库设置中启用了：

`Settings > Actions > General > Workflow permissions > Read and write permissions`

此权限只用于源码实验流程创建预发行版本；官方 NAND 工作流只需读取仓库并上传 Actions 产物。

workflow 只有 `workflow_dispatch`，不能因为 push 自动运行。

## 本地 WSL 参考

本地完整编译必须放在 WSL 文件系统里，不要放在 `/mnt/c`。现在不建议长期保留本地源码和缓存，下面命令只用于排错参考。

```bash
cd /home/miunah/my_project/mt798x_build_2512
BUILD_TARGET='填写已确认的 profile' bash build_all.sh
```

## 从 23.05 迁移

1. 刷机前，把系统配置和 USB 数据备份到电脑并验证归档；把旧系统同分区布局的救援镜像留在电脑。独立 Wi-Fi 或手机热点负责上网，网线负责接路由器 LAN；电脑以太网此时不设默认网关。实机确认救援入口可用。各检查缺一不可。
2. 旧 extroot 保留作回滚，不在旧盘上直接格式化。先校验 sysupgrade 文件的 SHA-256 和 `sysupgrade -T`，再按该机型的升级流程干净启动 25.12；首启不挂旧 extroot，不导入整份 23.05 备份，不强刷。
3. 在新系统上重建 LAN/Wi-Fi、校验有线和直连 DNS，再按现有 WAN 配置恢复 SCUT Client。旧 `/etc/config/network`、`wireless`、`firewall` 仅作参考；对照新默认配置逐项恢复。先检查旧 `rc.local`、cron、自动重启和自定义脚本，再启用；不要把旧脚本作为新系统首启任务直接执行。
4. 用新分区或第二只 USB 创建干净的 extroot。按磁盘 UUID 绑定，复制**新系统**的 overlay 并在重启后确认 `/overlay` 的来源、可用空间和写入持久性。旧 USB 的用户数据逐项恢复，旧 overlay 上的二进制、库、软件包数据库及白化标记不合并。
5. 新 extroot 验收后，解包**同一次构建**的 `*-proxy-addon.7z` 到新 USB 的目录。运行 `sha256sum -c sha256sums` 后，可用 `apk --no-network --repositories-file /dev/null --repository "file://$PWD/packages.adb" add luci-app-nikki luci-app-openclash` 安装两个客户端（在解包目录运行；不关闭签名检查）。先测试一个 LAN 客户端，任一时刻只启用一个透明代理，保留校园网认证和设备管理直连。

## 已知 25.12 修复

- `luci-app-scutclient`：固定上游提交，把 LuCI 依赖和运行状态改为局部变量，保留 dispatcher 的 `template()` 路由函数，并用标准 Lua 文件检查替代 `nixio.fs`。
- `scut-unicom`：上游日期格式 `PKG_RELEASE=YYYY-MM-DD` 不是合法 APK 版本，`01_prepare.sh` 会改写为 `PKG_VERSION=YYYYMMDD` 加 `PKG_RELEASE=1`。
- `luci-app-openvpn-server`：自带重复的 `/etc/config/openvpn`，会和 `openvpn-openssl` 冲突；`01_prepare.sh` 会删除该文件，并通过 uci-defaults 初始化 `openvpn.myvpn`。
- `SQM`：使用官方 `luci-app-sqm` 和 `sqm-scripts`，编译前校验 CAKE、IFB、tc 和 iptables 依赖。
- `Tailscale`：不再加入固件；`03_validate_packages.sh` 会同时禁止官方和旧第三方 Tailscale 包。
- `HAProxy`：保留 Passwall 所需的二进制，但通过 uci-defaults 禁用自带示例服务，避免空配置时常驻。

## Wi-Fi 说明

23.05 已验证源码事实：

- 保留 `/sbin/wifi`。
- 使用 `kmod-mt_wifi`、`mtwifi-cfg`、`luci-app-mtwifi-cfg` 和 `wifi-dats`。
- 不使用 `wifi-profile` 或 `luci-app-mtk`。

25.12 源码事实：

- 官方 `mediatek/filogic` profile 会选择自己的无线包。
- 本项目不删除 `/sbin/wifi`。
- 本项目不启用旧的 `wifi-profile` 绕路方案。

除非已经加入并验证 25.12 兼容的源码，否则不要把 23.05 私有 MTK Wi-Fi 栈强行塞进 25.12。
