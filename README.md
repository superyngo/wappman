# wappman

[English](#english) | [繁體中文](#繁體中文)

---

## English

### Overview

**wappman** is a user-level service manager for Linux and macOS. It manages multiple service lifecycles (start/stop/restart) with optional health checking (periodic process monitoring) and file watching (auto-restart on file changes). A Bash script that needs only Perl besides the standard tools, and on Linux inotify-tools for file watching.

### Features

- 🚀 **Service Lifecycle Management** - Start, stop, restart services with ease
- 🔍 **Health Monitoring** - Periodic process health checking with configurable intervals
- 👁️ **File Watching** - Auto-restart services when configuration files change
- 📊 **Status Reporting** - Real-time service status and uptime information
- 📝 **Logging** - Centralized logging, with log rotation on command (`log-rotate`)
- 🔄 **Crash Recovery** - Automatic restart on crashes with configurable retry limits
- 🎯 **Post-Start Validation** - Optional health check commands after service start
- 🔔 **Crash Notifications** - Execute custom commands when service crashes
- 📦 **Multi-Service Support** - Manage multiple services simultaneously

### Requirements

**macOS** has everything already. **Linux** needs:

- **Bash** 4.4+
- **Perl** 5 with its standard modules (preinstalled on most distributions, but not on all minimal ones)
- **ps** and **pkill** from procps (preinstalled on most distributions, but not in minimal container images)
- **inotify-tools** (only required if file watching is enabled)

#### Limits on macOS

- File watching checks the files each second, so a restart follows a change after 1 to 2 seconds instead of at once.
- `stop` ends the app and the processes it started, but not those that moved to a process group of their own.

#### Installing Dependencies

**Debian/Ubuntu:**

```bash
sudo apt install inotify-tools
```

**RHEL/CentOS/Fedora:**

```bash
sudo yum install inotify-tools
```

**Arch Linux:**

```bash
sudo pacman -S inotify-tools
```

### Installation

#### Method 1: Wenget

```bash
wenget install wappman
```

#### Method 2: Clone Repository

```bash
git clone https://github.com/superyngo/wappman.git
cd wappman
chmod +x wappman
```

#### Method 3: Download Release

Download the latest release from the [Releases](https://github.com/superyngo/wappman/releases) page and extract it:

```bash
tar -xzf wappman-linux-v*.tar.gz
cd wappman-v*/
chmod +x wappman
```

#### Optional: Add to PATH

```bash
# Create a symlink in your local bin directory
mkdir -p ~/.local/bin
ln -s "$(pwd)/wappman" ~/.local/bin/wappman

# Make sure ~/.local/bin is in your PATH
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
source ~/.bashrc
```

### Quick Start

1. **Create a service configuration:**

```bash
./wappman config myapp
```

This opens a configuration template. Edit the `APP_EXEC` field to point to your application:

```bash
APP_EXEC="/path/to/your/application"
APP_ARGS="--port 8080"
```

2. **Start the service:**

```bash
./wappman start myapp
```

3. **Check service status:**

```bash
./wappman status myapp
```

4. **View logs:**

```bash
./wappman log myapp
```

### Usage

```bash
./wappman <command> [SERVICE_NAME|all]
```

#### Available Commands

| Command                       | Description                                  |
| ----------------------------- | -------------------------------------------- |
| `list`                        | List all configured services                 |
| `config <name>`               | Create or edit service configuration         |
| `start <name\|all>`           | Start service(s)                             |
| `stop <name\|all>`            | Stop service(s)                              |
| `restart <name\|all>`         | Restart service(s)                           |
| `restart-app <name\|all>`     | Restart only the application (keep monitors) |
| `restart-monitor <name\|all>` | Restart only monitors (health/watcher)       |
| `status <name\|all>`          | Show service status                          |
| `log <name>`                  | View service logs (tail -f)                  |
| `log-rotate <name\|all>`      | Rotate and clean old logs                    |
| `clean <name\|all>`           | Clean state files                            |
| `del <name>`                  | Delete a service: config, logs and state files (asks first) |
| `--version`                   | Show the version of wappman                  |

### Configuration Options

Service configurations are stored in `~/.config/wappman/<SERVICE_NAME>.conf`. Here are the main configuration options:

#### Basic Settings

- `APP_EXEC` - **Required**. Path to your application executable
- `APP_ARGS` - Optional command-line arguments for your application
- `STATE_DIR` - Directory for state files (PID, locks, etc.)
- `MANAGER_LOG_FILE` - Path to wappman's log file
- `APP_LOG_FILE` - Path to application's log file (leave empty to merge with manager log)

#### Health Check Settings

- `HEALTH_CHECK_INTERVAL` - Health check interval in seconds (0 to disable)

#### File Watching Settings

- `WATCH_FILES` - Space-separated list of files to watch for changes
- `RESTART_FILE` - Special file that triggers restart when modified

#### Restart and Timeout Settings

- `RESTART_DELAY` - Delay before restart (seconds)
- `RESTART_MIN_INTERVAL` - Minimum interval between restarts (seconds). Within it, `restart-app` ends with an error and restarts nothing, and a changed watched file or restart file restarts the app once the interval has passed. An app that writes new content to its own watched file after every start is therefore restarted again and again
- `STOP_TIMEOUT` - Timeout for graceful stop before force kill (seconds). Stopping or restarting the app also ends every process it started, except one that creates its own session (`setsid`, a daemon)
- `RESTART_COMMAND` - Command executed before every restart (manual, health-check, or file-change triggered); failures only log a warning and do not block the restart. It may call wappman, but `restart-app` for its own service is refused

#### Crash Recovery Settings

- `SUCCESS_CHECK_COMMAND` - Command to validate successful start (e.g., `curl -f http://localhost:8080/health`)
- `SUCCESS_CHECK_DELAY` - Delay before running success check (seconds)
- `SUCCESS_CHECK_TIMEOUT` - Time limit for the success check (seconds, default: 30); reaching it counts as a failed check
- `CRASH_RESTART_MAX` - Maximum number of automatic restarts before the service is marked `crashed`. 0 means unlimited: wappman tries again at every health check, so this needs `HEALTH_CHECK_INTERVAL` above 0. Restarts you ask for, and file changes, start the count again
- `CRASH_RESET_AFTER` - The restart count goes back to 0 once a health check finds the application running for at least this long (seconds, default: 60)
- `CRASH_COMMAND` - Command to execute when the service is marked `crashed`. With `CRASH_RESTART_MAX=0` it runs once per outage, after the first failed restart

Hook commands run in their own shell: a variable or function defined in the config file is only visible to them after `export` (`export -f` for functions).

All hook commands (`SUCCESS_CHECK_COMMAND`, `CRASH_COMMAND`, `RESTART_COMMAND`) receive event context through environment variables:

- `WAPPMAN_EVENT_TIMESTAMP` - Event timestamp
- `WAPPMAN_EVENT_TIMESTAMP_UNIX` - Unix timestamp
- `WAPPMAN_EVENT_TYPE` - Event type (start, restart, success_check, crash)
- `WAPPMAN_EVENT_TRIGGER` - Trigger reason (manual, health_check, file_change, etc.)
- `WAPPMAN_SERVICE_NAME` - Service name
- `WAPPMAN_APP_EXEC` - Application executable path
- `WAPPMAN_STATE_DIR` - State directory
- `WAPPMAN_MANAGER_LOG` - Manager log path

#### Log Rotation

- `LOG_RETAIN_DAYS` - Number of days to retain logs (default: 7)

`log-rotate` copies each log and then empties it, so apps keep running. It needs free space for the copy, and lines written
in the instant between the two steps can be lost.

#### File Permissions

New config and log files can be read only by you (mode 600). Existing files keep their mode. wappman does not log `APP_ARGS`,
but every user on the machine can see the arguments of a running app with `ps`: keep passwords in a file that only the app
can read. What the app or a hook prints does go to the logs.

### Example Configuration

```bash
# myapp.conf
APP_EXEC="/usr/local/bin/myapp"
APP_ARGS="--port 8080 --config /etc/myapp/config.yaml"

# Enable health checks every 20 minutes
HEALTH_CHECK_INTERVAL=1200

# Watch config file for changes
WATCH_FILES="/etc/myapp/config.yaml"

# Wait 10 seconds after restart
RESTART_DELAY=10

# Validate service is responding
SUCCESS_CHECK_COMMAND='curl -f http://localhost:8080/health'
SUCCESS_CHECK_DELAY=15

# Send notification on crash
CRASH_COMMAND='curl -X POST https://hooks.slack.com/services/YOUR/WEBHOOK -d "{\"text\":\"myapp crashed\"}"'
CRASH_RESTART_MAX=5
```

### Service States

- **running** - Service is active and healthy
- **stopped** - Service is not running
- **restarting** - The last restart failed; wappman tries again at the next health check (`CRASH_RESTART_MAX=0`)
- **crashed** - Service has crashed and exceeded restart limit

### Directory Structure

```
wappman/
├── wappman              # Main entry point (argument parsing: command + SERVICE_NAME, service name validation, all loop, interactive prompt)
└── lib/
    ├── app.sh          # Application lifecycle (start/stop/restart_app, etc.)
    ├── commands.sh     # CLI command implementations (cmd_start, cmd_stop, cmd_status, cmd_list, cmd_config, cmd_status_all, etc.)
    ├── config.sh       # Configuration management (load_config, create_config_template, preflight_check)
    ├── health.sh       # Health checker (start_health_checker)
    ├── hooks.sh        # Post-start and crash hooks (execute_post_start_command, execute_crash_command)
    ├── log.sh          # Logging utilities (log)
    ├── state.sh        # State management (init_state_dir, with_lock, read_state, write_state)
    ├── status.sh       # Status utilities (is_running, live_pid, get_uptime)
    └── watcher.sh      # File watcher (build_watch_paths, start_inotify_watcher)
```

### License

MIT License - See LICENSE file for details

### Contributing

Contributions are welcome! Please feel free to submit a Pull Request.

---

## 繁體中文

### 概述

**wappman** 是一個用於 Linux 與 macOS 的用戶級別服務管理器。它可以管理多個服務的生命週期（啟動/停止/重啟），並提供可選的健康檢查（定期進程監控）和文件監視（文件變更時自動重啟）功能。以 Bash 腳本寫成，除系統標準工具外只需要 Perl；在 Linux 上，文件監視功能另需 inotify-tools。

### 功能特性

- 🚀 **服務生命週期管理** - 輕鬆啟動、停止、重啟服務
- 🔍 **健康監控** - 可配置間隔的定期進程健康檢查
- 👁️ **文件監視** - 配置文件變更時自動重啟服務
- 📊 **狀態報告** - 實時服務狀態和運行時間信息
- 📝 **日誌記錄** - 集中式日誌記錄，可用 `log-rotate` 命令輪替日誌
- 🔄 **崩潰恢復** - 崩潰時自動重啟，可配置重試限制
- 🎯 **啟動後驗證** - 服務啟動後可選的健康檢查命令
- 🔔 **崩潰通知** - 服務崩潰時執行自定義命令
- 📦 **多服務支持** - 同時管理多個服務

### 系統需求

**macOS** 已內建所需的一切。**Linux** 需要：

- **Bash** 4.4+
- **Perl** 5 及其標準模組（多數發行版已預裝，但部分精簡版沒有）
- **ps** 與 **pkill**，來自 procps（多數發行版已預裝，但精簡的容器映像檔沒有）
- **inotify-tools**（僅在啟用文件監視時需要）

#### macOS 上的限制

- 文件監視為每秒檢查一次，因此變更後 1 至 2 秒才會重啟，而非立即重啟。
- `stop` 會結束應用程式及其啟動的進程，但不包括自行移到其他進程組的進程。

#### 安裝依賴

**Debian/Ubuntu:**

```bash
sudo apt install inotify-tools
```

**RHEL/CentOS/Fedora:**

```bash
sudo yum install inotify-tools
```

**Arch Linux:**

```bash
sudo pacman -S inotify-tools
```

### 安裝方式

#### 方法一：Wenget

```bash
wenget install wappman
```

#### 方法二：克隆倉庫

```bash
git clone https://github.com/superyngo/wappman.git
cd wappman
chmod +x wappman
```

#### 方法三：下載發布版本

從 [Releases](https://github.com/superyngo/wappman/releases) 頁面下載最新版本並解壓：

```bash
tar -xzf wappman-linux-v*.tar.gz
cd wappman-v*/
chmod +x wappman
```

#### 可選：添加到 PATH

```bash
# 在本地 bin 目錄創建符號鏈接
mkdir -p ~/.local/bin
ln -s "$(pwd)/wappman" ~/.local/bin/wappman

# 確保 ~/.local/bin 在 PATH 中
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
source ~/.bashrc
```

### 快速開始

1. **創建服務配置：**

```bash
./wappman config myapp
```

這會打開一個配置模板。編輯 `APP_EXEC` 字段指向你的應用程序：

```bash
APP_EXEC="/path/to/your/application"
APP_ARGS="--port 8080"
```

2. **啟動服務：**

```bash
./wappman start myapp
```

3. **檢查服務狀態：**

```bash
./wappman status myapp
```

4. **查看日誌：**

```bash
./wappman log myapp
```

### 使用方法

```bash
./wappman <命令> [服務名稱|all]
```

#### 可用命令

| 命令                          | 說明                            |
| ----------------------------- | ------------------------------- |
| `list`                        | 列出所有已配置的服務            |
| `config <名稱>`               | 創建或編輯服務配置              |
| `start <名稱\|all>`           | 啟動服務                        |
| `stop <名稱\|all>`            | 停止服務                        |
| `restart <名稱\|all>`         | 重啟服務                        |
| `restart-app <名稱\|all>`     | 僅重啟應用程序（保持監控）      |
| `restart-monitor <名稱\|all>` | 僅重啟監控（健康檢查/文件監視） |
| `status <名稱\|all>`          | 顯示服務狀態                    |
| `log <名稱>`                  | 查看服務日誌（tail -f）         |
| `log-rotate <名稱\|all>`      | 輪替和清理舊日誌                |
| `clean <名稱\|all>`           | 清理狀態文件                    |
| `del <名稱>`                  | 刪除服務：配置、日誌與狀態文件（會先詢問） |
| `--version`                   | 顯示 wappman 的版本             |

### 配置選項

服務配置存儲在 `~/.config/wappman/<服務名稱>.conf`。以下是主要配置選項：

#### 基本設定

- `APP_EXEC` - **必填**。應用程序可執行文件路徑
- `APP_ARGS` - 應用程序的可選命令行參數
- `STATE_DIR` - 狀態文件目錄（PID、鎖文件等）
- `MANAGER_LOG_FILE` - wappman 日誌文件路徑
- `APP_LOG_FILE` - 應用程序日誌文件路徑（留空則與管理器日誌合併）

#### 健康檢查設定

- `HEALTH_CHECK_INTERVAL` - 健康檢查間隔（秒，0 表示禁用）

#### 文件監視設定

- `WATCH_FILES` - 要監視變更的文件列表（空格分隔）
- `RESTART_FILE` - 修改時觸發重啟的特殊文件

#### 重啟和超時設定

- `RESTART_DELAY` - 重啟前延遲（秒）
- `RESTART_MIN_INTERVAL` - 兩次重啟之間的最小間隔（秒）。在此間隔內執行 `restart-app` 會回報錯誤，不會重啟；監視的文件或觸發文件若有變更，則會等間隔過後再重啟。因此，若應用程式每次啟動後都會在自己被監視的文件寫入新內容，就會不斷重啟
- `STOP_TIMEOUT` - 優雅停止的超時時間，超時後強制終止（秒）。停止或重啟應用程式時，也會結束它啟動的所有程序，但自行建立 session 的程序除外（`setsid`、daemon）
- `RESTART_COMMAND` - 每次重啟前（手動重啟、健康檢查重啟、文件變更重啟）執行的命令；執行失敗僅記錄警告，不影響重啟流程。命令中可以呼叫 wappman，但對自己的服務執行 `restart-app` 會被拒絕

#### 崩潰恢復設定

- `SUCCESS_CHECK_COMMAND` - 驗證成功啟動的命令（例如：`curl -f http://localhost:8080/health`）
- `SUCCESS_CHECK_DELAY` - 運行成功檢查前的延遲（秒）
- `SUCCESS_CHECK_TIMEOUT` - 成功檢查的時間限制（秒，默認：30），超時視為檢查失敗
- `CRASH_RESTART_MAX` - 服務被標記為 `crashed` 之前的最大自動重啟次數。0 表示無限制：wappman 會在每次健康檢查時再試一次，因此 `HEALTH_CHECK_INTERVAL` 必須大於 0。手動重啟與文件變更重啟會重新計數
- `CRASH_RESET_AFTER` - 健康檢查發現應用程序已持續運行至少這麼久後，將重啟次數歸零（秒，默認：60）
- `CRASH_COMMAND` - 服務被標記為 `crashed` 時執行的命令。`CRASH_RESTART_MAX=0` 時，每次故障在首次重啟失敗後執行一次

Hook 命令在獨立的 shell 中執行：設定檔中自訂的變數或函式需先 `export`（函式用 `export -f`）才能使用。

所有 hook 命令（`SUCCESS_CHECK_COMMAND`、`CRASH_COMMAND`、`RESTART_COMMAND`）都可以透過環境變數存取事件上下文：

- `WAPPMAN_EVENT_TIMESTAMP` - 事件時間戳
- `WAPPMAN_EVENT_TIMESTAMP_UNIX` - Unix 時間戳
- `WAPPMAN_EVENT_TYPE` - 事件類型（start, restart, success_check, crash）
- `WAPPMAN_EVENT_TRIGGER` - 觸發原因（manual, health_check, file_change 等）
- `WAPPMAN_SERVICE_NAME` - 服務名稱
- `WAPPMAN_APP_EXEC` - 應用程式路徑
- `WAPPMAN_STATE_DIR` - 狀態目錄
- `WAPPMAN_MANAGER_LOG` - Manager 日誌路徑

#### 日誌輪替

- `LOG_RETAIN_DAYS` - 日誌保留天數（默認：7）

`log-rotate` 會先複製日誌再清空原檔，應用程序不需重啟。磁碟需有足夠空間存放副本，且兩個步驟之間那一瞬間寫入的內容可能遺失。

#### 檔案權限

新建的配置和日誌檔案只有你自己能讀取（權限 600），現有檔案的權限不變。wappman 不會把 `APP_ARGS` 寫進日誌，但同一台機器的所有使用者都能用 `ps` 看到執行中應用程序的參數，因此密碼請放在只有應用程序能讀取的檔案。應用程序和 hook 輸出的內容仍會寫進日誌。

### 配置示例

```bash
# myapp.conf
APP_EXEC="/usr/local/bin/myapp"
APP_ARGS="--port 8080 --config /etc/myapp/config.yaml"

# 每 20 分鐘進行健康檢查
HEALTH_CHECK_INTERVAL=1200

# 監視配置文件變更
WATCH_FILES="/etc/myapp/config.yaml"

# 重啟後等待 10 秒
RESTART_DELAY=10

# 驗證服務是否響應
SUCCESS_CHECK_COMMAND='curl -f http://localhost:8080/health'
SUCCESS_CHECK_DELAY=15

# 崩潰時發送通知
CRASH_COMMAND='curl -X POST https://hooks.slack.com/services/YOUR/WEBHOOK -d "{\"text\":\"myapp 崩潰了\"}"'
CRASH_RESTART_MAX=5
```

### 服務狀態

- **running** - 服務正在運行且健康
- **stopped** - 服務未運行
- **restarting** - 上次重啟失敗，wappman 會在下次健康檢查時再試一次（`CRASH_RESTART_MAX=0`）
- **crashed** - 服務已崩潰並超過重啟限制

### 目錄結構

```
wappman/
├── wappman              # 主入口點（參數解析：command + SERVICE_NAME、服務名驗證、all 迴圈、互動提示）
└── lib/
    ├── app.sh          # 應用程序生命週期 (start/stop/restart_app 等)
    ├── commands.sh     # CLI 命令實現 (cmd_start, cmd_stop, cmd_status, cmd_list, cmd_config, cmd_status_all 等)
    ├── config.sh       # 配置管理 (load_config, create_config_template, preflight_check)
    ├── health.sh       # 健康檢查器 (start_health_checker)
    ├── hooks.sh        # 啟動後和崩潰鉤子 (execute_post_start_command, execute_crash_command)
    ├── log.sh          # 日誌工具 (log)
    ├── state.sh        # 狀態管理 (init_state_dir, with_lock, read_state, write_state)
    ├── status.sh       # 狀態工具 (is_running, live_pid, get_uptime)
    └── watcher.sh      # 文件監視器 (build_watch_paths, start_inotify_watcher)
```

### 授權協議

MIT License - 詳見 LICENSE 文件

### 貢獻

歡迎貢獻！請隨時提交 Pull Request。
