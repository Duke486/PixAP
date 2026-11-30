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

final class MoreSettingsModel: ObservableObject {
    @Published var pages: [String: SettingsPageModel] = [:]
    @Published var wide = false
    @Published var avatar: String?
    @Published var selected: String? = "quality"
    @Published var path: [String] = []
    let messenger: FlutterBinaryMessenger

    init(_ messenger: FlutterBinaryMessenger) {
        self.messenger = messenger
        FlutterMethodChannel(name: "pixez/settings", binaryMessenger: messenger)
            .setMethodCallHandler { [weak self] call, result in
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
    let pad: Bool
    var body: some View {
        navigation(wide: pad && model.wide)
    }
    @ViewBuilder private func navigation(wide: Bool) -> some View {
        if wide {
            NavigationSplitView {
                list("more", split: true)
                    .navigationSplitViewColumnWidth(min: 248, ideal: 300, max: 344)
            } detail: {
                NavigationStack { list(model.selected ?? "quality") }
            }
        } else {
            NavigationStack(path: $model.path) {
                list("more").navigationDestination(for: String.self) { list($0) }
            }
        }
    }
    private func list(_ key: String, split: Bool = false) -> some View {
        let page = model.pages[key]
        return List {
            ForEach(Array((page?.groups ?? []).enumerated()), id: \.offset) { index, group in
                Section {
                    ForEach(group.rows) { row in
                        entry(key, index, row, split)
                            .accessibilityIdentifier("settings-" + key + "-" + row.id)
                    }
                } header: { if !group.title.isEmpty { Text(group.title) } }
            }
        }
        .listStyle(.insetGrouped)
        .accessibilityIdentifier("settings-page-" + key)
        .navigationTitle(page?.title ?? "")
        .navigationBarTitleDisplayMode(key == "more" ? .large : .inline)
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
        if let dest = row.target {
            if split {
                Button { model.selected = dest } label: {
                    HStack {
                        label(row)
                            .fontWeight(model.selected == dest ? .semibold : .regular)
                            .foregroundStyle(model.selected == dest ? Color.accentColor : .primary)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(model.selected == dest ? .isSelected : [])
            } else { NavigationLink(value: dest) { label(row) } }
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
            Button { notify(nil) } label: { label(row) }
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
                }
            }
        } else {
            Button { notify(nil) } label: {
                HStack { label(row); Spacer(); Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
            }.buttonStyle(.plain)
        }
    }
}

private struct SettingsPrompt: View {
    let row: SettingEntry
    let submit: (String) -> Void
    @State private var editing = false
    @State private var text = ""

    var body: some View {
        Button { text = ""; editing = true } label: { Label(row.title, systemImage: "plus") }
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
