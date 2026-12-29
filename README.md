# Mac Heat Alert (Mac 升温提醒)

**Native macOS Apple Silicon chip temperature monitor & spike alert — Open-Source Free Edition (MIT) + Pro Edition with Smart Fan Control.**

> 专为长期运行 **AI Agent / 本地大模型（Ollama / LM Studio / OpenClaw）/ 视频渲染 / 编译任务** 的 Mac mini、MacBook Pro、Mac Studio 打造的原生轻量级芯片测温与控风工具。Pure Objective-C / C, zero Electron bloat, 100% local telemetry.

---

## Free Open-Source vs. Pro Edition（免费开源版 vs. Pro 专业版）

| Feature / 功能 | Free (This Repo · MIT) | **Mac Heat Alert Pro / 灵泽 Mac 控温大师** |
|---|:---:|:---:|
| Menu Bar Chip Temperature / 菜单栏实时温度 | ✅ | ✅ |
| Peak >90°C & 2s/30s Rapid-Rise Alerts / 高温与骤升警报 | ✅ | ✅ |
| 24h Alert History / 24 小时触发记录 | ✅ | ✅ |
| **Dynamic Dock Live Temperature Tile / 程序坞实时大字温度图标** | — | ✅ |
| **60s Dual-Line Thermal Sparkline / 60 秒热点+中位走势图** | — | ✅ |
| **Direct AppleSMC Fan Control (Auto / Quiet / AI Boost / Custom / Max)** | — | ✅ |
| **AI / Render Workload Auto-PreCool (`ollama`/`ffmpeg`/`xcodebuild`)** | — | ✅ |
| **3°C Anti-Hunting Hysteresis + Sleep/Wake & Quit Auto-Restore** | — | ✅ |
| **Heat Culprit Top-5 Process Finder + Safe Quit / 揪出发烫进程一键结束** | — | ✅ |
| **Session Throttle Counter + 24h Telemetry CSV & Diagnostics Export** | — | ✅ |
| **Apple Silicon M1–M6 + Intel SMC + Fanless Air Safe Mode** | Basic | ✅ Full Matrix |
| **Custom Alert Thresholds + Bilingual EN/中文 + Diagnostics Export** | — | ✅ |
| **Signed Cloud OTA Updates / 签名云端一键升级** | — | ✅ |

### Get Pro Edition / 获取 Pro 专业版
- **国内用户（微信 / 支付宝 · 单机永久买断）**：前往灵泽通图官网 [`www.lingzetongtu.com`](https://www.lingzetongtu.com) 或微信小程序「灵泽通图」→「软件」类目获取激活码与 DMG 安装包。
- **International Users (One-Time License · No Subscription · 14-Day Refund)**: Early Bird **$6.99** (`$9.99` regular) → **[Mac Heat Alert Pro Official Page](https://www.lingzetongtu.com/mac-heat-alert/)** ([Terms](https://www.lingzetongtu.com/mac-heat-alert/terms.html) · [Privacy](https://www.lingzetongtu.com/mac-heat-alert/privacy.html) · [Refund](https://www.lingzetongtu.com/mac-heat-alert/refund.html)).

---

## Compatibility / 兼容说明

| Mac Model | Temp Monitoring & Alerts | Fan Speed Control |
|---|:---:|:---:|
| **Mac mini (M1 / M2 / M4 / M6)** | ✅ Verified (27/27 probes on M6) | ✅ AppleSMC Fan Control |
| **MacBook Pro / Mac Studio / iMac** | ✅ Full Support | ✅ Single & Multi-Fan SMC |
| **MacBook Air (M1–M4+)** | ✅ Full Support | ⚠️ Fanless hardware (monitor + process guard only) |

> **Why not on the Mac App Store?** Reading Apple Silicon die thermal sensors and writing AppleSMC fan targets requires non-sandboxed IOKit access, which is restricted under App Store Guideline 2.5.1.

---

## Install Free Open-Source Edition / 免费版安装与源码构建

1. Download the latest arm64 ZIP from [GitHub Releases](https://github.com/tkdy7rrwd7-png/mac-heat-alert/releases), or build locally from source:
   ```sh
   xcode-select --install   # if Command Line Tools are not installed
   zsh ./build.sh
   open 'Mac 升温提醒.app'
   ```
2. Self-test & probe check:
   ```sh
   './Mac 升温提醒.app/Contents/MacOS/HeatMonitor' --self-test
   './Mac 升温提醒.app/Contents/MacOS/HeatMonitor' --sensors
   ```

## License / 许可协议
- The open-source monitoring core in this repository is licensed under the **MIT License** ([LICENSE](./LICENSE)).
- **Mac Heat Alert Pro / 灵泽 Mac 控温大师** (SMC fan curve engine, Dock dashboard, heat-culprit guard, and signed OTA updater) is commercial software distributed separately.
