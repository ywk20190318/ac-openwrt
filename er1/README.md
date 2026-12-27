# 京东云太乙 ER1 标准固件

目标设备：京东云太乙 RE-CS-07（ER1）。

- SoC：Qualcomm IPQ6010，平台：`qualcommax/ipq60xx`
- 设备配置：`configs/jdcloud_re-cs-07_immwrt.config`
- 上游设备 Profile：`jdcloud_re-cs-07`
- 无 Wi-Fi：不选择无线驱动、无线固件，不写入无线 UCI 默认设置
- 其他标准版功能、软件包选择、NSS/PPPoE、IPv6、nftables FullCone、APK 归档和日期命名规则沿用标准版
- 镜像分区参数保持上游 ER1 Profile 定义；构建脚本会在构建前检查设备 Profile，禁止套用 NN6000V2 的分区覆盖

构建工作流：`.github/workflows/er1.yml`。

ER1 分支独立构建和发布；标准版 `main` 分支不作修改。

首次构建使用 er1 分支专用 Actions 工作流；仅该分支的 ER1 文件变更会触发构建。
