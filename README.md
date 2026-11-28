# dephell

> 给 Windows 装一台看不见的 Linux 依赖地狱。

<p align="center">
  <img alt="platform" src="https://img.shields.io/badge/platform-Windows%2010%20%7C%2011-0078D6?logo=windows">
  <img alt="powershell" src="https://img.shields.io/badge/PowerShell-5.1%2B-5391FE?logo=powershell">
  <img alt="deps" src="https://img.shields.io/badge/dependencies-none-success">
  <img alt="license" src="https://img.shields.io/badge/license-MIT-green">
  <img alt="type" src="https://img.shields.io/badge/type-prank%20%2F%20performance-ff69b4">
</p>

**dephell** 是一个 Windows 上的整活工具：它监听新打开的窗口，把目标程序终止掉，然后弹出一个
Windows 风格的应用程序错误，接着在一个 PowerShell 窗口里演出完整的 Linux 依赖地狱——
从 `libgtk-3.so.0` 一路递归到 `glibc`、`gcc`，再绕回 `libc6` 的死循环，
最后以 `Segmentation fault (core dumped)` 收场。

它不改系统、不装软件、不写注册表，**只是一场表演**。

---

## 演示

```text
notepad: error while loading shared libraries: libgtk-3.so.0: cannot open
shared object file: No such file or directory

正在读取软件包列表... 完成
正在分析软件包的依赖关系树... 完成
下列软件包有未满足的依赖关系：
 notepad : 依赖: libgtk-3-0 但是它将不会被安装
E: 无法修正错误，因为您要求某些软件包保持现状

是否继续安装 libgtk-3-0 (3.24.41-1) ? [Y/n]
正在解压 libgtk-3-0 ...
[########################] 100%
正在配置 libgtk-3-0 ...
[############] 100%
make -j8: 编译 libgtk-3-0
  CC      src/main.o
  CC      src/util.o
  LD      libgtk-3-0.so
make: *** [Makefile:42: all] Error 2
configure: error: Package requirements (libglib-2.0.so.0) were not met:
...
dpkg: 错误: 依赖关系循环无法解开
E: 已运行 17 年 3 个月 12 天，仍未解决。
E: 建议: 直接重装系统。

Segmentation fault (core dumped)
[进程已结束，退出代码 139 (0x8B)]
```

---

## 特性

- **零依赖** — 纯 PowerShell + WinForms，Windows 10/11 自带环境即可运行
- **零权限** — 不需要管理员、不需要 WSL、不需要虚拟机
- **窗口级拦截** — 以窗口句柄为触发单位，启动前已存在的程序绝不误伤
- **只杀新进程** — 按 PID 精确终止，同名程序的旧实例不受影响
- **特殊文件夹** — 打开「此电脑 / 控制面板 / 回收站」时，窗口会被立即关闭后触发
- **系统提示音** — 错误弹窗时播放 Windows 标准错误音
- **可取消** — 弹窗点「取消」或右上角 X，直接放弃本次表演
- **单实例** — 重复启动会提示已在运行，避免多个监听器互相打架
- **自动收尸** — 关闭主窗口后，所有演出窗口在 1 秒内自行退出
- **可彩排** — `-DryRun` 文本演练，不开窗

---

## 快速开始

```powershell
git clone https://github.com/kksjkk/dephell.git
cd dephell
.\启动dephell.cmd
```

或者直接下载 `启动dephell.cmd` 与 `dephell.ps1`，放在同一目录双击。

启动后会弹出一个标题为 `dephell` 的黑色窗口，里面只有一行：

```text
Done.
```

看到 `Done.` 表示已经就绪（启动需要 2~3 秒编译一段 C#），此时开始操作即可。

---

## 用法

```powershell
# 监听模式（默认）
.\启动dephell.cmd

# 只演一次，不监听
powershell -ExecutionPolicy Bypass -File dephell.ps1 -App notepad.exe

# 文本彩排：不开窗，只在控制台打印流程
powershell -ExecutionPolicy Bypass -File dephell.ps1 -App firefox -DryRun
```

### 参数

| 参数 | 默认 | 说明 |
| --- | --- | --- |
| `-Watch` | 关 | 监听模式：新窗口出现即触发 |
| `-App <name>` | `firefox` | 指定程序名，仅演一次 |
| `-DryRun` | 关 | 纯文本彩排，不创建任何窗口 |
| `-DebounceSec <n>` | `0` | 同名程序的触发冷却秒数，0 表示不冷却 |
| `-TracePath <file>` | 空 | 调试用，把触发决策写入日志 |
| `-Ignore <string[]>` | 见源码 | 不参与触发的进程名白名单 |

---

## 工作原理

```text
                    ┌──────────────────────┐
   新窗口出现 ─────▶ │  WinScan (EnumWindows)│
                    └──────────┬───────────┘
                               │  新 hwnd
                    ┌──────────▼───────────┐
                    │  标题含「此电脑」等？ │
                    └──────┬────────┬──────┘
                       是  │        │  否
                 WM_CLOSE  │        │  取 PID
                           ▼        ▼
                 ┌──────────────┐  ┌──────────────────┐
                 │ 关闭该窗口    │  │ Stop-Target(PID) │
                 └──────┬───────┘  └────────┬─────────┘
                        │                   │
                        └────────┬──────────┘
                                 ▼
                      ┌────────────────────┐
                      │  错误弹窗（可取消）  │
                      └─────────┬──────────┘
                                │ 确定
                                ▼
                      ┌────────────────────┐
                      │ 演出窗口 + 依赖地狱 │
                      └────────────────────┘
```

1. **窗口枚举** — 通过 `EnumWindows` 与 `InternalGetWindowText` 读取可见窗口，
   以窗口句柄为键维护快照。启动时先把现存窗口全部登记，只对新句柄响应。
2. **进程拦截** — 对目标窗口取所属 PID，确认其可执行文件不在 `C:\Windows\` 下，
   然后精确终止该 PID。同名程序的其它实例不受影响。
3. **演出** — 弹出 WinForms 错误框（可取消），确认后启动独立的 PowerShell 演出窗口，
   逐行打印 apt / make / dpkg 风格的输出，并在 `[Y/n]` 处等待手动回车。
4. **生命周期** — 演出窗口携带父进程 PID，并附带一个隐藏看门狗；父进程退出后 1 秒内自毁。

---

## 停止与卸载

**停止**：关闭标题为 `dephell` 的黑色窗口即可。所有演出窗口会在 1 秒内自动退出。

**卸载**：删除 `dephell.ps1` 与 `启动dephell.cmd` 两个文件，无残留、无注册表项、无服务。

---

## 常见问题

**Q：为什么叫 dephell？**
`dep` = dependency，`hell` = 地狱，合起来就是「依赖地狱」；读起来还像 *deep hell*。

**Q：会杀错程序吗？**
不会。启动时已存在的窗口全部登记为「已处理」；触发时只终止新窗口对应的那个 PID。

**Q：为什么打开软件后它还是闪了一下？**
轮询间隔 300ms，窗口已经创建才会被检测到。想更快可以改 `Start-Sleep -Milliseconds 300`。

**Q：杀毒软件报警？**
脚本会终止进程并创建窗口，行为特征比较敏感。源码完全公开，可自行审阅；介意请勿使用。

**Q：能改成蓝屏 / Windows Update 吗？**
可以，演出内容集中在 `Invoke-StreamCascade` 一个函数里，替换文本即可。

---

## 目录结构

```text
dephell/
├── dephell.ps1        主程序（监听 / 拦截 / 演出）
├── 启动dephell.cmd     启动器（绕过执行策略）
├── README.md
├── LICENSE
└── docs/              截图与录屏（可选）
```

---

## Roadmap

- [ ] 支持自定义演出脚本（YAML / JSON 描述依赖链）
- [ ] 更多节目：Blue Screen、Windows Update 35%、chkdsk
- [ ] 托盘图标 + 一键开关
- [ ] 英文界面

---

## 安全说明

本项目是**表演性质**的整活工具，仅用于视频创作与演示：

- 不修改系统文件、不写注册表、不安装任何软件
- 会**终止你新打开的程序**——请勿在工作机上长时间挂着
- 不要用于欺骗他人或规避任何安全机制
- 使用即代表你了解上述行为并自行承担后果

---

## License

[MIT](LICENSE)
