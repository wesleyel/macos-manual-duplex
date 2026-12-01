# macOS Manual Duplex Printer Driver

为不支持硬件双面打印的 macOS 现有打印机增加**系统级手动双面打印**支持的 CUPS 虚拟驱动（已实机验证适配 **EPSON L3150**，也可一键包装任意 CUPS 打印机）。

无需改变任何应用的使用习惯——在任意 App 中按 `Cmd + P` 选择新生成的 `(手动双面)` 打印机，即可像原生双面打印机一样开启**长边装订 / 短边装订**，正面打完后自动弹出原生图文翻面提示窗口，确认后继续打印背面。

---

## 核心特性

- **系统级原生接入**：基于 CUPS PPD + 自定义 Backend，保留原打印机的纸张尺寸、打印质量、介质类型、灰度模式、无边距等全部选项，并与 macOS 原生“双面”开关无缝集成。
- **自然阅读顺序与方向自校准**：
  - 针对后部进纸・正面朝上出纸的喷墨机（如 EPSON L3150），自动处理每页排序、奇数总页数末尾补同尺寸空白页，并强制禁用跳空白页（`EPIJ_BSSv=0`）防止正反错位；
  - 驱动自动处理长边/短边装订所需的 `180°` 页面旋转，用户每次只需按弹窗动画同一方式**沿短边直接上下翻转**，空白面朝上放回尾部纸盒，打完翻过来即为 `1/2, 3/4, 5/6...` 自然浏览顺序。
- **低打扰体验**：
  - 单页文档或关闭双面选项时直接透传原打印机，不弹窗；
  - 正面全部真正打印完成后再弹出桌面引导窗口，不会提前抢焦点；
  - 由 macOS `LaunchAgent`（`WatchPaths`）按需拉起 GUI，平时零后台常驻进程。
- **多份与横纵向支持**：完整支持多份打印（逐份整理 / 非逐份整理）以及横向页面。

---

## 工作原理

```mermaid
flowchart LR
    A["任意 macOS 应用 (Cmd+P)"] --> B["CUPS cgpdftopdf\n(处理页码范围 / 缩放)"]
    B --> C["manualduplex Backend\n(按装订方式拆分奇偶页)"]
    C --> D["第一轮: 打印奇数页\n转发至原打印机队列"]
    D --> E["LaunchAgent 拉起\nManualDuplexPrompt.app"]
    E -->|继续打印背面| F["第二轮: 打印偶数页\n(含自动旋转 / 末页留空)"]
    E -->|取消| G["安全结束任务"]
    F --> H["原打印机完成背面输出"]
```

---

## 环境要求

- macOS 13.0+（已在 Apple Silicon / macOS 27.0 + Swift 6.4 验证）
- Xcode Command Line Tools（提供 `swiftc`）
- Python 3（系统自带或 Homebrew）
- 已在系统中配置好至少一台可用的 CUPS 打印机

---

## 快速安装

```bash
git clone https://github.com/wesleyel/macos-manual-duplex.git
cd macos-manual-duplex
sudo ./install.sh
```

> 默认会自动选取当前系统默认打印机作为包装目标；你也可以显式指定目标队列名（通过 `lpstat -p` 查看）：
>
> ```bash
> sudo ./install.sh --target EPSON_L3150_Series
> ```

安装完成后：
1. 系统设置 → 打印机与扫描仪中会多出一台 **`<打印机名> (手动双面)`**（原打印机队列保持完全不变）。
2. 打印时选择这台新打印机，在“双面”选项中保持默认 **长边装订** 或切换为 **短边装订**。
3. 待正面出纸完毕后，按屏幕上弹出的 **手动双面打印向导** 动画演示操作：
   - 整叠直接从出纸口取出；
   - **沿短边直接上下翻转**（空白面朝上）；
   - 保持空白面朝向自己，直立放回尾部纸盒；
   - 点击 **「继续打印背面」**。

---

## 适配其他打印机与配置说明

本驱动可同时为多台不同型号的打印机各自创建独立的手动双面队列。

### 1. 安装参数（`install.sh`）

```bash
sudo ./install.sh \
  --target <原打印机队列名> \
  --name <新队列名> \
  --display-name "<打印窗口显示名称>" \
  --flip-mode <auto|RearFaceUp|FrontFaceDown>
```

| 参数 | 说明 | 默认值 |
| :--- | :--- | :--- |
| `--target` | 被包装的原 CUPS 打印机队列名 | 系统默认打印机 |
| `--name` | 新建虚拟打印机的队列名 | `<target>_ManualDuplex` |
| `--display-name` | macOS 打印对话框中显示的名称 | `<原名称> (手动双面)` |
| `--flip-mode` | 进纸与出纸路径：`RearFaceUp`（后进上出喷墨）或 `FrontFaceDown`（纸盒下出激光） | `auto`（根据原 PPD `DefaultOutputOrder` 自动判断） |

### 2. 已安装队列的常用调整

- **单次打印切换**：在系统打印窗口的 **「打印机选项」→「进纸与出纸方式」** 中切换 `RearFaceUp` / `FrontFaceDown`。
- **修改默认进纸方式**：
  ```bash
  sudo lpadmin -p <新队列名> -o MDFlipMode-default=FrontFaceDown
  ```
- **通过设备 URI 参数指定**：
  ```bash
  sudo lpadmin -p <新队列名> -v "manualduplex://<原队列名>?feed=FrontFaceDown"
  ```
- **优先级顺序**：作业选项 `MDFlipMode` > 设备 URI `?feed=` > PPD `*DefaultMDFlipMode`。

### 3. 源码结构与扩展点

| 路径 | 职责 |
| :--- | :--- |
| `make_ppd.py` | 克隆原机 PPD、移除原产光栅 filter 与私有 PDE 插件、注入 `Duplex` 与 `MDFlipMode` 选项及多语言翻译 |
| `Sources/Shared/DuplexModels.swift` | CUPS 选项解析、翻面/旋转/堆叠顺序规划（`PDFDuplexPlanner`）、IPC 数据模型 |
| `Sources/ManualDuplexBackend/main.swift` | CUPS 后端主程序（`/usr/libexec/cups/backend/manualduplex`）、子任务监控与取消信号处理 |
| `Sources/ManualDuplexPrompt/main.swift` | 原生 Cocoa 翻面引导弹窗（`/Library/Printers/ManualDuplex/ManualDuplexPrompt.app`） |
| `Resources/` | App `Info.plist` 与 `LaunchAgent` 配置（`com.local.manualduplex.ui.plist`） |
| `Tests/run_tests.swift` | PDF 拆分、页面旋转、物理纸叠顺序模拟、选项解析单元测试 |

---

## 常见问题

- **Chrome 打印预览下拉框里没直接看到新打印机？**  
  Chrome 的“目标打印机”菜单默认只显示最近用过的设备和“另存为 PDF”，点击右下角蓝色的 **「查看更多」** 即可找到并选中它（选中一次后以后会出现在默认列表中）；或按 `Option + Cmd + P` 使用系统打印对话框。
- **预览弹窗界面效果（不实际打印）**：
  ```bash
  /Library/Printers/ManualDuplex/ManualDuplexPrompt.app/Contents/MacOS/ManualDuplexPrompt --demo
  ```

---

## 开发与测试

```bash
./build.sh
swiftc -O -framework PDFKit -framework CoreGraphics -framework CoreText \
  Sources/Shared/DuplexModels.swift Tests/run_tests.swift -o build/run_tests
./build/run_tests
```

---

## 卸载

卸载不会影响你原来的打印机队列：

```bash
sudo ./uninstall.sh
```
