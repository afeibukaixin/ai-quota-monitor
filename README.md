<h1 align="center">AI Quota Monitor</h1>

<p align="center"><strong>在 Mac 菜单栏看 AI 额度、重置时间和账户余额</strong></p>
<p align="center">A native macOS menu bar app for Codex, Antigravity, DeepSeek, Claude Code and Qwen.</p>
<p align="center">
  <img src="Docs/badges.svg" alt="macOS 14+ · Apple Silicon · Intel · MIT">
  <a href="https://github.com/afeibukaixin/ai-quota-monitor/actions/workflows/release.yml"><img src="https://github.com/afeibukaixin/ai-quota-monitor/actions/workflows/release.yml/badge.svg" alt="macOS DMG 构建状态"></a>
  <a href="https://github.com/afeibukaixin/ai-quota-monitor/releases/latest"><img src="https://img.shields.io/github/v/release/afeibukaixin/ai-quota-monitor" alt="最新发布版本"></a>
</p>

<h2 align="center"><a href="https://github.com/afeibukaixin/ai-quota-monitor/releases/latest">⬇ 下载最新 macOS 安装包</a></h2>
<p align="center">在 Release 的 Assets 中选择 <strong>.dmg</strong>，Apple 芯片和 Intel Mac 使用同一个文件。</p>
<p align="center">
  <a href="#快速开始">安装与配置</a> ·
  <a href="Docs/guide.md">使用指南</a> ·
  <a href="#从源码构建">从源码构建</a>
</p>

点击菜单栏图标，先看常用平台。点顶部 Logo 可以切换详情，只有点击图钉才会更换常驻平台。切换时直接读取已有数据，不额外查询。

## 界面预览

| Codex · 会员倒计时与时间银行 | Antigravity · 模型组与周重置 |
| :---: | :---: |
| <img src="Docs/overview-light.png" width="320" alt="Codex 显示会员剩余时间、周额度与 5 小时额度"> | <img src="Docs/antigravity.png" width="320" alt="Antigravity 选中 Gemini 组，距周重置 3 天 6 小时"> |
| **DeepSeek · 余额与赠金** | **Claude Code · 订阅额度与预测** |
| <img src="Docs/deepseek.png" width="320" alt="DeepSeek 可用余额、充值余额与未过期赠金"> | <img src="Docs/overview-dark.png" width="320" alt="Claude Code 深色模式下的额度预测和最近采样时间"> |

截图由真实界面配合模拟数据生成。可点击图片查看原图。

## 快速开始

1. 打开[最新版本](https://github.com/afeibukaixin/ai-quota-monitor/releases/latest)，下载 `AI-Quota-Monitor-vX.Y.Z.dmg`。支持 macOS 14 及以上版本，无需安装开发工具。
2. 双击 DMG，把左侧的「AI 额度监控」拖到右侧的 Applications 文件夹。更新时请先退出旧版。
3. 弹出安装盘，从「应用程序」打开「AI 额度监控」，在菜单栏点击双圆环图标。

> **首次打开**　应用使用临时签名，未经 Apple 公证。如果 macOS 提示无法验证开发者，确认下载来源可信并[核对 SHA256](Docs/guide.md#校验安装包)后，可按照 [Apple 官方说明](https://support.apple.com/zh-cn/102445)前往「系统设置 → 隐私与安全性」选择「仍要打开」。

### 配置平台

应用只在菜单栏显示。点击齿轮 →「平台」可关闭不用的平台。按需配置下列任意一家即可。

| 平台 | 首次配置 | 菜单栏 |
| --- | --- | --- |
| Codex | 登录本机 Codex CLI | 周额度与 5 小时额度双圆环 |
| Antigravity | 使用 Google 账号登录 agy，选择常用模型组，默认 Gemini | 所选模型组的双圆环 |
| DeepSeek | 在「添加密钥」中填写[开放平台 API Key](https://platform.deepseek.com/api_keys) | 总余额，优先显示人民币 |
| Qwen | 安装[阿里云 CLI](https://help.aliyun.com/zh/cli/)，在 Qwen 页选择站点并登录阿里云 | 阿里云账户可用额度，点开查看现金余额 |
| Claude Code | 安装并登录 Claude Code 订阅账号，在「终端同步」启用额度同步，收到模型回复后等待采样 | 最近采样的双圆环 |

Antigravity 里的 Claude 模型组与 Claude Code 订阅分开统计。两个终端同步选项默认关闭，可单独启用或撤销。Antigravity 查询额度无需开启会员铭牌同步。

## 看懂余量

- **双圆环**　外圈显示周剩余，内圈显示 5 小时剩余。只有周额度时，内圈可用来对照理论进度。
- **额度分配**　在齿轮 →「平台」中选择连续 1 至 7 天，填写每天工作 1 至 24 小时，默认 7 天、每天 24 小时。天数与工时可分别跟随全局或按平台单独设置。计划结束后仍能使用剩余额度，平台重置时间不变。
- **时间银行**　例如选择 5 天、每天 8 小时，过了 2 天还剩 70%，就比计划多剩 10 个百分点，折合「富余约 4 小时」。面板同时显示日均可用 23.3% 和每小时可用 2.9%，并估算按当前速度何时用完。
- **倒计时**　有可信会员截止时间时显示会员剩余时间。Antigravity 和 Claude Code 没有该日期时，以「距周重置」标注当前周窗口。DeepSeek 和 Qwen 直接显示金额。
- **会员铭牌**　仅显示可核实的套餐。金属光泽随鼠标移动，开启系统「减弱动态效果」后保持静态。
- **每小时一句**　Codex、Antigravity、DeepSeek 和 Claude 根据余量选择本地文案。比如 Antigravity 额度充裕时会问「老板，引力都克服了，需求还没下来？」。

详细的[计算规则、刷新间隔与终端同步设置](Docs/guide.md)可在使用指南中查看。

## 数据与隐私

Qwen 通过[阿里云 CLI 浏览器授权](https://help.aliyun.com/zh/cli/oauth-credentials)查询阿里云账户共享余额，不需要百炼 API Key。授权范围取决于登录身份，推荐仅授予账户余额查询权限。

Codex 和 Antigravity 使用本机 CLI。DeepSeek 密钥保存在 macOS 钥匙串，应用仅用它查询官方余额接口。Claude Code 通过终端状态栏接收额度，刷新不会主动向模型发送消息。

启用终端同步会备份并修改对应 CLI 的 `statusLine` 字段，保留原有命令输出。辅助程序仅在本地保存核对账号和展示读数所需的信息，采样文件不含对话、项目目录、邮箱或令牌。删除应用前可在「终端同步」里恢复原配置。

## 从源码构建

开发需要 Git 和 Swift 6 工具链。在终端运行以下命令。

```bash
git clone https://github.com/afeibukaixin/ai-quota-monitor.git
cd ai-quota-monitor
./scripts/build_app.sh
open dist/CodexQuotaMonitor.app
```

生成通用 DMG 和发布新版本的步骤见[发布指南](Docs/guide.md#自动发布-dmg)。

运行 `swift test` 执行本地测试。已登录 Codex 和 agy 时，运行 `QUOTA_LIVE_TEST=1 swift test` 可额外验证真实只读查询。默认测试使用模拟的 DeepSeek、Qwen 和 Claude Code 数据。

## 开源许可

项目代码采用 [MIT 许可证](LICENSE)。品牌图形来自 [Lobe Icons](https://github.com/lobehub/lobe-icons)，随应用保留[来源说明](Resources/Brand/SOURCE.txt)和[原始许可](Resources/Brand/LICENSE.txt)。本项目由社区独立开发，各品牌商标归相应权利人所有。
