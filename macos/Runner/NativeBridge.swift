import Cocoa
import FlutterMacOS
import PDFKit

/// Method channel `print_browser/native`: PDF text extraction and pasteboard.
enum NativeBridge {
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "print_browser/native", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "pdfText":
        guard let path = args?["path"] as? String else {
          result(FlutterError(code: "bad_args", message: "path required", details: nil))
          return
        }
        DispatchQueue.global(qos: .utility).async {
          guard let doc = PDFDocument(url: URL(fileURLWithPath: path)) else {
            DispatchQueue.main.async {
              result(FlutterError(code: "unreadable", message: "Cannot open PDF", details: path))
            }
            return
          }
          if doc.isLocked {
            DispatchQueue.main.async {
              result(FlutterError(code: "locked", message: "PDF is locked", details: path))
            }
            return
          }
          let text = doc.string ?? ""
          DispatchQueue.main.async { result(text) }
        }
      case "copyToPasteboard":
        guard let paths = args?["paths"] as? [String] else {
          result(FlutterError(code: "bad_args", message: "paths required", details: nil))
          return
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        let ok = pb.writeObjects(paths.map { URL(fileURLWithPath: $0) as NSURL })
        result(ok ? nil : FlutterError(code: "pasteboard", message: "Copy failed", details: nil))
      case "trash":
        guard let paths = args?["paths"] as? [String] else {
          result(FlutterError(code: "bad_args", message: "paths required", details: nil))
          return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          var firstError: String?
          var failed: [String] = []
          for path in paths {
            do {
              try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
            } catch {
              if firstError == nil { firstError = error.localizedDescription }
              failed.append(path)
            }
          }
          DispatchQueue.main.async {
            if let message = firstError {
              result(FlutterError(code: "trash", message: message, details: failed))
            } else {
              result(nil)
            }
          }
        }
      case "readPasteboardFiles":
        let urls = NSPasteboard.general.readObjects(
          forClasses: [NSURL.self],
          options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        result(urls.map { $0.path })
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
