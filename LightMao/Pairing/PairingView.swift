import PhotosUI
import SwiftUI

struct PairingView: View {
    let model: AppModel

    private enum Panel: String, Identifiable {
        case help, paste, scan
        var id: String { rawValue }
    }

    @State private var panel: Panel?
    @State private var photo: PhotosPickerItem?
    @State private var decoding = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        NavigationStack {
            GeometryReader { area in
                let compact = area.size.height < 625
                let landscape = area.size.width >= 540 && area.size.height < 500
                ScrollView {
                    if landscape && !type.isAccessibilitySize {
                        HStack(spacing: 24) {
                            heading(width: min(area.size.width * 0.32, 245), compact: true, landscape: true)
                            VStack(spacing: 14) {
                                instructions
                                connectionOptions
                                privacy
                            }
                            .frame(maxWidth: 380)
                        }
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, minHeight: area.size.height)
                    } else {
                        VStack(spacing: 0) {
                            Spacer(minLength: compact ? 8 : 36)
                            heading(width: compact ? 200 : min(315, area.size.width * 0.73), compact: compact)
                            instructions.padding(.top, 13)
                            Spacer(minLength: compact ? 20 : 52)
                            connectionOptions
                            privacy.padding(.vertical, compact ? 14 : 30)
                        }
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: type.isAccessibilitySize ? 620 : 430,
                               minHeight: min(area.size.height, 840),
                               maxHeight: area.size.height > 900 && !type.isAccessibilitySize ? 840 : nil)
                        .padding(.horizontal, 26)
                        .frame(maxWidth: .infinity, minHeight: area.size.height)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .background {
                LinearGradient(colors: [Color.blue.opacity(scheme == .dark ? 0.08 : 0.045), Color(uiColor: .systemBackground)],
                               startPoint: .top, endPoint: .center).ignoresSafeArea()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 6) {
                        CatMark(size: 31)
                        Text("轻喵").font(.title3.bold())
                    }
                    .fixedSize()
                    .padding(.horizontal, 2)
                }.hideToolbarBacking()
                ToolbarItem(placement: .topBarTrailing) {
                    Button("连接帮助", systemImage: "questionmark") { panel = .help }
                        .tint(.primary).accessibilityIdentifier("pair.help")
                }
            }
            .sheet(item: $panel) { item in
                switch item {
                case .paste: CodeEntry(didSubmit: pair)
                case .help: PairingHelp()
                case .scan: ScannerSheet(didScan: pair)
                }
            }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                decoding = true
                model.error = nil
                Task {
                    defer { photo = nil; decoding = false }
                    do {
                        guard let data = try await item.loadTransferable(type: Data.self) else {
                            throw LinkError.message("未能读取图片，请重新选择。")
                        }
                        let code = try await PairingQR.fromPhoto(data)
                        decoding = false
                        await model.pair(code)
                    } catch {
                        model.error = (error as? LinkError)?.userMessage ?? "未能读取图片，请重新选择。"
                    }
                }
            }
        }
    }

    private func heading(width: CGFloat, compact: Bool, landscape: Bool = false) -> some View {
        VStack(spacing: compact ? 16 : 30) {
            if !type.isAccessibilitySize { ConnectionArtwork().frame(maxWidth: width) }
            Text("连接你的电脑")
                .font((landscape ? Font.title : .largeTitle).bold())
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var instructions: some View {
        Text("在电脑端轻喵的「设置 → 常规」中\n找到「手机遥控」，点击「开启配对」。")
            .font(.body.weight(.medium))
            .lineSpacing(5)
            .foregroundStyle(scheme == .dark ? Color.primary : Color.supporting)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var privacy: some View {
        Label("配对码 3 分钟内有效，请勿分享", systemImage: "lock.fill")
            .font(.footnote)
            .foregroundStyle(Color.supporting)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var connectionOptions: some View {
        if let message = model.error {
            Label(message, systemImage: "exclamationmark.circle")
                .font(.footnote).foregroundStyle(.red)
                .padding(.bottom, 14)
                .accessibilityIdentifier("pair.error")
        }
        actions
    }

    private func pair(_ code: String) {
        panel = nil
        Task { await model.pair(code) }
    }

    private var actions: some View {
        VStack(spacing: 14) {
            PrimaryAction(title: decoding ? "正在识别" : model.pairing ? "正在连接电脑" : "扫描配对二维码",
                          symbol: "qrcode.viewfinder", busy: decoding || model.pairing) {
                panel = .scan
            }
            .accessibilityIdentifier("pair.scan")

            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 0))
            layout {
                PhotosPicker(selection: $photo, matching: .images, preferredItemEncoding: .current) {
                    Label("从相册识别", systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("pair.photo")
                if !type.isAccessibilitySize { Divider().frame(height: 20) }
                Button { panel = .paste } label: {
                    Label("粘贴配对码", systemImage: "doc.on.clipboard")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("pair.paste")
            }
            .font(.subheadline.weight(.semibold))
            .tint(scheme == .dark ? .accentColor : Color(red: 0.035, green: 0.25, blue: 0.75))
        }
        .disabled(model.pairing || decoding)
    }
}

private extension ToolbarItem {
    @ToolbarContentBuilder
    func hideToolbarBacking() -> some ToolbarContent {
        if #available(iOS 26, *) { sharedBackgroundVisibility(.hidden) }
        else { self }
    }
}

private struct CodeEntry: View {
    let didSubmit: (String) -> Void
    @State private var code = ""
    @State private var invalid = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        SecureField("粘贴完整配对码", text: $code)
                            .privacySensitive()
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .keyboardType(.asciiCapable)
                            .focused($focused)
                            .submitLabel(.go)
                            .onSubmit(connect)
                            .accessibilityIdentifier("pair.code")
                        PasteButton(payloadType: String.self) { values in
                            if let first = values.first { code = first }
                        }
                        .labelStyle(.iconOnly)
                    }
                    .onChange(of: code) { _, _ in invalid = false }
                } footer: {
                    if invalid {
                        Text("配对码格式不正确，请重新复制完整内容。").foregroundStyle(.red)
                            .accessibilityIdentifier("code.error")
                    } else {
                        Text("在电脑端轻喵的「手机遥控」中点击「复制配对码」。")
                    }
                }
                Section {
                    PrimaryAction(title: "连接", symbol: "desktopcomputer", action: connect)
                        .disabled(code.trimmed.isEmpty)
                        .accessibilityIdentifier("pair.connect")
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }
            .navigationTitle("粘贴配对码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { CloseSheet() } }
            .onAppear { focused = true }
        }
        .presentationDetents([.height(290), .large])
        .presentationDragIndicator(.visible)
    }

    private func connect() {
        guard (try? Endpoint(code: code)) != nil else { invalid = true; return }
        let value = code
        code = ""
        didSubmit(value)
    }
}

private struct PairingHelp: View {
    var body: some View {
        NavigationStack {
            List {
                Section("在电脑上") {
                    step(1, "打开轻喵并登录", "进入「设置 → 常规 → 手机遥控」。")
                    step(2, "选择网络", "外出时选「公网」，可以使用手机流量或 Wi‑Fi。局域网直连需要两台设备在同一网络。")
                    step(3, "开启配对", "用轻喵扫描配对二维码，也可从相册选择截图，或粘贴完整配对码。")
                }
                Section("连接期间") {
                    Label("请保持电脑唤醒、联网并运行轻喵。", systemImage: "desktopcomputer")
                    Label("一次只能配对一台设备，连接最长有效 12 小时。", systemImage: "clock")
                    Label("手机使用电脑上的账号和权限。请勿分享配对码。", systemImage: "lock.shield")
                }
                Section("无法连接") {
                    Text("配对码 3 分钟后失效。请在电脑上关闭旧连接，再开启配对。局域网模式下还需允许轻喵访问本地网络。")
                }
            }
            .navigationTitle("连接帮助")
            .toolbar { ToolbarItem(placement: .confirmationAction) { CloseSheet() } }
        }
    }

    private func step(_ number: Int, _ title: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "\(number).circle.fill").foregroundStyle(.tint).font(.title2)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                Text(body).font(.subheadline).foregroundStyle(Color.supporting)
            }
        }.padding(.vertical, 5)
    }
}
