#!/usr/bin/env swift
// Captures one window of a running app by owner and title: swift scripts/window-shot.swift Twinly "Add a Twin" out.png
import CoreGraphics
import Foundation

let args = CommandLine.arguments
guard args.count == 4 else { print("usage: window-shot <owner> <title> <out.png>"); exit(2) }
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
guard let match = windows.first(where: {
    ($0[kCGWindowOwnerName as String] as? String) == args[1] && ($0[kCGWindowName as String] as? String) == args[2]
}), let id = match[kCGWindowNumber as String] as? Int else {
    print("window not found"); exit(1)
}
let task = Process()
task.executableURL = URL(filePath: "/usr/sbin/screencapture")
task.arguments = ["-x", "-o", "-l\(id)", args[3]]
try task.run()
task.waitUntilExit()
exit(task.terminationStatus)
