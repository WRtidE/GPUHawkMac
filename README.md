<p align="center">
  <img src="docs/icon.png" alt="GPUHawk" width="96">
</p>

<h1 align="center">GPUHawk for Mac</h1>

<p align="center">
  <a href="#安装和登录"><img src="https://img.shields.io/badge/platform-macOS%2014%2B-0078d4" alt="platform: macOS 14+"></a>
  <a href="https://www.swift.org/"><img src="https://img.shields.io/badge/language-Swift-4377ae" alt="language: Swift"></a>
  <a href="Sources/Interface.swift"><img src="https://img.shields.io/badge/UI-SwiftUI%20%2B%20AppKit-34c759" alt="UI: SwiftUI + AppKit"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPLv3-007ec6" alt="license: GPLv3"></a>
  <a href="https://github.com/WRtidE/GPUHawkMac/releases/latest"><img src="https://img.shields.io/github/v/release/WRtidE/GPUHawkMac?label=release&amp;color=007ec6" alt="最新正式版"></a>
</p>

<p align="center">
  AutoDL 库存监控、自动开机与实例管理 · 支持 Apple 芯片和 Intel Mac
</p>
<p align="center">
  <a href="https://github.com/WRtidE/GPUHawkMac/releases/latest/download/GPUHawk-macOS.zip"><strong>下载 Mac 应用</strong></a>
  · <a href="#我的服务器">我的服务器</a>
  · <a href="https://github.com/WRtidE/GPUHawkMac/releases">版本记录</a>
  · <a href="#从源码构建">从源码构建</a>
</p>

GPUHawk 在 Mac 菜单栏里持续查找符合条件的 AutoDL 主机。可以同时盯多款 GPU，按地区、单机卡数和每卡时价筛选。默认只提醒。开启自动开机后，如果刚选中的主机已满租，应用会继续尝试下一台，直到 AutoDL 受理一台实例。

![GPUHawk 多型号库存、空闲趋势、单卡报价和今日花费，使用模拟数据](docs/monitor.png)

<sub>图中的库存、价格、余额和今日花费均为模拟数据。</sub>

## 安装和登录

1. 下载 [GPUHawk-macOS.zip](https://github.com/WRtidE/GPUHawkMac/releases/latest/download/GPUHawk-macOS.zip)，解压，将 `GPUHawk.app` 拖到「应用程序」并打开。应用使用本地签名，未经 Apple 公证。如果系统拦截，可选择[从源码构建](#从源码构建)。
2. 点「账号密码登录」，在内置的 [AutoDL 官网](https://www.autodl.com/login) 输入手机号和密码，按官网提示完成验证。使用子账号时，同时选择官网的「子账号登录」和窗口底部的「子账号」。
3. 验证成功后会自动回到库存页。若网页已进入控制台但窗口还在，点「完成连接」。
4. 选择 GPU 和地区，查看各型号的库存。待机时更改型号、地区、卡数或限价，应用会自动查询一次库存，不会下单。
5. 要持续查询，保留「仅提醒」，点「开始监控」。允许 macOS 通知后，即可关窗并通过菜单栏查看任务。

## 选择 GPU

<p align="center"><img src="docs/models.png" width="490" alt="按 ViT FP16 吞吐量排序的多选列表，展示显存和参考时价"></p>

**勾选顺序决定抢卡优先级。** 例如先勾选 RTX 4090，再勾选 RTX 5090，应用会先查完所选地区的 RTX 4090，再尝试 RTX 5090。取消勾选后重新添加可调整顺序。所有型号共用地区、卡数、限价和镜像。

| 设置 | 含义 |
| --- | --- |
| 地区 | 可多选。留空时查询全部地区。每轮每个地区只查一次汇总库存。 |
| 单机卡数 | 每台 1–8 张。多卡必须在同一台机器上，且型号一致。 |
| 每卡限价 | 元/卡/时，支持三位小数。仅提醒时可留空，自动开机时必填。 |
| 轮询间隔 | 默认每轮结束后等 5 秒，最短可选 3 秒。查询耗时另计。 |
| 目标库存 | 按型号分组。下拉框只改变显示范围，其他已选型号继续监控。 |

**性能排序**采用 [AutoDL 单卡实测](https://www.autodl.com/docs/gpu_perf/) 的 ViT-B/16 FP16 前向吞吐量，按预热后第 1–4 轮平均图片数/秒降序排列。带「≈」的型号借用同类卡的单卡数据，悬停可查看参考型号。没有可比数据的卡排在末尾。实际训练速度还受框架版本、反向传播、显存和通信影响。

**参考时价**取所选地区每款型号首页最多 50 台机器中的最低有效按量报价，含已租机器。打开型号选择器时按需查询，缓存 3 分钟。切换地区、账号或刷新库存会清空缓存。「…」代表等待查询，「—」代表没有有效报价。提交时按具体机器的新报价筛选。

## 提醒与自动开机

- **仅提醒**在首次满足条件和库存恢复时通知。库存持续满足条件时不重复提醒。
- **指定机器**可在地区「明细」中查看配置并点「盯这台」。可指定多台，期间仅监控这些机器并发送提醒。移除全部后恢复按型号监控。
- **自动开机**需要先在「偏好设置 → 开机镜像」核对公共镜像或填写私有镜像 UUID，私有镜像优先。填写限价后，点「开始抢卡」，核对条件并确认一次。
- **微信推送**可在「偏好设置 → 通知与监控」选择 PushPlus、WxPusher、Server酱或企业微信群机器人，填写密钥并发送测试。默认关闭。

> [!WARNING]
> **开机后按量计费。** 例如单机 2 张、每卡限价 2.50 元/时，筛选的整机报价上限是 5 元/时。价格上限不能锁定成交价或总支出。停止监控和退出应用都不会关闭云端实例。用完请在「我的服务器」或 [实例控制台](https://www.autodl.com/console/instance/list) 关机，费用以 [AutoDL 计费说明](https://www.autodl.com/docs/price/) 为准。

| AutoDL 返回结果 | 应用行为 |
| --- | --- |
| 主机已满租、已租满、已被租用或空闲 GPU 不足 | 记录原因并自动换机，同一轮不重复尝试同一台。全部满租则等下一轮，无需再次确认。 |
| 受理开机 | 立即停止所有型号的监控，通知用户查看控制台。 |
| 开机请求超时或结果不明确 | 停止提交。请先核对控制台，避免重复创建。 |
| 登录失效或其他明确拒单 | 停止并显示原因。 |
| 库存查询遇到 HTTP 429 | 至少等待 60 秒后再查。 |

## 我的服务器

点右上角「我的服务器」或按 ⌘2，查看当前账号的 AutoDL 容器实例。左侧可按名称、实例 ID、GPU 型号或地区搜索。切换页面不会停止已有的库存监控。

![GPUHawk 双卡实例监控，展示今日花费、运行时长、SSH 复制按钮、GPU、显存、CPU、内存、磁盘用量和近 30 分钟的资源趋势](docs/servers.png)

<sub>图中的实例、运行时间、余额、今日花费、价格和资源用量均为模拟数据。</sub>

- 左侧列表和实例名称旁显示本次开机后的运行时长，每秒更新。悬停可查看开机时间。关机后隐藏，再次开机从头计时。
- 在运行中的实例上，点「复制 SSH 命令」，将命令粘贴到终端并执行。终端提示输入密码时，再点「复制密码」并粘贴。支持 `ssh://` 的客户端可以使用「复制链接」。AutoDL 未提供的项目会显示为灰色。
- 页面打开时，每轮查询后等待 5 秒。概览使用所选实例 AutoPanel 的同一条采样，显示 GPU 利用率、已用显存、CPU、内存和磁盘。多卡实例显示平均利用率和显存合计，展开「每卡用量」可逐卡查看。
- 在近 30 分钟的资源趋势图上移动鼠标，可对照同一时刻的各项读数。移出图表恢复实时显示。「CPU 总占比」以实例分配的总核数为分母，下方百分比按 AutoPanel 的单核口径显示，100% 表示占满一个核。
- 点「GPU 实时监控」可打开该实例的 AutoPanel。面板不可用时，概览回退到基础监控，缺失的 GPU 读数显示为「—」。
- 核对名称、实例 ID 和计费方式后，确认「开机」或「关机」。操作只作用于选中的原实例。遇到满租、拒绝或超时不会自动重试，也不会另租机器。
- 关机会中断正在运行的任务。按量实例关机后会释放 GPU，再次开机取决于原主机的空闲卡。关闭窗口或退出应用不会让云端实例关机。

## 后台运行与隐私

- 关窗后监控继续，轮数不限。⌘1 恢复窗口，⌘R 刷新，⌘, 打开偏好设置，⌘Q 退出。重新启动默认仅提醒，需手动开始。底部「运行记录」可查看最近 250 条事件。
- 「监控期间防止 Mac 闲置睡眠」可在通知与监控设置中切换。合盖或手动睡眠仍会暂停监控。
- 登录窗口使用独立的临时网页会话。密码由官网处理，登录会话和推送密钥保存在 macOS 钥匙串。可在「偏好设置 → AutoDL 账号」重新登录，或点「清除本机登录」后保存。手动连接接受网页登录 Token，请勿分享给他人。
- SSH 密码仅在点击复制时写入本机剪贴板。60 秒后或正常退出应用时，若剪贴板仍是该次复制的密码，GPUHawk 会将它清除。第三方剪贴板工具可能另存历史记录。
- 库存监控、「我的服务器」和菜单栏显示余额与今日花费，每分钟自动刷新。点余额旁的刷新按钮可立即更新。主账号代金券单独列出。
- 今日花费按北京时间从零点起逐笔累计 AutoDL 消费明细中的交易金额，充值和退款不计入。账单可能延迟，查询失败或无权限时显示「暂不可用」。余额和花费不写入运行记录或推送。
- 应用使用 AutoDL 网页接口。网站更新、登录过期、子账号权限及平台限流都可能影响使用。请遵守平台规则。

## 从源码构建

在 macOS 上安装 Xcode 或 Command Line Tools 后运行。项目使用 SwiftUI、AppKit、WebKit 等系统框架，无第三方运行依赖。

```sh
git clone https://github.com/WRtidE/GPUHawkMac.git
cd GPUHawkMac
./test.sh
./build.sh
open build/GPUHawk.app
```

`./test.sh` 使用本地模拟响应和独立的 WebKit 测试页面，不连接真实账号或创建实例。`./build.sh` 生成包含 arm64 和 x86_64 的通用应用。

## 来源与许可

本项目是 [Kingpython123/GPUHawk](https://github.com/Kingpython123/GPUHawk) 的非官方 macOS 移植版，沿用其 AutoDL 接口和推送协议，使用 Swift 实现原生界面与监控逻辑。项目与 AutoDL 官方无隶属关系。源码依照 [GPL-3.0](LICENSE) 发布。
