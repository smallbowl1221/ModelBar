# ModelBar

English · [繁體中文](README.zh-TW.md)

ModelBar is a native macOS menu bar app for monitoring GPU utilization, unified memory, memory pressure, and local AI inference services on Apple Silicon. Click the chip icon to see live metrics, view loaded models, and unload models on supported services.

## Screenshots

<p>
  <a href="docs/screenshots/overview-en.png"><img src="docs/screenshots/overview-en.png" width="300" alt="ModelBar menu bar panel showing unified memory, GPU usage, a local service, and top system processes"></a>
  <a href="docs/screenshots/settings-en.png"><img src="docs/screenshots/settings-en.png" width="400" alt="ModelBar general settings in dark appearance, including menu bar format, polling intervals, and language"></a>
</p>

## Build and install

ModelBar requires Apple Silicon, macOS 14 or later, and Apple Command Line Tools with Swift 6.0 or later. Swift Package Manager handles the build from the terminal. The project has zero external package dependencies.

Run these commands from the project root.

```sh
./build.sh
./build.sh --test
open dist/ModelBar.app
```

The build script creates the ARM64 Release bundle at `dist/ModelBar.app`, signs it ad hoc, and verifies its signature. Build and test output stays under `dist/`. If a sandboxed development environment reports `sandbox_apply: Operation not permitted`, run the script in a regular terminal or run `MODELBAR_SWIFTPM_NO_SANDBOX=1 ./build.sh` to skip SwiftPM's nested sandbox. The same option works with `--test`.

To install or update, quit the installed copy from the menu bar first.

```sh
./install.sh
open ~/Applications/ModelBar.app
```

Enable **Launch at login** in Settings to register ModelBar with macOS. ModelBar can request approval for login items and permission to send critical memory pressure notifications.

## Use ModelBar

- Click the chip icon to see unified memory, GPU utilization, swap, memory pressure, local AI services, and the processes using the most memory.
- Open **Details** for memory categories, sampled CPU utilization, and process information including PID, parent PID, physical footprint, RSS, local ports, and available executable paths.
- Open **Settings** to change the menu bar format, language, appearance, polling, and individual service settings. The app starts in Traditional Chinese (Taiwan) and offers English. The system polling interval defaults to 3 seconds, and the service and process scan interval defaults to 24 seconds. Service connections use `localhost`, `127.0.0.1`, or `::1`.
- **Release idle models** checks activity again before requesting unload from eligible services. The result shows estimated system memory use before and after the operation and the difference between those readings.
- Each oMLX server appears on one card. Click **Unload** next to a model, or use **Unload all models** to release the server's currently loaded models. oMLX can interrupt inference for the selected models. If authentication is required, enter the API key in **Settings → Services → oMLX** and click **Save settings**. ModelBar confirms when the key is stored and reads it automatically on restart.
- Where process termination is available, ModelBar asks for confirmation, checks ownership and process identity, and sends one `SIGTERM`. It reports whether the process exited.
- Run `dist/ModelBar.app/Contents/MacOS/ModelBar --diagnostics` for a one-time, read-only system and service summary.

## Supported frameworks

| Framework | Detection | Unload and termination |
| --- | --- | --- |
| ComfyUI | Defaults to port 8188. Reads `/system_stats` and `/queue`. Running or queued workflows count as busy. Loaded model names and per-model memory are unavailable through these routes. | Requests `/free` when the queue is empty. ComfyUI handles model unload and inference cache cleanup. ModelBar reports that the server accepted the request. |
| Ollama | Defaults to port 11434. Reads loaded models and runner memory estimates from `/api/ps`. Per-model activity is unavailable. | After manual confirmation, sends an empty generate request with `keep_alive: 0`. Ollama can wait for active requests to finish. ModelBar checks the loaded list for completion. |
| oMLX | Defaults to port 8000 and also detects local listener ports. Reads `loaded_models` from `/api/status` and model types from `/v1/models/status` when available. | Uses `POST /v1/models/{model_id}/unload` for individual and bulk unloads, including while inference is active. Bulk unload refreshes the list first and reports the result for each model. |
| LM Studio | Defaults to port 1234. Reads loaded instances from `/api/v1/models`. Activity may be unknown. | Supports confirmed process termination when ModelBar can identify a process owned by the current user. |
| llama.cpp | Defaults to port 8080. Reads `/models` from detected servers and consults `/slots` for direct servers when available. Router model residency and activity are tracked separately. | Supports confirmed process termination when activity is unreported or idle. |
| MLX / MLX-LM | Defaults to port 8000. Reads `/v1/models` from identified MLX processes. Residency is shown as unknown when the API lists available models. | Supports confirmed termination of identified processes owned by the current user. |
| PyTorch MPS / Python AI | Uses process names, paths, launch arguments, and process trees. MPS detection requires an explicit MPS indicator. | Supports confirmed termination of identified processes owned by the current user. |

## Measurements and privacy

- **Unified memory** uses `hw.memsize` and Mach VM statistics. Estimated use includes countable anonymous pages after accounting for purgeable pages, wired memory, and physical compressor pages. Available memory is capacity minus estimated use. Cached file memory is estimated from file-backed and purgeable page statistics. These estimates can differ from Activity Monitor. The displayed GB unit follows the macOS hardware convention of one GiB per GB.
- **Swap and pressure** use `vm.swapusage`, the macOS pressure level, and Dispatch memory pressure events. Readings appear as unavailable when the system cannot provide them.
- **GPU metrics** come from available IOKit `PerformanceStatistics` fields. GPU activity is system-wide, and GPU memory shares the unified memory pool. Driver support varies.
- **Process and model measurements** are displayed separately. Process footprint comes from `proc_pid_rusage`, and the process table also shows resident memory when available. Model memory comes from service-reported measurements. Per-model use is shown as unknown when the service cannot report it.
- **Local data** stays on the machine. HTTP requests have timeouts and response size limits, use loopback addresses, and reject redirects. Service API keys are stored in the local macOS Keychain. To remove a saved key, clear the field in Settings and click **Save settings**.

## Project structure

```text
Sources/ModelBar/       App, SwiftUI views, and view models
Sources/ModelBarCore/   Monitoring, model providers, memory management, and settings
Sources/ModelBarNative/ C bridge for Mach, sysctl, and libproc
Resources/              Info.plist and AppIcon.icns
Scripts/                Core Graphics source for the app icon
Tests/                  Swift Testing suite
```

To add a framework, implement `ModelProvider` and register it with `ServiceMonitor`. Providers can report process-level data when an API is unavailable. Unload is unsupported by default and can be added by the adapter. HTTP fixtures are confined to the test target.

## Tests and performance

The ARM64 Release app has been built, launched, and passed ad-hoc signature verification. Run `./build.sh --test` to check detection, unload requests, and settings.

With the Release app running in icon-only mode on an M5 Pro with 64 GB of unified memory, the panel closed, and default polling intervals, nine macOS `top` samples showed **0.23%** average CPU, **0.8%** peak CPU, and about **35 MiB** peak memory.

Read-only verification covered GPU, memory, swap, pressure, process footprint, and the ComfyUI queue. The model listing and unload routes were checked against the local oMLX 0.8.6rc2 API schema.

## Uninstall

Quit the installed ModelBar from the menu bar first.

```sh
./uninstall.sh
./uninstall.sh --settings
```

The script removes `~/Applications/ModelBar.app` and its login item. Pass `--settings` to also remove ModelBar preferences after an interactive confirmation.

## API references

- [Apple SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice)
- [ComfyUI server routes](https://docs.comfy.org/development/comfyui-server/comms_routes)
- [Ollama running models API](https://docs.ollama.com/api/ps), [keep_alive documentation](https://docs.ollama.com/faq), and [scheduler source](https://github.com/ollama/ollama/blob/main/server/sched.go)
- [oMLX server source](https://github.com/jundot/omlx/blob/main/omlx/server.py)
- [LM Studio model list](https://lmstudio.ai/docs/developer/rest/list) and [unload API](https://lmstudio.ai/docs/developer/rest/unload)
- [llama.cpp HTTP server](https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md)
