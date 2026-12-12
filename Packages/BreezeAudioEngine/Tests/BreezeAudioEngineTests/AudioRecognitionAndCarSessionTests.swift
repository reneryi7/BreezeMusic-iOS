import AVFoundation
import BreezeCore
import BreezeDspCore
import Foundation
import XCTest
@testable import BreezeAudioEngine

final class AudioRecognitionAndCarSessionTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BreezeRecCarTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // MARK: - AudioRecognitionRecorder Downsampling & Energy Tests

    func testDownsample16kHzTo8kHzFastIntegerPathAndLittleEndianOrder() {
        // 16kHz pairs: (1000, 3000) -> 2000; (-1000, -3000) -> -2000
        let input: [Int16] = [1000, 3000, -1000, -3000, 4000, 4000]
        let out = AudioRecognitionRecorder.downsampleMono16BitTo8kHzBytes(
            samples: input,
            sourceSampleRate: 16_000
        )
        XCTAssertEqual(out.count, 6, "6 samples @ 16kHz must downsample to 3 Int16 samples (6 bytes) @ 8kHz")

        let decoded = decodeInt16LE(out)
        XCTAssertEqual(decoded, [2000, -2000, 4000])
    }

    func testDownsample44100HzTo8kHzBoxAntiAliasingAndStereoFloat32Mixdown() {
        // 1 second of DC 12,345 at 44.1kHz -> ~8000 samples of 12,345 at 8kHz
        let mono44k = [Int16](repeating: 12_345, count: 44_100)
        let out44k = AudioRecognitionRecorder.downsampleMono16BitTo8kHzBytes(
            samples: mono44k,
            sourceSampleRate: 44_100
        )
        let decoded44k = decodeInt16LE(out44k)
        XCTAssertEqual(decoded44k.count, 8_000)
        XCTAssertEqual(decoded44k.first, 12_345)
        XCTAssertEqual(decoded44k.last, 12_345)

        // Stereo Float32 (+0.5 L, +0.5 R) at 48kHz -> mono +0.5 -> ~16384 at 8kHz
        var stereo48k = [Float](repeating: 0.5, count: 48_000 * 2)
        // Alternate slightly opposite offsets that average to +0.5
        for i in stride(from: 0, to: stereo48k.count, by: 2) {
            stereo48k[i] = 0.7
            stereo48k[i + 1] = 0.3
        }
        let outFloat = AudioRecognitionRecorder.downsampleFloat32To8kHzInt16LE(
            samples: stereo48k,
            sourceSampleRate: 48_000,
            channelCount: 2
        )
        let decodedFloat = decodeInt16LE(outFloat)
        XCTAssertEqual(decodedFloat.count, 8_000)
        XCTAssertEqual(Int(decodedFloat[100]), 16_384, accuracy: 2)
    }

    func testPerceptualEnergyNormalizationMonotonicity() {
        let silence = [Int16](repeating: 0, count: 320)
        let quiet = [Int16](repeating: 120, count: 320)      // ~ -48.7 dBFS
        let medium = [Int16](repeating: 4_000, count: 320)   // ~ -18.3 dBFS
        let loud = [Int16](repeating: 30_000, count: 320)    // ~ -0.77 dBFS

        let eSilence = AudioRecognitionRecorder.computeNormalizedEnergy(samples: silence)
        let eQuiet = AudioRecognitionRecorder.computeNormalizedEnergy(samples: quiet)
        let eMedium = AudioRecognitionRecorder.computeNormalizedEnergy(samples: medium)
        let eLoud = AudioRecognitionRecorder.computeNormalizedEnergy(samples: loud)

        XCTAssertEqual(eSilence, 0.0, accuracy: 0.0001)
        XCTAssertGreaterThan(eQuiet, 0.05)
        XCTAssertLessThan(eQuiet, eMedium)
        XCTAssertLessThan(eMedium, eLoud)
        XCTAssertEqual(eLoud, 1.0, accuracy: 0.0001, "Signals >= -6 dBFS must saturate cleanly at 1.0")

        let floatEnergy = AudioRecognitionRecorder.computeNormalizedEnergy(floatSamples: [Float](repeating: 0.5, count: 320))
        XCTAssertEqual(floatEnergy, 1.0, accuracy: 0.02, "0.5 RMS = -6.02 dBFS should map near 1.0")
    }

    // MARK: - CarSessionAudioCoordinator Snapshot & Cold-Start Self-Healing Tests

    @MainActor
    func testCarSessionSnapshotAtomicCapturePreservationAndColdStartSelfHealing() {
        let store = AtomicFileStore(baseDirectory: tempDir.appendingPathComponent("car_store", isDirectory: true))
        let coordinator = CarSessionAudioCoordinator(store: store)

        // Everyday user DSP settings before getting into the car
        var everydayConfig = AudioEffectConfig().applying(preset: .viperHiFi)
        everydayConfig.preampGainDb = 2.5
        everydayConfig.volumeNormalizationEnabled = false
        everydayConfig.tenBandLevels[0] = 350

        var activeEverydayConfig = everydayConfig
        var activeFocusMode: AudioFocusMode = .exclusive
        var appliedOverlays: [CarCabinDspOverlay] = []
        var restoredCallbacksCount = 0

        coordinator.currentEverydayConfigProvider = {
            (effect: activeEverydayConfig, focusMode: activeFocusMode)
        }
        coordinator.onApplyCarCabinOverlay = { overlay in
            appliedOverlays.append(overlay)
        }
        coordinator.onSetTransientCarVolumeNormalization = { enabled in
            activeEverydayConfig.volumeNormalizationEnabled = enabled
        }
        coordinator.onRestoreEverydaySnapshot = { _, restoredConfig, restoredFocus in
            restoredCallbacksCount += 1
            activeEverydayConfig = restoredConfig
            activeFocusMode = restoredFocus
        }

        // 1. Connect recognized Car Bluetooth head unit ("BMW iDrive")
        let bmwPort = AudioRoutePortDescriptor(
            portTypeRaw: AVAudioSession.Port.bluetoothA2DP.rawValue,
            portName: "BMW iDrive",
            uid: "AA:BB:CC:DD:EE:01"
        )
        coordinator.updateConnectedOutputPorts([bmwPort], newlyAddedRoute: true, isInitialBoot: false)

        XCTAssertTrue(coordinator.state.isCarModeActive)
        XCTAssertEqual(coordinator.state.activeConnectionSource, .confirmedBluetooth)
        XCTAssertTrue(coordinator.hasPendingEverydaySnapshot)
        XCTAssertTrue(activeEverydayConfig.volumeNormalizationEnabled, "Non-bypass cabin mode enables transient volume norm")
        XCTAssertEqual(appliedOverlays.last?.mode, .driverSweetSpot)
        XCTAssertEqual(appliedOverlays.last?.leftChannelItdDelayMs ?? 0, 2.25, accuracy: 0.001)

        // 2. Hop to another car audio port while still in car: MUST NOT overwrite pending everyday snapshot
        let wiredCarPort = AudioRoutePortDescriptor(
            portTypeRaw: AVAudioSession.Port.carAudio.rawValue,
            portName: "Tesla Model Y",
            uid: "CAR:USB:02"
        )
        coordinator.updateConnectedOutputPorts([wiredCarPort], newlyAddedRoute: true, isInitialBoot: false)
        XCTAssertEqual(coordinator.state.activeConnectionSource, .wiredCarAudio)
        XCTAssertTrue(coordinator.hasPendingEverydaySnapshot)

        // 3. Simulate app termination while still inside the car -> cold launch next morning with speaker only!
        let coldStartCoordinator = CarSessionAudioCoordinator(store: store)
        XCTAssertTrue(
            coldStartCoordinator.hasPendingEverydaySnapshot,
            "Persisted PreCarEverydaySnapshot must survive process death on disk"
        )

        var selfHealedConfig: AudioEffectConfig?
        var selfHealedFocus: AudioFocusMode?
        coldStartCoordinator.currentEverydayConfigProvider = {
            (effect: activeEverydayConfig, focusMode: activeFocusMode)
        }
        coldStartCoordinator.onRestoreEverydaySnapshot = { _, restoredCfg, restoredFocus in
            selfHealedConfig = restoredCfg
            selfHealedFocus = restoredFocus
        }

        // Cold-start with no car device connected -> must automatically self-heal everyday config & clear snapshot!
        coldStartCoordinator.performColdStartEvaluation(currentPorts: [])

        XCTAssertFalse(coldStartCoordinator.state.isCarModeActive)
        XCTAssertFalse(coldStartCoordinator.hasPendingEverydaySnapshot, "Snapshot must be consumed after self-healing")
        XCTAssertEqual(selfHealedConfig?.currentPreset, .viperHiFi)
        XCTAssertEqual(selfHealedConfig?.preampGainDb ?? 0, 2.5, accuracy: 0.001)
        XCTAssertEqual(selfHealedConfig?.tenBandLevels[0], 350)
        XCTAssertEqual(selfHealedConfig?.volumeNormalizationEnabled, false)
        XCTAssertEqual(selfHealedFocus, .exclusive)
        XCTAssertEqual(restoredCallbacksCount, 0)
    }

    // MARK: - AmbientAndFocusCoordinator Takeover & Lossless Restore Test

    @MainActor
    func testFocusPodTakeoverAndLosslessAmbientRestore() {
        let store = AtomicFileStore(baseDirectory: tempDir.appendingPathComponent("focus_store", isDirectory: true))
        var pushedParams: [(params: BreezeAmbientParams, keepStandalone: Bool)] = []
        var requestedScenes: [String] = []

        let coordinator = AmbientAndFocusCoordinator(
            store: store,
            ambientParamsSink: { params, keepStandalone in
                pushedParams.append((params, keepStandalone))
            },
            chinaDayProvider: { "2026-12-13" }
        )
        coordinator.onPlaySceneRequested = { sceneId in
            requestedScenes.append(sceneId)
        }

        // Initial user state: ambient off, syncWithMusic = true
        XCTAssertFalse(coordinator.ambientState.masterEnabled)
        XCTAssertTrue(coordinator.ambientState.syncWithMusic)

        coordinator.selectPreset(.nightRead30)
        coordinator.startFocusPod(durationOverrideSeconds: 120)

        XCTAssertTrue(coordinator.focusState.isRunning)
        XCTAssertTrue(coordinator.ambientState.masterEnabled, "Focus pod must activate ambient scene")
        XCTAssertFalse(coordinator.ambientState.syncWithMusic, "Focus pod runs ambient independently of music pause")
        XCTAssertEqual(coordinator.ambientState.oceanLevel, 0.65, accuracy: 0.001)
        XCTAssertEqual(requestedScenes, ["SLEEP"])
        XCTAssertEqual(pushedParams.last?.keepStandalone, true)

        // Stopping focus pod must losslessly restore prior ambient masterEnabled & syncWithMusic
        coordinator.stopFocusPod()
        XCTAssertFalse(coordinator.focusState.isRunning)
        XCTAssertFalse(coordinator.ambientState.masterEnabled)
        XCTAssertTrue(coordinator.ambientState.syncWithMusic)
        XCTAssertEqual(pushedParams.last?.keepStandalone, false)
    }

    // MARK: - Helpers

    private func decodeInt16LE(_ data: Data) -> [Int16] {
        let b = [UInt8](data)
        var out: [Int16] = []
        out.reserveCapacity(b.count / 2)
        for i in stride(from: 0, to: b.count - 1, by: 2) {
            let bits = UInt16(b[i]) | (UInt16(b[i + 1]) << 8)
            out.append(Int16(bitPattern: bits))
        }
        return out
    }
}
