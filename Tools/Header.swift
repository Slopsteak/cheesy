import AppKit
import SwiftUI

// Draws the README header: the app icon and the name on a cream card. The card has its own
// background and transparent corners, so it looks the same in GitHub's light and dark themes.
//
//   swiftc -parse-as-library Tools/Header.swift -o /tmp/header && /tmp/header \
//     SwissManager/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png docs/header.png
struct Header: View {
    let icon: NSImage

    var body: some View {
        HStack(spacing: 44) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 184, height: 184)
                .clipShape(.rect(cornerRadius: 42, style: .continuous))
                .shadow(color: Color(red: 0.48, green: 0.29, blue: 0.04).opacity(0.28), radius: 14, y: 8)
            Text("Cheesy")
                .font(.system(size: 132, weight: .bold, design: .rounded))
                .foregroundStyle(Color(red: 0.24, green: 0.15, blue: 0.03))
        }
        .frame(width: 1280, height: 320)
        .background(Color(red: 1, green: 0.965, blue: 0.85))
        .clipShape(.rect(cornerRadius: 32, style: .continuous))
    }
}

@main
enum Main {
    @MainActor static func main() throws {
        let args = CommandLine.arguments
        let renderer = ImageRenderer(content: Header(icon: NSImage(contentsOfFile: args[1])!))
        renderer.scale = 2
        let png = NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .png, properties: [:])!
        try png.write(to: URL(fileURLWithPath: args[2]))
    }
}
