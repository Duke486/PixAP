import Flutter
import SwiftUI

struct SettingEntry: Decodable, Identifiable {
    let id, title, kind: String
    let detail, symbol, target: String?
    let options: [String]?
    let value: Value?
    enum Value: Decodable {
        case flag(Bool), number(Int), text(String)
        init(from decoder: Decoder) throws {
            let box = try decoder.singleValueContainer()
            if let flag = try? box.decode(Bool.self) { self = .flag(flag) }
            else if let number = try? box.decode(Int.self) { self = .number(number) }
            else { self = .text(try box.decode(String.self)) }
        }
    }
    var flag: Bool { if case .flag(let flag) = value { return flag }; return false }
    var number: Int { if case .number(let n) = value { return n }; return 0 }
    var text: String? { if case .text(let text) = value { return text }; return nil }
}

struct SettingsSectionModel: Decodable {
    let title: String
    let rows: [SettingEntry]
}
struct SettingsPageModel: Decodable {
    let page, title: String
    let groups: [SettingsSectionModel]
}

struct AccountSheetEntry: Decodable, Identifiable {
    let id: Int
    let userId: String
    let name: String
    let email: String
    let active: Bool
}

struct AccountsSheetModel: Identifiable {
    let id = UUID()
    let title: String
    let loginTitle: String
    let cancelTitle: String
    let accounts: [AccountSheetEntry]
    let onFinish: (Any?) -> Void
}

final class MoreSettingsModel: ObservableObject {
    @Published var pages: [String: SettingsPageModel] = [:]
    @Published var wide = false
    @Published var railInset: CGFloat = 0
    @Published var avatar: String?
    @Published var selected: String? = "quality"
    @Published var path: [String] = []
    @Published var accountsSheet: AccountsSheetModel?
    let messenger: FlutterBinaryMessenger

    init(_ messenger: FlutterBinaryMessenger) {
        self.messenger = messenger
        FlutterMethodChannel(name: "pixez/settings", binaryMessenger: messenger)
            .setMethodCallHandler { [weak self] call, result in
                if call.method == "popToRoot" {
                    self?.path = []
                    result(nil)
                    return
                }
                if call.method == "showAccounts", let args = call.arguments as? [String: Any],
                   let raw = args["accounts"],
                   let data = try? JSONSerialization.data(withJSONObject: raw),
                   let accounts = try? JSONDecoder().decode([AccountSheetEntry].self, from: data) {
                    var completed = false
                    let finish: (Any?) -> Void = { value in
                        guard !completed else { return }
                        completed = true
                        result(value)
                    }
                    self?.accountsSheet = AccountsSheetModel(
                        title: args["title"] as? String ?? "账号切换",
                        loginTitle: args["loginTitle"] as? String ?? "登录",
                        cancelTitle: args["cancelTitle"] as? String ?? "取消",
                        accounts: accounts,
                        onFinish: finish
                    )
                    return
                }
                if call.method == "preferences" {
                    self?.selected = "quality"
                    self?.path = ["quality"]
                    result(nil)
                    return
                }
                guard call.method == "update", let args = call.arguments,
                      let data = try? JSONSerialization.data(withJSONObject: args),
                      let page = try? JSONDecoder().decode(SettingsPageModel.self, from: data) else {
                    result(FlutterError(code: "invalid_settings_page", message: nil, details: nil)); return
                }
                self?.pages[page.page] = page
                result(nil)
            }
    }
    func change(_ page: String, _ section: Int, _ row: SettingEntry, _ value: Any? = nil) {
        var args: [String: Any] = ["group": section, "id": row.id]
        args["value"] = value
        FlutterMethodChannel(name: "pixez/settings/" + page, binaryMessenger: messenger)
            .invokeMethod("change", arguments: args)
    }
}

struct MoreRootView: View {
    @ObservedObject var model: MoreSettingsModel
    @ObservedObject private var translationSettings = TranslationSettingsStore.shared
    let pad: Bool
    @State private var accountDragOffset: CGFloat = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            navigation(wide: pad && model.wide)
            if pad, let sheet = model.accountsSheet {
                Color.black.opacity(0.24)
                    .ignoresSafeArea()
                    .onTapGesture { dismissPadAccounts(sheet, outcome: nil) }
                    .transition(.opacity)

                // Requirement #14: True translucent Liquid Glass sheet anchored flush near
                // the bottom edge of the iPad screen (no opaque NavigationStack/List background).
                PadLiquidGlassAccountSheet(sheet: sheet) { outcome in
                    dismissPadAccounts(sheet, outcome: outcome)
                }
                .frame(maxWidth: 460)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                .shadow(color: .black.opacity(0.20), radius: 26, y: 8)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
                .offset(y: max(0, accountDragOffset))
                .gesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            accountDragOffset = max(0, value.translation.height)
                        }
                        .onEnded { value in
                            if value.translation.height > 72 || value.predictedEndTranslation.height > 180 {
                                dismissPadAccounts(sheet, outcome: nil)
                            } else {
                                withAnimation(.spring(duration: 0.28, bounce: 0.15)) {
                                    accountDragOffset = 0
                                }
                            }
                        }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .ignoresSafeArea(edges: pad && model.accountsSheet != nil ? .bottom : [])
        .animation(.spring(duration: 0.32, bounce: 0.14), value: model.accountsSheet?.id)
        .onChange(of: translationSettings.isFeatureAvailable) { _, available in
            if !available {
                model.path.removeAll { $0 == "translation" }
                if model.selected == "translation" {
                    model.selected = "quality"
                }
            }
        }
        .sheet(
            item: Binding(
                get: { pad ? nil : model.accountsSheet },
                set: { if !pad { model.accountsSheet = $0 } }
            ),
            onDismiss: {
                model.accountsSheet?.onFinish(nil)
            }
        ) { sheet in
            NativeAccountSwitcherSheet(sheet: sheet) { outcome in
                model.accountsSheet = nil
                sheet.onFinish(outcome)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private func dismissPadAccounts(_ sheet: AccountsSheetModel, outcome: Any?) {
        accountDragOffset = 0
        model.accountsSheet = nil
        sheet.onFinish(outcome)
    }
    @ViewBuilder private func navigation(wide: Bool) -> some View {
        if wide {
            let inset = model.railInset
            ZStack {
                Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
                NavigationSplitView {
                    list("more", split: true)
                        .navigationSplitViewColumnWidth(min: 300, ideal: 344, max: 396)
                        .toolbar(removing: .sidebarToggle)
                } detail: {
                    NavigationStack {
                        destinationView(model.selected ?? "quality")
                            .navigationDestination(for: String.self) { destinationView($0) }
                    }
                    .id(model.selected ?? "quality")
                }
                .padding(.leading, inset)
            }
        } else {
            NavigationStack(path: $model.path) {
                list("more").navigationDestination(for: String.self) { destinationView($0) }
            }
        }
    }
    @ViewBuilder private func destinationView(_ key: String) -> some View {
        if key == "history" {
            NativeHistoryContainerView(
                messenger: model.messenger,
                title: model.pages["history"]?.title ?? "历史记录"
            )
        } else if key == "jobs" {
            NativeJobsView(
                messenger: model.messenger,
                title: model.pages["jobs"]?.title ?? "下载任务"
            )
        } else if key == "board" {
            NativeBoardView(
                messenger: model.messenger,
                title: model.pages["board"]?.title ?? "公告"
            )
        } else if key == "translation" && translationSettings.isFeatureAvailable {
            AITranslationSettingsView()
        } else {
            list(key)
        }
    }
    private func list(_ key: String, split: Bool = false, leadingInset: CGFloat = 0) -> some View {
        let page = model.pages[key]
        return List {
            ForEach(Array((page?.groups ?? []).enumerated()), id: \.offset) { index, group in
                Section {
                    ForEach(group.rows) { row in
                        entry(key, index, row, split)
                            .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
                            .accessibilityIdentifier("settings-" + key + "-" + row.id)
                    }
                    if key == "more" && index == 1 && translationSettings.isFeatureAvailable {
                        aiTranslationRow(split: split)
                            .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
                            .accessibilityIdentifier("settings-more-ai-translation")
                    }
                } header: { if !group.title.isEmpty { Text(group.title) } }
            }
            if key == "more" && (page?.groups.count ?? 0) <= 1 && translationSettings.isFeatureAvailable {
                Section {
                    aiTranslationRow(split: split)
                        .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
                        .accessibilityIdentifier("settings-more-ai-translation")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .safeAreaPadding(.leading, leadingInset)
        .accessibilityIdentifier("settings-page-" + key)
        .navigationTitle(page?.title ?? "")
        .navigationBarTitleDisplayMode(key == "more" ? .large : .inline)
    }

    @ViewBuilder private func aiTranslationRow(split: Bool) -> some View {
        let rowContent = HStack {
            Image(systemName: "translate")
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)
            Text("AI 翻译")
            Spacer()
        }

        if split {
            Button {
                model.selected = "translation"
            } label: {
                HStack {
                    rowContent
                        .fontWeight(model.selected == "translation" ? .semibold : .regular)
                        .foregroundStyle(model.selected == "translation" ? Color.accentColor : .primary)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(model.selected == "translation" ? .isSelected : [])
        } else {
            NavigationLink(value: "translation") {
                rowContent
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
        }
    }
    @ViewBuilder private func label(_ row: SettingEntry) -> some View {
        HStack {
            if row.id == "profile", let path = model.avatar, let image = UIImage(contentsOfFile: path) {
                Image(uiImage: image).resizable().scaledToFill().frame(width: 44, height: 44).clipShape(Circle())
            } else if row.kind == "credit", let source = row.text {
                Group {
                    if source.hasPrefix("assets/"), let path = Bundle.main.path(forResource: FlutterDartProject.lookupKey(forAsset: source), ofType: nil), let image = UIImage(contentsOfFile: path) {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        AsyncImage(url: URL(string: source)) { phase in
                            if let image = phase.image { image.resizable().scaledToFill() }
                            else { Image(systemName: "person.crop.circle") }
                        }
                    }
                }.frame(width: 40, height: 40).clipShape(Circle())
            } else if let symbol = row.symbol {
                Image(systemName: symbol).foregroundStyle(Color.accentColor).frame(width: 28)
            }
            VStack(alignment: .leading) {
                if row.id == "email", let at = row.title.firstIndex(of: "@") {
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: row.title).fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(verbatim: String(row.title[..<at]))
                            Text(verbatim: String(row.title[at...]))
                        }
                    }
                } else { Text(row.title) }
                if let detail = row.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
    @ViewBuilder private func entry(_ page: String, _ section: Int, _ row: SettingEntry, _ split: Bool) -> some View {
        let notify: (Any?) -> Void = { model.change(page, section, row, $0) }
        if row.kind == "profile" {
            Button { notify("openProfile") } label: {
                HStack(spacing: 12) {
                    Group {
                        if let path = model.avatar, let image = UIImage(contentsOfFile: path) {
                            Image(uiImage: image).resizable().scaledToFill()
                        } else {
                            Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.tertiary)
                        }
                    }.frame(width: 48, height: 48).clipShape(Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.title).font(.headline).lineLimit(1)
                        if let detail = row.detail, !detail.isEmpty {
                            HStack(spacing: 6) {
                                Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                Button { notify("toggleEmail") } label: {
                                    Image(systemName: row.flag ? "eye" : "eye.slash")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .frame(width: 28, height: 28)
                                        .contentShape(Rectangle())
                                }.buttonStyle(.borderless)
                            }
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
        } else if row.kind == "importExport" {
            HStack(spacing: 8) {
                label(row)
                Spacer(minLength: 8)
                if let options = row.options, options.count >= 2 {
                    Button { notify("import") } label: {
                        Text(options[0]).font(.footnote).contentShape(Rectangle())
                    }.buttonStyle(.bordered).controlSize(.small)
                    Button { notify("export") } label: {
                        Text(options[1]).font(.footnote).contentShape(Rectangle())
                    }.buttonStyle(.bordered).controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        } else if let dest = row.target {
            if split && page == "more" {
                Button {
                    model.selected = dest
                    notify("select")
                } label: {
                    HStack {
                        label(row)
                            .fontWeight(model.selected == dest ? .semibold : .regular)
                            .foregroundStyle(model.selected == dest ? Color.accentColor : .primary)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(model.selected == dest ? .isSelected : [])
            } else {
                NavigationLink(value: dest) {
                    label(row).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
            }
        } else if row.kind == "check" {
            Button { notify(true) } label: {
                HStack {
                    label(row)
                    Spacer()
                    if row.flag {
                        Image(systemName: "checkmark")
                            .foregroundStyle(Color.accentColor)
                            .fontWeight(.semibold)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
        } else if row.kind == "multilineText" {
            MultilineFormatRow(row: row, submit: { notify($0) })
        } else if row.kind == "tokens" {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(row.options ?? [], id: \.self) { token in
                        Button { notify(token) } label: {
                            Text(token)
                                .font(.footnote.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        } else if row.kind == "toggle" {
            Toggle(isOn: Binding(get: { row.flag }, set: { notify($0) })) { label(row) }
        } else if row.kind == "menu" || row.kind == "segments" {
            let picker = Picker(selection: Binding(get: { row.number }, set: { notify($0) })) {
                ForEach(Array((row.options ?? []).enumerated()), id: \.offset) { i, title in Text(title).tag(i) }
            } label: { label(row) }
            if row.kind == "segments" { picker.pickerStyle(.segmented) }
            else { picker.pickerStyle(.menu) }
        } else if row.kind == "colors" {
            ScrollView(.horizontal) {
                HStack { ForEach(row.options ?? [], id: \.self) { hex in
                    if let v = UInt32(hex, radix: 16) {
                        Button { notify(Int(v)) } label: {
                            Circle().fill(Color(red: Double(v >> 16 & 255)/255, green: Double(v >> 8 & 255)/255,
                                                blue: Double(v & 255)/255))
                                .frame(width: 28, height: 28)
                                .overlay { if row.number == Int(v) { Image(systemName: "checkmark").foregroundStyle(.white) } }
                                .frame(width: 44, height: 44)
                        }.accessibilityLabel("#" + String(hex.suffix(6))).buttonStyle(.plain)
                    }
                } }
            }
        } else if row.kind == "gridWidth" {
            ColumnWidthSetting(row: row, submit: { notify($0) })
        } else if row.kind == "prompt" {
            SettingsPrompt(row: row, submit: { notify($0) })
        } else if row.kind == "copyable" {
            Button { notify(nil) } label: {
                label(row).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .contextMenu { Button(row.options?.first ?? "Copy") { UIPasteboard.general.string = row.title } }
        } else if row.kind == "text" || row.kind == "credit" {
            label(row)
        } else if row.kind == "destructive" {
            Button(role: .destructive) { notify(nil) } label: {
                HStack {
                    if let symbol = row.symbol {
                        Image(systemName: symbol).frame(width: 28)
                    }
                    Text(row.title)
                    Spacer()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
        } else {
            Button { notify(nil) } label: {
                HStack { label(row); Spacer(); Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
}

/// Pure translucent Liquid Glass account switcher for iPad (Requirement #14).
/// Avoids opaque `NavigationStack`/`List` backgrounds so the `.glassEffect(.regular)`
/// refraction & translucency shine cleanly through, and anchors flush near the bottom edge.
private struct PadLiquidGlassAccountSheet: View {
    let sheet: AccountsSheetModel
    let complete: (Any?) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.primary.opacity(0.22))
                .frame(width: 38, height: 5)
                .padding(.top, 10)
                .padding(.bottom, 6)

            HStack {
                Button(sheet.cancelTitle) {
                    complete(nil)
                }
                .font(.body.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)

                Spacer()

                Text(sheet.title)
                    .font(.headline)
                    .foregroundStyle(.primary)

                Spacer()

                Button {
                    complete(["action": "login"])
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 34, height: 34)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            Divider().opacity(0.35)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 10) {
                    if !sheet.accounts.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(sheet.accounts.enumerated()), id: \.element.id) { idx, account in
                                if idx > 0 {
                                    Divider().padding(.leading, 56).opacity(0.30)
                                }
                                HStack(spacing: 12) {
                                    Button {
                                        complete(["action": "select", "index": account.id])
                                    } label: {
                                        HStack(spacing: 12) {
                                            Image(systemName: "person.crop.circle.fill")
                                                .font(.title2)
                                                .foregroundStyle(Color.accentColor)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(account.name)
                                                    .font(.body.weight(.medium))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                if !account.email.isEmpty {
                                                    Text(account.email)
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                        .lineLimit(1)
                                                }
                                            }
                                            Spacer()
                                            if account.active {
                                                Image(systemName: "checkmark")
                                                    .foregroundStyle(Color.accentColor)
                                                    .fontWeight(.semibold)
                                            }
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    if !account.active {
                                        Button(role: .destructive) {
                                            complete(["action": "delete", "id": account.id])
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.subheadline)
                                                .foregroundStyle(.red)
                                                .frame(width: 32, height: 32)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                            }
                        }
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }

                    Button {
                        complete(["action": "login"])
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "person.badge.plus")
                                .foregroundStyle(Color.accentColor)
                            Text(sheet.loginTitle)
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 18)
            }
            .frame(maxHeight: 360)
        }
        .background(Color.clear)
    }
}

private struct NativeAccountSwitcherSheet: View {
    let sheet: AccountsSheetModel
    let complete: (Any?) -> Void

    var body: some View {
        NavigationStack {
            List {
                if !sheet.accounts.isEmpty {
                    Section {
                        ForEach(sheet.accounts) { account in
                            Button {
                                complete(["action": "select", "index": account.id])
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "person.crop.circle.fill")
                                        .font(.title2)
                                        .foregroundStyle(Color.accentColor)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(account.name).font(.body)
                                        if !account.email.isEmpty {
                                            Text(account.email).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if account.active {
                                        Image(systemName: "checkmark").foregroundStyle(Color.accentColor).fontWeight(.semibold)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    complete(["action": "delete", "id": account.id])
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
                Section {
                    Button {
                        complete(["action": "login"])
                    } label: {
                        HStack {
                            Label(sheet.loginTitle, systemImage: "person.badge.plus")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(sheet.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(sheet.cancelTitle) { complete(nil) }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        complete(["action": "login"])
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
    }
}

private struct MultilineFormatRow: View {
    let row: SettingEntry
    let submit: (String) -> Void
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !row.title.isEmpty {
                Text(row.title).font(.caption).foregroundStyle(.secondary)
            }
            TextField("", text: $draft, axis: .vertical)
                .lineLimit(3...7)
                .font(.system(.subheadline, design: .monospaced))
                .onAppear { draft = row.text ?? "" }
                .onChange(of: row.text) { _, newValue in
                    if let newValue, newValue != draft {
                        draft = newValue
                    }
                }
                .onChange(of: draft) { _, newValue in
                    if newValue != (row.text ?? "") {
                        submit(newValue)
                    }
                }
        }
        .padding(.vertical, 4)
    }
}

private struct SettingsPrompt: View {
    let row: SettingEntry
    let submit: (String) -> Void
    @State private var editing = false
    @State private var text = ""

    var body: some View {
        Button { text = ""; editing = true } label: {
            Label(row.title, systemImage: "plus")
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
            .alert(row.title, isPresented: $editing) {
                TextField(row.detail ?? "", text: $text)
                Button(row.options?.first ?? "OK") { submit(text) }
                Button(row.options?[1] ?? "Cancel", role: .cancel) {}
            } message: { Text(row.options?[2] ?? "") }
    }
}

private struct ColumnWidthSetting: View {
    let row: SettingEntry
    let submit: (Int) -> Void
    @State private var draft: Double?
    var body: some View {
        let value = draft ?? Double(row.number)
        VStack(alignment: .leading) {
            Label(row.title, systemImage: row.symbol ?? "square.grid.2x2")
            Slider(value: Binding(get: { value }, set: { draft = $0 }), in: 50...2160, step: 1) { editing in
                if !editing, let draft { submit(Int(draft)); self.draft = nil }
            }.accessibilityLabel(row.title)
            GeometryReader { geometry in
                let count = max(1, Int(geometry.size.width / max(1, value)))
                VStack(alignment: .leading) {
                    Text("\(Int(value)) pt · \(row.detail ?? "") \(count)").font(.caption)
                    HStack { ForEach(0..<count, id: \.self) { _ in Rectangle().fill(.quaternary) } }
                }
            }.frame(height: 52)
        }
    }
}
