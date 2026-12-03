//
//  ClipPlayer.swift
//  Trop
//
//  Reproduce el audio de un clip corto (el pitido de la busqueda por voz) y espera a que termine.
//

import AVFoundation
import Foundation

final class ClipPlayer: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
    private var player: AVAudioPlayer?
    private var continuation: CheckedContinuation<Bool, Never>?

    func play(_ data: Data) async -> Bool {
        guard let player = try? AVAudioPlayer(data: data) else { return false }
        self.player = player
        player.delegate = self
        player.prepareToPlay()
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            self.continuation = continuation
            if !player.play() {
                finish(false)
                return
            }
            // Por si el audio no llega a terminar nunca.
            DispatchQueue.main.asyncAfter(deadline: .now() + player.duration + 3) { [weak self] in self?.finish(false) }
        }
    }

    private func finish(_ ok: Bool) {
        continuation?.resume(returning: ok)
        continuation = nil
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        finish(flag)
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        finish(false)
    }
}
