# Interactive Architecture & Module Diagrams (`diagrams/`)

本文件夹收录了 `systolic-ai-accel` 的可交互 HTML 硬件架构图谱（双击在任意本地浏览器打开，或开启 GitHub Pages 在线浏览）：

| 文件 | 内容说明 |
| :--- | :--- |
| [`index.html`](./index.html) | 图谱导航首页 |
| [`systolic_visual_atlas.html`](./systolic_visual_atlas.html) | **整芯片顶层总图 + 九大硬件模块全景海报**（支持切换计算/权重加载/反压与 DFT 动态信号流，点击任意模块卡片放大查看硬件原因与核心 RTL） |
| [`systolic_8x8_array_diagram.html`](./systolic_8x8_array_diagram.html) | **8×8 INT8 脉动阵列完整电路与逐拍波前仿真图**（完整绘制 28 个 Skew DFF + 64 个 PE + 28 个 Deskew DFF，支持 `t=0..18` 逐拍推进、连续流水与无 Skew 反例对比） |
| [`3d_dft_blueprint.html`](./3d_dft_blueprint.html) | **3D-IC & IEEE 1838 可测性设计扩展规划图**（3D 堆叠截面、双 Die 物理版图 Floorplan 与科研演进路线） |
