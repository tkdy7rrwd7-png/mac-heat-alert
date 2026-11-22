# Mac 升温提醒

Mac mini 芯片温度升得太快时，在主屏中央弹出大字提醒。菜单栏可以查看温度，自动报警会保留最近 24 小时的触发记录。

**公开试用版 / Public beta.** A local menu bar utility that shows a prominent alert on the Mac’s primary display when the chip heats up quickly.

## 报警规则

芯片热点超过 **90°C**，且符合以下任一条件时报警。

- 2 秒内升温超过 **10°C**
- 30 秒内升温超过 **20°C**

菜单栏显示芯片探头读数的中位数，点开可看热点。弹出后，如果前 10 秒都在 70°C 或以上，提醒会保留到手动关闭。菜单栏里的「测试主屏提醒」可以预览弹窗。

## 安装

- 在 [GitHub Releases](https://github.com/tkdy7rrwd7-png/mac-heat-alert/releases) 下载 macOS arm64 ZIP，解压后打开「Mac 升温提醒」。试用包未做 Apple 公证。如果 macOS 拦截下载的应用，可按下方步骤从源码在本机构建。
- 从源码构建需要 Apple 命令行工具。若尚未安装，在终端执行 `xcode-select --install`。下载并解压仓库源码，在源码目录执行以下命令。

  ```sh
  zsh ./build.sh
  open 'Mac 升温提醒.app'
  ```

应用只在本机读取温度，运行无需网络、账号或管理员权限。安装后手动打开，退出时点击菜单栏里的「退出升温提醒」。

## 兼容范围

试用包为 Apple Silicon arm64 构建，最低 macOS 26.5。已在 Mac mini M6（Mac18,5）和 macOS 27.2.1 实测。其他机型的传感器覆盖情况有待验证。读取芯片温度依赖 macOS 的 IOHID 温度接口，系统更新后可能需要适配。

## 反馈和验证

菜单栏里的「最近 24 小时触发记录」可查看触发时间、升温幅度和热点温度。欢迎在 Issues 反馈机型、macOS 版本及现象。

```sh
'./Mac 升温提醒.app/Contents/MacOS/HeatMonitor' --self-test
'./Mac 升温提醒.app/Contents/MacOS/HeatMonitor' --sensors
```

许可证为 MIT。
