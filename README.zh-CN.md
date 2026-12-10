<p align="center">
  <img src="docs/assets/icon.png" width="112" alt="Keyloom 图标">
</p>

<h1 align="center">Keyloom</h1>

<p align="center">
  给 <b>NuPhy Kick75</b> 用的 macOS 菜单栏 App，外加一个固件模块。<br>
  用<b>线、2.4G 接收器或蓝牙</b>连着都能改键、调灯光、录宏，状态栏实时看电量。
</p>

<p align="center">
  <a href="https://baogutang.github.io/keyloom/">官网</a> ·
  <a href="README.md">English</a> ·
  <a href="#安装">安装</a> ·
  <a href="#无线是怎么通的">原理</a>
</p>

<p align="center">
  <img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-111?logo=apple&logoColor=white">
  <img alt="Swift 6.2" src="https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white">
  <img alt="固件：QMK" src="https://img.shields.io/badge/firmware-QMK-6BA543">
  <a href="LICENSE"><img alt="许可证：MIT 与 GPL-2.0" src="https://img.shields.io/badge/license-MIT%20%2B%20GPL--2.0-3F63D8"></a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/keys-dark.webp">
  <img alt="Keyloom 主窗口：上方是 Kick75 的画像，下方是功能选择，右侧是电量和连接状态" src="docs/assets/keys-light.webp">
</picture>

## 为什么用 Keyloom

- **三种连接都能用。** 线、2.4G 接收器、蓝牙，功能一样全：8 层按键、灯光、宏、备份、电量。不用装驱动，也不动接收器和无线模块。
- **状态栏看电量。** 数字加彩色灯，电量低了会闪，充电时慢慢明暗，具体见下表。
- **长得像这把键盘。** 主窗口画的就是你的 Kick75，布局照 NuPhy 官方的改键工具，分类和叫法都是熟悉的。
- **不容易改坏。** 第一次连接、每次连上后第一次修改前、每次恢复前都会自动备份。无线下，固件会拒绝任何可能清空键盘或泄露你打字内容的命令。
- **能快的地方都快。** 在 Kick75 上实测：插线读完全部设置 0.4 秒；无线第一次读约 40 秒，之后约 1 秒，因为 Keyloom 先核对键盘的校验值，没变就不重读。

> [!NOTE]
> Keyloom 是个人项目，不是 NuPhy 出品，也没有得到 NuPhy 的认可或支持。

## 状态栏的灯

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/status-dark.webp">
  <img alt="状态栏各种样子：51% 以上绿灯；21%–50% 黄灯；11%–20% 橙灯 2 秒闪一次；10% 以下红灯 1 秒闪一次；充电时闪电图标慢慢明暗；读数旧了变灰" src="docs/assets/status-light.webp" width="640">
</picture>

| 电量 | 灯 |
| --- | --- |
| 51% 以上 | 绿灯，常亮 |
| 21%–50% | 黄灯，常亮 |
| 11%–20% | 橙灯，2 秒闪一次 |
| 10% 以下 | 红灯，1 秒闪一次 |
| 充电中 | 绿色闪电，慢慢明暗 |
| 读数超过 10 分钟 | 数字变灰 |

数字前的图标表示连接方式：线、2.4G 接收器或蓝牙。点一下会弹出详情面板，里面有“打开 Keyloom”和“登录时自动启动”。

别的工具也能读到同样的状态，文件在 `~/Library/Application Support/Keyloom/status.json`，有 `link`、`percent`、`power`、`read_at` 几项，SketchyBar、Übersicht 之类的小组件可以直接用。

## 能改什么

| | |
| --- | --- |
| <img src="docs/assets/lights-dark.webp" alt="灯效设置" width="420"> | **灯效设置。** 键盘背光的所有效果，还有亮度、速度和颜色（支持 HEX）。拖动时键盘灯跟着变，停手 1 秒自动保存。 |
| <img src="docs/assets/macros-light.webp" alt="宏键设置" width="420"> | **宏键设置。** 16 个宏共用 2384 字节。可以直接按一遍录下来，也可以一步步排：按住、按一下、松开、等待、打字。 |
| <img src="docs/assets/backups-light.webp" alt="备份与恢复" width="420"> | **备份与恢复。** 自动备份和手动备份都是普通的 JSON 文件。自动备份只留最近 30 份，更早的移到废纸篓。 |

**按键定义。** 8 层都能改：Mac、Mac+Fn、Win、Win+Fn、侧灯和 3 个备用层。功能分类和官方一致：基本字符、更多按键、多媒体字符、灯效字符、切换层、连接与系统、宏、鼠标。任何键都能加修饰键，或者设成按住时做另一件事。搜功能时中英文都行（“音量”“space”“cmd”），**⌘Z** 撤销。

## 安装

目前还没有签名的安装包，需要自己编译，几分钟就好。

**需要：**

- 一台 **macOS 26** 或更新系统的 Mac
- **Xcode 26**，或带 macOS 26 SDK 的 Command Line Tools（Swift 6.2）
- 一把刷了 Keyloom 固件的 **NuPhy Kick75**（ANSI 配列），2.4G、蓝牙和电量都靠它。不刷也能插线改按键、灯光和宏，因为官方固件支持 VIA。

**步骤：**

1. 编译 App：

   ```sh
   git clone https://github.com/baogutang/keyloom.git
   cd keyloom
   sh Scripts/build.sh          # 生成 dist/Keyloom.app
   ditto dist/Keyloom.app ~/Applications/Keyloom.app
   open ~/Applications/Keyloom.app
   ```

2. 要用 2.4G 和蓝牙，在 **系统设置 → 隐私与安全性 → 输入监控** 里允许 Keyloom（Keyloom 里有按钮直接打开）。Keyloom 只读键盘报告里那一个保留字节，见[隐私](#隐私)。

3. 按下面的说明给键盘刷上 Keyloom 固件。

## 固件

[`Firmware/`](Firmware) 是加在 [NuPhy 公开的 QMK 源码](https://github.com/nuphy-src/qmk_firmware/tree/nuphy-keyboards)（Kick75 1.0.6 版）上的一个小模块：

- **`keyloom.c`**：下面说的无线通道。它还会主动报电量和连接状态，并带一个看门狗：键盘万一卡住，4 秒内自动重启，Keyloom 会显示重启过几次。
- **`debounce_v105.c`**：恢复出厂 1.0.5 固件的按键消抖。公开的 1.0.6 源码把 `debounce` 设成 0，又没有别的过滤，按键会连击。
- **`nuphy-kick75-1.0.6.patch`**：把上面两个接进 NuPhy 的 `ansi.c`、`rf.c` 和 `rules.mk`。

### 编译

需要 QMK 工具链（`arm-none-eabi-gcc` 和 QMK 的 Python 包）。

```sh
git clone -b nuphy-keyboards https://github.com/nuphy-src/qmk_firmware.git
cd qmk_firmware
git checkout f1856912d603800eaca227ae2e1c5c8548fdf261
git submodule update --init --recursive
git apply ../keyloom/Firmware/nuphy-kick75-1.0.6.patch
cp ../keyloom/Firmware/{keyloom.c,keyloom.h,debounce_v105.c} keyboards/nuphy/kick75/ansi/
make SKIP_GIT=yes nuphy/kick75/ansi:via   # 生成 nuphy_kick75_ansi_via.bin
```

### 刷入

> [!WARNING]
> 刷固件总有风险，后果自负。而且每刷一个新编译的固件，按键、灯光和宏都会被重置。**先在 Keyloom 里备份**，刷完再恢复。

1. 在 Keyloom 的“备份与恢复”里点“现在备份”。
2. 模式开关保持在有线档，别拨到关。拔下线，按住 **Esc** 再插上线，键盘会变成 STM32 DFU 设备（`0483:df11`）。
3. 刷入：

   ```sh
   dfu-util -d 0483:df11 -a 0 -s 0x08000000 -D nuphy_kick75_ansi_via.bin
   ```

4. dfu-util 提示下载完成后，拔下线再插上。
5. 重新打开 Keyloom，恢复第 1 步的备份。

## 无线是怎么通的

2.4G 接收器和蓝牙只转发标准的键盘报告。Keyloom 用的是其中平时打字用不到的两处：

- **Mac 到键盘：** LED 输出报告，就是点亮 Caps Lock 灯的那个。无线模块会把它交给键盘主控。2.4G 下只能传过 3 位，所以每次变化带一个 7 进制数字；蓝牙下 8 位都能传，每次变化带 7 位数据。键盘每收到一次变化都会回应，Mac 收到回应才发下一个。
- **键盘到 Mac：** 键盘输入报告里的保留字节，带奇偶校验和 CRC-16。

```mermaid
sequenceDiagram
    participant App as Keyloom（Mac）
    participant Link as 接收器或蓝牙
    participant KB as Kick75（Keyloom 固件）
    App->>Link: LED 报告（Num、Scroll、Num 打开会话）
    Link->>KB: LED 位
    KB-->>App: 保留字节：回应
    App->>Link: VIA 请求，每次 LED 变化传一个符号
    KB-->>App: 保留字节：带 CRC-16 的回复
    Note over KB: 会话期间键盘上的 Caps Lock 灯照常显示
```

固件执行的是和插线时一样的 VIA 命令，所以插线能做的，无线也都能做。传输途中按了 Caps Lock 只会弄乱这一帧：键盘等电脑停一下，Keyloom 重发就好。下面的测试专门覆盖了这种情况。

## 隐私

- Keyloom 不联网，也没有任何统计。
- “输入监控”权限本来能读到按键。Keyloom 只读每个报告里的保留字节，不读按键。
- 无线下，固件拒绝回答哪些键正被按着，也拒绝重置按键、清空设置和进入刷机模式。

## 开发

```sh
sh Scripts/test.sh     # 单元测试，以及用真实固件代码跑的无线通道测试
sh Scripts/build.sh    # 发布版，输出到 dist/Keyloom.app
```

`Tests/FirmwareSim` 把 `Firmware/keyloom.c` 原样编译进来，接上一个无线模块和射频的模型，无线通道的测试就在它上面实时跑：2.4G、丢包的蓝牙、传输途中按 Caps Lock、键盘休眠。

接着真键盘时，App 可以自检：

```sh
~/Applications/Keyloom.app/Contents/MacOS/Keyloom --check         # 只读
~/Applications/Keyloom.app/Contents/MacOS/Keyloom --check-write   # 先备份，再写，最后全部改回
```

| 目录 | 内容 |
| --- | --- |
| `Sources/KeyloomCore` | 键码、键盘模型、宏、电量显示、通道协议 |
| `Sources/KeyloomDevice` | HID 访问：插线走 VIA，2.4G 和蓝牙走无线通道 |
| `Sources/Keyloom` | SwiftUI 界面和状态栏图标 |
| `Firmware` | 固件模块和给 NuPhy 源码的补丁 |
| `Tests` | Swift Testing 测试和固件模拟器 |

## 常见问题

**Keyloom 说键盘在休眠。** 2.4G 和蓝牙下，键盘闲置几分钟就会休眠，只有按键能叫醒。按一下任意键，Keyloom 会自己接着读。

**插着线为什么没有新的电量数字？** 模式开关在有线档时，无线模块不测电量。Keyloom 显示插线前最后一次的读数，加上充电图标。

**Fn+1…4 没反应。** 这几个切换连接的键只在模式开关拨到无线档时有效。

**支持别的 NuPhy 键盘吗？** 目前只支持 Kick75 ANSI。用同一套 NuPhy 源码的键盘应该改动不大，欢迎提 PR。

## 致谢

感谢 [QMK](https://qmk.fm) 和 [VIA](https://caniusevia.com) 提供 Keyloom 所依赖的固件和协议，也感谢 NuPhy 公开了 Kick75 的源码。

## 许可证

App 使用 [MIT 许可证](LICENSE)。[`Firmware/`](Firmware) 里的固件文件属于 QMK 固件的一部分，使用 [GNU GPL v2.0 或更新版本](Firmware/LICENSE)。

NuPhy 和 Kick75 是其所有者的商标，这里只用来说明 Keyloom 适用于哪把键盘。
