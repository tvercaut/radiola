//
//  StatuBarController.swift
//  Radiola
//
//  Created by Alex Sokolov on 27.11.2022.
//

import Cocoa
import AVKit

private final class AirPlayMenuItemView: NSView {
    private let picker: AVRoutePickerView
    private let iconView: NSImageView
    private let label: NSTextField
    private let preferredWidth: CGFloat = 220
    private let rowHeight: CGFloat = 22
    private var iconLeadingConstraint: NSLayoutConstraint!
    private var iconWidthConstraint: NSLayoutConstraint!
    private var iconHeightConstraint: NSLayoutConstraint!
    private var labelLeadingConstraint: NSLayoutConstraint!

    init(picker: AVRoutePickerView) {
        self.picker = picker
        self.iconView = NSImageView()
        self.label = NSTextField(labelWithString: NSLocalizedString("AirPlay", comment: "Status bar menu item"))
        super.init(frame: NSRect(x: 0, y: 0, width: preferredWidth, height: rowHeight))
        translatesAutoresizingMaskIntoConstraints = false

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = NSImage(systemSymbolName: "airplayaudio", accessibilityDescription: NSLocalizedString("AirPlay", comment: "Status bar menu item"))
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: NSFont.menuFont(ofSize: 0).pointSize, weight: .regular)

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = NSFont.menuFont(ofSize: 0)

        picker.translatesAutoresizingMaskIntoConstraints = false
        // Keep picker alive for anchoring/click routing, but render it effectively invisible.
        picker.alphaValue = 0.001

        addSubview(iconView)
        addSubview(picker)
        addSubview(label)

        iconLeadingConstraint = iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14)
        iconWidthConstraint = iconView.widthAnchor.constraint(equalToConstant: 16)
        iconHeightConstraint = iconView.heightAnchor.constraint(equalToConstant: 16)
        labelLeadingConstraint = label.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: preferredWidth),
            heightAnchor.constraint(equalToConstant: rowHeight),

            iconLeadingConstraint,
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconWidthConstraint,
            iconHeightConstraint,

            picker.centerXAnchor.constraint(equalTo: iconView.centerXAnchor),
            picker.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            picker.widthAnchor.constraint(equalTo: iconView.widthAnchor),
            picker.heightAnchor.constraint(equalTo: iconView.heightAnchor),

            labelLeadingConstraint,
            label.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -0.5),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyNativeMenuMetrics()
        refreshHighlight()
    }

    override func layout() {
        super.layout()
        applyNativeMenuMetrics()
    }

    override func draw(_ dirtyRect: NSRect) {
        let isHighlighted = enclosingMenuItem?.isHighlighted ?? false
        if isHighlighted {
            NSColor.selectedContentBackgroundColor.setFill()
            dirtyRect.fill()
        } else {
            NSColor.clear.setFill()
            dirtyRect.fill()
        }
        super.draw(dirtyRect)
    }

    override func mouseDown(with event: NSEvent) {
        presentPicker()
    }

    func presentPicker() {
        routePickerButton(in: picker)?.performClick(nil)
    }

    private func routePickerButton(in view: NSView) -> NSButton? {
        if let button = view as? NSButton {
            return button
        }
        for subview in view.subviews {
            if let button = routePickerButton(in: subview) {
                return button
            }
        }
        return nil
    }

    func refreshHighlight() {
        let isHighlighted = enclosingMenuItem?.isHighlighted ?? false
        label.textColor = isHighlighted ? .selectedMenuItemTextColor : .labelColor
        iconView.contentTintColor = isHighlighted ? .selectedMenuItemTextColor : .labelColor
        needsDisplay = true
    }

    private func applyNativeMenuMetrics() {
        guard let menuItem = enclosingMenuItem else { return }

        let cell = NSMenuItemCell(textCell: menuItem.title)
        cell.menuItem = menuItem
        cell.image = menuItem.image
        cell.calcSize()

        let probeBounds = NSRect(x: 0, y: 0, width: max(bounds.width, preferredWidth), height: rowHeight)
        let imageRect = cell.imageRect(forBounds: probeBounds)
        let titleRect = cell.titleRect(forBounds: probeBounds)

        if imageRect.width > 0, imageRect.height > 0 {
            // NSMenuItemCell metrics include state/checkmark space. In custom item views,
            // compensating by roughly half that width matches native icon alignment best.
            let adjustedLeading = max(0, imageRect.minX - (cell.stateImageWidth * 0.5))
            iconLeadingConstraint.constant = round(adjustedLeading)
            iconWidthConstraint.constant = round(imageRect.width)
            iconHeightConstraint.constant = round(imageRect.height)
        }

        let measuredGap = round(titleRect.minX - imageRect.maxX)
        if measuredGap > 0 {
            labelLeadingConstraint.constant = measuredGap
        }
    }
}

/* ****************************************
 *
 * ****************************************/
class StatusBarController: NSObject, NSMenuDelegate, AVRoutePickerViewDelegate {
    private let appState = AppState.shared
    let menuItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menuPrefix = "  "
    private let icon = StatusBarIcon(size: 16)
    private let padding: CGFloat = 2

    private var middleMouseMonitor: Any?
    private var scrollWheelMonitor: Any?
    private weak var airPlayMenuItem: NSMenuItem?

    /* ****************************************
     *
     * ****************************************/
    override init() {
        super.init()
        icon.statusItem = menuItem
        icon.framesPerSecond = 8
        icon.playerStatus = player.status
        icon.muted = player.isMuted

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(playerStatusChanged),
                                               name: Notification.Name.PlayerStatusChanged,
                                               object: nil)

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(updateTexts),
                                               name: Notification.Name.PlayerMetadataChanged,
                                               object: nil)

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(playerVolumeChanged),
                                               name: Notification.Name.PlayerVolumeChanged,
                                               object: nil)

        NotificationCenter.default.addObserver(self,
                                               selector: #selector(updateTexts),
                                               name: Notification.Name.SettingsChanged,
                                               object: nil)

        menuItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp, .otherMouseUp])
        menuItem.button?.target = self
        menuItem.button?.action = #selector(leftRightMouseAction)
        menuItem.button?.imagePosition = .imageRight

        middleMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .otherMouseUp], handler: middleMouseDown)
        scrollWheelMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel], handler: scrollWheel)

        playerStatusChanged()
    }

    /* ****************************************
     *
     * ****************************************/
    deinit {
        if let monitor = middleMouseMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = scrollWheelMonitor { NSEvent.removeMonitor(monitor) }
    }

    /* ****************************************
     *
     * ****************************************/
    @objc func leftRightMouseAction() {
        if let event = NSApp.currentEvent {
            processEvent(event)
        }
    }

    /* ****************************************
     *
     * ****************************************/
    private func middleMouseDown(_ event: NSEvent) -> NSEvent? {
        menuItem.button?.highlight(event.type == .otherMouseDown)

        if event.type == .otherMouseDown {
            processEvent(event)
        }
        return event
    }

    /* ****************************************
     *
     * ****************************************/
    private func scrollWheel(_ event: NSEvent) -> NSEvent? {
        if event.window != menuItem.button?.window {
            return event
        }

        if settings.mouseWheelAction != MouseWheelAction.nothing {
            var vol = Player.mouseWheelToVolume(delta: event.scrollingDeltaY)
            if event.isDirectionInvertedFromDevice {
                vol = -vol
            }

            player.volume += vol
        }

        return event
    }

    /* ****************************************
     *
     * ****************************************/
    private func processEvent(_ event: NSEvent) {
        guard let action = actionType(event) else { return }

        switch action {
            case .showMenu:
                showMenu()
                break

            case .playPause:
                player.toggle()

            case .showMainWindow:
                StationsWindow.show()

            case .showHistory:
                StationsWindow.showHistory()

            case .mute:
                player.isMuted = !player.isMuted

            case .markAsFavorite:
                player.isFavoriteSong = true
        }
    }

    /* ****************************************
     *
     * ****************************************/
    func showMenu() {
        menuItem.menu = buildMenu()
        menuItem.button?.performClick(nil) // Optional: Programmatically trigger the menu
    }

    /* ****************************************
     *
     * ****************************************/
    private func actionType(_ event: NSEvent) -> MouseButtonAction? {
        guard let mouseButton = MouseButton(rawValue: event.buttonNumber) else { return nil }

        if event.modifierFlags.contains(.control) {
            return MouseButtonAction.showMenu
        }

        return settings.mouseAction(forButton: mouseButton)
    }

    /* ****************************************
     *
     * ****************************************/
    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        let playItem = PlayMenuItem()
        playItem.target = self
        playItem.isEnabled = true
        menu.addItem(playItem)

        if settings.showVolumeInMenu {
            menu.addItem(NSMenuItem.separator())
            menu.addItem(NSMenuItem(title: NSLocalizedString("Volume", comment: "Status bar menu item"), action: nil, keyEquivalent: ""))
            let volumeItem = VolumeMenuItem(showMuteButton: settings.showMuteInMenu)
            menu.addItem(volumeItem)
        }

        if settings.showMuteInMenu && !settings.showVolumeInMenu {
            menu.addItem(NSMenuItem.separator())
            let item = NSMenuItem(
                title: player.isMuted ?
                    NSLocalizedString("Unmute", comment: "Status bar menu Item") :
                    NSLocalizedString("Mute", comment: "Status bar menu Item"),
                action: #selector(Player.toggleMute),
                keyEquivalent: "m")
            item.target = player
            menu.addItem(item)
        }

        menu.addItem(NSMenuItem.separator())

        switch settings.favoritesMenuType {
            case .flat: buildFlatFavoritesMenu(menu: menu)
            case .margin: buildMarginFavoritesMenu(menu: menu)
            case .submenu: buildSubmenuFavoritesMenu(menu: menu)
        }

        if settings.showCopyToClipboardInMenu {
            menu.addItem(NSMenuItem.separator())

            menu.addItem(NSMenuItem(
                title: NSLocalizedString("Copy song title and artist", comment: "Status bar menu item"),
                action: #selector(AppDelegate.copySongToClipboard(_:)),
                keyEquivalent: "c"))
        }

        menu.addItem(NSMenuItem.separator())

        menu.addItem(NSMenuItem(
            title: NSLocalizedString("Open Radiola…", comment: "Status bar menu item"),
            action: #selector(AppDelegate.showStationView(_:)),
            keyEquivalent: "r"))

        menu.addItem(NSMenuItem(
            title: NSLocalizedString("History…", comment: "Status bar menu item"),
            action: #selector(AppDelegate.showHistory(_:)),
            keyEquivalent: "y"))

        menu.addItem(NSMenuItem(
            title: NSLocalizedString("Settings…", comment: "Status bar menu item"),
            action: #selector(AppDelegate.showPreferences(_:)),
            keyEquivalent: ","))

        menu.addItem(makeAirPlayMenuItem())

        menu.addItem(NSMenuItem(
            title: NSLocalizedString("Quit", comment: "Status bar menu item"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"))

        menu.delegate = self
        return menu
    }

    /* ****************************************
     *
     * ****************************************/
    private func makeAirPlayMenuItem() -> NSMenuItem {
        let picker = AVRoutePickerView(frame: .zero)
        picker.delegate = self

        let item = NSMenuItem(title: NSLocalizedString("AirPlay", comment: "Status bar menu item"),
                              action: #selector(showAirPlayPickerMenuItem(_:)),
                              keyEquivalent: "")
        item.image = NSImage(systemSymbolName: "airplayaudio",
                             accessibilityDescription: NSLocalizedString("AirPlay", comment: "Status bar menu item"))
        item.target = self
        item.isEnabled = true

        let itemView = AirPlayMenuItemView(picker: picker)
        item.view = itemView
        airPlayMenuItem = item
        return item
    }

    /* ****************************************
     *
     * ****************************************/
    @objc private func showAirPlayPickerMenuItem(_ sender: NSMenuItem) {
        guard let itemView = sender.view as? AirPlayMenuItemView else { return }
        itemView.presentPicker()
    }

    /* ****************************************
     *
     * ****************************************/
    func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
        // Ask the player to re-sync renderer timing after any route transition.
        player.routeChanged()
    }

    /* ****************************************
     *
     * ****************************************/
    private func createStationMenuItem(_ station: Station, prefix: String = "") -> NSMenuItem {
        let res = NSMenuItem(
            title: prefix + station.title,
            action: #selector(stationClicked(_:)),
            keyEquivalent: "")

        res.target = self
        res.representedObject = station

        return res
    }

    /* ****************************************
     *
     * ****************************************/
    func buildFlatFavoritesMenu(menu: NSMenu) {
        menu.addItem(NSMenuItem(title: NSLocalizedString("Favorite stations", comment: "Status bar menu item"), action: nil, keyEquivalent: ""))

        for station in appState.favoritesStations() {
            menu.addItem(createStationMenuItem(station))
        }
    }

    /* ****************************************
     *
     * ****************************************/
    func buildMarginFavoritesMenu(menu: NSMenu) {
        func build(items: [StationItem], menu: NSMenu, prefix: String = "") {
            for item in items {
                if let station = item as? Station {
                    if station.isFavorite {
                        menu.addItem(createStationMenuItem(station, prefix: prefix))
                    }
                }

                if let group = item as? StationGroup {
                    let n = menu.numberOfItems

                    build(items: group.items, menu: menu, prefix: prefix + menuPrefix + "  ")
                    if menu.numberOfItems > n {
                        let groupItem = NSMenuItem(title: prefix + group.title, action: nil, keyEquivalent: "")
                        menu.insertItem(groupItem, at: n)
                    }
                }
            }
        }

        menu.addItem(NSMenuItem(title: NSLocalizedString("Favorite stations", comment: "Status bar menu item"), action: nil, keyEquivalent: ""))
        for list in AppState.shared.localStations {
            build(items: list.items, menu: menu, prefix: menuPrefix)
        }
    }

    /* ****************************************
     *
     * ****************************************/
    func buildSubmenuFavoritesMenu(menu: NSMenu) {
        func build(items: [StationItem], menu: NSMenu, prefix: String = "") {
            for item in items {
                if let station = item as? Station {
                    if station.isFavorite {
                        menu.addItem(createStationMenuItem(station, prefix: prefix))
                    }
                }

                if let group = item as? StationGroup {
                    let subMenu = NSMenu()
                    build(items: group.items, menu: subMenu)
                    if subMenu.numberOfItems > 0 {
                        let subMenuItem = NSMenuItem(title: prefix + group.title, action: nil, keyEquivalent: "")
                        subMenuItem.submenu = subMenu
                        menu.addItem(subMenuItem)
                    }
                }
            }
        }

        menu.addItem(NSMenuItem(title: NSLocalizedString("Favorite stations", comment: "Status bar menu item"), action: nil, keyEquivalent: ""))
        for list in AppState.shared.localStations {
            build(items: list.items, menu: menu, prefix: menuPrefix)
        }
    }

    /* ****************************************
     *
     * ****************************************/
    func menuDidClose(_ menu: NSMenu) {
        menuItem.menu = nil
    }

    /* ****************************************
     *
     * ****************************************/
    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        for menuItem in menu.items {
            (menuItem.view as? AirPlayMenuItemView)?.refreshHighlight()
        }
    }

    @objc func playerStatusChanged() {
        icon.playerStatus = player.status
        updateTexts()
    }

    /* ****************************************
     *
     * ****************************************/
    @objc func playerVolumeChanged() {
        icon.muted = player.isMuted
    }

    /* ****************************************
     *
     * ****************************************/
    @objc func updateTexts() {
        updateTooltip()
        updateItemText()
    }

    /* ****************************************
     *
     * ****************************************/
    @objc func updateTooltip() {
        if settings.showTooltip == false {
            menuItem.button?.toolTip = ""
            return
        }

        // "⏸  ⏵ https://www.compart.com/en/unicode/block/U+2300"
        var firstString = ""
        let secondString = player.stationName
        switch player.status {
            case Player.Status.paused:
                firstString = ""

            case Player.Status.connecting:
                firstString = NSLocalizedString("Connecting…", comment: "Tooltip text")

            case Player.Status.playing:
                firstString = player.songTitle
        }

        if firstString.isEmpty {
            menuItem.button?.toolTip = secondString
        } else {
            menuItem.button?.toolTip =
                firstString +
                "\n⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺⎺\n" +
                secondString
        }
    }

    /* ****************************************
     *
     * ****************************************/
    private func updateItemText() {
        var str = ""
        if settings.showSongInStatusBar {
            switch player.status {
                case Player.Status.paused:
                    str = ""

                case Player.Status.connecting:
                    str = ""

                case Player.Status.playing:
                    str = player.songTitle
            }
        }

        setItemText(str)
    }

    /* ****************************************
     *
     * ****************************************/
    private func setItemText(_ str: String) {
        guard let button = menuItem.button else { return }

        if str.isEmpty {
            button.attributedTitle = NSAttributedString()
            menuItem.length = CGFloat(icon.size) + padding * 2
            return
        }

        let label = NSMutableAttributedString()
        label.append(NSAttributedString(string: str))
        label.append(NSAttributedString(
            string: " ",
            attributes: [.kern: 16] // the distance between the image and the text
        ))

        menuItem.length = NSStatusItem.variableLength
        button.attributedTitle = label
    }

    /* ****************************************
     *
     * ****************************************/
    @objc func stationClicked(_ sender: NSMenuItem) {
        guard let station = sender.representedObject as? Station else { return }
        player.switchStation(station: station)
    }
}
