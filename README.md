# Codex custom endpoint installer

Configure Codex or install FVCodex with a custom endpoint. For most users, use the simple Windows commands below; the original Codex app is not removed.

## Quick start

### Windows

Run the installer from the repository folder:

```bat
install-fvcodex.bat
```

To configure the terminal/desktop Codex endpoint directly:

```bat
codex_install.bat
```

To remove selected components later:

```bat
uninstall-fvcodex.bat
```

For the terminal/Codex configuration instead, run:

```bat
codex_uninstall.bat
```

The uninstaller scans first, shows what it found, and lets you select components. Backup is **off by default**; answer Yes when prompted, or use `-Backup`:

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall-fvcodex.ps1 -Backup
```

The backup option creates an additional safety copy before deleting/restoring selected files. It does not disable the original backups required to restore a direct MSIX patch or the original Codex configuration.

For the terminal/Codex installer directly, use the equivalent PowerShell switch:

```powershell
powershell -ExecutionPolicy Bypass -File .\codex_uninstall.ps1 -Backup
```

### Linux/macOS

```bash
./codex_install.sh
./codex_uninstall.sh
```

Use `./codex_uninstall.sh --backup` to save changed files before restoring the original state. Without that flag, no extra safety copy is created.

## What this project does

- `custom-endpoint`: use the bundled local model catalog and a custom endpoint.
- `account`: use the native Codex catalog, keep `requires_openai_auth = true`, and configure a custom endpoint shape.
- FVCodex portable: a separate patched desktop copy with optional shared or isolated history/configuration.

The original Codex MSIX/package remains installed. Read the detailed sections below only when you need advanced options, VS Code patching, direct MSIX mode, or CI/CD packaging.

## CI/CD and releases

The repository includes GitHub Actions for:

- syntax checks for PowerShell and JavaScript on Windows;
- Bash syntax checks on Ubuntu;
- automatic source ZIP packaging and GitHub Release creation when a `v*` tag is pushed.

Create a release with:

```bash
git add .
git commit -m "Prepare release"
git tag v1.0.0
git push origin main --tags
```

The first release format is intentionally a ZIP because the installers still need the official Codex MSIX, Node.js, and Windows permissions at runtime. A self-contained `codex_install.exe` can be added later as a thin bootstrapper that checks/installs Node.js, downloads or extracts the repository payload, and launches the PowerShell installer. It should not embed API keys or silently modify the original Codex profile.

## FVCodex desktop and VS Code integration

The repository also contains the FVCodex installer for the installed Codex desktop app and its VS Code extension. It is separate from the existing `newllm` endpoint installer and uses the shared OAIC configuration file:

```text
%APPDATA%\oaic-usage\config.json
```

The desktop source is always detected from the currently installed Codex MSIX. The original MSIX package is not removed.

### Install FVCodex (recommended portable mode)

Run from this directory in PowerShell:

```powershell
powershell -ExecutionPolicy Bypass -File .\install-fvcodex.ps1
```

This creates a patched copy under `%LOCALAPPDATA%\FVCodex\portable` and creates the shortcut **FVCodex**. The installer asks whether VS Code should be patched; choosing No leaves VS Code untouched. The portable copy is rebuilt from the current installed MSIX version, so running the installer again after a Codex update refreshes it.

The installer records its own installer version, the source Codex version, and the detected components in `%APPDATA%\FVCodex\install-state.json`. After the language selection, it scans for an existing installation. If one is found, it shows the installed components and offers:

- **Reinstall**: rebuild/reset the selected installation from the current Codex MSIX.
- **Update**: keep the installation flow, refresh FVCodex from the current source, and allow the endpoint, API key, model, reasoning effort, profile, and VS Code choice to be changed.

Because a Codex Store update replaces the MSIX that the portable copy was built from, FVCodex can silently go stale: it keeps an older renderer and misses the newer client's fixes. Both `codex_install.ps1` and `install-fvcodex.ps1` compare the recorded build against the Codex version actually installed (and check that the portable `app.asar` still carries the patches). When they differ, the status line reports the installed build against the current one, the action defaults to **Update**, and the endpoint, model and reasoning-effort prompts default to the saved values so you can keep them with Enter and only re-enter what changed. The API key is reused from `CODEX_API_KEY` unless you type a new one.

The underlying check is available as a machine-readable command, which the PowerShell scripts call and which you can also run directly:

```powershell
node .\fvcodex-patch.js --status
```

It prints one JSON object with `msixVersion`, `installedVersion`, `outdated`, `outdatedReason`, `asarPatched`, `mode`, `baseUrl`, `model`, `effort` and `apiKeyConfigured`.

The same actions can be selected non-interactively with `-Update` or `-Reinstall`:

```powershell
powershell -ExecutionPolicy Bypass -File .\install-fvcodex.ps1 -Update -NoLaunch
powershell -ExecutionPolicy Bypass -File .\install-fvcodex.ps1 -Reinstall -NoLaunch
```

For account mode, the installer also asks whether FVCodex should share or isolate its profile:

- `shared`: uses the normal Codex configuration/history locations and the shared OAIC file.
- `isolated`: uses `%LOCALAPPDATA%\FVCodex\profile\codex-home`, `user-data`, and `oaic-usage\config.json`. It uses the custom endpoint while retaining `requires_openai_auth = true`, and does not change the original Codex profile.

The interactive setup asks for endpoint, API key, model, and reasoning effort. The original Codex MSIX is not removed.

Useful options:

```powershell
# Do not launch the portable app after installation
powershell -ExecutionPolicy Bypass -File .\install-fvcodex.ps1 -NoLaunch

# Configure the shared OAIC endpoint/key explicitly
powershell -ExecutionPolicy Bypass -File .\install-fvcodex.ps1 -BaseUrl https://codex.finnvnoi.top -ApiKey YOUR_KEY

# Explicit custom-endpoint mode
powershell -ExecutionPolicy Bypass -File .\install-fvcodex.ps1 -ConfigMode custom-endpoint -Profile shared -NoLaunch

# Skip VS Code patching
powershell -ExecutionPolicy Bypass -File .\install-fvcodex.ps1 -NoVSCode

# Explicit isolated account profile
powershell -ExecutionPolicy Bypass -File .\install-fvcodex.ps1 -ConfigMode account -Profile isolated -NoLaunch

# Optional advanced mode: patch the installed MSIX directly (Administrator required)
powershell -ExecutionPolicy Bypass -File .\install-fvcodex.ps1 -Mode direct
```

Direct mode stores the original `app.asar` and executable under `%APPDATA%\FVCodex\backups`. It does not delete the MSIX, manifest, profile, login data, or update registration. A later Windows app update can replace the patched files; run the installer again to patch the new version.

### Uninstall FVCodex

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall-fvcodex.ps1
```

Uninstall first scans the device for detected portable, isolated-profile, direct-MSIX, VS Code, OAIC, and Codex endpoint components. It then accepts comma-separated component numbers or `all`; only selected components are removed/restored. Unselected original Codex configuration is not touched. It restores the direct MSIX backup when direct mode was used and restores VS Code files from `.codex-unblock.bak` files.

The shared OAIC file is shown as a selectable component. To preselect a component in the FVCodex wrapper, use its numeric selection (for example `5` for shared OAIC):

```powershell
powershell -ExecutionPolicy Bypass -File .\uninstall-fvcodex.ps1 -Selection 5
```

The uninstaller never removes the original MSIX package. Close Codex and VS Code before install/uninstall when possible.

### Configure FVCodex / newllm

`fvcodex_config.bat` configures the **account/native-catalog** flow. It is not the `custom-endpoint` flow: it does not write `model_catalog_json`, keeps `requires_openai_auth = true`, and updates the shared FVCodex/newllm configuration:

```bat
fvcodex_config.bat
```

The script can prompt for the base URL, API key, model, and reasoning effort. It updates `%USERPROFILE%\.codex\config.toml`, user environment variables, `%APPDATA%\oaic-usage\config.json`, and the VS Code Codex extension for account mode:

```powershell
# Fully specified, no prompts
powershell -ExecutionPolicy Bypass -File .\fvcodex_config.ps1 `
  -BaseUrl https://codex.finnvnoi.top `
  -ApiKey YOUR_KEY `
  -Model gpt-5.6-sol `
  -Effort xhigh
```

Close and reopen FVCodex after changing the configuration. The API key is not printed by the configuration script.

### OAIC usage with newer accounts

Some newer account/menu versions no longer render the native `Usage remaining` menu item. The OAIC addon now uses that item when available and falls back to the account menu's `Help`/last menu entry as an injection anchor. OAIC usage is independent of the native Usage remaining feature; it calls the configured `/v1/usage` endpoint through the desktop main process.

After updating the addon, reinstall portable FVCodex so the new preload is embedded:

```powershell
powershell -ExecutionPolicy Bypass -File .\install-fvcodex.ps1 -NoLaunch
```

Then fully close any old FVCodex processes and reopen it. If the account menu is already open, close and reopen the profile menu. Verify the addon/config with:

```powershell
node .\fvcodex-patch.js --doctor
Get-Content "$env:APPDATA\oaic-usage\config.json"
```


## Existing newllm endpoint installer

Cross-platform installers for configuring a FinnVnoi Codex endpoint in one of two modes:

- `custom-endpoint`: the current behavior, with no ChatGPT/Codex login requirement and the bundled local model catalog.
- `account`: the same endpoint, API key, model, and reasoning prompts, uses the native model catalog, and does not require a login check during installation. During an interactive Windows install, it additionally asks whether to install **FVCodex**: a portable Codex desktop build with stronger OpenAI-compatible support that leaves the original Codex app untouched. Choosing No preserves the existing account-mode flow.

- Windows: `codex_install.ps1` / `codex_uninstall.ps1`
- Linux and macOS, including Bash, Zsh, and Fish: `codex_install.sh` / `codex_uninstall.sh`
- Bundled catalog: `legacy_direct_model_catalog.json`
  - Includes `gpt-6.3-astra`, `gpt-6.2-astra`, `gpt-6.2-sol`, the earlier `gpt-6*` / `gpt-5.6-*` models and `gpt-5.5`.
  - Every `gpt-*` entry offers Fast mode (`priority` tier, 1.5x speed, increased usage) and the thinking levels `low`, `medium`, `high`, `xhigh`, `max`, `ultra` (`gpt-6.1-terra` also keeps `none`).
  - The Fast and thinking entries are client-side declarations that make Codex show those options; whether the upstream account honours them is up to the endpoint.

The default values match the repository owner's setup:

| Setting | Default |
| --- | --- |
| Endpoint | `https://codex.finnvnoi.top/backend-api/codex` |
| Model | `gpt-5.6-sol` |
| Reasoning effort | `xhigh` |
| Provider | `codex` |
| API key variable | `CODEX_API_KEY` |

The portable build is copied from the installed official Codex MSIX. If it is missing and FVCodex is selected, Windows installs can offer to install the official **ChatGPT/Codex desktop app** automatically through `winget` using the Microsoft Store package `9PLM9XGG6VKS`; if that does not complete, the Microsoft Store page is opened for manual completion. The installer waits for confirmation and verifies the MSIX before continuing. Non-interactive mode does not launch a store UI and instead reports that the MSIX must be installed first.

In `custom-endpoint` mode, after all values are entered the installer always checks for running `ChatGPT`/`Codex` processes. If any are found, it warns that they will be closed, waits for a key press, and terminates them before writing the Codex configuration. `custom-endpoint` never patches the VS Code extension.

Windows saves the variables in the persistent User environment. Linux and macOS automatically load them in every new terminal through the selected shell profile. A running installer process cannot modify the environment of the parent shell that launched it, so the optional `source` command is only needed once for the terminal that was already open during installation.

## English

### Download

```bash
git clone https://github.com/FinnVnoi/newllm.git
cd newllm
```

SSH users can clone with:

```bash
git clone git@github.com:FinnVnoi/newllm.git
cd newllm
```

### Windows

Run PowerShell in the repository directory:

```powershell
powershell -ExecutionPolicy Bypass -File .\codex_install.ps1
```

The installer first asks for a mode, then prompts for endpoint, API key, model, and reasoning effort. Press Enter to use the defaults shown in the prompt. In `custom-endpoint`, an unknown model also gets a display-name prompt and is added to the installed catalog. In interactive Windows `account` mode, the installer additionally asks whether to install FVCodex portable. If Yes, it closes Codex only after confirmation, copies and patches a separate portable build, and creates the **FVCodex** Desktop shortcut; the original Codex MSIX remains untouched. If No, the existing account-mode flow is unchanged.

If FVCodex is already installed, the status report and its update menu appear only after you have answered Yes to that FVCodex question, so a user who does not want FVCodex never sees them. The report shows the build it was made from, the Codex version installed now, and whether the patches are still applied, then offers to update, rebuild from scratch, or leave it alone. An update switches the run to `account` mode when needed and defaults the endpoint, model and reasoning-effort prompts to the saved values, so a Codex Store update is recovered by accepting the defaults; the API key is reused from `CODEX_API_KEY` unless a new one is typed. The endpoint prompt shows the saved URL with its `/backend-api/codex` path, because that is the URL the client actually calls. A non-interactive run updates automatically only when the build is stale, and skips otherwise.

The endpoint is stored as a bare origin (`https://codex.finnvnoi.top`) but prompts as the full `https://codex.finnvnoi.top/backend-api/codex`; entering either form is accepted and normalized.

Select a mode explicitly when scripting:

```powershell
powershell -ExecutionPolicy Bypass -File .\codex_install.ps1 -Mode custom-endpoint
powershell -ExecutionPolicy Bypass -File .\codex_install.ps1 -Mode account
# Account mode plus FVCodex portable, without the interactive Yes/No prompt
powershell -ExecutionPolicy Bypass -File .\codex_install.ps1 -Mode account -FVCodex
```

Use `-Doctor` to check the active mode, config, and environment:

```powershell
powershell -ExecutionPolicy Bypass -File .\codex_install.ps1 -Doctor
```

Uninstall and restore the original state:

```powershell
powershell -ExecutionPolicy Bypass -File .\codex_uninstall.ps1
```

For unattended installation, set `CODEX_API_KEY` first and run:

```powershell
powershell -ExecutionPolicy Bypass -File .\codex_install.ps1 -NonInteractive -Mode custom-endpoint
```

Non-interactive installation requires an explicit mode:

```powershell
powershell -ExecutionPolicy Bypass -File .\codex_install.ps1 -NonInteractive -Mode account
```

### Linux

```bash
chmod +x codex_install.sh codex_uninstall.sh
./codex_install.sh
```

The installer asks for the mode and then updates `~/.codex`. It adds a small managed source block to `~/.bashrc`. It uses `~/.zshrc` for Zsh, `~/.config/fish/conf.d/codex-custom-endpoint.fish` for Fish, and `~/.profile` for another POSIX shell. Every terminal opened after installation loads the variables automatically.

To select a mode explicitly:

```bash
./codex_install.sh --mode custom-endpoint
./codex_install.sh --mode account
```

`account` mode does not require a login check during installation. It still asks for and stores the configured endpoint and `CODEX_API_KEY`, but does not enable the local catalog override. The generated provider keeps `requires_openai_auth = true` exactly as shown below, so the Codex runtime may still use native authentication when making requests.

Only if you want to keep using the terminal that was already open during installation, run this once:

```bash
source ~/.codex/codex_custom_endpoint.env
```

Uninstall:

```bash
./codex_uninstall.sh
```

### macOS

```bash
chmod +x codex_install.sh codex_uninstall.sh
./codex_install.sh
```

The default macOS shell is usually Zsh, so the installer adds its managed source block to `~/.zshrc`. When Bash is the active shell, it uses `~/.bash_profile`. Every terminal opened after installation loads the variables automatically.

Only if you want to keep using the terminal that was already open during installation, run this once:

```bash
source ~/.codex/codex_custom_endpoint.env
```

Uninstall:

```bash
./codex_uninstall.sh
```

For unattended Linux or macOS installation:

```bash
export CODEX_API_KEY='your-api-key'
./codex_install.sh --non-interactive --mode custom-endpoint
```

Non-interactive mode requires `--mode account` or `--mode custom-endpoint`.

If Codex reports `invalid_api_key`, run:

```bash
./codex_install.sh --doctor
```

The diagnostic detects the installed mode. It checks the native-catalog provider configuration in `account` mode, checks the local catalog provider in `custom-endpoint` mode, and reports whether the key is loaded without printing it. If all checks pass but the endpoint still reports `invalid_api_key`, close and reopen Codex, then restart the device if needed; rerun the installer only if the issue persists. On Arch Linux with Fish, rerun the latest installer once so it can migrate the managed block from `.profile` to Fish's `conf.d` directory.

### What the installer changes

The installer configures these user-level Codex values:

```toml
model = "gpt-5.6-sol"
model_provider = "codex"
model_reasoning_effort = "xhigh"
model_catalog_json = "/absolute/path/to/.codex/legacy_direct_model_catalog.json"

[model_providers.codex]
name = "openai"
base_url = "https://codex.finnvnoi.top/backend-api/codex"
env_key = "CODEX_API_KEY"
wire_api = "responses"
supports_standalone_web_search = true
request_max_retries = 6
stream_max_retries = 10
stream_idle_timeout_ms = 600000
```

`account` mode writes the following provider shape instead. The endpoint, API key variable, model, and reasoning effort are still selected by the installer:

```toml
model = "gpt-5.6-sol"
model_reasoning_effort = "xhigh"
model_provider = "codex"

[model_providers.codex]
name = "openai"
base_url = "https://codex.finnvnoi.top/backend-api/codex"
env_key = "CODEX_API_KEY"
wire_api = "responses"
supports_standalone_web_search = true
supports_websockets = false
requires_openai_auth = true
request_max_retries = 6
stream_max_retries = 10
stream_idle_timeout_ms = 600000

[features]
api_key_model_discovery = false
```

`request_max_retries`, `stream_max_retries` and `stream_idle_timeout_ms` are written in both modes. They make Codex retry a dropped stream more times and wait up to 10 minutes of silence before giving up, which reduces the `Reconnecting n/5` / `stream closed before response.completed` errors on long or slow turns. They do not fix a gateway that is slow or cuts connections; check the reverse proxy for that.

The provider capability allows Codex to use a compatible standalone web-search endpoint. To request live search explicitly, also set `web_search = "live"` in the top-level config. The provider, selected model, runtime, and workspace policy must support the feature.

**Fetching the model list (account mode).** The installer asks `Fetch the model list from the API? [y/N]` (default No). With **No**, `model_catalog_url` is not written and `[features] api_key_model_discovery = false`, so Codex uses its own native catalog. With **Yes**, it writes `model_catalog_url = "<endpoint>/models"` under `[model_providers.codex]` and `api_key_model_discovery = true`, so Codex reads the model list from the endpoint, and then asks `Context window override`. Enter a number such as `200000` to write a top-level `model_context_window = 200000`; leave it blank to write nothing and keep the value the endpoint reports (for example 272000 for `gpt-5.6-sol`, 128000 for the `gpt-6.*` models on `codex.finnvnoi.top`). A blank answer never overwrites a `model_context_window` you set by hand. Codex clamps the value to the model's `max_context_window`, so a number above what the endpoint allows has no effect. Scripted: `--fetch-models [--context-window N]` (`-FetchModels [-ContextWindow N]` on Windows); `--context-window` requires `--fetch-models`, and neither applies to `custom-endpoint`. Re-running without fetching removes the generated `model_catalog_url` again.

This mode does not set `model_catalog_json`, so model discovery uses the native Codex catalog. `requires_openai_auth = true` means an active native Codex/OpenAI login is required. Available models and features still depend on the account and rollout.

If the ChatGPT account or workspace reaches its Codex usage limit, the native account session can be paused. This installer does not provide an automatic quota fallback: with `requires_openai_auth = true`, Codex ignores `env_key`. To continue with API-key or gateway usage, switch to `custom-endpoint` and enter a key accepted by the endpoint; that mode uses the local catalog and the endpoint's own quota.

It also persists:

- `CODEX_BASE_URL`
- `CODEX_API_KEY`
- `CODEX_MODEL`
- `CODEX_REASONING_EFFORT`

Windows stores them as User environment variables. Linux and macOS store them in `~/.codex/codex_custom_endpoint.env` with file mode `600`, then source that file from the selected shell profile.

The first installation backs up the original config, target catalog, environment data, and related state. Re-running the installer keeps the original backup. Uninstall restores the original files; an additional safety copy is created only when `-Backup`, `--backup`, or the interactive Yes choice is used.

After installing on Windows, close all running Codex applications and reopen them. After installing on Linux or macOS, restart your device. Restart Codex after uninstalling.

## Tiếng Việt

### Tải repository

```bash
git clone https://github.com/FinnVnoi/newllm.git
cd newllm
```

Nếu đã cấu hình SSH:

```bash
git clone git@github.com:FinnVnoi/newllm.git
cd newllm
```

### Windows

Mở PowerShell tại thư mục repository và chạy:

```powershell
powershell -ExecutionPolicy Bypass -File .\codex_install.ps1
```

Installer sẽ hỏi mode trước, sau đó yêu cầu nhập endpoint, API key, model và reasoning effort. Nhấn Enter để dùng giá trị mặc định hiển thị trên màn hình. `custom-endpoint` giữ hành vi hiện tại; `account` dùng catalog native và không kiểm tra đăng nhập khi cài đặt. Ở `custom-endpoint`, model mới vẫn được hỏi tên hiển thị và thêm vào catalog cài đặt.

Chọn mode rõ ràng:

```powershell
powershell -ExecutionPolicy Bypass -File .\codex_install.ps1 -Mode custom-endpoint
powershell -ExecutionPolicy Bypass -File .\codex_install.ps1 -Mode account
```

Mode `account` không kiểm tra đăng nhập khi cài đặt. Dùng `-Doctor` để kiểm tra mode, config và môi trường. Provider vẫn giữ `requires_openai_auth = true` theo đúng format bên dưới, nên Codex runtime có thể vẫn cần native authentication khi gửi request.

Gỡ cài đặt và khôi phục trạng thái ban đầu:

```powershell
powershell -ExecutionPolicy Bypass -File .\codex_uninstall.ps1
```

Cài đặt không tương tác:

```powershell
$env:CODEX_API_KEY = 'api-key-cua-ban'
powershell -ExecutionPolicy Bypass -File .\codex_install.ps1 -NonInteractive -Mode custom-endpoint
```

Non-interactive bắt buộc phải có `-Mode account` hoặc `-Mode custom-endpoint`.

### Linux

```bash
chmod +x codex_install.sh codex_uninstall.sh
./codex_install.sh
```

Chọn mode rõ ràng bằng `./codex_install.sh --mode custom-endpoint` hoặc `./codex_install.sh --mode account`. Mode `account` vẫn hỏi và lưu endpoint cùng `CODEX_API_KEY`, không bật catalog local và không kiểm tra login khi cài đặt.

Installer cập nhật `~/.codex` và thêm một block có đánh dấu vào `~/.bashrc`. Với Zsh, installer dùng `~/.zshrc`; với Fish, installer dùng `~/.config/fish/conf.d/codex-custom-endpoint.fish`; với shell POSIX khác, installer dùng `~/.profile`. Mọi terminal mở sau khi cài đặt sẽ tự động có các biến này.

Chỉ khi muốn tiếp tục dùng ngay terminal đã mở trong lúc cài, hãy chạy lệnh sau một lần:

```bash
source ~/.codex/codex_custom_endpoint.env
```

Gỡ cài đặt:

```bash
./codex_uninstall.sh
```

### macOS

```bash
chmod +x codex_install.sh codex_uninstall.sh
./codex_install.sh
```

macOS thường dùng Zsh nên installer thêm block vào `~/.zshrc`. Nếu shell hiện tại là Bash, installer dùng `~/.bash_profile`. Mọi terminal mở sau khi cài đặt sẽ tự động có các biến này.

Chỉ khi muốn tiếp tục dùng ngay terminal đã mở trong lúc cài, hãy chạy lệnh sau một lần:

```bash
source ~/.codex/codex_custom_endpoint.env
```

Gỡ cài đặt:

```bash
./codex_uninstall.sh
```

Cài đặt không tương tác trên Linux hoặc macOS:

```bash
export CODEX_API_KEY='api-key-cua-ban'
./codex_install.sh --non-interactive --mode custom-endpoint
```

Non-interactive bắt buộc phải có `--mode account` hoặc `--mode custom-endpoint`.

Nếu Codex báo `invalid_api_key`, hãy chạy:

```bash
./codex_install.sh --doctor
```

Chế độ chẩn đoán tự nhận mode đã cài. Nó kiểm tra provider/catalog native ở mode `account`, kiểm tra provider/catalog local ở mode `custom-endpoint` và chỉ hiển thị số ký tự key, không in key. Nếu mọi kiểm tra đều ổn nhưng vẫn gặp `invalid_api_key`, hãy đóng mở lại Codex rồi khởi động lại thiết bị; chỉ chạy lại installer nếu lỗi vẫn còn. Trên Arch Linux dùng Fish, hãy chạy lại installer mới một lần để managed block được chuyển từ `.profile` sang thư mục `conf.d` của Fish.

### Installer thay đổi những gì

Installer cập nhật cấu hình Codex ở cấp người dùng:

```toml
model = "gpt-5.6-sol"
model_provider = "codex"
model_reasoning_effort = "xhigh"
model_catalog_json = "/duong-dan-tuyet-doi/.codex/legacy_direct_model_catalog.json"

[model_providers.codex]
name = "openai"
base_url = "https://codex.finnvnoi.top/backend-api/codex"
env_key = "CODEX_API_KEY"
wire_api = "responses"
supports_standalone_web_search = true
request_max_retries = 6
stream_max_retries = 10
stream_idle_timeout_ms = 600000
```

Mode `account` ghi provider theo dạng sau; endpoint, API key, model và reasoning effort vẫn do installer hỏi giống mode còn lại:

```toml
model = "gpt-5.6-sol"
model_reasoning_effort = "xhigh"
model_provider = "codex"

[model_providers.codex]
name = "openai"
base_url = "https://codex.finnvnoi.top/backend-api/codex"
env_key = "CODEX_API_KEY"
wire_api = "responses"
supports_standalone_web_search = true
supports_websockets = false
requires_openai_auth = true
request_max_retries = 6
stream_max_retries = 10
stream_idle_timeout_ms = 600000

[features]
api_key_model_discovery = false
```

`request_max_retries`, `stream_max_retries` và `stream_idle_timeout_ms` được ghi ở cả hai mode. Chúng giúp Codex thử lại stream bị đứt nhiều lần hơn và chờ tối đa 10 phút im lặng trước khi bỏ cuộc, giảm lỗi `Reconnecting n/5` / `stream closed before response.completed` ở các lượt dài hoặc chậm. Chúng không sửa được gateway chậm hoặc bị cắt kết nối; cần kiểm tra reverse proxy cho trường hợp đó.

Capability `supports_standalone_web_search = true` cho phép Codex dùng endpoint tìm kiếm độc lập tương thích. Muốn yêu cầu tìm kiếm live, hãy thêm `web_search = "live"` ở cấp config; provider, model, runtime và policy của workspace vẫn phải hỗ trợ tính năng này.

**Lấy danh sách model (mode account).** Installer hỏi `Fetch the model list from the API? [y/N]` (mặc định Không). Chọn **Không** thì không ghi `model_catalog_url` và `[features] api_key_model_discovery = false`, Codex dùng catalog native của nó. Chọn **Có** thì ghi `model_catalog_url = "<endpoint>/models"` trong `[model_providers.codex]` và `api_key_model_discovery = true`, để Codex đọc danh sách model từ endpoint, rồi hỏi tiếp `Context window override`. Nhập số như `200000` để ghi `model_context_window = 200000` ở cấp cao nhất; bỏ trống thì không ghi gì và giữ giá trị endpoint báo (ví dụ 272000 với `gpt-5.6-sol`, 128000 với các model `gpt-6.*` trên `codex.finnvnoi.top`). Bỏ trống không bao giờ ghi đè `model_context_window` bạn đã tự đặt. Codex cắt giá trị về `max_context_window` của model nên số lớn hơn mức endpoint cho phép sẽ không có tác dụng. Khi chạy bằng script: `--fetch-models [--context-window N]` (`-FetchModels [-ContextWindow N]` trên Windows); `--context-window` cần `--fetch-models`, và cả hai không áp dụng cho `custom-endpoint`. Chạy lại mà không fetch sẽ gỡ `model_catalog_url` đã sinh.

Mode này không ghi `model_catalog_json` nên dùng catalog native của Codex. `requires_openai_auth = true` nghĩa là phải đăng nhập Codex/OpenAI native; model và tính năng thực tế vẫn phụ thuộc account và rollout.

Nếu account hoặc workspace ChatGPT hết quota Codex, phiên native có thể bị tạm dừng. Installer không tự fallback quota: khi `requires_openai_auth = true`, Codex bỏ qua `env_key`. Muốn tiếp tục bằng API key hoặc gateway, hãy chuyển sang `custom-endpoint` và nhập key được endpoint chấp nhận; mode này dùng catalog local và quota riêng của endpoint.

Các biến môi trường được lưu:

- `CODEX_BASE_URL`
- `CODEX_API_KEY`
- `CODEX_MODEL`
- `CODEX_REASONING_EFFORT`

Windows lưu chúng bền vững dưới dạng biến môi trường User. Linux và macOS lưu trong `~/.codex/codex_custom_endpoint.env` với quyền file `600`, sau đó tự động nạp file này từ cấu hình shell đã chọn cho mọi terminal mới. Tiến trình installer không thể sửa môi trường của shell cha đang chạy, vì vậy lệnh `source` chỉ cần chạy một lần nếu bạn muốn tiếp tục dùng ngay terminal đã mở từ trước khi cài.

Lần cài đầu tiên sẽ sao lưu config, catalog đích, dữ liệu môi trường và trạng thái liên quan. Chạy lại installer không ghi đè bản sao lưu gốc. Khi uninstall, các file ban đầu được phục hồi; nếu file cài đặt đã bị sửa sau đó, uninstall tạo thêm một bản an toàn trước khi phục hồi.

Sau khi cài đặt trên Windows, hãy đóng tất cả ứng dụng Codex đang chạy rồi mở lại. Sau khi cài đặt trên Linux hoặc macOS, hãy khởi động lại thiết bị. Hãy khởi động lại Codex sau khi gỡ cài đặt.
