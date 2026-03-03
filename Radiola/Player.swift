//
//  Player.swift
//  Radiola
//
//  Created by Alex Sokolov on 23.05.2020.
//  Copyright © 2020 Alex Sokolov. All rights reserved.
//

import Cocoa
import Combine
import Foundation

// MARK: - Player

var player = Player()

class Player: NSObject {
    var station: Station?
    public var songTitle = String()
    public var stationName: String { station?.title ?? "" }
    public var isFavoriteSong: Bool {
        get { getIsFavoriteSong() }
        set { setIsFavoriteSong(newValue) }
    }

    public enum Status {
        case paused
        case connecting
        case playing
    }

    public var status = Status.paused
    private var playerItemContext = 0
    private var player = FFPlayer()
    private var stateWatch: AnyCancellable?
    private var metaWatch: AnyCancellable?
    private var timer: Timer?
    private let connectDelay = 20.0
    private let routeRestartDelay = 1.2
    private var routeRestartWorkItem: DispatchWorkItem?

    /* ****************************************
     *
     * ****************************************/
    var volume: Float { didSet {
        player.volume = max(0, min(1, volume))
        settings.volumeLevel = volume
        NotificationCenter.default.post(name: Notification.Name.PlayerVolumeChanged, object: nil)
    }}

    /* ****************************************
     *
     * ****************************************/
    var isMuted: Bool { didSet {
        player.isMuted = isMuted
        settings.volumeIsMuted = isMuted
        NotificationCenter.default.post(name: Notification.Name.PlayerVolumeChanged, object: nil)
    }}

    /* ****************************************
     *
     * ****************************************/
    override init() {
        self.volume = settings.volumeLevel
        self.isMuted = settings.volumeIsMuted

        super.init()

        stateWatch = player.$state.receive(on: RunLoop.main).sink { self.stateChenged($0) }
        metaWatch = player.$nowPlaing.receive(on: RunLoop.main).sink { self.metadataChanged($0) }

    }

    /* ****************************************
     *
     * ****************************************/
    @objc func play() {
        guard let station = station else { return }

        var url = URL(string: station.url)

        if url == nil {
            url = URL(string: station.url.replacingOccurrences(of: " ", with: "%20"))
        }

        if url == nil {
            Alarm.show(title: String(format: NSLocalizedString("Looks like \"%@\" is not a valid URL.", comment: "Player error message. %@ is URL of station."), station.url))
            return
        }

        guard let url = url else {
            debug("Incorrect URL:", station.url)
            return
        }

        debug("Play \(station.url) \(url)")

        stop()

        player.volume = self.volume
        player.isMuted = self.isMuted

        player.play(url: url)

        settings.lastStationUrl = station.url

        timer = Timer.scheduledTimer(
            timeInterval: connectDelay,
            target: self,
            selector: #selector(connectTimeout),
            userInfo: nil,
            repeats: false)

        if settings.showNotificationWhenPlaybackStarts {
            let title = NSLocalizedString("Now playing", comment: "Player notification title.")
            NotificationManager.shared.postNotification(
                title: title,
                subtitle: station.title,
                identifier: "Now playing"
            )
        }
    }

    /* ****************************************
     *
     * ****************************************/
    @objc func stop() {
        routeRestartWorkItem?.cancel()
        routeRestartWorkItem = nil
        player.stop()
    }

    /* ****************************************
     *
     * ****************************************/
    @objc func toggle() {
        guard let station = station else { return }

        if isPlaying {
            stop()
            return
        }

        if !station.url.isEmpty {
            play()
        }
    }

    /* ****************************************
     *
     * ****************************************/
    func switchStation(station: Station) {
        if self.station?.id == station.id && isPlaying {
            return
        }

        self.station = station
        play()
    }

    /* ****************************************
     *
     * ****************************************/
    var isPlaying: Bool {
        return status != Status.paused
    }

    /* ****************************************
     *
     * ****************************************/
    @objc private func connectTimeout(timer: Timer) {
        if status == .connecting && timer == self.timer {
            stop()
            let title = NSLocalizedString("Sorry, I couldn't play \"%@\".", comment: "Player error title. %@ is a station name")
            let message = NSLocalizedString("Connection time has expired", comment: "Player error message.")
            Alarm.show(title: String(format: title, station?.title ?? ""), message: message)
        }
    }

    /* ****************************************
     *
     * ****************************************/
    private func stateChenged(_ state: FFPlayer.State) {
        debug("Player status changed \(state.description) for \(station?.url ?? "nil")")

        switch state {
            case .stoped:
                self.status = .paused
                metadataChanged(nil)

            case .connecting:
                self.status = .connecting
                metadataChanged(nil)

            case .playing:
                self.status = .playing

            case .error:
                self.status = .paused
                metadataChanged(nil)

                if let error = player.error {
                    let title = NSLocalizedString("Sorry, I couldn't play \"%@\".", comment: "Player error title. %@ is a station name")
                    Alarm.show(title: String(format: title, station?.title ?? ""), message: error.localizedDescription)
                    let text = error.localizedDescription.filter{!$0.isNewline}
                    warning("Player  error: \"\(text)\".   Description: \"\(error.debugDescription)\"")
                }
        }

        NotificationCenter.default.post(name: Notification.Name.PlayerStatusChanged, object: nil)
    }

    // ****************************************
    // Metadata
    // ****************************************
    func metadataChanged(_ nowPlaing: String?) {
        songTitle = cleanTrackMetadata(raw: nowPlaing ?? "")
        if isPlaying && nowPlaing != nil {
            addHistory()
        }

        NotificationCenter.default.post(
            name: Notification.Name.PlayerMetadataChanged,
            object: nil,
            userInfo: ["title": songTitle])
    }

    /* ****************************************
     *
     * ****************************************/
    private func addHistory() {
        guard let station = station else { return }
        AppState.shared.history.add(station: station, songTitle: songTitle)
    }

    /* ****************************************
     *
     * ****************************************/
    static func mouseWheelToVolume(delta: CGFloat) -> Float {
        let res = pow(abs(Float(delta) * 0.001), 1 / 2)
        return delta > 0 ? res : -res
    }

    /* ****************************************
     *
     * ****************************************/
    @objc public func toggleMute() {
        isMuted = !isMuted
    }

    /* ****************************************
     *
     * ****************************************/
    func incVolume() {
        volume += 0.05
    }

    /* ****************************************
     *
     * ****************************************/
    func decVolume() {
        volume -= 0.05
    }

    /* ****************************************
     *
     * ****************************************/
    func routeChanged() {
        guard isPlaying else { return }
        
        routeRestartWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            guard self.isPlaying else { return }
            self.stop()
            self.play()
        }
        routeRestartWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + routeRestartDelay, execute: workItem)
    }

    /* ****************************************
     *
     * ****************************************/
    private func getIsFavoriteSong() -> Bool {
        if status != .playing {
            return false
        }
        guard let station = station else { return false }
        guard let rec = AppState.shared.history.last else { return false }

        if rec.stationURL == station.url && rec.song == songTitle {
            return rec.isFavorite
        }

        return false
    }

    /* ****************************************
     *
     * ****************************************/
    private func setIsFavoriteSong(_ favorite: Bool) {
        if status != .playing {
            return
        }

        guard let rec = AppState.shared.history.last else { return }

        rec.isFavorite = favorite
        NotificationCenter.default.post(name: Notification.Name.PlayerMetadataChanged, object: nil, userInfo: ["title": songTitle])
    }
}
