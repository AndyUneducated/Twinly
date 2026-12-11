// Prints Twinly's on-screen windows as "title<TAB>layer", one per line.
import CoreGraphics

let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
for window in windows where window[kCGWindowOwnerName as String] as? String == "Twinly" {
    print("\(window[kCGWindowName as String] as? String ?? "")\t\(window[kCGWindowLayer as String] as? Int ?? 0)")
}
