import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    // 160 + 260 + 300 + 12 = 732 px is the narrowest layout that fits.
    self.contentMinSize = NSSize(width: 740, height: 500)

    RegisterGeneratedPlugins(registry: flutterViewController)
    NativeBridge.register(with: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}
