import SwiftUI
import AppKit

/// Off-screen rendering of every tool page, in both appearances.
///
/// Screen capture needs a TCC permission this process does not have, so each
/// view is hosted in an `NSHostingView` and drawn into a bitmap. Unlike
/// `ImageRenderer`, this path also draws real AppKit subviews such as the
/// `NSTextView` inside `CodeEditor`.
enum Snapshots {
    @MainActor
    static func renderAll(to directory: String, width: CGFloat = 1000, height: CGFloat = 680) -> Never {
        let base = URL(fileURLWithPath: directory)
        _ = NSApplication.shared

        var rendered = 0
        var expected = 0

        for scheme in [ColorScheme.light, .dark] {
            let folder = base.appendingPathComponent(scheme == .light ? "light" : "dark")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

            for descriptor in ToolRegistry.all {
                expected += 1

                let root = descriptor.makeView()
                    .frame(width: width, height: height)
                    .environment(\.colorScheme, scheme)
                let hosting = NSHostingView(rootView: root)
                hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)

                if scheme == .dark {
                    hosting.appearance = NSAppearance(named: .darkAqua)
                } else {
                    hosting.appearance = NSAppearance(named: .aqua)
                }

                hosting.layoutSubtreeIfNeeded()
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))

                guard let representation = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
                    print("✗ \(descriptor.id) 无法创建位图")
                    continue
                }

                hosting.cacheDisplay(in: hosting.bounds, to: representation)

                guard let png = representation.representation(using: .png, properties: [:]) else {
                    print("✗ \(descriptor.id) 无法编码 PNG")
                    continue
                }

                let url = folder.appendingPathComponent("\(descriptor.id).png")
                if (try? png.write(to: url)) != nil {
                    rendered += 1
                } else {
                    print("✗ \(descriptor.id) 写入失败")
                }
            }

            // Populated hash state: verifies per-row copy buttons and that all
            // three HMAC variants are visible at once.
            expected += 1
            let hashRoot = HashToolView(input: "hello", hmacSecret: "secret")
                .frame(width: width, height: height)
                .environment(\.colorScheme, scheme)
            let hashHosting = NSHostingView(rootView: hashRoot)
            hashHosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
            hashHosting.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            hashHosting.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            if let hashRep = hashHosting.bitmapImageRepForCachingDisplay(in: hashHosting.bounds) {
                hashHosting.cacheDisplay(in: hashHosting.bounds, to: hashRep)
                if let png = hashRep.representation(using: .png, properties: [:]),
                   (try? png.write(to: folder.appendingPathComponent("_hash-filled.png"))) != nil {
                    rendered += 1
                } else {
                    print("✗ _hash-filled 写入失败")
                }
            } else {
                print("✗ _hash-filled 无法创建位图")
            }

            // An off-screen NSHostingView cannot lay out NavigationSplitView
            // columns, so render the sidebar on its own to verify that the
            // native List really produces all rows.
            expected += 1
            let sidebarRoot = Sidebar(
                selection: .constant("json"),
                query: .constant(""),
                favorites: FavoritesStore()
            )
            .frame(width: 240, height: height)
            .environment(\.colorScheme, scheme)
            let sidebarHosting = NSHostingView(rootView: sidebarRoot)
            sidebarHosting.frame = NSRect(x: 0, y: 0, width: 240, height: height)
            sidebarHosting.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let sidebarWindow = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 240, height: height),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            sidebarWindow.appearance = sidebarHosting.appearance
            sidebarWindow.contentView = sidebarHosting
            sidebarWindow.layoutIfNeeded()
            sidebarWindow.display()
            sidebarHosting.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.08))
            if let sidebarRep = sidebarHosting.bitmapImageRepForCachingDisplay(in: sidebarHosting.bounds) {
                sidebarHosting.cacheDisplay(in: sidebarHosting.bounds, to: sidebarRep)
                if let png = sidebarRep.representation(using: .png, properties: [:]),
                   (try? png.write(to: folder.appendingPathComponent("_sidebar.png"))) != nil {
                    rendered += 1
                } else {
                    print("✗ _sidebar 写入失败")
                }
            } else {
                print("✗ _sidebar 无法创建位图")
            }

            // Full window, sidebar included — this is what the user actually sees.
            expected += 1
            let windowRoot = RootView()
                .frame(width: width, height: height)
                .environment(\.colorScheme, scheme)

            let windowHosting = NSHostingView(rootView: windowRoot)
            windowHosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
            windowHosting.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            // A real NSWindow gives SwiftUI's List / NavigationSplitView the
            // layout context that a bare hosting view lacks off-screen.
            let hostWindow = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            hostWindow.appearance = windowHosting.appearance
            hostWindow.contentView = windowHosting
            hostWindow.layoutIfNeeded()
            hostWindow.display()
            windowHosting.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.12))

            if let representation = windowHosting.bitmapImageRepForCachingDisplay(in: windowHosting.bounds) {
                windowHosting.cacheDisplay(in: windowHosting.bounds, to: representation)
                if let png = representation.representation(using: .png, properties: [:]),
                   (try? png.write(to: folder.appendingPathComponent("_window.png"))) != nil {
                    rendered += 1
                } else {
                    print("✗ _window 写入失败")
                }
            } else {
                print("✗ _window 无法创建位图")
            }
            hostWindow.orderOut(nil)
        }

        print("\n\(rendered)/\(expected) 张图已渲染到 \(directory)")
        exit(rendered == expected ? 0 : 1)
    }
}
