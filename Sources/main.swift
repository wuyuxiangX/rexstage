import AppKit
import Darwin

signal(SIGPIPE, SIG_IGN)

let app = NSApplication.shared
app.delegate = App.shared
app.setActivationPolicy(.accessory)
app.run()
