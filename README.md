***

## 1. 项目信息

- **源码来源**：[VIKINGYFY/immortalwrt](https://github.com/VIKINGYFY/immortalwrt.git)
- **设备支持**：Link\_NN6000V2，内核分区 12 MiB（仅构建带 WiFi 驱动的固件版本）
- **固件发布**：[点击下载](https://github.com/ywk20190318/ac-openwrt/releases/latest)

***

## 2. 固件配置

### 2.1 系统配置

| 配置项          | 默认值         | 说明                                       |
| ------------ | ----------- | ---------------------------------------- |
| **LAN IP**   | `10.0.0.1`  | (nn6000v2/scripts/update.sh) |
| **WiFi 名称**  | `500/5`     | (nn6000v2/patches/992\_network\_config.sh) |
| **WiFi 密码**  | `88888888` | 2.4G/5G 默认无线密码 |
| **WiFi 状态**  | **启用**      | 首次启动自动启用 2.4G/5G 无线                                |
| **Web 管理服务** | `nginx` | LuCI 由 Nginx 提供服务，移除 uhttpd |
| **2.4G 信道** | `auto` | 自动选择信道 |
| **5G 信道** | `157` | 固定信道 157 |
| **无线国家码** | `US` | 保持 US，不随构建主机地区自动修改 |
| **无线发射功率** | `18 dBm` | 2.4G/5G 默认均为 18 dBm |
| **LAN/WAN DNS** | `223.5.5.5`、`8.8.8.8`、`119.29.29.29` | WAN 禁用运营商下发 DNS 覆盖 |
| **DHCP 租期** | `1d` | LAN 默认租期一天 |
| **IPv6 接口标识** | `eui64` | LAN IPv6 默认使用 EUI-64 |
| **PPPoE 支持** | **内置** | ppp、ppp-mod-pppoe、kmod-pppoe 及 LuCI PPP 协议页面均进入基础固件 |
| **PPPoE 账号** | **由用户配置** | 不写入、不重置 WAN/PPPoE 账号密码；已有配置由 sysupgrade 配置保留 |
| **PPPoE 状态** | **自动拨号** | 配置账号密码后由 netifd 自动拨号，无需额外开启 |
| **802.1Q VLAN** | **内置** | 支持运营商 VLAN / LAN Trunk 基础模块 |                                 |

***

### 2.2 固件内置、默认安装与后期安装

**默认安装：** Concord 核心及 LuCI 管理页、磁盘管理、QuickFile、KMS（vlmcsd）。Concord 首次启动保持停用；默认不启用 TUN、DNS 接管或流量重定向，用户完成配置并主动启用服务后才运行。当前 LuCI 先提供服务启停与状态入口，订阅管理和核心升级在后续阶段实现。KMS 与 QuickFile 服务默认启用；磁盘管理是管理界面，不额外启动后台守护进程。

**按需安装的独立 APK：** PBR/策略路由、UPnP、SQM/QoS、WireGuard、IGMP Proxy、MLD/IPv6 组播代理及 IPTV 工具。

**Meve/Wzzy：** 其他插件本身不预装；后期安装依赖按插件 Makefile 和运行依赖审查后纳入固件或 APK 仓库。Wzzy LuCI 页面终端明确排除。

**基础固件：** NN6000V2 Qualcomm 以太网、ATH11K Wi-Fi、NSS 12.5、PPPoE、802.1Q、IPv4/IPv6、nftables、原生 FullCone、DNS/DHCP、Nginx/LuCI。SQM/CAKE、WireGuard、Concord 所需的 TUN/TProxy 基础内核能力纳入配置，但首次启动不启用流量接管。

**main 分支只维护标准版。** Docker 版的专用配置、依赖审计、构建脚本和工作流全部放在独立 `docker` 分支，不混入标准版分支。Docker 版当前作为实验构建，设备资源占用和容器运行需另行实测。

Meve/Wzzy 插件后期能否直接安装，取决于软件源、架构、系统库和内核 ABI；当前尚未完成兼容性验证。

### 2.3 原生 nftables FullCone NAT

- FullCone 后端采用 Meve 配置中的上游 `kmod-nft-fullcone`，不再包含旧版定制后端、专属 LuCI 页面或定制补丁。
- `kmod-nft-fullcone`、`kmod-nft-nat`、`kmod-nft-nat6` 及 nftables offload、bridge、queue、netdev 模块按 Meve 核心配置设为内置。
- 首次启动默认启用 nftables 软件 Flow Offloading；硬件 Flow Offloading 开关不被脚本强制修改。Qualcomm target 保留 NSS/ECM 默认组件，但硬件加速是否实际生效仍须检查最终 manifest、启动日志和设备转发路径。
- 构建前检查上述原生内核模块均已进入最终 `.config`，并确保旧版定制后端相关软件包未被选中。
- 原生模块是否能按预期被当前 ImmortalWrt 的 nftables/firewall4 版本加载，以及防火墙规则的实际行为，仍须通过完整编译、启动日志和设备实测确认。

### 2.4 APK 软件源与内核 ABI

普通 APK 软件包源与 kmods 源分开配置。系统从已安装的 kernel APK 元数据读取版本和 vermagic，并从设备读取实际 APK 架构；解析失败时停止生成仓库地址，不猜测 kmods 路径。普通软件包源可通过 APK_MIRROR 覆盖，内核模块源可通过 KMODS_MIRROR 单独覆盖。kmods 必须与当前固件内核 ABI 完全匹配，不能跨内核或跨固件混装。


### 插件安装策略

| 功能 | 默认策略 |
|---|---|
| Concord | 核心与 LuCI 默认内置；首次启动停用，不接管网络 |
| 磁盘管理、QuickFile | 默认安装 |
| KMS / vlmcsd | 默认安装并启用服务 |
| PBR、UPnP、SQM、WireGuard | 编译为独立 APK，按需安装 |
| IGMP Proxy / MLD / IPTV | 编译为独立 APK，按需安装 |
| Meve、Wzzy 其他插件 | 插件本身不安装；共享依赖经审查后纳入 |
| Wzzy LuCI 页面终端 | 明确排除 |

所有 kmod APK 必须与当前固件内核 ABI 完全匹配。第三方依赖清单将在兼容性检查阶段生成。

## 3. 构建方式

- 自动构建和每 8 小时失败重试均已暂停；main 分支日常推送不会触发固件编译。
- 标准版工作流：`.github/workflows/release.yml`，仅在 main 分支手动触发，构建标准 ImmortalWrt 固件及完整 APK 归档。
- Docker 版独立维护在 [docker 分支](https://github.com/ywk20190318/ac-openwrt/tree/docker)，专用配置与工作流不在 main 分支。
- 标准版执行静态检查、`make defconfig`、内核 prepare、指定包 prepare、完整编译、manifest 检查和 APK 归档。
- 只构建带 WiFi 驱动的固件，不生成 `nowifi` 版本。
- 新产物沿用上游 ImmortalWrt 文件名，并在扩展名前附加生成日期（`YYYYMMDD`）；APK 归档命名为 `immortalwrt-qualcommax-ipq60xx-YYYYMMDD-packages.tar.gz`。

### 标准版软件包与依赖审计（2026-12-26）

审计依据：GitHub Actions Run #220 的最终固件 manifest、完整 APK 软件包归档和发布步骤。该轮标准版编译、镜像检查、APK 归档上传及 Release 发布均成功。

- 固件内置包清单包含 OpenClash、磁盘管理、QuickFile、vlmcsd/KMS，以及 NSS/ECM、SSDK、PPPoE、nftables FullCone、IPv4/IPv6 和无线驱动所需的核心包。
- PBR、UPnP、SQM、WireGuard 的用户态包与 LuCI 页面，以及 IGMP Proxy、MLD/IPv6 组播代理和 IPTV 的用户态组件，均作为独立 APK 收录在归档软件源中；这些包没有被误装进固件镜像。
- manifest 未发现 Docker/Dockerman、Passwall、SmartDNS、AdGuardHome、Tailscale、ZeroTier、Dummy、GRE6 或 NSS GRE/EoGRE 管理包。通用 `kmod-gre` 出现在 manifest 中，按本项目要求允许保留。
- 标准版镜像成功生成，说明本次被选中的固件包依赖已由构建系统解析；没有阻断镜像生成的包冲突或未满足依赖。Feeds 扫描阶段仍有部分包的非致命 Makefile/dump 警告，不能把这些警告等同于已安装软件包冲突。
- WireGuard 的内核模块 `kmod-wireguard`，以及 SQM 所需的 CAKE/IFB/sched 内核模块仍内置于标准固件；WireGuard 用户态工具、SQM 脚本和对应 LuCI 页面才是可选 APK。因此这两项在用户态可选，但内核支持并非完全模块化。
- **发现一项配置偏差：** 已发布的 Run #220 manifest 意外包含 `kmod-bonding`。它不是本固件要求的功能，也不是当前 NSS 核心包的必要依赖；源码配置现已明确禁用，并增加 defconfig 与最终 manifest 双重检查。由于自动构建已暂停，当前 Release 中的二进制尚未重新生成，仍保留这项多余内核包。
- `kmod-net-selftests` 也出现在本次 manifest 中；目前未发现它与已选功能冲突，但它不是本项目明确要求的功能包。
- 构建日志还出现 19 次 `your configuration is out of sync` 提示，集中在 target prepare 和 make world 阶段；没有阻止镜像生成，但属于待清理的配置同步警告，不能视为运行验证通过。

以上是构建产物和包依赖层面的审计，不等于设备运行验收。未刷机情况下，无法验证无线实际发射、PPPoE 拨号、NSS 硬件转发、LuCI 服务启动和 `dummy0/erspan0` 在运行时是否消失。


### 标准版成功编译基准配置（2026-12-26）

为避免后续调整覆盖最后一次已验证成功的标准版配置，单独保存以下只读参考快照：

- **基准配置快照：** [link_nn6000v2_immwrt.success-20261226.config](nn6000v2/configs/reference/link_nn6000v2_immwrt.success-20261226.config)
- **对应活动配置：** `nn6000v2/configs/link_nn6000v2_immwrt.config`
- **验证分支：** `main`
- **成功构建：** [GitHub Actions Run #220](https://github.com/ywk20190318/ac-openwrt/actions/runs/51893019257)
- **构建提交：** [`298f5c28ded5d1ea92e40f2101900ba3cdbc06f6`](https://github.com/ywk20190318/ac-openwrt/commit/298f5c28ded5d1ea92e40f2101900ba3cdbc06f6)

**后续修改规则：** 活动配置继续用于日常开发；基准快照只作为对照，不随日常修改覆盖。每次调整配置后，应与该快照比较差异，并在编译前检查 NSS、PPPoE、Wi-Fi、nftables FullCone、IPv4/IPv6、文件系统及已排除模块等关键选项。只有新的标准版完整编译、manifest、APK 归档和 Release 均验证成功后，才另存新的成功基准快照，并同步更新本节记录。该快照代表该次成功构建所使用的配置，不代表后续所有提交都已验证。

### 视频桌面软件源排除

路由器固件不使用 Wayland、Weston、Qt5/Qt6、SDL、Vulkan、桌面游戏及相关图形栈，因此构建时不启用上游 `video` feed。这样可以避免无关的图形软件依赖和 Qt Kconfig 递归依赖。未使用的 `fwknopd` / `luci-app-fwknopd` 与 `squeezelite` feed 包也从构建包树中排除，避免其已知的递归 Kconfig 选项干扰配置生成。

文件系统方面：OverlayFS 和 SquashFS 由目标内核直接内置，不是独立的 `kmod-fs-overlay` 软件包；F2FS 仍作为固件内置内核模块保留。


### 虚拟网络设备清理

固件构建时排除 `kmod-dummy`、`kmod-gre6`、NSS GRE/EoGRE 管理模块，以及 Docker/Dockerman；通用 `kmod-gre` 不列为禁用项，若被其他功能依赖可以保留。NSS 虚拟接口功能保持启用。首次启动脚本会清理 `/etc/config/network` 中名称为 `dummy0`、`erspan0` 的 device 定义及其绑定的 interface 定义。构建阶段检查相关软件包选择和清理脚本；设备启动后的接口消失情况仍需真机验证。普通 Linux bridge、设备 LAN/WAN、IPv4/IPv6 基础网络和原生 nftables FullCone 保留。


## 4. 已排除的插件与服务

以下项目不进入固件，也不作为本设备的默认插件方案：

| 类别 | 排除项目 |
|---|---|
| 代理/翻墙插件 | Passwall、Passwall2 |
| DNS/过滤插件 | SmartDNS、AdGuardHome |
| 组网/VPN 服务 | Tailscale、ZeroTier |
| 其他网络/管理插件 | Lucky、OpenAppFilter（OAF） |
| 第三方工具/商店 | GHBoost、QuickStart、iStoreOS 商店及相关 taskd 组件 |
| 容器（标准版） | Docker、dockerd、Dockerman 及 Docker 依赖；仅 Docker 版例外 |

Concord、磁盘管理、QuickFile、KMS 按要求默认安装；SQM、UPnP、PBR、WireGuard 等按需独立安装。

## 5. 软件包来源

本项目保留 ImmortalWrt 官方 feeds，并启用 `kenzok8/openwrt-packages` 第三方 feed；第三方 feed 仅链接 QuickFile 所需的 `luci-app-quickfile` 与 `quickfile`，不安装其中其他无关插件。PBR、UPnP、SQM、WireGuard 等按需包来自对应官方 feeds，构建成独立 APK。

***

## 6. 项目结构

```
Link_NN6000V2/
└── nn6000v2/              # 设备专用目录
    ├── configs/           # 固件配置文件目录
    ├── patches/           # 设备补丁目录
    │   ├── cpuusage       # CPU 使用率补丁
    │   ├── hnatusage      # HNA 使用率补丁
    │   ├── smp_affinity   # SMP 中断平衡补丁
    │   └── tempinfo       # 温度信息补丁
    └── scripts/           # 编译脚本目录
        ├── build.sh       # 编译脚本
        ├── feeds.sh       # feeds 配置脚本
        ├── general.sh     # 通用设置脚本
        ├── packages.sh    # 包管理脚本
        ├── system.sh      # 系统配置脚本
        └── update.sh      # 更新脚本
```

