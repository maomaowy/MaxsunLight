# MaxsunLight

![CI](https://github.com/maomaowy/MaxsunLight/actions/workflows/ci.yml/badge.svg)

[English](README.md) · [简体中文](README.zh-CN.md)

**用浏览器控制铭瑄主板 / 内存灯效 —— 不再忍受铭瑄灯控的 CPU 占用。**

MaxsunLight 直接和本机的铭瑄 MaxsunSync 2 服务通信，给每个灯效设备推送一帧静态灯效，
然后把服务停掉：开机（登录前）就能亮灯，全程没有窗口，服务 CPU 占用从 2–4% 降到 **0%**。

![MaxsunLight 界面](docs/screenshot.png)

> 非官方社区项目，与铭瑄官方无关，使用风险自负。

## 为什么做这个

铭瑄灯控 `C:\Program Files (x86)\Maxsun\MaxsunSync2` 有两个老问题：

1. **开机不自启。** 主程序清单要求管理员权限（`requireAdministrator`），厂商附带的
   计划任务 `MaxsunSyncTask.xml` 却从未被注册；用启动文件夹或 Run 键又会因为登录时
   无法通过 UAC 而静默失败。
2. **闲置占 2–4% CPU。** 关掉主界面后，`MaxsunSyncService` 的工作线程仍在给所有设备
   同步推帧，哪怕只是静态颜色。

MaxsunLight 用一个只监听本机的小型 Web 服务取代 GUI：让厂商服务只画一帧静态灯效，
随后立刻停掉它。

## 功能

- **浏览器界面**：`http://127.0.0.1:8737`，只监听本机回环地址，每次启动生成随机 token。
- **逐设备控制**：开关、取色器 + RGB 文本框、亮度；取消勾选即发送 `LightOff` 关灯。
- **一键扫描**：枚举铭瑄 HAL 设备，缓存 GUID、灯珠数和名称。
- **应用并保存**：写入 `settings.json`，立即下发灯效，可选停掉服务（CPU 归零）。
- **开机任务** `MaxsunLight (Boot)`：以 `SYSTEM` 身份在开机时隐藏运行，登录前就点亮。
- **零依赖**：Windows PowerShell 5.1 + 静态网页，不需要 Node、不需要编译。
- **中英双语界面**，MIT 协议。

## 环境要求

- Windows 10 / 11（x64）。
- 已安装铭瑄 MaxsunSync 2，存在 `MaxsunSyncService` 服务（在 **2.0.13.17** 上验证）。
  1.x 版本用的是 `CppWindowsService` + 命名管道，协议不同，**不支持**。
- 主板灯效通过 ENE HAL 枚举（大多数支持铭瑄灯控的主板都可以）。已在一张主板
  （264 灯珠的主板设备 + 两条 8 灯珠内存）上验证。
- 启停服务和注册开机任务需要管理员权限；仅浏览、以及在服务已运行时点灯，普通权限即可。

## 快速开始

1. 把仓库下载/克隆到一个固定目录（开机任务记录的是绝对路径，不要放在临时目录）。
2. 双击 **`MaxsunLight.cmd`**，它会弹 UAC 提权，启动 Web 服务并自动打开浏览器，
   地址形如 `http://127.0.0.1:8737/?t=<token>`。
3. 点一次 **扫描设备**，一般会出现 4 个设备：主板灯带和每条内存。
4. 勾选/取消设备、选颜色和亮度，保持勾选 **「应用后停止服务（CPU 0%）」**。
5. 点 **应用并保存**，灯立刻变化，服务被停掉。
6. 可选：打开状态栏的 **开机自启**，注册 `MaxsunLight (Boot)` 任务，下次开机会在
   桌面出现之前点灯。

退出：点界面右上角「退出程序」，或直接关闭控制台窗口。

## 命令行

```text
MaxsunLight.ps1 [-Mode Web|Apply|Scan|Status] [-Port 8737] [-Token <token>]
                [-IdleMinutes 0] [-KeepService] [-NoBrowser] [-Quiet]
```

| 模式     | 作用                                             |
| -------- | ------------------------------------------------ |
| `Web`    | 启动 Web 界面（默认）。                          |
| `Apply`  | 应用一次配置的灯效后退出（开机任务用的就是它）。 |
| `Scan`   | 扫描设备并刷新 `devices.json`。                  |
| `Status` | 以 JSON 输出当前状态。                           |

| 参数           | 说明                                       |
| -------------- | ------------------------------------------ |
| `-Port`        | 起始端口，被占用时自动顺延。               |
| `-Token`       | 固定 token（默认每次随机）。               |
| `-IdleMinutes` | 空闲 N 分钟后自动退出（0 = 不退出）。      |
| `-KeepService` | 应用后不停 `MaxsunSyncService`。           |
| `-NoBrowser`   | 不自动打开浏览器。                         |
| `-Quiet`       | 不输出控制台信息（开机任务使用）。         |

示例：

```powershell
# 日常使用
.\MaxsunLight.cmd

# 仅重新点灯，保持服务运行
powershell -NoProfile -ExecutionPolicy Bypass -File .\MaxsunLight.ps1 -Mode Apply -KeepService

# 只看状态，不做修改
powershell -NoProfile -ExecutionPolicy Bypass -File .\MaxsunLight.ps1 -Mode Status
```

## 工作原理

1. **发现设备。** 铭瑄 HAL 在注册表
   `HKCR\CLSID\{109DC3E4-B9FF-4AF3-9008-AB13705D4E5F}\Instance\{E9BBD754-...}\Instance`
   （以及 `{9C9E903E-...}`、`WOW6432Node` 变体）下注册 COM 实例。MaxsunLight 遍历
   这些 GUID，用 `capab /guids <guid> /d <n>` 逐个查询设备 0、1、2…，直到返回空或错误；
   返回的 XML 里有设备名、`led_count` 和类型。
2. **协议。** 服务监听 `127.0.0.1:5150`，命令为 UTF-8、以换行结尾，读到短读为止：
   `status`、`capab`、`light`、`resync`。颜色格式为 `AABBGGRR`，按灯珠数重复。
   详见 [docs/protocol.md](docs/protocol.md)。
3. **应用。** 必要时启动服务并等待端口就绪，对缓存的每个设备发 `light`，再发
   `resync`，最后停掉服务（除非 `-KeepService`）。
4. **开机。** `MaxsunLight (Boot)` 任务以 `SYSTEM` 身份在开机时运行
   `powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File <path>\MaxsunLight.ps1 -Mode Apply -Quiet`，
   让 HAL 实例先就绪后再点灯。

## 配置与数据

全部位于 `C:\ProgramData\MaxsunLight`：

| 文件            | 用途                                                |
| --------------- | --------------------------------------------------- |
| `settings.json` | 每个设备的 `enabled`、`rgb`、`brightness` 及界面偏好。 |
| `devices.json`  | 设备缓存（`guid`、`index`、`name`、`ledCount`）。    |
| `log.txt`       | 运行日志，界面里的「运行日志」也读它。               |

没有单独配置的设备会沿用铭瑄 `config.json` 里 `Static` 效果的前景色，缺省为紫色。

## HTTP API

界面和 API 同源，可脚本化调用。每个请求都要带 token：`?t=<token>` 或
`X-Maxsun-Token` 请求头。

| 方法 | 路径             | 请求体 / 参数                                   |
| ---- | ---------------- | ----------------------------------------------- |
| GET  | `/api/state`     | —                                               |
| GET  | `/api/log`       | `?tail=200`                                     |
| POST | `/api/settings`  | `{ "devices": [...], "stopServiceAfterApply": true }` |
| POST | `/api/apply`     | `{ "devices": [...], "keepService": false }`    |
| POST | `/api/scan`      | —                                               |
| POST | `/api/service`   | `{ "action": "start" \| "stop" }`               |
| POST | `/api/autostart` | `{ "enabled": true \| false }`                  |
| POST | `/api/quit`      | —                                               |

## 安全说明

- 只绑定 **127.0.0.1**，不主动访问外网。
- 每次启动生成 128 位随机 token，所有 API 都校验；token 只打印在本机控制台和打开的 URL 里。
- 静态文件只允许 `index.html`、`app.css`、`app.js`、`favicon.svg`，不存在路径穿越。
- 需要 UAC 提权仅因为 Windows 要求管理员才能控制服务和注册 SYSTEM 任务。

## 已知限制

- 只支持静态灯效；动态效果会取其基色做静态近似，并在日志里给出警告。
- 服务停止后，睡眠唤醒不会自动恢复灯效；从界面重新「应用」即可（或 `-KeepService`）。
- 之后再启动铭瑄官方 MaxsunSync 2，可能覆盖灯效；下次开机任务会重新应用本项目的配置。
- 设备枚举依赖厂商 HAL 的注册表布局，仅在 Sync 2.0.13.17 上验证。
- 开机任务记录 `MaxsunLight.ps1` 的绝对路径，移动目录后需要重新开关一次「开机自启」。

## 卸载

1. 在界面里关闭 **开机自启**（删除 `MaxsunLight (Boot)` 任务）。
2. 删除 `C:\ProgramData\MaxsunLight`。
3. 删除 MaxsunLight 目录。
4. 可选：在 `services.msc` 里把 `MaxsunSyncService` 改回自动，恢复官方灯控行为。

## 目录结构

```text
MaxsunLight.cmd        提权启动器
MaxsunLight.ps1        入口（Web / Apply / Scan / Status）
src/Core.ps1           设备发现、TCP 客户端、配置、开机任务
src/Server.ps1         本机 HTTP 服务与 JSON API
web/                   静态界面（HTML/CSS/JS，中英双语）
docs/protocol.md       逆向得到的协议说明
docs/screenshot.png    界面截图
tools/Test-Parse.ps1   CI 用的语法检查
build.ps1              生成 dist/MaxsunLight-<version>.zip
.github/workflows/     CI（windows-latest 语法检查）
```

## 构建

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1 -Version 1.0.0
```

产物在 `dist\MaxsunLight-1.0.0.zip`，解压即可在干净机器上运行。

## 参与贡献

欢迎提 issue / PR。请保持零依赖（PowerShell 5.1 + 静态文件），提交前运行
`tools\Test-Parse.ps1`。如果你的主板枚举结果不同，请附上
`MaxsunLight.ps1 -Mode Scan` 的输出和相关 `capab` XML。

## 镜像仓库

- GitHub（主仓库）：<https://github.com/maomaowy/MaxsunLight>
- Gitee（国内镜像）：<https://gitee.com/banjiu-wuyi/MaxsunLight>

## 许可证

[MIT](LICENSE)
