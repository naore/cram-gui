# Cram 桌面控制台

一个用 **AutoHotkey v2** 编写的原生 Windows 图形界面，为 [lukr54/cram](https://github.com/lukr54/cram) **2.0.2（x86_64-pc-windows-gnu）** 的命令行程序提供完整操作入口。当前版本 v1.2。

![Cram 桌面控制台主界面](screenshot.png)

## 直接运行

1. 保持随包的 `cram-v2.0.2-x86_64-pc-windows-gnu` 文件夹与 `CramGUI` 文件夹在同一目录，例如：

   ```text
   cram\
     cram-v2.0.2-x86_64-pc-windows-gnu\
       cram.exe
       cram-extract.exe
       cram_shell.dll
       libwinpthread-1.dll
     CramGUI\
       CramGUI.exe
       CramGUI.ahk
       ...
   ```

2. 双击 `CramGUI.exe`。程序会自动定位旁边的 `cram.exe`，不需要安装 AutoHotkey。
3. 在左侧选择操作，填写参数，点击底部 **执行当前操作**。结果会显示在右侧“运行输出”中，可以复制命令或保存输出。

如果把 `CramGUI.exe` 移到别处，或自动定位失败，程序会要求选择包含 `cram.exe` 的程序目录；也可以在“关于与版本”页面重新选择或直接粘贴目录。选择结果保存在程序旁的本地配置文件 `CramGUI.ini` 中。

界面客户区为 1260×680 逻辑像素，随系统 DPI 缩放；建议可用桌面区域不小于 1280×720。

## 后端目录与本地配置

在“关于与版本”页面有三种选择后端的方式：

- **选择目录…**：打开系统文件夹选择框，选择包含 `cram.exe` 的目录；立即验证、应用并保存。
- **直接输入或粘贴目录**：把目录粘贴到“cram 程序目录”输入框，点击 **应用此目录**。路径可以包含中文和空格，也可以带一对双引号；程序会自动去掉外层引号，并在该目录中查找 `cram.exe`。
- **选择 cram.exe…**：兼容直接选择可执行文件；保存的是该文件所在的目录。  

成功应用后，目录会写入 `CramGUI.exe` 同目录的 `CramGUI.ini`，文件为 UTF-8 编码：

```ini
; Cram 桌面控制台本地配置（UTF-8）
[backend]
dir=C:\工具\cram 程序 目录
```

![后端目录与本地配置](screenshot-backend.png)

- 下次启动时优先读取这个本地配置，再定位 `dir\cram.exe`；配置失效时才会回退到旧版 `%APPDATA%\CramGUI\settings.ini` 和随包目录自动搜索。旧版配置有效时会尝试迁移到本地 INI。
- 目录不存在、或目录中没有 `cram.exe` 时不会修改当前后端，也不会覆盖配置文件，并给出明确提示。
- 配置只在手动选择/应用目录时保存；自动搜索到随包后端不会擅自写文件。配置文件始终位于 GUI 程序旁，不依赖注册表或用户 AppData。

## 功能覆盖

界面按 cram 2.0.2 的真实命令行参数生成参数数组，不经过 `cmd.exe`。

| 页面 | cram 命令 | 界面中可用的选项 |
| --- | --- | --- |
| 创建归档 | `a <archive> <input...>` | 多文件/文件夹输入、`-p`、`--auto/--fast/--small/--tiny/--store`、`--recompress/--no-recompress`、`--solid/--no-solid`、`--encrypt-names`、`--overwrite`；输出扩展名支持 `.cram`、`.zip`、`.7z`、`.tar`、`.tar.gz/.xz/.bz2/.lz4/.br/.zst` 及常见短别名 |
| 解压归档 | `x <archive>` | `-o`、`-p`、`--skip` |
| 查看内容 | `l <archive>` | `-p` |
| 完整性校验 | `t <archive>` | `-p` |
| 格式转换 | `conv <in> <out>` | 源/目标密码 `-p` / `--encrypt`、全部压缩级别、JPEG 与 Solid 选项、`--encrypt-names`、`--overwrite` |
| 分段下载 | `dl`（多个 URL 或 `FILE.meta4`） | 多 URL 镜像、`-o`、`--extract`、`-n`、`--chunk`、`--sha256`、`--discover`、`--auto`，以及自动解压加密归档时的 `-p` |
| 挂载归档 | `mount` | 普通挂载、`--selftest`、`--writable`、`--remember`、`-p`、`--restore`、`--list`、`--forget` |
| 查找重复 | `dedup` | 多路径、`--similar`、`--similar-distance 0..15`、`--min-size`、`--json`、`--link`、`--quarantine`、`--keep`、`--apply` |
| 冗余恢复 | `rec` | `create -r`、`verify`、`repair -o ...`、`repair --in-place` |
| 生成签名 | `sign` | `-k <keyfile>` |
| 验证签名 | `verify` | 可选 `--key <hex>` 固定签名者公钥 |
| 签名密钥 | `keygen` | 生成新密钥文件（不覆盖已有密钥） |
| 自解压程序 | `make-sfx` | 输入 `.cram`、输出 `.exe`、`--overwrite` |
| 资源管理器菜单 | `shell` | `status`、`install`、`uninstall` |
| 更新程序 | `update` | `--check`、默认安装最新版、`--force` |
| 诊断报告 | `diag` | `status`、`on`、`off`、`report --full-paths`、`where` |
| 关于与版本 | `--version` | 选择/粘贴 cram 程序目录、保存本地配置、运行版本检查、选择 cram.exe、打开程序目录、检查随包组件 |

额外界面能力：

- **全局诊断**：支持的页面底部可附加 `--diag-report` 与 `--full-paths`。
- **密码保护**：密码输入框使用遮蔽显示，命令预览与运行日志将 `-p` / `--encrypt` 的值替换为 `•••`；设置文件不会保存密码。
- **后端目录选择**：支持文件夹浏览与直接粘贴目录，自动校验 `cram.exe`，并将目录以 UTF-8 保存到程序旁的 `CramGUI.ini`；中文和空格路径均受支持。
- **输出工具**：复制已掩码的命令、保存日志为 UTF-8 文本、清空已完成任务的日志。
- **状态反馈**：实时显示进程 PID、耗时和退出码；任务可停止。
- **流程校验**：必填项、数字范围、SHA-256/公钥格式、`--discover` 单来源、`--json` 与回收选项互斥、输出覆写保护、`make-sfx` 存根检查等。
- **危险操作确认**：去重实际回收、原地修复、覆盖已有签名/旁路、已有目标文件夹解压、修改右键菜单、下载安装更新都会要求确认。
- **只运行一个任务**：耗时创建、下载、去重等运行期间不会阻塞界面；挂载类任务保持运行，点击“停止”结束。

## 安全与限制说明

- **密码以命令行参数传入**：这是 cram CLI 自身的接口。密码不会写入设置、日志或预览，但在任务运行期间，同一台机器上有权限查看进程信息的用户可能看到命令行参数。界面不提供明文保存密码的选项。
- **挂载**：依赖 Windows 10/11 的 ProjFS。普通挂载和 `--restore` 会保持运行，界面通过结束进程来“停止”。终止后可能留下挂载文件夹；再次挂载若提示已存在 ProjFS 占位内容，请按 cram 的提示删除该文件夹后再挂载。`--writable` 的写入保存在覆盖层文件夹中，不会修改原归档。
- **全局 `--diag-report` 的实际支持范围**：以随包 cram 2.0.2 的实际行为为准，创建、解压、列表、校验、转换、下载、去重、`shell`、`update`、`diag` 页面才启用全局诊断复选框；`mount`、`rec`、`sign`、`verify`、`keygen`、`make-sfx` 和 `--version` 在 2.0.2 中不会生成该次运行报告，因此界面在这些页面禁用该选项，避免出现看似可用却不生效的复选框。需要诊断这些操作时，可先打开“诊断报告 → 开启详细记录”，复现后在同页生成报告。
- **单个条目解压**：cram 2.0.2 不支持按条目名选择性解压，界面也不提供这个不存在的功能；`x` 始终处理整个归档。
- **更新**：会替换 `cram.exe` 当前所在文件。请从本页确认目标，网络不可用或发布资产无法校验时会由 cram 报错。
- **右键菜单与自解压**：分别需要 `cram_shell.dll` 与 `cram-extract.exe` 位于 `cram.exe` 同目录；“关于与版本”页会显示它们是否找到。
- **相似图片**：需要 `phash` 编译特性；随包 Windows 版本包含 `phash`。`--similar` 仅供人工复核，结果不会被自动回收。
- **无选择性回收**：`dedup` 绝不删除文件；硬链接和隔离移动都需要 `--apply` 才会真正执行，界面在此前再次确认。恢复类操作不能替代备份。

## 从源码运行或重新编译

`CramGUI.ahk` 是单文件源码，需要 AutoHotkey v2（开发/验证使用 v2.0.36 x64）。直接运行：

```powershell
AutoHotkey64.exe .\CramGUI.ahk
```

使用 Ahk2Exe 重新编译（路径按实际安装位置调整）：

```powershell
Ahk2Exe.exe /in .\CramGUI.ahk /out .\CramGUI.exe `
  /base C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe `
  /icon .\CramGUI.ico /silent verbose
```

## 自检

程序内置自检，不需要窗口或人工点击：

```powershell
.\CramGUI.exe --self-test "$env:TEMP\cramgui-selftest.txt"
```

报告会写入指定文件；退出码 0 表示全部通过，1 表示存在失败。当前版本的自检结果为 **149 / 149 通过**，包括：

- 17 个页面与全部主要选项的组合、参数顺序、校验失败场景；
- 参数掩码、Windows argv 引号转义；
- 页面显示/隐藏、按钮联动与互斥状态；
- 所有“浏览…”按钮的事件回调兼容性（回归修复 `Too many parameters passed to function`），验证路径选择器返回的路径会写回对应输入框；
- 带中文、空格和引号的程序目录校验、程序旁 `CramGUI.ini` 的写入与读回、旧后端保留、配置重新解析；
- 真实启动 `cram.exe --version` 并捕获退出码/UTF-8 输出；
- 将整套 cram 二进制复制到含中文和空格的目录，从该目录真实启动并检查版本；
- 真实往返：在上述后端目录下，用含中文/空格路径、含引号/反斜杠的密码，经界面同一路径执行 ZIP 创建、加密列表、解压并核对还原文件。

自检会在 `%TEMP%` 下建立临时测试目录，结束后自动清理（报告文件本身除外）。示例报告见 `selftest-report.txt`。

## 文件清单

| 文件 | 用途 |
| --- | --- |
| `CramGUI.exe` | 编译后的图形程序（AutoHotkey v2.0.36 基础，无需另装 AHK） |
| `CramGUI.ahk` | 完整 AutoHotkey v2 源码 |
| `CramGUI.ico` | 程序图标（256px 多尺寸 ICO） |
| `screenshot.png` | 主界面截图 |
| `screenshot-backend.png` | “关于与版本”页面的后端目录与本地配置界面 |
| `README.md` | 本说明 |
| `selftest-report.txt` | 随包版本的自检报告 |
| `CramGUI.ini` | 本地配置文件（首次选择/应用后端目录后生成，UTF-8） |

`CramGUI.exe` 的 SHA-256：`A07C72F8FC50B7FE0DD09DE331D31DC39A0B888C461CF45464D75F4FEF14A35B`

## 验证环境

- Windows x64 桌面（本次在 2048×1536 物理分辨率、150% 缩放的桌面上实测；挂载功能需要支持 ProjFS 的 Windows 10/11）
- cram 2.0.2 x86_64-pc-windows-gnu（features: `zstd-c`, `download`, `phash`, `mimalloc`）
- AutoHotkey 2.0.36 x64
- Ahk2Exe 1.1.37.02a2

cram 本身及其许可证归其作者所有，原始发行包中的 `LICENSE-APACHE`、`LICENSE-MIT` 和第三方声明随原文件夹保留。
