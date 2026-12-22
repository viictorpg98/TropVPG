//
//  RadioAudioHold.swift
//  Trop
//
//  La voz de la radio y la musica comparten la sesion de audio del iPhone. El reproductor de musica (mpv) la DESACTIVA al acabar una cancion sin otra en
//  cola y la vuelve a configurar al abrir la siguiente: con la voz sonando, eso la dejaba muda alrededor de un segundo. Mientras suena la radio, esas
//  llamadas de mpv se saltan (se responde que han ido bien). Se interceptan en AVAudioSession porque mpv no deja elegirlo.
//

import AVFoundation
import Foundation
import ObjectiveC

enum RadioAudioHold {
    private typealias SetActive = @convention(c) (AnyObject, Selector, Bool, UInt, UnsafeMutableRawPointer?) -> Bool
    private typealias SetCategory = @convention(c) (AnyObject, Selector, NSString, UInt, UnsafeMutableRawPointer?) -> Bool
    private typealias SetMode = @convention(c) (AnyObject, Selector, NSString, UnsafeMutableRawPointer?) -> Bool

    private static let lock = NSLock()
    private static var sounding = Set<ObjectIdentifier>()
    private static let installed: Void = install()

    /// `owner` (el reproductor de la voz o de la musiquita) empieza a sonar.
    static func begin(_ owner: AnyObject) {
        _ = installed
        lock.lock()
        sounding.insert(ObjectIdentifier(owner))
        lock.unlock()
    }

    static func end(_ owner: AnyObject) {
        lock.lock()
        sounding.remove(ObjectIdentifier(owner))
        lock.unlock()
    }

    /// `true` si hay que saltarse un cambio de la sesion de audio porque la radio esta sonando; queda apuntado en el informe. Desde cualquier hilo.
    static func holds(_ what: String) -> Bool {
        lock.lock()
        let active = !sounding.isEmpty
        lock.unlock()
        if active { PlaybackReport.record("radio: audio protegido, no se \(what) con la radio sonando") }
        return active
    }

    /// Las tres llamadas que hace mpv. Ninguna otra parte de la app usa estas formas para esto.
    private static func install() {
        guard let kind = object_getClass(AVAudioSession.sharedInstance()) else { return }

        hook(kind, "setActive:withOptions:error:") { original, selector in
            let call = unsafeBitCast(original, to: SetActive.self)
            let block: @convention(block) (AnyObject, Bool, UInt, UnsafeMutableRawPointer?) -> Bool = { session, active, options, error in
                if !active, RadioAudioHold.holds("desactiva") { return true }
                return call(session, selector, active, options, error)
            }
            return unsafeBitCast(block, to: AnyObject.self)
        }

        hook(kind, "setCategory:withOptions:error:") { original, selector in
            let call = unsafeBitCast(original, to: SetCategory.self)
            let block: @convention(block) (AnyObject, NSString, UInt, UnsafeMutableRawPointer?) -> Bool = { session, category, options, error in
                if category as String == AVAudioSession.Category.playback.rawValue, (session as? AVAudioSession)?.category == .playback,
                   RadioAudioHold.holds("cambia la categoria") { return true }
                return call(session, selector, category, options, error)
            }
            return unsafeBitCast(block, to: AnyObject.self)
        }

        hook(kind, "setMode:error:") { original, selector in
            let call = unsafeBitCast(original, to: SetMode.self)
            let block: @convention(block) (AnyObject, NSString, UnsafeMutableRawPointer?) -> Bool = { session, mode, error in
                if mode as String == AVAudioSession.Mode.moviePlayback.rawValue, RadioAudioHold.holds("cambia el modo") { return true }
                return call(session, selector, mode, error)
            }
            return unsafeBitCast(block, to: AnyObject.self)
        }
    }

    private static func hook(_ kind: AnyClass, _ name: String, _ replacement: (IMP, Selector) -> AnyObject) {
        let selector = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(kind, selector) else {
            PlaybackReport.record("radio: audio sin proteger, no existe \(name)")
            return
        }
        let block = replacement(method_getImplementation(method), selector)
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}
