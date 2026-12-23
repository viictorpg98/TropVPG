//
//  BeatModel.swift
//  Trop
//
//  El modelo de pulsos Beat This! (Foscarin, Schlüter y Widmer, ISMIR 2024; licencia MIT, en Resources/BeatThis) convertido a Core ML.
//  Adaptado de James-H42/YouTube-Music-with-AutoMixing (GPL-3.0). Aqui solo se usan los pulsos, y solo para corregir el tempo cuando el
//  analizador propio ha tomado otro pulso (ver `TrackStructureAnalyzer`).
//

import Accelerate
import CoreML
import Darwin
import Foundation
import os

final class BeatModel: @unchecked Sendable {
    /// Frecuencia de muestreo del audio que espera (mono).
    static let sampleRate = 22_050

    private static let chunk = 1_500
    private static let border = 6
    private static let mels = 128
    private static let fft = 1_024
    private static let hop = 441
    private static let fps = 50.0

    /// `nil` si el modelo no esta en la app o Core ML no lo abre.
    static let shared: BeatModel? = load()

    /// Memoria del proceso en MB, para el informe: lo que ocupa, el maximo desde que se abrio la app y lo que queda antes de que iOS la cierre.
    static func memory() -> (used: Int, peak: Int, free: Int) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        let free = Int(os_proc_available_memory()) / 1_048_576
        guard result == KERN_SUCCESS else { return (0, 0, free) }
        return (Int(info.phys_footprint / 1_048_576), Int(info.ledger_phys_footprint_peak / 1_048_576), free)
    }

    private let model: MLModel
    private let window: [Float]
    /// 513 × 128, por filas (frecuencias × bandas mel).
    private let filterbank: [Float]
    private let lock = NSLock()

    private init(model: MLModel, window: [Float], filterbank: [Float]) {
        self.model = model
        self.window = window
        self.filterbank = filterbank
    }

    private static func load() -> BeatModel? {
        // Xcode compila el .mlpackage a .mlmodelc y deja los recursos en la raiz de la app.
        guard let compiled = Bundle.main.url(forResource: "BeatThis", withExtension: "mlmodelc"),
              let window = readFloats("BeatThis-window"), window.count == fft,
              let filterbank = readFloats("BeatThis-mel"), filterbank.count == (fft / 2 + 1) * mels
        else {
            PlaybackReport.record("ritmo: el modelo no esta en la app")
            return nil
        }
        // Solo CPU: los analisis corren tambien con la app en segundo plano, donde iOS no deja usar la GPU.
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        guard let model = try? MLModel(contentsOf: compiled, configuration: configuration) else {
            PlaybackReport.record("ritmo: Core ML no pudo abrir el modelo")
            return nil
        }
        return BeatModel(model: model, window: window, filterbank: filterbank)
    }

    private static func readFloats(_ name: String) -> [Float]? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "f32"),
              let data = try? Data(contentsOf: url), data.count % 4 == 0 else { return nil }
        return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    /// Segundos (desde el principio de `samples`) en que el modelo oye un pulso. `samples`: mono a `sampleRate` Hz.
    func beats(_ samples: [Float]) -> [Double]? {
        let spectrogram = logMel(samples)
        guard let logits = activations(spectrogram.values, frames: spectrogram.frames) else { return nil }
        return Self.peaks(logits).map { $0 / Self.fps }
    }

    // MARK: - Espectrograma (como MelSpectrogram de torchaudio con los ajustes de Beat This!)

    private func logMel(_ samples: [Float]) -> (values: [Float], frames: Int) {
        let size = Self.fft
        let half = size / 2
        guard samples.count > size else { return ([], 0) }
        // Relleno en espejo de media ventana por cada lado.
        var padded = [Float](repeating: 0, count: samples.count + size)
        for index in 0..<half {
            padded[index] = samples[half - index]
            padded[half + samples.count + index] = samples[samples.count - 2 - index]
        }
        padded.replaceSubrange(half..<(half + samples.count), with: samples)
        let frames = 1 + samples.count / Self.hop
        let bins = half + 1
        var magnitudes = [Float](repeating: 0, count: frames * bins)
        let log2Size = vDSP_Length(10)   // 2^10 = 1024
        guard let setup = vDSP_create_fftsetup(log2Size, FFTRadix(kFFTRadix2)) else { return ([], 0) }
        defer { vDSP_destroy_fftsetup(setup) }
        var windowed = [Float](repeating: 0, count: size)
        var real = [Float](repeating: 0, count: half)
        var imaginary = [Float](repeating: 0, count: half)
        // La FFT real de vDSP da el doble; torch divide ademas por √N.
        let scale = 0.5 / Float(size).squareRoot()
        for frame in 0..<frames {
            let start = frame * Self.hop
            padded.withUnsafeBufferPointer { vDSP_vmul($0.baseAddress! + start, 1, window, 1, &windowed, 1, vDSP_Length(size)) }
            real.withUnsafeMutableBufferPointer { realPointer in
                imaginary.withUnsafeMutableBufferPointer { imaginaryPointer in
                    var split = DSPSplitComplex(realp: realPointer.baseAddress!, imagp: imaginaryPointer.baseAddress!)
                    windowed.withUnsafeBufferPointer { pointer in
                        pointer.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                            vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                        }
                    }
                    vDSP_fft_zrip(setup, &split, 1, log2Size, FFTDirection(FFT_FORWARD))
                }
            }
            let row = frame * bins
            magnitudes[row] = abs(real[0]) * scale
            magnitudes[row + half] = abs(imaginary[0]) * scale
            for bin in 1..<half {
                magnitudes[row + bin] = (real[bin] * real[bin] + imaginary[bin] * imaginary[bin]).squareRoot() * scale
            }
        }
        var mel = [Float](repeating: 0, count: frames * Self.mels)
        vDSP_mmul(magnitudes, 1, filterbank, 1, &mel, 1, vDSP_Length(frames), vDSP_Length(Self.mels), vDSP_Length(bins))
        // log(1 + 1000·x)
        return (mel.map { log1pf($0 * 1_000) }, frames)
    }

    // MARK: - Modelo

    /// La probabilidad (logit) de pulso de cada 20 ms, por trozos de 30 s que se solapan en los bordes.
    private func activations(_ values: [Float], frames: Int) -> [Float]? {
        guard frames > 0 else { return nil }
        let chunk = Self.chunk
        let border = Self.border
        var starts = Array(stride(from: -border, to: frames - border, by: chunk - 2 * border))
        if frames > chunk - 2 * border { starts[starts.count - 1] = frames - (chunk - border) }
        var beat = [Float](repeating: -1_000, count: frames)
        guard let input = try? MLMultiArray(shape: [1, NSNumber(value: chunk), NSNumber(value: Self.mels)], dataType: .float32) else {
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        // Donde dos trozos se pisan manda el primero: se recorren al reves.
        for start in starts.reversed() {
            let pointer = input.dataPointer.bindMemory(to: Float.self, capacity: chunk * Self.mels)
            pointer.update(repeating: 0, count: chunk * Self.mels)
            values.withUnsafeBufferPointer { source in
                for row in 0..<chunk {
                    let frame = start + row
                    guard frame >= 0, frame < frames else { continue }
                    (pointer + row * Self.mels).update(from: source.baseAddress! + frame * Self.mels, count: Self.mels)
                }
            }
            // Lo que Core ML deja pendiente de liberar se suelta entre pasada y pasada, sin esperar a que acaben todas.
            let done = autoreleasepool { () -> Bool in
                guard let features = try? MLDictionaryFeatureProvider(dictionary: ["spect": input]),
                      let output = try? model.prediction(from: features),
                      let beats = output.featureValue(for: "beat")?.multiArrayValue else { return false }
                for row in border..<(chunk - border) {
                    let target = start + row
                    guard target >= 0, target < frames else { continue }
                    beat[target] = beats[row].floatValue
                }
                return true
            }
            guard done else { return nil }
        }
        return beat
    }

    /// Maximos locales (±70 ms) por encima de la mitad de probabilidad; los pegados se juntan.
    private static func peaks(_ logits: [Float]) -> [Double] {
        var frames: [Int] = []
        for index in logits.indices where logits[index] > 0 {
            let low = max(0, index - 3)
            let high = min(logits.count - 1, index + 3)
            if !(low...high).contains(where: { logits[$0] > logits[index] }) { frames.append(index) }
        }
        var result: [Double] = []
        var group: [Int] = []
        for frame in frames {
            if let last = group.last, frame - last > 1 {
                result.append(Double(group.reduce(0, +)) / Double(group.count))
                group.removeAll()
            }
            group.append(frame)
        }
        if !group.isEmpty { result.append(Double(group.reduce(0, +)) / Double(group.count)) }
        return result
    }
}
