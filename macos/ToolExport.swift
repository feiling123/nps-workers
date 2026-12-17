import AppKit
import CryptoKit

@MainActor
enum ToolExport {
    struct Manifest: Decodable {
        struct Target: Decodable { let name, sha256: String }
        let source, compiler: String
        let targets: [Target]
    }
    private static func load() throws -> (URL, Manifest) {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("OfflineTools") else { throw NotesError.invalid }
        let meta = try JSONDecoder().decode(Manifest.self,from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
        guard Set(meta.targets.map(\.name)) == Set(["inventory-darwin-arm64","inventory-darwin-amd64","inventory-linux-arm64","inventory-linux-amd64"]),
              meta.targets.count == 4 else { throw NotesError.invalid }
        return (folder,meta)
    }
    private static func verified(_ directory: URL, _ target: Manifest.Target) throws -> Data {
        let data = try Data(contentsOf: directory.appendingPathComponent(target.name+".bin"))
        guard SHA256.hash(data: data).map({ String(format:"%02x",$0) }).joined() == target.sha256 else { throw NotesError.invalid }
        return data
    }
    static func check() throws {
        let (dir, meta) = try load()
        for target in meta.targets { _ = try verified(dir,target) }
    }
    static func show() {
        do {
            let (dir, meta) = try load()
            let box = NSAlert()
            box.messageText = "导出离线清单工具"
            box.informativeText = """
            \(meta.compiler)
            源码 SHA-256
            \(meta.source)

            仅用于本地文件签名，不含设备密钥。未使用开发者证书签名，未公证。darwin 代表 macOS，amd64 代表 x86-64。
            """
            let popup = NSPopUpButton(frame:NSRect(x:0,y:0,width:430,height:30))
            popup.addItems(withTitles:meta.targets.map(\.name))
            box.accessoryView = popup
            box.addButton(withTitle:"查看校验值")
            box.addButton(withTitle:"取消")
            guard box.runModal() == .alertFirstButtonReturn else { return }
            let target = meta.targets[popup.indexOfSelectedItem]
            let bytes = try verified(dir,target)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = target.name
            panel.message = "SHA-256  " + target.sha256 + "\n请选择新的本地文件名。"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try bytes.write(to:url,options:.withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:url.path)
        } catch {
            let box = NSAlert()
            box.messageText = "无法导出工具"
            box.informativeText = "请检查应用内文件校验值、保存权限及文件名是否已存在。"
            box.runModal()
        }
    }
}
