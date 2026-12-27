import AppKit

extension ThermController {
    /// Never drawn, because Therm lives in the menu bar, but it gives its windows the usual keyboard shortcuts.
    public func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem(), menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            item.submenu = menu
            main.addItem(item)
        }
        func item(_ title: String, _ action: Selector, _ key: String, target: AnyObject? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = target
            return item
        }
        add("Therm", [
            item("Details", #selector(showDetails), "d", target: self),
            item("Settings…", #selector(showSettings), ",", target: self),
            .separator(),
            item("Quit Therm", #selector(NSApplication.terminate), "q")
        ])
        add("Edit", [
            item("Cut", #selector(NSText.cut), "x"),
            item("Copy", #selector(NSText.copy), "c"),
            item("Paste", #selector(NSText.paste), "v"),
            item("Select All", #selector(NSText.selectAll), "a")
        ])
        add("Window", [
            item("Close", #selector(NSWindow.performClose), "w"),
            item("Minimize", #selector(NSWindow.performMiniaturize), "m")
        ])
        return main
    }
}
