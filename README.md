# ImmortalWrt MT798x 25.12 固件编译

这个仓库用于编译 ImmortalWrt 25.12 下的 MT7981/MT7986 路由器固件。

- 源码仓库：`immortalwrt/immortalwrt`
- 源码分支：`openwrt-25.12`
- 编译目标：`mediatek/filogic`
- 当前策略：官方布局优先使用官方 ImageBuilder；源码编译保留为手动实验流程。

已经验证可用的 23.05 仓库使用 `padavanonly/immortalwrt-mt798x-6.6` 和 MTK 私有 Wi-Fi 栈（`kmod-mt_wifi`、`mtwifi-cfg`、`luci-app-mtwifi-cfg`）。这个源码仓库目前没有 25.12 分支，所以 25.12 这里改用官方 ImmortalWrt 稳定分支自带的 `mediatek/filogic` 设备 profile。

## 文件说明

- `profiles.conf`：要编译的设备 profile 列表。
- `package.conf`：额外插件和 LuCI 应用列表。
- `01_prepare.sh`：刷新 feeds，并加入 23.05 自用固件也用到的第三方包。
- `04_make_profile_config.sh`：为单个或多个 `mediatek/filogic` profile 生成 `.config`，版本/包仓库固定为 `25.12.2`，SquashFS 块大小固定为 256 KiB。
- `06_validate_target_config.sh`：检查 `make defconfig` 后指定 profile 是否仍然被选中，单 profile 和 multi-profile 使用不同的 Kconfig 符号。
- `scripts/validate_fur602.sh`：检查 FUR602 的分区、DSA 端口、无线校准数据、镜像格式、SquashFS XZ 压缩和固定上游提交。
- `patches/2512/build-system/squashfs-xz-filogic.patch`：由 `patches/2512/0000-squashfs-xz-filogic.sh` 在准备阶段应用，强制 `mediatek/filogic` 的 SquashFS 使用 XZ 压缩。
- `scripts/build_rax3000m_official.sh`：复用官方 25.12.2 内核，验证 RAX3000M NAND 集成镜像。
- `.github/workflows/rax3000m-official.yml`：手动重打包官方 NAND 布局，不自动发布 Release。
- `.github/workflows/mt798x.yml`：手动源码实验构建和预发行流程。

## GitHub Actions 编译

刷机前先读[《RAX3000M SPI-NAND：迁移官方 U-Boot 并安装 25.12.2》](docs/rax3000m-25.12-nand.md)。教程有官方文件与签名、旧 Web 救援、TFTP、配置迁移和回滚步骤；已在官方布局的设备不需要重新刷引导。

HONOR FUR-602/603 先读[《HONOR FUR-602/603：刷入 U-Boot 与 ImmortalWrt 25.12》](docs/fur602-25.12.md)：先备份原厂分区，刷入 hanwckf 多布局 FIP，再在 U-Boot Web 选择 `expand(114m)` 刷 `factory.bin`。

| 设备及布局 | 用哪个工作流 | 验证状态 |
| --- | --- | --- |
| RAX3000M，SPI-NAND，已迁移到官方 BL2/FIP 和 UBI `fit` 卷 | [RAX3000M 官方 NAND 兼容构建](https://github.com/HyperionHXH/SCUTclient-immortalwrt-mt798x-2512/actions/workflows/rax3000m-official.yml) | 官方原版、TFTP 救援及下列本地集成镜像已验证；每次构建仍须核对产物 |
| RAX3000M，旧 U-Boot、分开的 UBI `kernel`/`rootfs` 卷 | `cmcc_rax3000m-nand-legacy`，仅源码实验 | 该定制镜像未通过实机启动验收，不建议刷入；不能用官方 `.itb` 直接升级 |
| FUR602、RAX3000M eMMC 及其他 profile | [MT798x 25.12 源码实验构建](https://github.com/HyperionHXH/SCUTclient-immortalwrt-mt798x-2512/actions/workflows/mt798x.yml) | 未验证本仓库产物能在这些设备及布局上启动 |

官方 NAND 工作流只打包 `cmcc_rax3000m`：保留官方内核和设备树，检查对应内核 ABI、FIT 载荷、关键插件清单、XZ 根文件系统和首启服务。只输出 `.itb`、清单和校验值，不输出引导写入文件，不含用户配置。SCUT Client、自动重启、USB 支持及代理客户端在镜像内，代理不默认启动。构建输入是固定 SHA‑256 的官方文件和[签名插件包仓库](https://github.com/HyperionHXH/SCUTclient-immortalwrt-mt798x-2512/releases/tag/rax3000m-25.12.2-apk-inputs)。集成镜像在 Actions 的 Artifacts 下载，不作为已验收 Release 自动发布。

PassWall 及其核心（Xray、Sing-box、Hysteria、Geoview、ChinaDNS-NG）直接内置在镜像中。按 FUR-602 的精简插件集，Nikki、OpenClash 和 Mihomo 已从准备脚本、`package.conf` 和校验中移除；仅保留少量可选协议核心作为同次构建的附加包。

**实机验证仅覆盖以下产物**：在一台已迁移到官方启动链的 RAX3000M SPI-NAND 上，用 TFTP 救援启动后检查并写入本地集成 `.itb`。从 NAND 回读的 FIT SHA-256 为 `215afcbffc9cd4fbc018bb46ed7c9c24155fd57db50b97e244d4cef96fc5c507`，与 [Actions 50576380444](https://github.com/HyperionHXH/SCUTclient-immortalwrt-mt798x-2512/actions/runs/50576380444) 的镜像一致。已验收开机、LAN、两频 Wi-Fi、LuCI 登录页、SCUT Client 和重启后 USB extroot。[Actions 50581459089](https://github.com/HyperionHXH/SCUTclient-immortalwrt-mt798x-2512/actions/runs/50581459089) 已内置 OpenClash 共享核心链接，FIT（SHA‑256 `64cd97eca1bb5660974cb5e1b5c4454f097a517b0cdb1d7f2687ca4b766e2ecf`）和清单与本地同版本逐字节一致，但该文件未单独刷过实机。

源码实验流程在 **Run workflow** 中填写 `build_target`，可以是 `profile_groups.conf` 中的分组名（如 `mt7981-ax3000`，一次编译组内全部设备），也可以是 `profiles.conf` 中的单一 profile（如 `honor_fur-602`）。完整预发布会按分组并行构建。历史 [FUR602 单机型](https://github.com/HyperionHXH/SCUTclient-immortalwrt-mt798x-2512/actions/runs/30329308693)和[多 profile](https://github.com/HyperionHXH/SCUTclient-immortalwrt-mt798x-2512/actions/runs/34795372223)曾成功出包，不代表当前工具链对所有 profile 均已重新出包或实机启动。Stock、UBI、ubootmod、NAND、eMMC 镜像不一定互通；`profiles.conf` 是候选清单，当前源码产物标记为实验预发行版本。

**完整预发布**：在 Actions 手动运行「MT798x 25.12 完整预发布」。它按 `profile_groups.conf` 分组，每组一次 multi-profile 编译，同一组的设备共用工具链和下载缓存；RAX3000M 官方 NAND 走 ImageBuilder；不发布已知无法启动的 RAX3000M 旧引导镜像。只有所有构建成功才生成一条预发行 Release，源码镜像仍标为实验，不能视为实机验收。单设备入口不接受 `all`，push 不会开跑。

镜像保留 LuCI 的英文界面并内置常用简中词条。语言可在「系统 → 系统 → 语言与界面」选择。没有独立词条的插件仍使用自身提供的文本。

如果 Release 创建失败，检查仓库设置：

`Settings > Actions > General > Workflow permissions > Read and write permissions`

## RAX3000M 旧引导 SPI-NAND

旧版 23.05 使用 NMBM 和分离的 UBI `kernel`、`rootfs`，旧 U-Boot 的 Web 救援可能由 Mesh 键进入。历史实验 profile `cmcc_rax3000m-nand-legacy` 仅针对该布局（`ubi` 起始 `0x580000`、大小 `0x7200000`），生成 tar `sysupgrade.bin` 和 UBI `factory.bin`，与官方 FIT `.itb` 不互通。旧系统曾接受 `sysupgrade -T`，但实际升级后有线管理未恢复；只通过 `-T` 不能把镜像当作可用。

保留原 U-Boot 及旧版同布局的 Web 救援 `factory.bin`，先实测网页救援、独立外网和内置/USB 备份，再检查新镜像 SHA-256、`sysupgrade -T`。跨版本不直接保留旧 extroot；救援时不要更改分区布局。

## FUR602 实验镜像

以下是对应布局的镜像用途，不代表已完成实机验收。FUR602/FUR603 的产物仍然是 `.bin`，与 RAX3000M 的 `.itb` 启动链格式不同。实验预发行包包含：

- `*honor_fur-602-squashfs-factory.bin`：已经安装 MT798x 多布局 U-Boot 时，从 U-Boot Web 新刷使用。
- `*honor_fur-602-squashfs-sysupgrade.bin`：从现有 ImmortalWrt 的 LuCI 或 `sysupgrade` 命令升级使用。
- `*.manifest` 和 `sha256sums`：软件包清单和校验值，不是刷机文件。

从现有 23.05 升级到 25.12：在 LuCI 的“系统 -> 备份/升级”上传 `sysupgrade.bin`，跨大版本且无线驱动栈不同，不保留配置。

从已经安装好的 MT798x 多布局 U-Boot Web 新刷：电脑设置静态地址 `192.168.1.10/24`，按住 Reset 上电进入 `http://192.168.1.1`，`Choose mtd layout` 选择 `expand(114m)`，上传 `factory.bin`，再执行 Upload/Update。写入和首次启动期间不要断电。原厂系统或原厂 U-Boot 不能直接照此操作。

公开操作参考：[FUR602/FUR603 免拆刷机与 U-Boot 教程](https://www.ixmu.net/200.html)。不要把 RAX3000M 的 `.itb`、preloader、FIP、GPT 或 recovery 文件刷到 FUR602。

## 本地 WSL 参考

现在不建议在本地长期保留完整源码和编译缓存。下面命令只用于以后排查 GitHub Actions 失败、或者需要本地复现时参考。

```bash
cd /home/miunah/my_project/mt798x_build_2512

BUILD_TARGET='填写已确认的 profile' bash build_all.sh
```

本地默认编译线程是 `JOBS=2`。第一次 WSL 测试用 `JOBS=8` 时，host LLVM/Clang 编译阶段触发内核 OOM，`cc1plus` 被杀掉；除非 host LLVM 已经缓存好，或者 WSL 内存已经调大，否则不要盲目提高 `JOBS`。

如果必须本地做第一次完整编译，建议 WSL2 资源配置：

```ini
[wsl2]
memory=12GB
processors=16
swap=16GB
localhostForwarding=true
```

编辑 `C:\Users\MiunaH\.wslconfig` 后，在 Windows 执行 `wsl --shutdown`，再进 WSL 用 `free -h` 确认内存和 swap。之前成功越过 host LLVM OOM 点的本地重试使用了 12GB RAM、16GB swap 和 `make -j1 V=s`。

## 验证状态

2026-07-05 在 WSL 检查过：

- `cmcc_rax3000m` 通过 `make defconfig`。
- `06_validate_target_config.sh` 确认指定 profile 没有被 `make defconfig` 改掉。
- `03_validate_packages.sh` 确认请求的 33 个包都已启用。
- 第一次 `JOBS=8` 完整编译走到 host LLVM/Clang 后因为 WSL OOM 失败，不是插件源码错误。
- WSL 调整为 12GB RAM 和 16GB swap 后，`cmcc_rax3000m` 的 `make -j1 V=s` 完成。
- `BUILD_PROFILE=cmcc_rax3000m JOBS=2 DOWNLOAD_JOBS=8 bash build_all.sh` 完成，并把固件收集到 `/home/miunah/my_project/mt798x_build_2512/artifacts/cmcc_rax3000m`。
- 现在默认把固件分成两个包：普通包只放 `*sysupgrade*`、`*factory*`、`*.manifest` 和 `sha256sums`；`*-install.7z` 只放新刷/救援可能用到的 `preloader`、`bl31-uboot.fip`、`gpt` 和名称含 `recovery` 的镜像。

上述记录仅适用于当时的源码构建。RAX3000M SPI-NAND 新集成镜像的实机结果见上面的固定摘要；全源码定制产物不能沿用此结论。

当前构建流程应用的兼容修复：

- `scripts/download.pl`：单个镜像低速 30 秒后切换，单次最多 5 分钟；Kernel 源优先使用官方 CDN，避免失效镜像拖垮 Action 下载阶段。
- `luci-app-scutclient`：固定上游提交，修复现代 LuCI `ucodebridge` 下的全局变量问题，并移除对 `nixio.fs` 的依赖。该控制器已在 23.05 实机的 LuCI 根页、设置、状态、日志和关于页面完成运行验证。
- `scut-unicom`：把日期格式 `PKG_RELEASE=YYYY-MM-DD` 改成 APK 可接受的 `PKG_VERSION=YYYYMMDD` 加 `PKG_RELEASE=1`。
- `luci-app-openvpn-server`：删除重复的 `/etc/config/openvpn`，改用 uci-defaults 初始化 `openvpn.myvpn`，避免和 `openvpn-openssl` 冲突。
- `SQM`：启用 `luci-app-sqm`、CAKE 和 IFB 依赖，用于在需要时配置智能队列管理。不要让 SQM 和其他 QoS 插件同时控制同一个接口。
- `Tailscale`：已从固件中移除，避免未配置时仍自动启动 `tailscaled` 并占用 FUR602 的有限内存；准备脚本仍会删除旧第三方 `package/luci-app-tailscale`，防止它被意外带入。
- `HAProxy`：仍作为 Passwall 依赖保留，但首启时会禁用它自带的示例服务；需要时由实际代理配置调用，空配置时不再常驻占用内存。

## Wi-Fi 说明

25.12 包名差异：

- WireGuard 的 LuCI 支持是 `luci-proto-wireguard`。
- Socat 直接选择 `socat`。
- PassWall 内置 Xray、Sing-box、Hysteria、Geoview 与规则数据；少量额外协议核心放在同次构建的 `*-proxy-addon.7z`，不计入刷机镜像。不要混用其他构建的附加包或内核模块。
- PassWall 优先使用供应商提供的 URI/base64 订阅。旧订阅可从备份取回，但不应盲目还原旧代理的透明代理、DNS 或防火墙选项。只有实际订阅导入成功并从测试客户端访问通过，才算兼容。
- 先验证关闭代理时的 DNS、校园网和 LAN 管理；用独立测试客户端逐一启用透明代理，其他代理维持关闭。

23.05 已验证源码状态：

- `package/base-files/files/sbin/wifi` 存在，必须保留。
- defconfig 使用 `kmod-mt_wifi`、`mtwifi-cfg`、`luci-app-mtwifi-cfg` 和 `wifi-dats`。
- `wifi-profile` 和 `luci-app-mtk` 不是当前可用路线。
- `mtwifi-cfg` 安装 `/etc/hotplug.d/net/10-mtwifi-detect`、`/lib/wifi/mtwifi.sh` 和 `/lib/netifd/wireless/mtwifi.sh`。

25.12 官方源码状态：

- `openwrt-25.12` 使用官方 `mediatek/filogic` profile。
- 上游源码固定为官方稳定版 v25.12.2 的 `4fc16f2985a358bd43bb522e43f05395fcbd6ed5`，更新前必须重新 review FUR602 适配。
- 基础 feed 直接使用上游 `feeds.conf.default` 里固定的各仓库提交，不创建自定义 `feeds.conf`。
- `CONFIG_VERSION_REPO` 指向与基线一致的官方 `https://downloads.immortalwrt.org/releases/25.12.2`。固件里还包含自行拉取/修改的第三方包（Passwall 核心、`luci-app-scutclient`、`scut-unicom`、`luci-theme-argon` 等），它们的版本和 ABI 与官方仓库不完全一致，不要把官方 feed 或其他固件的包直接混装进来。
- 无线相关包由每个上游 profile 自己选择，通常是 `kmod-mt7915e`、SoC firmware 包和 `*-wo-firmware`。
- 本仓库不会删除或替换 `/sbin/wifi`，也不会启用旧的 `wifi-profile` 绕路方案。

## SquashFS 压缩

- 25.12 上游的 `include/image.mk` 通过顶层 `CONFIG_SQUASHFS_XZ` 决定是否使用 XZ，但它是内核符号，不会出现在顶层 `.config`，`CONFIG_TARGET_SQUASHFS_XZ` 也不是有效符号；不修补就会静默退回 gzip，而 filogic 内核只启用了 `CONFIG_SQUASHFS_XZ=y`、没有 gzip 解压支持。因此补丁只对 `mediatek/filogic` 强制 `SQUASHFSCOMP := xz $(LZMA_XZ_OPTIONS)`，其他 target 的逻辑保持不变。
- 使用上游 `mksquashfs4` 的 XZ 参数 `-Xpreset 9 -Xe`（见 `LZMA_XZ_OPTIONS`）；host 工具以 `XZ_SUPPORT=1 XZ_EXTENDED_OPTIONS=1` 构建，缺少 XZ 支持时会直接报错，不会退回 gzip。
- SquashFS 块大小固定为 256 KiB：比 64/128 KiB 压缩率更好，同时解压字典和内存开销远低于 1 MiB 块，适合 256 MiB 内存级别的 MT7981 设备。`scripts/validate_fur602.sh` 会检查补丁、内核 XZ 配置和 host mksquashfs 能力。

全量发布前，至少要先拿一个 profile 在真实设备上验证启动、以太网、Wi-Fi、LuCI 和 sysupgrade。
