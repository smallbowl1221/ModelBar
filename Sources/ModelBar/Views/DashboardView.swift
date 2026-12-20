import ModelBarCore
import SwiftUI

struct DashboardView: View {
    let model: DashboardModel
    let windows: WindowCoordinator

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    SystemOverview(model: model)
                    if let confirmation = model.pending { confirm(confirmation) }
                    if let report = model.releaseReport { ReleaseResultView(model: model, report: report) }
                    serviceList
                    processList
                }
                .padding(14)
            }
            Divider()
            footer
        }
        .frame(width: 458, height: 630)
        .tint(Presentation.accent)
        .preferredColorScheme(model.preferences.appearance.colorScheme)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "memorychip")
                .foregroundStyle(Presentation.accent)
                .font(.title3)
            Text("ModelBar").font(.headline)
            Spacer()
            if model.performingRelease { ProgressView().controlSize(.small) }
            Button {
                model.releaseIdle()
            } label: {
                Label(model.t("釋放閒置模型", "Release idle models"), systemImage: "eject")
            }
            .buttonStyle(.bordered)
            .disabled(model.eligible(model.services).isEmpty || model.performingRelease || model.pending != nil)
            .help(model.t("只處理已確認閒置且支援安全卸載的服務", "Includes services with confirmed idle state and safe unload support"))
        }
        .padding(14)
    }

    private var serviceList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.t("模型與服務", "Models & services")).font(.headline)
            if !model.scanned {
                ProgressView().controlSize(.small)
            } else if model.services.isEmpty {
                Text(model.t("未偵測到已啟用的服務。", "No enabled services were detected."))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.services) { service in
                    ServiceView(model: model, service: service)
                }
            }
        }
    }

    private var processList: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(model.t("程序記憶體排行", "Top memory processes")).font(.headline)
                Spacer()
                Button(model.t("查看全部", "View all")) { windows.details(model) }
                    .buttonStyle(.borderless)
            }
            let top = model.processes.filter { ($0.footprint ?? 0) > 0 }.prefix(5)
            if top.isEmpty {
                Text(model.t("尚無可用程序足跡。", "Process footprints are unavailable.")).foregroundStyle(.secondary)
            }
            ForEach(top) { process in
                HStack {
                    Text(process.name).lineLimit(1)
                    Text("#\(process.pid)").foregroundStyle(.tertiary)
                    Spacer()
                    Text(Presentation.bytes(process.footprint)).monospacedDigit()
                }
                .font(.callout)
            }
        }
        .surface()
    }

    private var footer: some View {
        HStack {
            Button { windows.settings(model) } label: {
                Label(model.t("設定", "Settings"), systemImage: "gearshape")
            }
            Button { windows.details(model) } label: {
                Label(model.t("詳細監控", "Details"), systemImage: "macwindow")
            }
            Spacer()
            Button(model.t("結束 ModelBar", "Quit ModelBar")) { NSApp.terminate(nil) }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func confirm(_ confirmation: DashboardModel.Confirmation) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            switch confirmation {
            case let .deferred(_, item):
                Text(model.t("要求 Ollama 卸載 \(item.name)", "Ask Ollama to unload \(item.name)")).font(.headline)
                Text(model.t("Ollama 未提供即時的推論狀態。伺服器會在目前請求結束後處理已在使用的模型。",
                             "Ollama does not report live inference activity. The server defers eviction of an in-use model until its current requests finish."))
            case let .terminate(service):
                Text(model.t("終止 \(service.process?.name ?? service.kind.name)", "Terminate \(service.process?.name ?? service.kind.name)"))
                    .font(.headline)
                Text(model.t("只送出 SIGTERM。程序可能正在執行工作，未儲存的工作可能遺失。請先確認可安全停止。",
                             "This sends SIGTERM. The process may be working, and unsaved work may be lost. Confirm it is safe to stop."))
            }
            HStack {
                Button(model.t("取消", "Cancel")) { model.pending = nil }
                Button(model.t("確認", "Confirm")) { model.confirm(confirmation) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .font(.callout)
        .surface()
    }
}

struct SystemOverview: View {
    let model: DashboardModel
    var detailed = false

    var body: some View {
        let metrics = model.metrics
        let pressure = metrics?.pressure ?? .unknown
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text(model.t("統一記憶體", "Unified memory")).font(.headline)
                Spacer()
                Text("≈ \(Presentation.gigabytes(metrics?.used)) / \(Presentation.gigabytes(metrics?.total)) GB")
                    .font(.system(.title3, design: .monospaced).weight(.medium))
                    .accessibilityLabel(model.t("估算的已使用記憶體及總容量", "Estimated memory used and total capacity"))
                    .accessibilityValue("\(Presentation.gigabytes(metrics?.used)) / \(Presentation.gigabytes(metrics?.total)) GB")
            }
            if let fraction = metrics?.usedFraction {
                ProgressView(value: fraction)
                    .accessibilityLabel(model.t("統一記憶體使用率", "Unified memory usage"))
            }
            HStack {
                Label(model.t("壓力", "Pressure"), systemImage: "circle.fill")
                    .foregroundStyle(Presentation.pressureColor(pressure))
                Text(model.pressureLabel(pressure))
                Spacer()
                Text("Swap \(Presentation.bytes(metrics?.swap))").monospacedDigit()
            }
            Divider()
            HStack {
                Label("GPU", systemImage: "cpu")
                Text(Presentation.percent(metrics?.gpu.utilization)).monospacedDigit()
                Spacer()
                Text(model.t("可用（估算）", "Available (est.)"))
                Text(Presentation.bytes(metrics?.available)).monospacedDigit()
            }
            if detailed {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    metric(model.t("App Memory（估算）", "App Memory (est.)"), metrics?.app)
                    metric(model.t("連線記憶體", "Wired Memory"), metrics?.wired)
                    metric(model.t("壓縮記憶體", "Compressed Memory"), metrics?.compressed)
                    metric(model.t("快取檔案（估算）", "Cached Files (est.)"), metrics?.cached)
                    metric(model.t("GPU 使用中（IOKit）", "GPU in use (IOKit)"), metrics?.gpu.inUseBytes)
                    metric(model.t("GPU 配置量（IOKit）", "GPU allocated (IOKit)"), metrics?.gpu.allocatedBytes)
                    GridRow {
                        Text(model.t("CPU（取樣）", "CPU (sampled)"))
                        Text(Presentation.percent(metrics?.cpu)).monospacedDigit()
                    }
                }
                Text(model.t("GPU 配置來自同一池統一記憶體。", "GPU allocations share the unified memory pool."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .surface()
    }

    private func metric(_ name: String, _ bytes: UInt64?) -> some View {
        GridRow {
            Text(name)
            Text(Presentation.bytes(bytes)).monospacedDigit()
        }
    }
}

struct ServiceView: View {
    let model: DashboardModel
    let service: ServiceSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(service.kind.name).font(.headline)
                if let version = service.version { Text(version).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Text(model.workLabel(service.state))
                    .foregroundStyle(service.state == .busy ? Color.orange : Color.secondary)
            }
            HStack {
                if let process = service.process { Text("PID \(process.pid)") }
                if let endpoint = service.endpoint { Text(endpoint.description) }
                else if !service.ports.isEmpty { Text(service.ports.map(String.init).joined(separator: ", ")) }
                Spacer()
                if let process = service.process {
                    Text(model.t("程序足跡", "Process footprint") + " " + Presentation.bytes(process.footprint))
                        .monospacedDigit()
                }
            }
            .foregroundStyle(.secondary)
            if service.state != .offline {
                Text(model.evidenceLabel(service.evidence))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let device = service.gpuDetail {
                Text("GPU · \(device)").font(.caption).foregroundStyle(.secondary)
            }
            if let hint = service.process?.modelHint, service.models.isEmpty {
                Text(model.t("啟動參數模型", "Model argument") + " · " + hint)
                    .lineLimit(1).font(.caption).foregroundStyle(.secondary)
            }
            if let detail = service.detail, service.state != .offline {
                Text(service.kind == .omlx && (detail == .http(401) || detail == .http(403))
                     ? model.t("在設定中填入 oMLX API Key，即可查看和卸載模型。",
                               "Enter your oMLX API key in Settings to view and unload models.")
                     : "API · " + model.errorText(detail))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if service.serviceUnload == .idleOnly {
                HStack {
                    Text(model.t("載入模型名稱及個別用量未知", "Loaded model names and sizes unavailable"))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(model.t("卸載服務模型", "Unload service models")) { model.release(service) }
                        .disabled(service.state != .idle || model.performingRelease || model.pending != nil)
                }
            }
            if service.serviceUnload == .manual, service.models.count > 1 {
                HStack {
                    Text(model.t("已載入 \(service.models.count) 個模型", "\(service.models.count) models loaded"))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(model.t("卸載全部模型", "Unload all models")) { model.releaseAllModels(service) }
                        .disabled(model.performingRelease || model.pending != nil)
                }
            }
            ForEach(service.models) { item in
                Divider()
                modelRow(item)
            }
            if service.serviceUnload == nil, !service.models.contains(where: { $0.unload != nil }),
               service.state != .offline, service.kind != .omlx {
                HStack {
                    Text(model.t("不支援安全卸載", "Safe unload unavailable"))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if service.kind.allowsTermination, let process = service.process,
                       process.uid == geteuid(), process.id.startSeconds > 0 {
                        Button(model.t("終止程序…", "Terminate process…")) { model.pending = .terminate(service) }
                            .disabled(service.state == .busy || model.performingRelease || model.pending != nil)
                    }
                }
            }
        }
        .font(.callout)
        .surface()
    }

    private func modelRow(_ item: DetectedModel) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).lineLimit(2).fontWeight(.medium)
                Text([item.type, modelState(item)].compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(.secondary).font(.caption)
                let metric = item.reportedBytes.map { Presentation.bytes($0) + model.t("（API 估算）", " (API estimate)") }
                    ?? model.t("未知", "Unknown")
                Text(model.t("模型用量", "Model memory") + " · " + metric)
                    .foregroundStyle(.secondary).font(.caption)
                if let gpu = item.gpuBytes {
                    Text(model.t("GPU 配置", "GPU allocation") + " · " + Presentation.bytes(gpu) +
                         model.t("（API 估算）", " (API estimate)"))
                        .foregroundStyle(.secondary).font(.caption)
                }
            }
            Spacer()
            if let unload = item.unload {
                Button(unload == .deferredWithConfirmation ? model.t("卸載…", "Unload…") : model.t("卸載", "Unload")) {
                    model.release(service, item: item)
                }
                .disabled((service.state == .busy && unload != .manual) || model.performingRelease || model.pending != nil ||
                          (unload == .idleOnly && item.state != .idle))
            }
        }
    }

    private func modelState(_ item: DetectedModel) -> String {
        switch service.kind {
        case .mlx: model.t("已列出／載入狀態未知", "Listed / residency unknown")
        case .omlx: model.t("已載入", "Loaded") + " · " +
            (item.state == .unknown ? model.t("活動未知", "Activity unknown") : model.workLabel(item.state))
        default: model.workLabel(item.state)
        }
    }
}

struct ReleaseResultView: View {
    let model: DashboardModel
    let report: ReleaseReport

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(model.t("操作結果", "Release result")).font(.headline)
                Spacer()
                Button { model.releaseReport = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(model.t("關閉操作結果", "Dismiss release result"))
            }
            Text(model.t("系統已使用記憶體（估算）", "System memory used (est.)"))
            Text("\(Presentation.bytes(report.before.used)) → \(Presentation.bytes(report.after.used))")
                .monospacedDigit()
            if let before = report.before.used, let after = report.after.used {
                let sign = after > before ? "+" : after < before ? "−" : ""
                Text(model.t("系統差值 ", "System change ") + sign + Presentation.bytes(after >= before ? after - before : before - after))
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(report.results.enumerated()), id: \.offset) { _, result in
                Text("\(result.name) · \(message(result))")
            }
        }
        .font(.callout)
        .surface()
    }

    private func message(_ result: ReleaseResult) -> String {
        if let error = result.error { return model.errorText(error) }
        switch result.outcome {
        case .verified: return model.t("已確認完成", "Completion verified")
        case .accepted: return model.t("請求已接受，服務未回報完成狀態", "Request accepted, completion unavailable")
        case .pending: return model.t("請求已接受，仍待確認卸載", "Request accepted, unload still unverified")
        case nil: return model.t("結果未知", "Outcome unknown")
        }
    }
}
